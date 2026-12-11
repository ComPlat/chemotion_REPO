# frozen_string_literal: true

require 'rails_helper'
require 'rake'

Rails.application.load_tasks unless Rake::Task.task_defined?('publications:refresh_datacite_metadata')

# Rendering is not under test: `datacite_metadata_xml` is stubbed.
# any_instance: the Runner loads its own Publication objects from the database.
# rubocop:disable RSpec/AnyInstance
describe DataciteMetadataRefresh do
  let(:record_path) { Rails.root.join('tmp', "datacite_metadata_refresh_spec_#{SecureRandom.hex(4)}.tsv") }
  let(:mds) { instance_double(Repo::Datacite::Mds, doi_prefix: '10.5072', doi_domain: 'example.org') }
  let!(:august) { create(:publication, published_at: Time.zone.local(2021, 8, 17), metadata_xml: '<old/>') }
  let!(:october) { create(:publication, published_at: Time.zone.local(2021, 10, 20), metadata_xml: '<old/>') }
  let!(:next_year) { create(:publication, published_at: Time.zone.local(2022, 8, 1), metadata_xml: '<old/>') }

  before do
    stub_const('ENV', ENV.to_h.merge('PUBLISH_MODE' => 'production', 'REPO_VERSIONING' => 'false'))
    allow(Repo::Datacite::Mds).to receive(:new).and_return(mds)
    allow(mds).to receive(:upload_metadata).and_return(Net::HTTPCreated.new('1.1', '201', 'Created'))
    allow_any_instance_of(Publication).to receive(:datacite_metadata_xml).and_return('<new/>')
  end

  after { FileUtils.rm_f(record_path) }

  def selection(dois: nil, published: nil)
    DataciteMetadataRefresh::Selection.new(dois: dois, published: published)
  end

  def run(sel, apply: true)
    DataciteMetadataRefresh::Runner.new(sel, apply: apply, out: record_path.to_s).run
  end

  describe DataciteMetadataRefresh::Selection do
    it 'picks a year' do
      expect(selection(published: '2021').scope).to contain_exactly(august, october)
    end

    it 'picks a month' do
      expect(selection(published: '2021-08').scope).to contain_exactly(august)
    end

    it 'picks DOIs given as links, full DOIs or suffixes, in any case' do
      dois = ["https://doi.org/#{august.doi.full_doi}", next_year.doi.suffix.downcase].join(',')

      expect(selection(dois: dois).scope).to contain_exactly(august, next_year)
    end

    it 'needs both to match when given both' do
      expect(selection(dois: august.doi.suffix, published: '2022').scope).to be_empty
    end

    it 'keeps the DOIs that matched nothing' do
      sel = selection(dois: "#{august.doi.suffix},NOPE")
      sel.scope

      expect(sel.unmatched_dois).to eq(['nope'])
    end

    it 'leaves out unpublished and scheme-only publications' do
      october.update!(state: Publication::STATE_PENDING)
      august.update!(taggable_data: { 'scheme_only' => true })

      expect(selection(published: '2021').scope).to be_empty
    end

    it 'refuses to run without a selector' do
      expect(selection.error).to include('DOIS')
    end

    it 'refuses a malformed date' do
      expect(selection(published: '2021-13').error).to include('YYYY-MM')
    end
  end

  describe DataciteMetadataRefresh::Runner do
    it 'uploads and stores the regenerated records', :aggregate_failures do
      expect(run(selection(published: '2021'))[:refreshed]).to eq(2)

      expect(mds).to have_received(:upload_metadata).with('<new/>').twice
      expect(august.reload.metadata_xml).to eq('<new/>')
      expect(next_year.reload.metadata_xml).to eq('<old/>')
    end

    it 'changes nothing in a dry run', :aggregate_failures do
      expect(run(selection(published: '2021'), apply: false)[:would_refresh]).to eq(2)

      expect(mds).not_to have_received(:upload_metadata)
      expect(august.reload.metadata_xml).to eq('<old/>')
    end

    it 'finds nothing left on a second run' do
      run(selection(published: '2021'))

      expect(run(selection(published: '2021'))).to eq(up_to_date: 2)
    end

    it 'records a failed upload and keeps the old row', :aggregate_failures do
      allow(mds).to receive(:upload_metadata).and_return(Net::HTTPUnprocessableEntity.new('1.1', '422', 'Bad'))

      expect(run(selection(dois: august.doi.suffix))[:failed]).to eq(1)
      expect(august.reload.metadata_xml).to eq('<old/>')
    end

    it 'reports DOIs that matched nothing' do
      expect(run(selection(dois: 'NOPE'))).to eq(doi_not_found: 1)
    end

    context 'with a versioned DOI' do
      let(:concept) { Concept.create_for_doi!(august.doi) }

      before do
        stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'true'))
        august.update!(concept_id: concept.id)
        concept.doi.update!(minted: true, minted_at: Time.current)
      end

      it 'picks the versions by their concept DOI' do
        expect(selection(dois: concept.doi.suffix).scope).to contain_exactly(august)
      end

      it 'refreshes the concept record of the latest version', :aggregate_failures do
        expect(run(selection(dois: august.doi.suffix))).to eq(refreshed: 1, concept_refreshed: 1)

        expect(mds).to have_received(:upload_metadata).twice
        expect(concept.reload.metadata_xml).to eq('<new/>')
      end
    end
  end
end
# rubocop:enable RSpec/AnyInstance
