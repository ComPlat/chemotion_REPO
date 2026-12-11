# frozen_string_literal: true

require 'rails_helper'

describe Usecases::Attachments::Copy do
  let(:user) { create(:user) }
  let(:research_plan) { create(:research_plan) }

  describe '.execute!' do
    let(:attachments) { [{ id: source.id }] }
    let(:element) { research_plan }

    before do
      described_class.execute!(attachments, element, user.id)
    end

    context 'when the attachment is a non-annotatable file (e.g. PDF)' do
      # A PDF gets a :thumbnail derivative but never an :annotation derivative.
      # Regression for NoMethodError: undefined method `url' for nil:NilClass
      # raised from AnnotationLoader when copying a research plan (Sentry).
      let(:source) { create(:attachment, :with_pdf, attachable: research_plan) }

      it 'copies the attachment without attempting to copy an annotation' do
        copy = Attachment.where(attachable: research_plan).where.not(id: source.id).last

        expect(copy).to be_present
        expect(copy.filename).to eq(source.filename)
        expect(copy.attachment(:annotation)).to be_nil
      end
    end

    context 'when the attachment is an annotatable image' do
      let(:source) { create(:attachment, :with_png_image, attachable: research_plan) }

      it 'copies the attachment and its annotation derivative' do
        copy = Attachment.where(attachable: research_plan).where.not(id: source.id).last

        expect(copy).to be_present
        expect(copy.attachment(:annotation)).to be_present
      end
    end

    context 'when several attachments are copied at once' do
      # A copy is a new row with its own timestamps, so the order the copies are
      # written in is the only thing carrying the originals' order across - and
      # an analysis previews whichever of its images was updated last. Submission
      # and versioning both copy through here.
      let(:sources) { [newer, older] } # handed over newest first, as an unordered has_many may be
      let(:attachments) { sources.map { |source| { id: source.id } } }

      let(:older) do
        create(:attachment, :with_png_image, filename: 'older.png', attachable: research_plan)
          .tap { |a| a.update_columns(updated_at: 2.days.ago) } # rubocop:disable Rails/SkipsModelValidations
      end
      let(:newer) do
        create(:attachment, :with_png_image, filename: 'newer.png', attachable: research_plan)
          .tap { |a| a.update_columns(updated_at: 1.minute.ago) } # rubocop:disable Rails/SkipsModelValidations
      end

      it 'writes the oldest first, so the newest original stays the newest copy' do
        copies = Attachment.where(attachable: research_plan)
                           .where.not(id: sources.map(&:id))
                           .order(:updated_at)

        expect(copies.map(&:filename)).to eq(%w[older.png newer.png])
      end
    end

    context 'when a dataset of chemspectra output is copied' do
      # The callers hand over the whole dataset, so the derivatives chemspectra
      # wrote come along with the file they were derived from. A copy used to
      # start out `idle`, be re-armed to `queueing` by init_aasm and handed back
      # to chemspectra by require_peaks_generation? on the second save, which
      # wrote a second set of derivatives beside the ones just copied.
      let(:analysis) { create(:container, container_type: 'analysis') }
      let(:dataset) { create(:container, container_type: 'dataset', parent: analysis) }
      let(:element) { create(:container, container_type: 'dataset', parent: analysis) }

      let(:source) do
        create(:attachment, :with_spectra_file, filename: 'spectrum.jdx',
                                                aasm_state: :done, attachable: dataset)
      end
      let(:derivative) do
        create(:attachment, :with_spectra_file, filename: 'spectrum.peak.jdx',
                                                aasm_state: :peaked, attachable: dataset)
          .tap { |a| a.update_column(:version, "/#{source.id}/") } # rubocop:disable Rails/SkipsModelValidations
      end
      let(:attachments) { [{ id: source.id }, { id: derivative.id }] }

      let(:copies) { Attachment.where(attachable: element).order(:id) }

      it 'copies each file once and derives nothing new' do
        expect(copies.map(&:filename)).to eq(%w[spectrum.jdx spectrum.peak.jdx])
      end

      it 'carries the state over so the copy is not queued again' do
        expect(copies.map(&:aasm_state)).to eq(%w[done peaked])
      end

      it 'remaps the version ancestry onto the copies' do
        expect(copies.last.version).to eq("/#{copies.first.id}/")
      end
    end
  end
end
