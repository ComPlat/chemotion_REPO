# frozen_string_literal: true

require 'rails_helper'

RSpec.describe JsonLd::JsonLdService do
  def info(id, filename, content, dataset_id: 728_399)
    attachment = instance_double(Attachment, id: id, filename: filename, filesize: content.bytesize,
                                             content_type: 'chemical/x-jcamp-dx', checksum: nil, read_file: content)
    { attachment: attachment, sample_id: 99_622, analysis_id: 728_398, dataset_id: dataset_id }
  end

  let(:publication) do
    instance_double(
      Publication,
      id: 33_019, element_type: 'Reaction', element_id: 9438,
      published_at: Time.utc(2025, 3, 16), updated_at: Time.utc(2025, 3, 16),
      public_doi: nil, rights_data: nil, taggable_data: { 'creators' => [], 'affiliations' => {} }
    )
  end

  # Three peak files sharing one name, as left in a dataset by an earlier copy,
  # next to a file with a unique name in another dataset.
  let(:attachments) do
    [info(297_039, 'R561 (F40)_10.peak.jdx', 'oldest'),
     info(297_042, 'R561 (F40)_10.peak.jdx', 'newest peak'),
     info(297_040, 'R561 (F40)_10.peak.jdx', 'middle one'),
     info(297_041, 'R561 (F40)_10.zip', 'raw data', dataset_id: 728_401)]
  end

  let(:service) { described_class.new }

  # Read through the central directory, which is what unzip tools list.
  let(:zip) do
    io = service.generate_data(publication)
    entries = {}
    Zip::File.open_buffer(io.string) do |archive|
      archive.each { |entry| entries[entry.name] = entry.get_input_stream.read }
    end
    entries
  end

  let(:manifest) do
    zip['manifest-md5.txt'].lines.map { |line| line.chomp.split('  ', 2).reverse }
  end
  let(:payload) { zip.select { |name, _| name.start_with?('data/') } }
  let(:dir) { 'data/sample_99622/analysis_728398/dataset_728399' }

  before do
    allow(JsonLd::PublicationJsonLdService).to receive(:new).with(publication).and_return(
      instance_double(JsonLd::PublicationJsonLdService, generate: { '@id': 'reaction-9438' }),
    )
    allow(service).to receive(:get_publication_attachments).with(publication).and_return(attachments)
  end

  it 'writes every attachment to its own entry, named with its attachment ID' do
    expect(zip.slice(*payload.keys.grep(%r{\Adata/sample_}))).to eq(
      "#{dir}/R561__F40__10.peak_297039.jdx" => 'oldest',
      "#{dir}/R561__F40__10.peak_297042.jdx" => 'newest peak',
      "#{dir}/R561__F40__10.peak_297040.jdx" => 'middle one',
      'data/sample_99622/analysis_728398/dataset_728401/R561__F40__10_297041.zip' => 'raw data',
    )
  end

  it 'lists each payload file once in the manifest, with the hash of its content' do
    expect(manifest.map(&:first)).to match_array(payload.keys)
    manifest.each { |path, md5| expect(Digest::MD5.hexdigest(payload.fetch(path))).to eq(md5) }
  end

  it 'reports a Payload-Oxum that matches the payload' do
    oxum = zip['bag-info.txt'][/^Payload-Oxum: (.+)$/, 1]
    expect(oxum).to eq("#{payload.values.sum(&:bytesize)}.#{payload.size}")
  end

  it 'names in the README the metadata files the archive holds' do
    readme = zip['data/README.txt']
    expect(readme).to include('- publication-metadata.json:', '- nmr-metadata.json:', '- ms-metadata.json:')
    expect(readme).not_to include('.jsonld')
  end

  it 'counts in the README the attachment files the archive holds' do
    expect(zip['data/README.txt']).to include(
      '- sample_99622/: 1 analysis(es) with 4 file(s)',
      '  - analysis_728398/: 2 dataset(s) with 4 file(s)',
      '(name_<id>.ext)',
    )
  end

  it 'gives the RO-Crate a File entity for each attachment entry' do
    crate = JSON.parse(zip['ro-crate-metadata.json'])
    file_ids = crate['@graph'].select { |e| e['@type'] == 'File' }.pluck('@id')
    expect(file_ids).to match_array(payload.keys.grep(%r{\Adata/sample_}))
  end

  context 'when an attachment cannot be read' do
    before { allow(attachments.last[:attachment]).to receive(:read_file).and_raise(Shrine::FileNotFound) }

    it 'leaves it out of the manifest and the README counts' do
      expect(manifest.map(&:first)).not_to include(a_string_ending_with('.zip'))
      expect(zip['data/README.txt']).to include('- sample_99622/: 1 analysis(es) with 3 file(s)')
    end
  end

  context 'when the publication has no attachments' do
    let(:attachments) { [] }

    it 'says so in the README, without a note on file naming' do
      expect(zip['data/README.txt']).to include('- No attachment files')
      expect(zip['data/README.txt']).not_to include('name_<id>')
    end
  end
end
