# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::RepoAdminAPI do
  let(:repo_admin) { create(:person) }
  let(:current_user) { repo_admin }
  let(:target) { create(:person, first_name: 'Ada', last_name: 'Lovelace', email: 'ada@example.org') }
  let(:kit) { Affiliation.create!(organization: 'KIT', department: 'IBCS', country: 'Germany') }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(current_user) # rubocop:disable RSpec/AnyInstance
    allow(User).to receive(:repo_admin_ids).and_return([repo_admin.id])
    allow(RorApiClient).to receive(:search_organization).and_return(nil)
  end

  describe 'User#is_repo_admin' do
    it 'reads the comma-separated ids in REPO_ADMIN' do
      allow(User).to receive(:repo_admin_ids).and_call_original
      # 0 is never a user id, so the admin created first in a fresh database (id 1) stays out of the list.
      stub_const('ENV', ENV.to_h.merge('REPO_ADMIN' => " 0, #{target.id} , "))

      expect(target.is_repo_admin).to be true
      expect(repo_admin.is_repo_admin).to be false
    end

    it 'makes nobody an admin when REPO_ADMIN is unset' do
      allow(User).to receive(:repo_admin_ids).and_call_original
      stub_const('ENV', ENV.to_h.except('REPO_ADMIN'))

      expect(repo_admin.is_repo_admin).to be false
    end
  end

  context 'when nobody is logged in' do
    let(:current_user) { nil }

    it 'refuses the user search' do
      get '/api/v1/repo_admin/users', params: { query: 'ada' }

      expect(response).to have_http_status(:unauthorized)
    end
  end

  context 'when the user is not a repository admin' do
    let(:current_user) { create(:person) }

    it 'refuses the user search' do
      get '/api/v1/repo_admin/users', params: { query: 'ada' }

      expect(response).to have_http_status(:unauthorized)
    end

    it 'refuses to change an affiliation' do
      user_affiliation = UserAffiliation.create!(user: target, affiliation: kit)

      put "/api/v1/repo_admin/users/#{target.id}/affiliations/#{user_affiliation.id}",
          params: { organization: 'Elsewhere' }

      expect(response).to have_http_status(:unauthorized)
      expect(user_affiliation.reload.affiliation).to eq kit
    end

    it 'refuses to list, add or remove affiliations', :aggregate_failures do
      user_affiliation = UserAffiliation.create!(user: target, affiliation: kit)
      base = "/api/v1/repo_admin/users/#{target.id}/affiliations"

      get base
      expect(response).to have_http_status(:unauthorized)
      post base, params: { organization: 'Elsewhere' }
      expect(response).to have_http_status(:unauthorized)
      delete "#{base}/#{user_affiliation.id}"
      expect(response).to have_http_status(:unauthorized)

      expect(target.user_affiliations.reload).to eq [user_affiliation]
    end
  end

  describe 'GET /api/v1/repo_admin/users' do
    before do
      UserAffiliation.create!(user: target, affiliation: kit)
      create(:person, first_name: 'Grace', last_name: 'Hopper')
    end

    it 'finds people by name or email with their current affiliations' do
      %w[lovelace ADA@example].each do |query|
        get '/api/v1/repo_admin/users', params: { query: query }

        expect(JSON.parse(response.body)).to contain_exactly(
          include('id' => target.id, 'email' => 'ada@example.org',
                  'current_affiliations' => ['IBCS, KIT, Germany']),
        )
      end
    end

    it 'lists the user with a typed id first, ahead of emails containing its digits' do
      stub_const('Chemotion::RepoAdminAPI::USER_SEARCH_LIMIT', 1)
      create(:person, last_name: 'Aaron', email: "aaron#{target.id}@example.org")

      get '/api/v1/repo_admin/users', params: { query: target.id.to_s }

      expect(JSON.parse(response.body).pluck('id')).to eq [target.id]
    end

    it 'searches a number too long for a user id as text only' do
      digits = '9' * 20
      create(:person, last_name: 'Digits', email: "x#{digits}@example.org")

      get '/api/v1/repo_admin/users', params: { query: digits }

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body).pluck('email')).to eq ["x#{digits}@example.org"]
    end

    it 'finds collaborators but not groups' do
      collaborator = create(:collaborator, first_name: 'Ada', last_name: 'Collab')
      create(:group, first_name: 'Ada', last_name: 'Group')

      get '/api/v1/repo_admin/users', params: { query: 'ada' }

      expect(JSON.parse(response.body).pluck('id')).to contain_exactly(target.id, collaborator.id)
    end
  end

  describe 'GET /api/v1/repo_admin/users/:user_id/affiliations' do
    it "lists the target's affiliations" do
      UserAffiliation.create!(user: target, affiliation: kit)

      get "/api/v1/repo_admin/users/#{target.id}/affiliations"

      expect(JSON.parse(response.body)).to contain_exactly(include('organization' => 'KIT', 'user_id' => target.id))
    end

    it 'returns 404 for a group' do
      get "/api/v1/repo_admin/users/#{create(:group).id}/affiliations"

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST /api/v1/repo_admin/users/:user_id/affiliations' do
    it 'adds an existing affiliation to the target, not to the admin' do
      kit

      post "/api/v1/repo_admin/users/#{target.id}/affiliations",
           params: { organization: 'KIT', department: 'IBCS', country: 'Germany', from: '2024-03' }

      expect(response).to have_http_status(:created)
      expect(target.user_affiliations.map { |ua| [ua.affiliation, ua.from] }).to eq [[kit, Date.new(2024, 3, 1)]]
      expect(repo_admin.user_affiliations).to be_empty
    end

    it 'does not reuse an affiliation that has a department the request left blank' do
      kit

      post "/api/v1/repo_admin/users/#{target.id}/affiliations", params: { organization: 'KIT', country: 'Germany' }

      affiliation = target.user_affiliations.first.affiliation
      expect(affiliation).not_to eq kit
      expect(affiliation.department).to be_nil
    end

    it 'reuses an affiliation that stores the blank fields as empty strings' do
      blank = Affiliation.create!(organization: 'KIT', department: '', group: '', country: 'Germany')

      expect do
        post "/api/v1/repo_admin/users/#{target.id}/affiliations", params: { organization: 'KIT', country: 'Germany' }
      end.not_to change(Affiliation, :count)

      expect(target.user_affiliations.map(&:affiliation)).to eq [blank]
    end

    it 'stores the organization under its ROR name' do
      allow(RorApiClient).to receive(:search_organization)
        .and_return({ ror_id: 'https://ror.org/04t3en479', name: 'Karlsruhe Institute of Technology',
                      country: 'Germany' })

      post "/api/v1/repo_admin/users/#{target.id}/affiliations", params: { organization: 'KIT' }

      affiliation = target.user_affiliations.first.affiliation
      expect(affiliation).to have_attributes(organization: 'Karlsruhe Institute of Technology',
                                             original_organization: 'KIT', ror_id: 'https://ror.org/04t3en479')
    end

    it 'does not reuse a same-named affiliation that lacks the ROR id' do
      legacy = Affiliation.create!(organization: 'Karlsruhe Institute of Technology', country: 'Germany')
      allow(RorApiClient).to receive(:search_organization)
        .and_return({ ror_id: 'https://ror.org/04t3en479', name: 'Karlsruhe Institute of Technology',
                      country: 'Germany' })

      post "/api/v1/repo_admin/users/#{target.id}/affiliations", params: { organization: 'KIT', country: 'Germany' }

      affiliation = target.user_affiliations.first.affiliation
      expect(affiliation).not_to eq legacy
      expect(affiliation.ror_id).to eq 'https://ror.org/04t3en479'
    end

    it 'rejects a period that ends before it starts, without creating an affiliation row' do
      expect do
        post "/api/v1/repo_admin/users/#{target.id}/affiliations",
             params: { organization: 'Karlsruhe Inst.', from: '2024-03', to: '2023-01' }
      end.not_to change(Affiliation, :count)

      expect(response).to have_http_status(:bad_request)
      expect(target.user_affiliations).to be_empty
    end

    it 'rejects a malformed date, without creating an affiliation row' do
      expect do
        post "/api/v1/repo_admin/users/#{target.id}/affiliations",
             params: { organization: 'Karlsruhe Inst.', from: 'March' }
      end.not_to change(Affiliation, :count)

      expect(response).to have_http_status(:bad_request)
      expect(JSON.parse(response.body)['error']).to include("Invalid date 'March'")
    end
  end

  describe 'PUT /api/v1/repo_admin/users/:user_id/affiliations/:id' do
    let!(:user_affiliation) { UserAffiliation.create!(user: target, affiliation: kit, to: Date.new(2023, 12, 31)) }

    it 'points the user at another affiliation without editing the shared row' do
      put "/api/v1/repo_admin/users/#{target.id}/affiliations/#{user_affiliation.id}",
          params: { organization: 'KIT', department: 'IOC', country: 'Germany' }

      expect(response).to have_http_status(:ok)
      expect(user_affiliation.reload.department).to eq 'IOC'
      expect(kit.reload.department).to eq 'IBCS'
    end

    it 'logs the values the change replaced' do
      allow(Rails.logger).to receive(:info).and_call_original

      put "/api/v1/repo_admin/users/#{target.id}/affiliations/#{user_affiliation.id}",
          params: { organization: 'KIT', department: 'IOC', country: 'Germany', from: '2020-01' }

      expect(Rails.logger).to have_received(:info).with(
        "[RepoAdminAPI] user #{repo_admin.id} updated user_affiliation #{user_affiliation.id} " \
        "(user #{target.id}, affiliation #{user_affiliation.reload.affiliation_id}, from 2020-01-01, to -); " \
        "was affiliation #{kit.id}, from -, to 2023-12-31",
      )
    end

    it 'clears the end date when "to" is blank' do
      put "/api/v1/repo_admin/users/#{target.id}/affiliations/#{user_affiliation.id}",
          params: { organization: 'KIT', department: 'IBCS', country: 'Germany', to: '' }

      expect(user_affiliation.reload.to).to be_nil
      expect(target.current_affiliations).to eq [kit]
    end

    it 'keeps the affiliation row on a change of dates alone, whether its blanks are NULL or empty' do
      Affiliation.create!(organization: 'KIT', country: 'Germany')
      blank = Affiliation.create!(organization: 'KIT', department: '', group: '', country: 'Germany')
      user_affiliation.update!(affiliation: blank)

      expect do
        put "/api/v1/repo_admin/users/#{target.id}/affiliations/#{user_affiliation.id}",
            params: { organization: 'KIT', department: '', group: '', country: 'Germany', from: '2020-01' }
      end.not_to change(Affiliation, :count)

      expect(user_affiliation.reload).to have_attributes(affiliation: blank, from: Date.new(2020, 1, 1))
    end

    it 'rejects a period that ends before it starts, leaving the affiliation as it was' do
      expect do
        put "/api/v1/repo_admin/users/#{target.id}/affiliations/#{user_affiliation.id}",
            params: { organization: 'KIT', department: 'IOC', from: '2024-03', to: '2023-01' }
      end.not_to change(Affiliation, :count)

      expect(response).to have_http_status(:bad_request)
      expect(user_affiliation.reload.affiliation).to eq kit
    end

    it "refuses another user's affiliation" do
      other = UserAffiliation.create!(user: create(:person), affiliation: kit)

      put "/api/v1/repo_admin/users/#{target.id}/affiliations/#{other.id}", params: { organization: 'Elsewhere' }

      expect(response).to have_http_status(:not_found)
      expect(other.reload.affiliation).to eq kit
    end
  end

  describe 'DELETE /api/v1/repo_admin/users/:user_id/affiliations/:id' do
    it 'removes the user affiliation, keeps the shared affiliation row and logs the change', :aggregate_failures do
      user_affiliation = UserAffiliation.create!(user: target, affiliation: kit)
      allow(Rails.logger).to receive(:info).and_call_original

      delete "/api/v1/repo_admin/users/#{target.id}/affiliations/#{user_affiliation.id}"

      expect(response).to have_http_status(:no_content)
      expect(target.user_affiliations.reload).to be_empty
      expect(Affiliation.exists?(kit.id)).to be true
      expect(Rails.logger).to have_received(:info).with(
        "[RepoAdminAPI] user #{repo_admin.id} deleted user_affiliation #{user_affiliation.id} " \
        "(user #{target.id}, affiliation #{kit.id}, from -, to -)",
      )
    end

    it "refuses another user's affiliation" do
      other = UserAffiliation.create!(user: create(:person), affiliation: kit)

      delete "/api/v1/repo_admin/users/#{target.id}/affiliations/#{other.id}"

      expect(response).to have_http_status(:not_found)
      expect(UserAffiliation.exists?(other.id)).to be true
    end
  end

  describe 'a collaborator' do
    let(:collaborator) { create(:collaborator) }

    it 'can be given an affiliation' do
      post "/api/v1/repo_admin/users/#{collaborator.id}/affiliations", params: { organization: 'KIT' }

      expect(response).to have_http_status(:created)
      expect(collaborator.user_affiliations.map { |ua| ua.affiliation.organization }).to eq ['KIT']
    end
  end

  # Who is skipped (collaborators, unconfirmed addresses) is covered in affiliation_change_mailer_spec.
  describe 'the email to the user' do
    let(:target) do
      create(:person, first_name: 'Ada', last_name: 'Lovelace', email: 'ada@example.org', confirmed_at: Time.current)
    end
    let(:url) { "/api/v1/repo_admin/users/#{target.id}/affiliations" }
    let(:mails) { ActionMailer::Base.deliveries }

    # The mail is enqueued; deliver it within the example so its content can be checked.
    around { |example| perform_enqueued_jobs { example.run } }

    before do
      target
      kit
      ActionMailer::Base.deliveries.clear
    end

    it 'mails nobody unless the request asks for it', :aggregate_failures do
      post url, params: { organization: 'KIT' }
      expect(response).to have_http_status(:created)
      user_affiliation = target.user_affiliations.first
      put "#{url}/#{user_affiliation.id}", params: { organization: 'KIT', department: 'IOC', quiet: true }
      expect(response).to have_http_status(:ok)
      delete "#{url}/#{user_affiliation.id}"
      expect(response).to have_http_status(:no_content)

      expect(mails).to be_empty
    end

    it 'tells the user about an added affiliation' do
      post url, params: { organization: 'KIT', department: 'IBCS', country: 'Germany', from: '2024-03', quiet: false }

      expect(mails.map(&:to)).to eq [['ada@example.org']]
      expect(mails.last.text_part.body.decoded).to include('Added: IBCS, KIT, Germany (2024-03 to present)')
    end

    it 'shows the affiliation before and after a change' do
      user_affiliation = UserAffiliation.create!(user: target, affiliation: kit)

      put "#{url}/#{user_affiliation.id}",
          params: { organization: 'KIT', department: 'IOC', country: 'Germany', quiet: false }

      expect(mails.last.text_part.body.decoded).to include('Before: IBCS, KIT, Germany', 'Now: IOC, KIT, Germany')
    end

    it 'does not mail a save that changed nothing' do
      user_affiliation = UserAffiliation.create!(user: target, affiliation: kit)

      put "#{url}/#{user_affiliation.id}",
          params: { organization: 'KIT', department: 'IBCS', country: 'Germany', quiet: false }

      expect(response).to have_http_status(:ok)
      expect(mails).to be_empty
    end

    it 'tells the user about a removed affiliation' do
      user_affiliation = UserAffiliation.create!(user: target, affiliation: kit)

      # As the page sends it: in the query string.
      delete "#{url}/#{user_affiliation.id}?quiet=false"

      expect(mails.last.text_part.body.decoded).to include('Removed: IBCS, KIT, Germany')
    end

    it 'does not mail a refused change' do
      post url, params: { organization: 'KIT', from: '2024-03', to: '2023-01', quiet: false }

      expect(response).to have_http_status(:bad_request)
      expect(mails).to be_empty
    end

    context 'when the target is a collaborator' do
      let(:target) { create(:collaborator) }

      it 'does not mail the placeholder address' do
        post url, params: { organization: 'KIT', quiet: false }

        expect(response).to have_http_status(:created)
        expect(mails).to be_empty
      end
    end

    context 'when the admin changes their own affiliations' do
      let(:repo_admin) { create(:person, confirmed_at: Time.current) }
      let(:target) { repo_admin }

      it 'does not mail the admin' do
        post url, params: { organization: 'KIT', quiet: false }

        expect(response).to have_http_status(:created)
        expect(mails).to be_empty
      end
    end
  end
end
