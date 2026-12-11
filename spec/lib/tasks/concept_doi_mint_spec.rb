# frozen_string_literal: true

require 'rails_helper'
require 'rake'

Rails.application.load_tasks unless Rake::Task.task_defined?('publications:mint_concept_dois')

# The task talks to DataCite for already published records, so what it must get right is which
# concepts it picks, what it sends and in which order, and that it can be re-run. Rendering is not
# under test: `datacite_metadata_xml` is stubbed.
# any_instance: the Runner loads its own Publication objects from the database.
# rubocop:disable RSpec/AnyInstance
describe ConceptDoiMint do
  let(:record_path) { Rails.root.join('tmp', "mint_concept_dois_spec_#{SecureRandom.hex(4)}.tsv") }
  let(:mds) { instance_double(Repo::Datacite::Mds) }
  let(:ok) { Net::HTTPCreated.new('1.1', '201', 'Created') }
  let(:publication) { create(:publication, element_type: 'Sample') }
  let(:concept) { Concept.create_for_doi!(publication.doi) }
  let(:concept_doi) { "10.5072/#{concept.doi.suffix}" }
  let(:identifier) { concept_doi }

  before do
    stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'true', 'PUBLISH_MODE' => 'production'))
    allow(Repo::Datacite::Mds).to receive(:new).and_return(mds)
    allow(mds).to receive_messages(upload_metadata: ok, mint: ok, doi_prefix: '10.5072', doi_domain: 'example.org')
    publication.update!(concept_id: concept.id)
    allow_any_instance_of(Publication).to receive(:datacite_metadata_xml).with(for_concept: true).and_return(
      %(<resource><identifier identifierType="DOI">https://dx.doi.org/#{identifier}</identifier></resource>),
    )
  end

  after { FileUtils.rm_f(record_path) }

  def run(apply: true)
    described_class::Runner.new(apply: apply, out: record_path.to_s).run
  end

  def outcomes
    record_path.readlines(chomp: true).drop(1).map { |line| line.split("\t")[5] }
  end

  def minted?
    concept.doi.reload.minted_at.present?
  end

  it 'uploads the concept metadata, then mints the concept DOI', :aggregate_failures do
    run

    expect(mds).to have_received(:upload_metadata).ordered
    expect(mds).to have_received(:mint)
      .with(concept_doi, "https://example.org/inchikey/#{concept.doi.suffix}").ordered
    expect(minted?).to be(true)
    expect(concept.reload.metadata_xml).to include(concept_doi)
    expect(outcomes).to eq(['minted'])
  end

  it 'leaves a minted concept alone on the next run' do
    run
    run

    expect(mds).to have_received(:mint).once
  end

  it 'leaves a concept the pipeline minted alone' do
    concept.doi.update!(minted: true, minted_at: Time.current)

    run

    expect(mds).not_to have_received(:mint)
    expect(outcomes).to eq([])
  end

  it 'builds the document from the newest version' do
    publication.doi.update!(version_count: 10)
    create(:publication, element_type: 'Sample', concept_id: concept.id,
                         doi: create(:doi, inchikey: publication.doi.inchikey, version_count: 9))

    run

    expect(record_path.readlines(chomp: true).drop(1).map { |line| line.split("\t")[2] }).to eq([publication.id.to_s])
  end

  it 'changes nothing in a dry run' do
    run(apply: false)

    expect(mds).not_to have_received(:upload_metadata)
    expect(minted?).to be(false)
    expect(outcomes).to eq(['would_mint'])
  end

  context 'when the document does not identify the concept DOI' do
    let(:identifier) { publication.doi.full_doi }

    it 'sends nothing, so the version DOI keeps its own metadata' do
      run

      expect(mds).not_to have_received(:upload_metadata)
      expect(outcomes).to eq(['failed'])
    end
  end

  context 'when DataCite rejects the metadata' do
    let(:rejected) { Net::HTTPUnprocessableEntity.new('1.1', '422', 'Unprocessable') }

    before do
      allow(rejected).to receive(:body).and_return('Missing child element: title')
      allow(mds).to receive(:upload_metadata).and_return(rejected)
    end

    it 'does not mint and leaves the concept for the next run', :aggregate_failures do
      run

      expect(mds).not_to have_received(:mint)
      expect(minted?).to be(false)
      expect(outcomes).to eq(['failed'])
      expect(record_path.read).to include('Missing child element: title')
    end
  end

  context 'when DataCite is off' do
    before { stub_const('ENV', ENV.to_h.merge('PUBLISH_MODE' => 'staging', 'DATACITE_MODE' => '')) }

    it 'stores the metadata but leaves the DOI unminted', :aggregate_failures do
      run

      expect(mds).not_to have_received(:mint)
      expect(minted?).to be(false)
      expect(concept.reload.metadata_xml).to be_present
      expect(outcomes).to eq(['stored'])
    end
  end

  context 'when the publication is not completed' do
    before { publication.update!(state: Publication::STATE_ACCEPTED) }

    it 'leaves it to the publishing pipeline' do
      run

      expect(outcomes).to eq([])
    end
  end
end
# rubocop:enable RSpec/AnyInstance
