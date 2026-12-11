# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ImportCollectionsJob do
  let(:user) { create(:person) }
  let(:collection) { create(:collection, user: user, label: 'ELN Gate') }
  let(:archive_dir) { Dir.mktmpdir }
  let(:zip_path) { Rails.root.join('tmp', "import_collections_job_spec_#{SecureRandom.hex(4)}.zip") }
  let(:attachment) { create(:attachment, file_path: zip_path, created_by: user.id, created_for: user.id) }
  let(:archived) { Dir.glob(File.join(archive_dir, '*.zip')) }

  before do
    stub_const('RepoImportCollectionsJob::GATE_ARCHIVE_DIR', archive_dir)
    allow(Message).to receive(:create_msg_notification)
  end

  after do
    FileUtils.rm_rf(archive_dir)
    FileUtils.rm_f(zip_path)
  end

  def write_zip(entries)
    Zip::OutputStream.open(zip_path) do |zip|
      entries.each do |name, content|
        zip.put_next_entry(name)
        zip.write(content)
      end
    end
  end

  def run_gate_import
    described_class.perform_now(attachment, user.id, true, collection.id, 'https://eln.example.org/')
  end

  def expect_notification(subject, **content)
    expect(Message).to have_received(:create_msg_notification)
      .with(hash_including(channel_subject: subject, **content))
  end

  context 'when a gate transfer contains no elements' do
    before { write_zip('export.json' => { 'Collection' => { SecureRandom.uuid => { 'label' => 'x' } } }.to_json) }

    it 'keeps a copy of the zip and reports the transfer as failed' do
      run_gate_import

      expect(archived.size).to eq(1)
      expect(File.basename(archived.first))
        .to match(/\A\d{8}_\d{6}_gate_att#{attachment.id}_user#{user.id}_col#{collection.id}\.zip\z/)
      expect(Zip::File.open(archived.first) { |zip| zip.map(&:name) }).to eq(['export.json'])
      expect_notification(Channel::COLLECTION_ZIP_FAIL,
                          url: %r{/import_logs/},
                          urlTitle: 'The transfer contained no samples, reactions or elements. See the import log.')
    end
  end

  context 'when the import fails for an internal reason' do
    before do
      FileUtils.cp(Rails.root.join('spec/fixtures/import/collection_reaction.zip'), zip_path)
      allow(Import::ImportCollections).to receive(:new).and_wrap_original do |new, *args|
        new.call(*args).tap { |import| allow(import).to receive(:import!).and_raise('PG::Error: internal detail') }
      end
    end

    it 'links the import log without the error message' do
      run_gate_import

      expect_notification(Channel::COLLECTION_ZIP_FAIL, url: %r{/import_logs/}, urlTitle: 'See the import log.')
    end
  end

  context 'when a gate zip has no export.json' do
    before { write_zip('attachments/readme.txt' => 'nothing to import') }

    it 'keeps a copy of the zip and reports the transfer as failed' do
      run_gate_import

      expect(archived.size).to eq(1)
      expect_notification(Channel::COLLECTION_ZIP_FAIL, urlTitle: 'The zip has no export.json. See the import log.')
    end
  end

  context 'when a gate transfer contains a reaction' do
    before { FileUtils.cp(Rails.root.join('spec/fixtures/import/collection_reaction.zip'), zip_path) }

    it 'imports it into the gate collection, archives the zip and reports success' do
      run_gate_import

      expect(collection.reactions.count).to eq(1)
      expect(archived.size).to eq(1)
      expect_notification(Channel::COLLECTION_ZIP)
    end

    it 'still imports it when the zip cannot be archived' do
      allow(FileUtils).to receive(:mkdir_p).and_call_original
      allow(FileUtils).to receive(:mkdir_p).with(archive_dir).and_raise(Errno::EACCES)

      run_gate_import

      expect(collection.reactions.count).to eq(1)
      expect(archived).to be_empty
      expect_notification(Channel::COLLECTION_ZIP)
    end
  end

  context 'with archived zips older than the retention period' do
    before { write_zip('export.json' => {}.to_json) }

    let(:expired) { (RepoImportCollectionsJob::GATE_ARCHIVE_RETENTION_DAYS + 1).days.ago.to_time }

    it 'deletes them' do
      old = File.join(archive_dir, '20200101_000000_gate_att1_user1_col1.zip')
      FileUtils.touch(old, mtime: expired)

      run_gate_import

      expect(File.exist?(old)).to be(false)
      expect(archived.size).to eq(1)
    end

    it 'deletes the oldest zips beyond the disk budget but keeps the new one' do
      stub_const('RepoImportCollectionsJob::GATE_ARCHIVE_MAX_MB', 1)
      older = File.join(archive_dir, '20260101_000000_import_att1_user1.zip')
      newer = File.join(archive_dir, '20260102_000000_gate_att2_user1_col1.zip')
      [older, newer].each_with_index do |file, days|
        File.binwrite(file, 'x' * 600.kilobytes)
        FileUtils.touch(file, mtime: (2 - days).days.ago.to_time)
      end

      run_gate_import

      expect(File.exist?(older)).to be(false)
      expect(File.exist?(newer)).to be(true)
      expect(archived.size).to eq(2)
    end

    it 'skips a zip that another job pruned meanwhile' do
      old = File.join(archive_dir, '20200101_000000_gate_att1_user1_col1.zip')
      FileUtils.touch(old, mtime: expired)
      vanished = File.join(archive_dir, '20200101_000000_gate_att2_user1_col1.zip')
      allow(Dir).to receive(:glob).and_call_original
      allow(Dir).to receive(:glob).with(File.join(archive_dir, '*.zip')) do
        [vanished, *Dir[File.join(archive_dir, '*')]]
      end

      run_gate_import

      expect(File.exist?(old)).to be(false)
    end

    it 'keeps zips the job did not write' do
      other = File.join(archive_dir, 'reference.zip')
      FileUtils.touch(other, mtime: expired)

      run_gate_import

      expect(File.exist?(other)).to be(true)
    end
  end

  context 'with a manual import' do
    before { write_zip('export.json' => {}.to_json) }

    it 'archives the zip as an import and accepts a zip without elements' do
      allow(Delayed::Worker.logger).to receive(:info).and_call_original
      described_class.perform_now(attachment, user.id)

      expect(Delayed::Worker.logger).to have_received(:info).with(/gate=false: archived/)

      expect(archived.map { |file| File.basename(file) })
        .to contain_exactly(/\A\d{8}_\d{6}_import_att#{attachment.id}_user#{user.id}\.zip\z/)
      expect_notification(Channel::COLLECTION_ZIP)
    end
  end
end
