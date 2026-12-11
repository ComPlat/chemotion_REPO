# frozen_string_literal: true

# Class for loading an annotation of an attachment with the shrine infrastructure
module Usecases
  module Attachments
    module Annotation
      class AnnotationLoader
        def get_annotation_of_attachment(attachment_id)
          att = Attachment.find(attachment_id)
          raise 'could not find attachment' unless att
          raise 'could not find annotation of attachment' unless annotatable?(att.attachment_data)

          att = create_empty_annotation(att) unless annotation_json_present(att.attachment_data)
          annotation = open_annotation_file(att)
          raise 'could not find annotation of attachment (file not found)' unless annotation

          annotation.read.force_encoding('UTF-8')
        end

        # create_empty_annotation is not guaranteed to produce an :annotation
        # derivative, so attachment(:annotation) can still be nil here. Use safe
        # navigation: a bare .url raises NoMethodError, which callers cannot tell
        # apart from a real failure, and which aborted submissions midway, leaving
        # e.g. a published reaction without its product.
        def open_annotation_file(att)
          location = att.attachment(:annotation)&.url
          return nil unless location && File.exist?(location)

          File.open(location, 'rb')
        end

        def annotation_json_present(data)
          data['derivatives']['annotation'] &&
            data['derivatives']['annotation']['id']
        end

        def annotatable?(data)
          data && data['derivatives']
        end

        def create_empty_annotation(att)
          att.attachment_attacher.create_derivatives
          att.update_column('attachment_data', att.attachment_data) # rubocop:disable Rails/SkipsModelValidations

          att
        end
      end
    end
  end
end
