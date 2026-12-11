# frozen_string_literal: true

require 'rails_helper'
require 'rake'

Rails.application.load_tasks unless Rake::Task.task_defined?('publications:reupload_datacite_metadata')

# The task rewrites published records and talks to DataCite, so what it must get right is which
# rows it picks, what it sends, and what it leaves alone. Rendering is covered by
# spec/models/datacite_metadata_templates_spec.rb, so `datacite_metadata_xml` is stubbed here.
# any_instance: the Runner loads its own Publication objects from the database, so there is no
# instance for the spec to hold on to. Rendering itself is covered elsewhere.
# rubocop:disable RSpec/AnyInstance
describe DataciteMetadataRepair do
  let(:record_path) { Rails.root.join('tmp', "datacite_repair_spec_#{SecureRandom.hex(4)}.tsv") }

  # The shape that broke DataCite: a raw & straight out of an affiliation.
  let(:malformed) { '<?xml version="1.0"?><resource><affiliation>Bioinformatics & Data</affiliation></resource>' }
  let(:repaired)  { '<?xml version="1.0"?><resource><affiliation>Bioinformatics &amp; Data</affiliation></resource>' }

  let(:mds) { instance_double(Repo::Datacite::Mds) }

  before do
    allow(Repo::Datacite::Mds).to receive(:new).and_return(mds)
    # Doi#full_doi builds its own Mds to read the prefix, and the reporter records the DOI.
    allow(mds).to receive_messages(
      upload_metadata: Net::HTTPOK.new('1.1', '200', 'OK'),
      doi_prefix: '10.5072',
      doi_domain: 'dx.doi.org',
    )
  end

  after { FileUtils.rm_f(record_path) }

  def run(apply: true)
    reporter = described_class::Reporter.new(apply: apply, out: record_path)
    described_class::Runner.new(apply: apply, reporter: reporter).run
    reporter.summary
  end

  def record_rows
    record_path.readlines(chomp: true).drop(1).map { |line| line.split("\t") }
  end

  def build_publication(state: 'completed', xml: nil, **attrs)
    create(:publication, state: state, **attrs).tap do |pub|
      pub.update!(metadata_xml: xml, oai_metadata_xml: xml)
    end
  end

  describe '.well_formed?' do
    it 'rejects a document with a raw ampersand' do
      expect(described_class.well_formed?(malformed)).to be false
    end

    it 'accepts the escaped document' do
      expect(described_class.well_formed?(repaired)).to be true
    end

    it 'treats a blank document as not well formed' do
      expect(described_class.well_formed?('')).to be false
      expect(described_class.well_formed?(nil)).to be false
    end
  end

  describe '.malformed?' do
    it 'flags a row whose oai copy is broken even when metadata_xml parses' do
      pub = build_publication(xml: repaired)
      pub.update!(oai_metadata_xml: malformed)

      expect(described_class.malformed?(pub.reload)).to be true
    end

    it 'ignores a row where both columns parse' do
      pub = build_publication(xml: repaired)

      expect(described_class.malformed?(pub.reload)).to be false
    end
  end

  describe 'the sweep' do
    let!(:broken) { build_publication(xml: malformed) }
    let!(:intact) { build_publication(xml: repaired) }

    before { allow_any_instance_of(Publication).to receive(:datacite_metadata_xml).and_return(repaired) }

    it 'repairs the malformed row and leaves the intact one alone' do
      untouched = intact.metadata_xml

      run

      expect(described_class.well_formed?(broken.reload.metadata_xml)).to be true
      expect(intact.reload.metadata_xml).to eq(untouched)
    end

    it 'writes both columns, so the OAI feed is fixed too' do
      run

      expect(described_class.well_formed?(broken.reload.oai_metadata_xml)).to be true
    end

    # A completed publication is the public citable record; the repair must not move it.
    it 'leaves the state untouched' do
      expect { run }.not_to(change { broken.reload.state })
    end

    it 'changes nothing on a dry run' do
      expect { run(apply: false) }.not_to(change { broken.reload.metadata_xml })
    end

    it 'records the outcome for the row it touched' do
      run

      outcomes = record_rows.select { |row| row.first == broken.id.to_s }.map { |row| row[5] }
      expect(outcomes).to include('repair', 'repaired')
    end
  end

  describe 'uploading' do
    let!(:pub) { build_publication(xml: malformed) }

    before { allow_any_instance_of(Publication).to receive(:datacite_metadata_xml).and_return(repaired) }

    it 'sends the regenerated document when the mode allows it' do
      allow(described_class).to receive(:uploads_enabled?).and_return(true)

      run

      expect(mds).to have_received(:upload_metadata).with(repaired)
    end

    it 'stays local when the mode does not allow uploads' do
      allow(described_class).to receive(:uploads_enabled?).and_return(false)

      run

      expect(mds).not_to have_received(:upload_metadata)
    end

    # Nothing was ever sent for a pending publication, so there is nothing to correct at DataCite
    # and an upload would create a draft DOI the review workflow never asked for.
    it 'does not upload for a state that predates the first upload' do
      allow(described_class).to receive(:uploads_enabled?).and_return(true)
      pub.update!(state: 'pending')

      run

      expect(mds).not_to have_received(:upload_metadata)
    end

    # Store and DataCite must not drift apart, so a rejected upload leaves the row as it was.
    it 'keeps the old row when DataCite rejects the upload' do
      allow(described_class).to receive(:uploads_enabled?).and_return(true)
      rejection = Net::HTTPUnprocessableEntity.new('1.1', '422', 'Unprocessable Entity')
      allow(rejection).to receive(:body).and_return('[xml] parser error')
      allow(mds).to receive(:upload_metadata).and_return(rejection)

      expect { run }.not_to(change { pub.reload.metadata_xml })
      expect(record_rows.map { |row| row[5] }).to include('failed')
    end
  end

  describe 'rows it refuses to touch' do
    before { allow(described_class).to receive(:uploads_enabled?).and_return(true) }

    it 'skips a scheme_only publication, which DataCite never received' do
      pub = build_publication(xml: malformed, taggable_data: { 'scheme_only' => true })
      allow_any_instance_of(Publication).to receive(:datacite_metadata_xml).and_return(repaired)

      run

      expect(mds).not_to have_received(:upload_metadata)
      expect(pub.reload.metadata_xml).to eq(malformed)
      expect(record_rows.map { |row| row[5] }).to include('skipped')
    end

    # Regenerating did not help, so uploading would only earn another 422.
    it 'reports a row that is still malformed after regeneration and does not upload it' do
      build_publication(xml: malformed)
      allow_any_instance_of(Publication).to receive(:datacite_metadata_xml).and_return(malformed)

      run

      expect(mds).not_to have_received(:upload_metadata)
      expect(record_rows.map { |row| row[5] }).to include('still_malformed')
    end
  end

  describe 'LIMIT' do
    it 'caps the number of repairs rather than the rows scanned' do
      3.times { build_publication(xml: malformed) }
      allow_any_instance_of(Publication).to receive(:datacite_metadata_xml).and_return(repaired)
      ENV['LIMIT'] = '1'

      run

      expect(record_rows.count { |row| row[5] == 'repaired' }).to eq(1)
    ensure
      ENV.delete('LIMIT')
    end
  end
end
# rubocop:enable RSpec/AnyInstance
