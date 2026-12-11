# frozen_string_literal: true

module JsonLd
  # data/README.txt of a publication's BagIt archive. Built from the paths the
  # archive actually holds, so its file names and counts match the payload.
  class BagReadme
    TAG_FILES = [
      '- bagit.txt: BagIt declaration',
      '- bag-info.txt: bag metadata, including Payload-Oxum',
      '- manifest-md5.txt: MD5 checksums for every payload file',
      '- ro-crate-metadata.json: RO-Crate 1.2 description of the package',
      '- tagmanifest-md5.txt: MD5 checksum for ro-crate-metadata.json',
    ].freeze

    # metadata_descriptions: { 'data/<file>' => description } for the JSON-LD files.
    # attachment_paths: the zip entry paths of the attachments that were written.
    def initialize(publication, metadata_descriptions:, attachment_paths:)
      @publication = publication
      @metadata_descriptions = metadata_descriptions
      @attachment_paths = attachment_paths
    end

    def to_s
      title = 'Publication Data Package (BagIt Format)'
      [
        title, '=' * title.length, '',
        'Publication Details:', *details, '',
        'Payload (data/):', '- README.txt: this file', *metadata_lines, *attachment_lines, *naming_note, '',
        'Tag files:', *TAG_FILES, '',
        'For more information about BagIt format, see: https://tools.ietf.org/html/rfc8493', ''
      ].join("\n")
    end

    private

    attr_reader :publication, :metadata_descriptions, :attachment_paths

    def details
      [
        "- Publication ID: #{publication.id}",
        "- Element Type: #{publication.element_type}",
        "- Element ID: #{publication.element_id}",
        "- Generated: #{Time.current.iso8601}",
        '- Source: Chemotion Repository',
      ]
    end

    def metadata_lines
      metadata_descriptions.map { |path, description| "- #{path.delete_prefix('data/')}: #{description}" }
    end

    # One line per sample/reaction folder and one per analysis folder in it.
    def attachment_lines
      return ['- No attachment files'] if attachment_paths.empty?

      folders = attachment_paths.map { |path| path.split('/')[1, 3] } # [element, analysis, dataset]
      folders.group_by(&:first).flat_map do |element, files|
        by_analysis = files.group_by(&:second)
        ["- #{element}/: #{by_analysis.size} analysis(es) with #{files.size} file(s)",
         *by_analysis.map { |analysis, analysis_files| analysis_line(analysis, analysis_files) }]
      end
    end

    def analysis_line(analysis, files)
      "  - #{analysis}/: #{files.map(&:last).uniq.size} dataset(s) with #{files.size} file(s)"
    end

    def naming_note
      return [] if attachment_paths.empty?

      ['- Attachment files carry their attachment ID before the extension (name_<id>.ext),',
       '  so files with the same original name in one dataset stay apart']
    end
  end
end
