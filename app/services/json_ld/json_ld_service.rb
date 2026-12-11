# frozen_string_literal: true

require 'digest'
require 'zip'

module JsonLd
  class JsonLdService < BaseJsonLdService
    # JSON-LD written to the payload ahead of the attachments: the analysis kinds
    # each file is limited to, and how the README describes it.
    METADATA_FILES = {
      'data/publication-metadata.json' => { kinds: nil, description: 'JSON-LD metadata for the publication' },
      'data/nmr-metadata.json' => { kinds: ['NMR'], description: 'JSON-LD metadata for the NMR analyses' },
      'data/ms-metadata.json' => { kinds: ['MS'], description: 'JSON-LD metadata for the MS analyses' },
    }.freeze

    def initialize
    end

    # Generate publication data package with JSON-LD and attachments as zip
    def generate_data(publication)
      service = JsonLd::PublicationJsonLdService.new(publication)
      metadata = METADATA_FILES.transform_values { |file| service.generate(kinds: file[:kinds]) }
      attachments = get_publication_attachments(publication)

      create_bagit_zip(publication, metadata, attachments)
    end

    private

    def get_publication_attachments(publication)
      attachments = []
      element = publication.element

      return attachments unless element

      case publication.element_type
      when 'Sample'
        collect_sample_attachments(element, attachments)
      when 'Reaction'
        collect_reaction_attachments(element, attachments)
      when 'Container'
        collect_container_attachments(element, attachments)
      when 'Collection'
        # Collection attachments handling if needed
      end

      attachments
    end

    def collect_sample_attachments(sample, attachments)
      return unless sample&.analyses

      sample.analyses.each do |analysis|
        next unless analysis&.extended_metadata

        analysis.children.each do |dataset|
          if dataset.respond_to?(:attachments)
            dataset.attachments.each do |attachment|
              attachments << {
                attachment: attachment,
                sample_id: sample.id,
                analysis_id: analysis.id,
                dataset_id: dataset.id
              }
            end
          end
        end
      end
    end

    def collect_reaction_attachments(reaction, attachments)
      return unless reaction

      if reaction.respond_to?(:analyses)
        reaction.analyses.each do |analysis|
          next unless analysis&.extended_metadata

          analysis.children.each do |dataset|
            if dataset.respond_to?(:attachments)
              dataset.attachments.each do |attachment|
                attachments << {
                  attachment: attachment,
                  reaction_id: reaction.id, # Mark as reaction-level analysis
                  analysis_id: analysis.id,
                  dataset_id: dataset.id
                }
              end
            end
          end
        end
      end

      if reaction.respond_to?(:samples)
        reaction.samples.each do |sample|
          collect_sample_attachments(sample, attachments)
        end
      end
    end

    def collect_container_attachments(container, attachments)
      return unless container&.children

      container.children.each do |dataset|
        if dataset.respond_to?(:attachments) && dataset.respond_to?(:container) && dataset.container.respond_to?(:containable) && dataset.container.containable.respond_to?(:id)

          # For containers, we'll use the container's containable id as both sample_id and analysis_id
          dataset.attachments.each do |attachment|
            attachments << {
              attachment: attachment,
              sample_id: dataset.container.containable.id,
              analysis_id: dataset.container.containable.id,
              dataset_id: dataset.id
            }
          end
        end
      end
    end

    def create_bagit_zip(publication, metadata, attachments)
      Zip::OutputStream.write_buffer do |zip|
        bag_files = []

        # BagIt declaration file
        zip.put_next_entry 'bagit.txt'
        bagit_declaration = "BagIt-Version: 1.0\nTag-File-Character-Encoding: UTF-8\n"
        zip.write bagit_declaration

        # RO-Crate 1.2 descriptor at archive root (coexists with BagIt).
        # RO-Crate requires the descriptor at the crate root, while BagIt
        # (RFC 8493) allows only payload files under data/ in manifest-md5.txt
        # and Payload-Oxum. It is therefore a BagIt *tag* file: tracked in
        # tagmanifest-md5.txt, deliberately kept out of bag_files.
        ro_crate_content = JSON.pretty_generate(
          JsonLd::RoCrateService.new(publication).generate(attachments: attachments),
        )
        zip.put_next_entry 'ro-crate-metadata.json'
        zip.write ro_crate_content
        tag_files = [{ path: 'ro-crate-metadata.json', content: ro_crate_content }]

        metadata.each { |path, json| add_payload_file(zip, bag_files, path, JSON.pretty_generate(json)) }
        attachment_paths = add_attachments(zip, bag_files, attachments)

        # README is payload too, so it must be added before the manifest and
        # bag-info are written — bag-info previously reported a Payload-Oxum
        # that omitted it, which fails BagIt validation on its own.
        readme = JsonLd::BagReadme.new(
          publication,
          metadata_descriptions: METADATA_FILES.transform_values { |file| file[:description] },
          attachment_paths: attachment_paths,
        )
        add_payload_file(zip, bag_files, 'data/README.txt', readme.to_s)

        # Generate manifest-md5.txt
        generate_bagit_manifest(zip, bag_files)

        # Generate bag-info.txt
        generate_bagit_info(zip, publication, bag_files)

        # Tag files (non-payload) get their own manifest per RFC 8493 2.2.1
        generate_bagit_tagmanifest(zip, tag_files)
      end
    end

    def add_payload_file(zip, bag_files, path, content)
      zip.put_next_entry path
      zip.write content
      bag_files << { path: path, content: content }
    end

    # Returns the paths of the attachments that made it into the archive; one
    # that cannot be read is logged and left out rather than failing the package.
    def add_attachments(zip, bag_files, attachments)
      JsonLd::AttachmentPath.assign(attachments).filter_map do |info, path|
        add_payload_file(zip, bag_files, path, info[:attachment].read_file)
        path
      rescue StandardError => e
        Rails.logger.error "Failed to add attachment #{info[:attachment].filename}: #{e.message}"
        nil
      end
    end

    def generate_bagit_tagmanifest(zip, tag_files)
      return if tag_files.blank?

      zip.put_next_entry 'tagmanifest-md5.txt'
      manifest = tag_files.map { |file| "#{Digest::MD5.hexdigest(file[:content])}  #{file[:path]}" }
      zip.write("#{manifest.join("\n")}\n")
    end

    def generate_bagit_manifest(zip, bag_files)
      zip.put_next_entry 'manifest-md5.txt'
      manifest_content = bag_files.map do |file|
        md5_hash = Digest::MD5.hexdigest(file[:content])
        "#{md5_hash}  #{file[:path]}"
      end.join("\n") + "\n"
      zip.write manifest_content
    end

    def generate_bagit_info(zip, publication, bag_files)
      zip.put_next_entry 'bag-info.txt'
      bag_info = <<~BAGINFO
        Bag-Software-Agent: Chemotion Repository
        Bagging-Date: #{Time.current.strftime('%Y-%m-%d')}
        Payload-Oxum: #{bag_files.sum { |f| f[:content].bytesize }}.#{bag_files.count}
        Source-Organization: Chemotion Repository
        Contact-Name: Chemotion Repository
        External-Description: Publication data package containing JSON-LD metadata and associated files
        External-Identifier: publication-#{publication.id}
        Internal-Sender-Identifier: #{publication.id}
        Internal-Sender-Description: Publication ID #{publication.id} (#{publication.element_type})
      BAGINFO
      zip.write bag_info
    end
  end
end
