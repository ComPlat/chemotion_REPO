# frozen_string_literal: true

require 'rails_helper'

# rubocop:disable RSpec/MultipleExpectations
describe Chemotion::RepoSearchAPI do
  describe 'GET /api/v1/repo_search/facets' do
    it 'returns the facet hash with all groups even on an empty database' do
      get '/api/v1/repo_search/facets'

      expect(response).to have_http_status(:ok)
      json = parsed_json_response
      expect(json.keys).to match_array(%w[years element_types reaction_types authors contributors
                                          institutions ontologies embargoes user_labels scheme_only])
      expect(json['years']).to be_an(Array)
      expect(json['element_types']).to be_an(Array)
      expect(json['scheme_only']).to include('count')
    end

    it 'accepts filter params without crashing' do
      get '/api/v1/repo_search/facets', params: {
        years: [2024, 2025],
        element_types: %w[Sample Reaction],
        institutions: ['University of Cambridge'],
        scheme_only: true,
      }
      expect(response).to have_http_status(:ok)
    end

    it 'computes the element facet without applying the scheme_only filter' do
      # When scheme_only is on, the element_types facet must still surface
      # Sample as an option so the user can OR-extend their selection.
      get '/api/v1/repo_search/facets', params: { scheme_only: true }
      expect(response).to have_http_status(:ok)
      json = parsed_json_response
      expect(json['element_types']).to be_an(Array)
      expect(json['scheme_only']).to include('count')
    end
  end

  describe 'GET /api/v1/repo_search/facet_values' do
    it 'returns autocomplete results for a known facet' do
      get '/api/v1/repo_search/facet_values', params: { facet: 'year' }

      expect(response).to have_http_status(:ok)
      expect(parsed_json_response['result']).to be_an(Array)
    end

    it 'rejects an unknown facet' do
      get '/api/v1/repo_search/facet_values', params: { facet: 'bogus' }
      expect(response).to have_http_status(:bad_request)
    end

    it 'returns autocomplete results for contributor without raising' do
      # Regression: SELECT DISTINCT + ORDER BY non-selected columns blew up PG.
      get '/api/v1/repo_search/facet_values', params: { facet: 'contributor', q: 'a' }
      expect(response).to have_http_status(:ok)
      expect(parsed_json_response['result']).to be_an(Array)
    end
  end

  # The publication page is public, so only globally shared labels
  # (access_level 2) may ever be offered or matched.
  describe 'public user labels' do
    let(:owner) { create(:person) }
    let!(:public_label) do
      UserLabel.create!(user_id: owner.id, title: 'Commercial', color: '#9c27b0', access_level: 2)
    end
    let!(:private_label) do
      UserLabel.create!(user_id: owner.id, title: 'My notes', color: '#ffc107', access_level: 0)
    end

    before do
      create(:publication, element_type: 'Sample', taggable_data: { 'user_labels' => [public_label.id] })
      create(:publication, element_type: 'Sample', taggable_data: { 'user_labels' => [private_label.id] })
    end

    it 'offers only public labels in the autocomplete' do
      get '/api/v1/repo_search/facet_values', params: { facet: 'user_label' }

      expect(response).to have_http_status(:ok)
      titles = parsed_json_response['result'].pluck('label')
      expect(titles).to include('Commercial')
      expect(titles).not_to include('My notes')
    end

    it 'counts only public labels in the facet' do
      get '/api/v1/repo_search/facets'

      values = parsed_json_response['user_labels'].pluck('value')
      expect(values).to include(public_label.id)
      expect(values).not_to include(private_label.id)
    end

    it 'returns no hits when a private label id is passed' do
      get '/api/v1/repo_search/results', params: { user_labels: [private_label.id] }

      expect(response).to have_http_status(:ok)
      expect(parsed_json_response['results']).to eq([])
    end

    it 'filters the result list by a public label' do
      get '/api/v1/repo_search/results', params: { user_labels: [public_label.id] }

      expect(response).to have_http_status(:ok)
      expect(parsed_json_response['total']).to eq(1)
    end

    # The search view holds label ids until its next refresh, but whether a
    # label is public is checked when the query runs: a label made private must
    # vanish at once, also for publications served from the snapshot.
    it 'drops a label made private at once, before the view is refreshed' do
      create(:publication, element_type: 'Sample', published_at: 2.days.ago,
                           taggable_data: { 'user_labels' => [public_label.id] })
      MvPublicationSearchSnapshot.refresh(concurrently: false)
      public_label.update!(access_level: 0)

      get '/api/v1/repo_search/results', params: { user_labels: [public_label.id] }
      expect(parsed_json_response['total']).to eq(0)

      get '/api/v1/repo_search/facets'
      expect(parsed_json_response['user_labels'].pluck('value')).not_to include(public_label.id)
    end
  end

  # Molecule Archive = Sample publications whose sample carries an x-vial
  # number. Provider and group only decorate the hits; they come from the local
  # copy of the Compound Platform data, reached through that number.
  describe 'Molecule Archive' do
    let(:archive_sample) { create(:sample) }

    before do
      archive_sample.tag.update!(taggable_data: archive_sample.tag.taggable_data.merge('xvial' => { 'num' => 'X42' }))
      create(:publication, element: archive_sample)
      create(:publication, element_type: 'Sample')
      ActiveRecord::Base.connection.execute(<<~SQL.squish)
        INSERT INTO compound_open_data_caches (x_data, synced_at)
        VALUES ('{"xid": "X42", "provided_by": "Jane Doe", "group": "Example Group"}', NOW())
      SQL
    end

    it 'offers the data type with its count' do
      get '/api/v1/repo_search/facets'

      json = parsed_json_response
      expect(json['element_types']).to include('value' => 'MoleculeArchive', 'count' => 1)
      expect(json['element_types']).to include('value' => 'Sample', 'count' => 2)
    end

    it 'adds nothing once Sample is ticked' do
      get '/api/v1/repo_search/results', params: { element_types: %w[Sample] }
      expect(parsed_json_response['total']).to eq(2)

      get '/api/v1/repo_search/results', params: { element_types: %w[Sample MoleculeArchive] }
      expect(parsed_json_response['total']).to eq(2)
    end

    it 'narrows the results to archive samples and returns their attributes' do
      get '/api/v1/repo_search/results', params: { element_types: ['MoleculeArchive'] }

      json = parsed_json_response
      expect(json['total']).to eq(1)
      expect(json['results'].first['element_id']).to eq(archive_sample.id)
      expect(json['results'].first['molecule_archive']).to be true
      expect(json['results'].first['archive']).to eq('provided_by' => 'Jane Doe', 'group' => 'Example Group')
    end
  end

  describe 'GET /api/v1/repo_search/results' do
    it 'returns paginated results with total/page metadata' do
      get '/api/v1/repo_search/results', params: { per_page: 5 }

      expect(response).to have_http_status(:ok)
      json = parsed_json_response
      expect(json).to include('total', 'page', 'per_page', 'results')
      expect(json['per_page']).to eq(5)
      expect(json['page']).to eq(1)
      expect(json['results']).to be_an(Array)
    end

    it 'caps per_page at 100' do
      get '/api/v1/repo_search/results', params: { per_page: 9999 }
      expect(parsed_json_response['per_page']).to eq(100)
    end

    it 'returns 400 when structure_match has an invalid value' do
      get '/api/v1/repo_search/results', params: { structure_match: 'bogus' }
      expect(response).to have_http_status(:bad_request)
    end

    it 'runs the batched enrichment lookups without error on empty results' do
      get '/api/v1/repo_search/results', params: { years: [9999] }

      expect(response).to have_http_status(:ok)
      json = parsed_json_response
      expect(json['results']).to eq([])
    end

    it 'accepts a free-text q parameter without crashing' do
      get '/api/v1/repo_search/results', params: { q: 'methane' }
      expect(response).to have_http_status(:ok)
    end
  end
end
# rubocop:enable RSpec/MultipleExpectations
