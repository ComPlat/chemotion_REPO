# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Import::ImportCollections do
  let(:user) { create(:person) }
  let(:zip_path) { Rails.root.join('tmp', "import_collections_summary_spec_#{SecureRandom.hex(4)}.zip") }
  let(:attachment) { create(:attachment, file_path: zip_path, created_by: user.id, created_for: user.id) }
  let(:importer) { described_class.new(attachment, user.id) }

  after { FileUtils.rm_f(zip_path) }

  def write_zip(entries)
    Zip::OutputStream.open(zip_path) do |zip|
      entries.each do |name, content|
        zip.put_next_entry(name)
        zip.write(content)
      end
    end
  end

  describe '#data_summary' do
    it 'counts records per type and scalar keys as one' do
      write_zip('export.json' => { 'source' => 'smart-add', 'Sample' => { 'a' => {}, 'b' => {} } }.to_json)
      importer.extract

      expect(importer.data_summary).to eq('source' => 1, 'Sample' => 2)
    end
  end

  describe '#extract' do
    it 'names an export.json that is not a JSON object' do
      write_zip('export.json' => [].to_json)

      expect { importer.extract }
        .to raise_error(described_class::InvalidZipError, "The zip's export.json is not a JSON object.")
    end

    it 'removes the attachments it extracted when export.json is missing' do
      write_zip("attachments/#{SecureRandom.uuid}.txt" => 'orphan')
      importer

      expect { expect { importer.extract }.to raise_error(described_class::InvalidZipError) }
        .not_to change(Attachment, :count)
    end

    it 'deletes its copy of the zip when the extraction fails' do
      write_zip('readme.txt' => 'nothing to import')
      importer
      copies = []
      allow(Tempfile).to(receive(:new).and_wrap_original do |new, *args, **opts|
        new.call(*args, **opts).tap { |tempfile| copies << tempfile }
      end)

      expect { importer.extract }.to raise_error(described_class::InvalidZipError, 'The zip has no export.json.')
      expect(copies.first.path).to be_nil
    end
  end
end
