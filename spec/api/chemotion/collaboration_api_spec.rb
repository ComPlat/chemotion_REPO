# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::CollaborationAPI do
  include_context 'api request authorization context'

  describe 'POST /api/v1/collaborators/load_affiliations' do
    let(:author) { create(:person) }
    let(:collaborator) { create(:collaborator) }
    let(:kit) do
      Affiliation.create!(organization: 'Karlsruhe Institute of Technology', department: 'IBCS',
                          country: 'Germany', ror_id: '04t3en479')
    end
    let(:former) { Affiliation.create!(organization: 'University of Heidelberg', country: 'Germany') }
    let(:kit_entry) { { 'id' => kit.id, 'label' => kit.output_full, 'ror_id' => '04t3en479' } }

    before do
      UserAffiliation.create!(user: author, affiliation: kit)
      UserAffiliation.create!(user: author, affiliation: former, to: 1.year.ago)
      UserAffiliation.create!(user: collaborator, affiliation: former)
      [author, collaborator].each { |c| UsersCollaborator.create!(user: user, collaborator: c) }
      allow(User).to receive(:reviewer_ids).and_return([])
    end

    def affiliations_of(id)
      parsed_json_response['affiliations'].find { |entry| entry['id'] == id }&.fetch('affiliations')
    end

    it 'returns the current profile affiliations, labelled as a new submission labels them' do
      post '/api/v1/collaborators/load_affiliations', params: { ids: [author.id] }

      expect(affiliations_of(author.id)).to eq [kit_entry]
    end

    # Set after create: the ORCID check that runs on create asks orcid.org.
    it 'returns the ORCID iD of the profile, or nil' do
      author.update_columns(providers: { 'orcid' => '0000-0002-1825-0097' }) # rubocop:disable Rails/SkipsModelValidations

      post '/api/v1/collaborators/load_affiliations', params: { ids: [author.id, collaborator.id] }

      expect(parsed_json_response['affiliations'].to_h { |entry| [entry['id'], entry['orcid']] })
        .to eq(author.id => '0000-0002-1825-0097', collaborator.id => nil)
    end

    it 'includes collaborators without an account' do
      post '/api/v1/collaborators/load_affiliations', params: { ids: [collaborator.id] }

      expect(affiliations_of(collaborator.id)).to eq [
        { 'id' => former.id, 'label' => 'University of Heidelberg, Germany', 'ror_id' => nil },
      ]
    end

    it "returns the caller's own profile, here without a current affiliation" do
      post '/api/v1/collaborators/load_affiliations', params: { ids: [user.id] }

      expect(affiliations_of(user.id)).to eq []
    end

    it 'leaves out people who are not among the caller\'s collaborators' do
      stranger = create(:person)
      UserAffiliation.create!(user: stranger, affiliation: kit)
      UsersCollaborator.create!(user: create(:person), collaborator: stranger)

      post '/api/v1/collaborators/load_affiliations', params: { ids: [stranger.id, author.id] }

      expect(parsed_json_response['affiliations'].pluck('id')).to eq [author.id]
    end

    it 'answers a reviewer for anyone' do
      allow(User).to receive(:reviewer_ids).and_return([user.id])
      stranger = create(:person)
      UserAffiliation.create!(user: stranger, affiliation: kit)

      post '/api/v1/collaborators/load_affiliations', params: { ids: [stranger.id] }

      expect(affiliations_of(stranger.id)).to eq [kit_entry]
    end

    it 'leaves out users who cannot be authors' do
      group = create(:group)
      UsersCollaborator.create!(user: user, collaborator: group)
      post '/api/v1/collaborators/load_affiliations', params: { ids: [group.id, author.id] }

      expect(parsed_json_response['affiliations'].pluck('id')).to eq [author.id]
    end
  end
end
