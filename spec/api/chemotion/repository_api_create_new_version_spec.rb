# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::RepositoryAPI do
  # The system user that shares each person's New Versions collection.
  let!(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) } # rubocop:disable RSpec/LetSetup
  let(:author) { create(:person) }
  let(:stranger) { create(:person) }
  # Created for every person along with its sync to them.
  let(:new_versions) { author.versions_collection }
  let(:sample) { create(:sample, created_by: author.id) }
  # The published analysis of the previous version, which the link points at.
  let(:own_analysis) { analysis_of(create(:sample, created_by: author.id)) }
  # Someone else's analysis, e.g. one still under review or embargo.
  let(:foreign_analysis) { analysis_of(create(:sample, created_by: stranger.id)) }
  let!(:link) do
    analyses_container_of(sample).children.create!(
      container_type: 'link',
      extended_metadata: { target_id: own_analysis.id, target_type: 'analysis' },
    )
  end

  # Made here, before the ENV stub below: creating this tree under the stubbed ENV segfaults Ruby 2.7
  # inside the advisory lock closure_tree takes.
  let!(:screen_analysis) { analysis_of(create(:screen, container: create(:container, :with_analysis))) }

  def analyses_container_of(element)
    Container.create_root_container(containable: element) unless element.container
    Container.analyses_container(element.reload.container.id).first
  end

  def analysis_of(element)
    create(:analysis_container, parent: analyses_container_of(element))
  end

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(author) # rubocop:disable RSpec/AnyInstance
    stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'true'))
    CollectionsSample.create!(collection: new_versions, sample: sample)
    allow(VersioningJob).to receive(:perform_now)
  end

  def request_version(id:, link_id: link.id)
    post '/api/v1/repository/create_new_version',
         params: { id: id, type: 'containers', parent_id: sample.id, parent_type: 'sample', link_id: link_id }.compact,
         as: :json
  end

  describe 'POST /api/v1/repository/create_new_version for an analysis' do
    it 'versions the analysis the link points at' do
      request_version(id: own_analysis.id)

      expect(response).to have_http_status(:created)
      expect(VersioningJob).to have_received(:perform_now)
        .with('containers', sample, nil, own_analysis, link, author, false)
    end

    it 'refuses an analysis the link does not point at' do
      request_version(id: foreign_analysis.id)

      expect(response).to have_http_status(:unauthorized)
      expect(VersioningJob).not_to have_received(:perform_now)
    end

    it 'refuses a request without a link' do
      request_version(id: foreign_analysis.id, link_id: nil)

      expect(response).to have_http_status(:unauthorized)
      expect(VersioningJob).not_to have_received(:perform_now)
    end

    it "refuses someone else's analysis even when the link points at it" do
      # the link's target is written by the sample update API, so its owner can point it anywhere
      link.update!(extended_metadata: { target_id: foreign_analysis.id, target_type: 'analysis' })

      request_version(id: foreign_analysis.id)

      expect(response).to have_http_status(:unauthorized)
      expect(VersioningJob).not_to have_received(:perform_now)
    end

    it 'answers 401, not 500, for a scheme-only reaction on an instance without their collection' do
      allow(Collection).to receive(:scheme_only_reactions_collection).and_return(nil)

      post '/api/v1/repository/create_new_version',
           params: { id: create(:reaction, creator: author).id, type: 'reactions', schemeOnly: true }, as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(VersioningJob).not_to have_received(:perform_now)
    end

    it 'refuses an analysis under an element that is not versioned, such as a screen' do
      link.update!(extended_metadata: { target_id: screen_analysis.id, target_type: 'analysis' })

      request_version(id: screen_analysis.id)

      expect(response).to have_http_status(:unauthorized)
      expect(VersioningJob).not_to have_received(:perform_now)
    end

    it 'refuses a link that belongs to another element' do
      other_link = analyses_container_of(create(:sample, created_by: author.id)).children.create!(
        container_type: 'link', extended_metadata: { target_id: foreign_analysis.id, target_type: 'analysis' },
      )

      request_version(id: foreign_analysis.id, link_id: other_link.id)

      expect(response).to have_http_status(:unauthorized)
      expect(VersioningJob).not_to have_received(:perform_now)
    end
  end
end
