# frozen_string_literal: true

require 'rails_helper'
require 'rake'

Rails.application.load_tasks unless Rake::Task.task_defined?('attachments:repair_broken_derivatives')

# Legacy TIFF previews were stored as {"id" => "/<dir>/<uuid>.conversion.png"}: no storage, and a
# leading slash. Shrine refuses to load such an attachment at all.
describe BrokenDerivativeRepair do
  let(:attachment) { create(:attachment) }
  let(:record_path) { Rails.root.join('tmp', "broken_derivatives_spec_#{SecureRandom.hex(4)}.txt") }

  after { FileUtils.rm_f(record_path) }

  def break_conversion(id)
    data = attachment.attachment_data.merge('derivatives' => { 'conversion' => { 'id' => id } })
    attachment.update_column(:attachment_data, data) # rubocop:disable Rails/SkipsModelValidations
  end

  # Not #reload: Shrine reloads the attachment with it, and that raises on a broken derivative.
  def stored
    Attachment.find(attachment.id)
  end

  def run(apply: true)
    described_class.run(apply: apply, out: record_path)
  end

  before { allow($stdout).to receive(:write) }

  it 'still reports the content type and size of an attachment with a broken derivative' do
    break_conversion('/14/missing.conversion.png')

    expect { stored.attachment }.to raise_error(Shrine::Error)
    expect(stored.content_type).to eq('text/plain')
    expect(stored.filesize).to be_positive
  end

  context 'when the derivative file is not in the store' do
    before { break_conversion('/14/missing.conversion.png') }

    it 'leaves the row alone on a dry run' do
      run(apply: false)

      expect(stored.attachment_data.dig('derivatives', 'conversion')).to eq('id' => '/14/missing.conversion.png')
    end

    it 'removes the derivative and keeps the file' do
      file_id = attachment.attachment_data['id']
      run

      expect(stored.attachment_data['derivatives']).to eq({})
      expect(stored.attachment.id).to eq(file_id)
    end

    it 'records the data as it was before' do
      run

      rows = record_path.readlines(chomp: true).reject { |line| line.start_with?('#') }
      expect(rows.size).to eq(1)
      row = rows.first.split("\t")
      expect(row[1..3]).to eq([attachment.id.to_s, 'conversion', 'removed'])
      expect(JSON.parse(row[4]).dig('derivatives', 'conversion', 'id')).to eq('/14/missing.conversion.png')
    end
  end

  context 'when the derivative file is in the store' do
    # Any stored file will do; point the derivative at the attachment's own.
    before { break_conversion("/#{attachment.attachment_data['id']}") }

    it 'points the derivative at the store' do
      run

      conversion = stored.attachment(:conversion)
      expect(conversion.storage_key).to eq(:store)
      expect(conversion.id).to eq(attachment.attachment_data['id'])
    end
  end

  # Written by hand: a real thumbnail needs ImageMagick, which the CI image does not have.
  it 'skips attachments whose derivatives are all well-formed' do
    thumbnail = { 'id' => attachment.attachment_data['id'], 'storage' => 'store', 'metadata' => {} }
    data = attachment.attachment_data.merge('derivatives' => { 'thumbnail' => thumbnail })
    attachment.update_column(:attachment_data, data) # rubocop:disable Rails/SkipsModelValidations

    expect(described_class.candidates).not_to include(attachment)
  end
end
