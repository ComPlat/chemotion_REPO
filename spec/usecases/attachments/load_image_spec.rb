# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Usecases::Attachments::LoadImage do
  describe '.execute!' do
    let(:loaded_image) { described_class.execute!(attachment, annotated) }
    let(:annotated) { false }
    let(:tmp_file) do
      tmp_file = Tempfile.new
      tmp_file.write(loaded_image)
      tmp_file
    end

    context 'with no image / PDF attachment' do
      let(:attachment) { create(:attachment) }
      let(:expected_error_message) { "no image / PDF attachment: #{attachment.id}" }

      it 'returns exception' do
        expect { loaded_image }.to raise_error(RuntimeError, expected_error_message)
      end
    end

    context 'with PDF attachment' do
      let(:attachment) { create(:attachment, :with_pdf) }

      it 'size of returned image equals original image' do
        expect(tmp_file.size).to eq attachment.filesize
      end
    end

    context 'with image attachment (jpg)' do
      let(:attachment) { create(:attachment, :with_image) }

      it 'size of returned image equals original image' do
        expect(tmp_file.size).to eq attachment.filesize
      end
    end

    context 'with image attachment (jpg) and annotated but not yet annotated' do
      let(:attachment) { create(:attachment, :with_image) }
      let(:annotated) { true }

      it 'size of returned image equals original image' do
        expect(tmp_file.size).to eq attachment.filesize
      end
    end

    context 'with image attachment(tif, already converted)' do
      before { skip_unless_binary_available('convert') }

      let(:attachment) { create(:attachment, :with_tif_file) }

      it 'size of returned image equals size of converted image' do
        expect(tmp_file.size).to eq File.open(attachment.attachment(:conversion).url).size
      end
    end

    context 'with image attachment(tif, not yet converted [can happen due migration])' do
      before { skip_unless_binary_available('convert') }

      let(:attachment) { create(:attachment, :with_tif_file) }
      let(:updated_attachment) { Attachment.find(attachment.id) }

      before do
        File.delete(attachment.attachment(:conversion).url)
        attachment.attachment_data['derivatives'].delete('conversion')
        attachment.update_column('attachment_data', attachment.attachment_data) # rubocop:disable Rails/SkipsModelValidations
      end

      it 'size of returned image equals size of converted image' do
        expect(tmp_file.size).to eq File.open(attachment.attachment(:conversion).url).size
      end
    end

    context 'with image attachment(gif, can not be annotated)' do
      let(:attachment) { create(:attachment, :with_gif_image) }

      it 'size of returned image equals original image' do
        expect(tmp_file.size).to eq attachment.filesize
      end
    end

    context 'with annotated image' do
      before { skip_unless_binary_available('convert') }

      let(:annotation_updater) { Usecases::Attachments::Annotation::AnnotationUpdater.new }
      let(:attachment) { create(:attachment, :with_tif_file) }
      let(:annotated) { true }
      let(:updated_attachment) { Attachment.find(attachment.id) }
      let(:loaded_image) { described_class.execute!(updated_attachment, annotated) }

      before do
        annotation = Rails.root.join('spec/fixtures/annotations/20221207_valide_annotation_edited.svg').read
        annotation = annotation.gsub('/46', "/#{attachment.id}")
        annotation_updater.update_annotation(annotation, attachment.id)
      end

      it 'size of returned image equals size of converted image' do
        annotated_file_location = updated_attachment.attachment_data['derivatives']['annotation']['annotated_file_location'] # rubocop:disable  Layout/LineLength
        expect(tmp_file.size).to eq File.open(updated_attachment.attachment.storage.directory + annotated_file_location).size # rubocop:disable  Layout/LineLength
      end
    end
  end

  # Without ImageMagick (as on the CI runner): the converter is stubbed to place a PNG where it would.
  describe '.create_converted_image' do
    let(:attachment) { create(:attachment, :with_image) }
    let(:updated_attachment) { Attachment.find(attachment.id) }
    let(:converter) { instance_double(Usecases::Attachments::Converter::FileConverter) }

    before do
      allow(Usecases::Attachments::Converter::FileConverter).to receive(:new).and_return(converter)
      allow(converter).to receive(:create_converted_file) do |path|
        conversion_path = "#{path}.conversion.png"
        FileUtils.cp(Rails.root.join('spec/fixtures/upload.png'), conversion_path)
        { conversion: File.open(conversion_path, 'rb') }
      end
    end

    # A conversion stored without `storage` made every later load of the row raise.
    it 'stores a conversion Shrine can load again' do
      described_class.create_converted_image(attachment)
      conversion = updated_attachment.attachment(:conversion)

      expect(conversion.storage_key).to eq(:store)
      expect(conversion).to exist
    end

    it 'keeps the location of an annotated image stored meanwhile' do
      stale = Attachment.find(attachment.id)
      data = attachment.attachment_data.deep_merge(
        'derivatives' => { 'annotation' => { 'annotated_file_location' => 'annotated.png' } },
      )
      attachment.update_column(:attachment_data, data) # rubocop:disable Rails/SkipsModelValidations
      described_class.create_converted_image(stale)

      expect(updated_attachment.attachment_data.dig('derivatives', 'annotation', 'annotated_file_location'))
        .to eq('annotated.png')
    end
  end
end
