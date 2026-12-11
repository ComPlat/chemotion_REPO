# frozen_string_literal: true

module JsonLd
  # Single source of truth for where an attachment lives inside the published
  # BagIt archive. Used both by JsonLdService (writing the zip entries) and by
  # RoCrateService (referencing those entries as File entities), so the two can
  # not drift apart.
  module AttachmentPath
    module_function

    # Returns { info => path } for every info whose attachment has a filename,
    # keyed by identity. An attachment listed twice gets a path only for its
    # first info, since both would be the same zip entry.
    def assign(infos)
      seen = Set.new
      infos.each_with_object({}.compare_by_identity) do |info, paths|
        next if info[:attachment]&.filename.blank?

        path = path_for(info)
        paths[info] = path if seen.add?(path)
      end
    end

    # The attachment ID goes into every file name, before the extension: one
    # dataset can hold several attachments with the same filename, and a shared
    # zip entry keeps only one of them while the manifest lists them all.
    def path_for(info)
      name = safe_filename(info)
      extension = File.extname(name)
      "#{dataset_dir(info)}/#{name.delete_suffix(extension)}_#{info[:attachment].id}#{extension}"
    end

    def dataset_dir(info)
      bucket = info[:reaction_id] ? "reaction_#{info[:reaction_id]}" : "sample_#{info[:sample_id]}"
      "data/#{bucket}/analysis_#{info[:analysis_id]}/dataset_#{info[:dataset_id]}"
    end

    def safe_filename(info)
      info[:attachment].filename.gsub(/[^\w\-_.]/, '_')
    end
  end
end
