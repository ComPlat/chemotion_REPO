# frozen_string_literal: true

require 'rails_helper'
require 'rake'

Rails.application.load_tasks unless Rake::Task.task_defined?('publications:refresh_version_metadata')

# Rendering is not under test: `datacite_metadata_xml` is stubbed.
# any_instance: the Runner loads its own Publication objects from the database.
# rubocop:disable RSpec/AnyInstance
describe VersionMetadataRefresh do
  let(:record_path) { Rails.root.join('tmp', "version_metadata_spec_#{SecureRandom.hex(4)}.tsv") }
  let(:mds) { instance_double(Repo::Datacite::Mds, doi_prefix: '10.5072', doi_domain: 'example.org') }
  let(:publish_mode) { 'production' }
  let(:publication) { create(:publication, element_type: 'Sample', metadata_xml: '<old/>') }
  let(:concept) { Concept.create_for_doi!(publication.doi) }

  before do
    stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'true', 'PUBLISH_MODE' => publish_mode))
    allow(Repo::Datacite::Mds).to receive(:new).and_return(mds)
    allow(mds).to receive(:upload_metadata).and_return(Net::HTTPCreated.new('1.1', '201', 'Created'))
    publication.update!(concept_id: concept.id)
    concept.doi.update!(minted: true, minted_at: Time.current)
    allow_any_instance_of(Publication).to receive(:datacite_metadata_xml).and_return('<with-concept/>')
  end

  after { FileUtils.rm_f(record_path) }

  def run(apply: true)
    described_class::Runner.new(apply: apply, out: record_path.to_s).run
  end

  it 'uploads and stores the regenerated record', :aggregate_failures do
    expect(run[:refreshed]).to eq(1)

    expect(mds).to have_received(:upload_metadata).with('<with-concept/>')
    expect(publication.reload.metadata_xml).to eq('<with-concept/>')
  end

  it 'finds nothing left on a second run' do
    run

    expect(run).to eq(up_to_date: 1)
  end

  it 'changes nothing in a dry run' do
    expect(run(apply: false)[:would_refresh]).to eq(1)
    expect(publication.reload.metadata_xml).to eq('<old/>')
  end

  context 'when the concept DOI is not minted yet' do
    before { concept.doi.update!(minted: false, minted_at: nil) }

    it 'waits, so the record never points at a DOI that does not resolve' do
      expect(run).to eq({})
    end
  end

  context 'when the publication has no concept' do
    before { publication.update!(concept_id: nil) }

    it 'is not touched' do
      expect(run).to eq({})
    end
  end
end
# rubocop:enable RSpec/AnyInstance
