# frozen_string_literal: true

# Not autoloaded, and a rake run does not eager-load the classes that require it.
require 'mini_magick'

# Rebuilds attachment thumbnails made before the thumbnail size went from 128 to 800 px.
#
# config/initializers/thumbnailer.rb raised the size in Nov 2025, but only files uploaded since got
# the larger thumbnail. The hover popup shows a thumbnail at 400 px, so an old one looks blurred.
#
# A thumbnail is rebuilt when it is smaller than the configured size, the way an upload builds it:
# from the original file. For an annotated image it is built from the flat annotated copy that saving
# the annotation wrote, so the marks stay in the thumbnail. Only the thumbnail file is replaced; the
# attachment row is not written. Thumbnails are derived from the files, so the old ones are not kept.
#
# Reviewers run it over one reaction, sample or analysis from its review or published page; the
# attachments:regenerate_thumbnails rake tasks (ThumbnailRegenerationTask) run it over the whole
# store or one publication.
module ThumbnailRegeneration
  # Thumbnailer knows formats by these names only.
  EXTENSION_ALIASES = { 'jpeg' => 'jpg', 'svg+xml' => 'svg' }.freeze

  module_function

  # Rebuilds the old thumbnails among these attachments. Returns how many ended up in each action,
  # and the ids of the rebuilt ones: they keep their id and updated_at, so a browser that cached
  # their thumbnails has to be told which to fetch again.
  def regenerate_attachments(attachments)
    size = Thumbnailer.config.thumbnail_size
    results = attachments.where(thumb: true).map do |attachment|
      action, _old_size, problem = regenerate(attachment, size: size, apply: true)
      Rails.logger.warn("[ThumbnailRegeneration] #{problem}") if problem
      [attachment.id, action]
    end
    { counts: results.map(&:last).tally, rebuilt_ids: results.select { |_, action| action == :rebuilt }.map(&:first) }
  end

  # The files of a reaction or a sample with everything published under it, or of one analysis
  # (type 'Container'); nil when it is not in the repository. An analysis added while its element is
  # under review gets a publication of its own only when the review accepts it; until then it is
  # in the repository through its element's.
  def published_attachments(type, id)
    publication = Publication.find_by(element_type: type, element_id: id)
    return publication_attachments(publication.id) if publication
    return unless type == 'Container'

    container = Container.find_by(id: id)
    element = container&.root_element
    container_attachments(container.self_and_descendant_ids) if element && Publication.exists?(element: element)
  end

  # The files of a publication's whole tree. Every node (the reaction, its product samples, each
  # analysis) points at an element whose containers hold the dataset files; an analysis node points
  # at its container directly.
  def publication_attachments(publication_id)
    container_ids = Publication.find(publication_id).subtree.flat_map do |node|
      container = node.element_type == 'Container' ? Container.find_by(id: node.element_id) : node.element&.container
      container ? container.self_and_descendant_ids : []
    end
    container_attachments(container_ids)
  end

  def container_attachments(container_ids)
    Attachment.where(attachable_type: 'Container', attachable_id: container_ids)
  end

  # [action, old size, what went wrong]; the last only for an :error, which is not raised: one bad
  # file must not stop a run over the whole store.
  def regenerate(attachment, size:, apply:)
    thumbnail = attachment.attachment(:thumbnail)
    return [:no_thumbnail, nil] unless thumbnail&.exists?

    dimensions = dimensions_of(thumbnail.url)
    old_size = dimensions&.join('x')
    return [:current, old_size] unless outdated?(dimensions, size)
    return [:would_rebuild, old_size] unless apply

    [rebuild(attachment, thumbnail.url), old_size]
  rescue StandardError => e
    [:error, old_size, "attachment #{attachment.id} (#{attachment.filename}): #{e.class}: #{e.message}"]
  end

  # nil when the file cannot be read as an image: rebuilding it is the fix for that too.
  def dimensions_of(path)
    MiniMagick::Image.new(path).dimensions
  rescue MiniMagick::Error, MiniMagick::Invalid
    nil
  end

  def outdated?(dimensions, size)
    dimensions.nil? || dimensions.max < size
  end

  def rebuild(attachment, thumbnail_path)
    annotated = attachment.annotated_file_location
    return rebuild_from_file(annotated, thumbnail_path) if annotated.present? && File.exist?(annotated)

    original = attachment.attachment
    return :missing_original unless original&.exists?

    extension = source_extension(attachment)
    return :unsupported unless extension

    original.open { |io| rebuild_from_io(io, extension, thumbnail_path) }
  end

  def rebuild_from_file(path, thumbnail_path)
    extension = normalize_extension(File.extname(path))
    File.open(path, 'rb') { |io| rebuild_from_io(io, extension, thumbnail_path) }
  end

  # Thumbnailer picks its converter by file extension, and a stored original has none, so the
  # source is copied to a file that has one.
  def rebuild_from_io(io, extension, thumbnail_path)
    Dir.mktmpdir('thumbnail-rebuild') do |dir|
      source = File.join(dir, "source.#{extension}")
      File.open(source, 'wb') { |file| IO.copy_stream(io, file) }
      created = convert(source, File.join(dir, 'thumbnail.jpg'))
      return :failed unless created

      replace(thumbnail_path, created)
    end
    :rebuilt
  end

  # Renames the new file over the old one from beside it, so a page loading the thumbnail gets one
  # or the other. Moved from /tmp onto another file system, it would be copied into the old file in
  # place, and a page could load it half written.
  def replace(path, new_file)
    staged = "#{path}.rebuild-#{SecureRandom.hex(4)}"
    FileUtils.cp(new_file, staged)
    File.rename(staged, path)
  ensure
    FileUtils.rm_f(staged) if staged
  end

  # The steps of Thumbnailer.create, into a file of this rebuild's own. Thumbnailer.create converts
  # in a file under /tmp named after the source's bytes, which a rebuild or an upload of the same
  # bytes running at the same time shares, and leaves the unconverted copy there when the conversion
  # fails. Pointing it at a directory of its own would change its global config, which the other
  # threads of a web process share while they build the thumbnails of uploads.
  def convert(source, target)
    return unless File.size(source) > 1000 # Thumbnailer.create skips smaller files

    type = File.extname(source).delete('.').to_sym
    if Thumbnailer::Resize.supported_formats.include?(type)
      FileUtils.cp(source, target)
    else
      Thumbnailer.send(:module_by_filetype, type)&.process(source, target)
    end
    Thumbnailer::Resize.process(target)
  end

  # The extension an upload would have handed the thumbnailer: from the MIME type, as
  # AttachmentUploader's derivatives block does, falling back to the filename.
  def source_extension(attachment)
    supported = Usecases::Attachments::Thumbnail::ThumbnailCreator.supported_formats
    candidates = [attachment.attachment.mime_type.to_s.split('/').last, File.extname(attachment.filename.to_s)]
    candidates.map { |ext| normalize_extension(ext) }.find { |ext| supported.include?(ext) }
  end

  def normalize_extension(extension)
    ext = extension.delete('.').downcase
    EXTENSION_ALIASES.fetch(ext, ext)
  end
end
