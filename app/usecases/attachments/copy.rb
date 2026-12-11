# frozen_string_literal: true

module Usecases
  module Attachments
    class Copy
      def self.execute!(attachments, element, current_user_id)
        copies = ordered_originals(attachments).map do |original_attach|
          [original_attach, copy_one(original_attach, element, current_user_id)]
        end

        restore_versions(copies)
      end

      def self.copy_one(original_attach, element, current_user_id)
        copy_attach = Attachment.new(
          attachable_id: element.id,
          attachable_type: element.class.name,
          created_by: current_user_id,
          created_for: current_user_id,
          filename: original_attach.filename,
        )
        # Carry the state over so a copied spectra file is left alone. Without it
        # the copy starts out `idle`, `before_create :init_aasm` re-arms it to
        # `queueing`, and the second save below - an UPDATE - runs
        # `before_update :require_peaks_generation?`, which hands the file to
        # chemspectra again. The callers copy a whole dataset, derivatives
        # included, so that wrote a second .peak/.processed set beside the ones
        # just copied. A blank state still enters the machine as before.
        copy_attach.aasm_state = original_attach.aasm_state if original_attach.aasm_state.present?
        copy_attach.save

        copy_io = original_attach.attachment_attacher.get.to_io
        attacher = copy_attach.attachment_attacher
        attacher.attach copy_io
        copy_attach.file_path = copy_io.path
        copy_attach.save

        update_annotation(original_attach, copy_attach.id)

        if element.instance_of?(::ResearchPlan)
          element.update_body_attachments(original_attach.identifier, copy_attach.identifier)
        end

        copy_attach
      end

      # A copy is a new row and gets its own timestamps, so the order the copies
      # are written in is the only thing that carries the originals' order
      # across - and an analysis previews whichever of its images was updated
      # last. Hand them back oldest first, and the newest original stays the
      # newest copy. The callers pass an unordered has_many and the spec passes
      # plain id hashes, so resolve the records before sorting.
      def self.ordered_originals(attachments)
        attachments.map { |attach| Attachment.find(attach[:id]) }
                   .sort_by { |original| [original.updated_at, original.id] }
      end

      # Every derivative chemspectra writes hangs off its source in the :version
      # ancestry, and that tree is what tells a .peak.jdx which zip it came from.
      # The copies are written flat, so remap the path once they all exist - the
      # order above is the originals' updated_at, which does not put a parent
      # before its child. update_column, because another save would re-run
      # attach_file over the file_path still on the record.
      def self.restore_versions(copies)
        by_original = copies.to_h { |original, copy| [original.id, copy.id] }

        copies.each do |original, copy|
          path = mapped_version(original.version, by_original)
          copy.update_column(:version, path) if path # rubocop:disable Rails/SkipsModelValidations
        end
      end

      # nil for a root attachment and for a path that leads outside the copied
      # set - a caller handing over a derivative without its source. Both stay
      # at the root, which is where they were written.
      def self.mapped_version(version, by_original)
        ids = version.to_s.split('/').reject(&:empty?).map { |id| by_original[id.to_i] }
        return if ids.empty? || ids.any?(&:nil?)

        "/#{ids.join('/')}/"
      end

      # Copying the annotated image / thumbnail is cosmetic: if it fails, the
      # attachment itself is already copied and the caller must still finish.
      # Submission (Repo::Submission#duplicate_analyses) runs in no transaction
      # and re-raises, so letting an image error escape aborts the copy midway
      # and leaves e.g. a published reaction without its product. Log and carry
      # on instead — a real file-copy failure in execute! still raises.
      def self.update_annotation(original_attach, copy_attach_id)
        # Only image attachments carry an :annotation derivative. For PDFs and other
        # non-annotatable files it is nil, and the loader would raise NoMethodError
        # ("undefined method `url' for nil"), aborting the whole research-plan copy.
        return if original_attach.attachment(:annotation).blank?

        loader = Usecases::Attachments::Annotation::AnnotationLoader.new
        svg = loader.get_annotation_of_attachment(original_attach.id)

        updater = Usecases::Attachments::Annotation::AnnotationUpdater.new
        updater.updated_annotated_string(svg, copy_attach_id)
      rescue StandardError => e
        Attachment.logger.error <<~TXT
          ---------  #{name} update_annotation ------------
            original_attach_id: #{original_attach&.id}
            copy_attach_id: #{copy_attach_id}

            Error Message: #{e.message}
            #{e.backtrace&.join("\n")}
          --------------------------------------------------------------------
        TXT
      end
    end
  end
end
