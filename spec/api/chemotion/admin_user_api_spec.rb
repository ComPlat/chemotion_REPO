# frozen_string_literal: true

RSpec.describe Chemotion::AdminUserAPI do
  let!(:admin) { create(:admin) }
  let!(:user) { create(:person) }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(admin)
  end

  describe 'GET /api/v1/admin/users' do
    before { create_list(:person, 15) }

    it 'defaults to 10 users per page and exposes pagination headers' do
      get '/api/v1/admin/users'

      expect(response).to have_http_status(:ok)
      expect(parsed_json_response['users'].length).to eq(10)
      expect(response.headers['X-Per-Page'].to_i).to eq(10)
      expect(response.headers['X-Total'].to_i).to eq(User.count)
    end

    it 'returns the remaining users on the second page' do
      get '/api/v1/admin/users', params: { page: 2 }

      expect(response).to have_http_status(:ok)
      expect(parsed_json_response['users'].length).to eq(User.count - 10)
    end

    context 'when filtering' do
      # created after the 15 persons above, so they only surface if the filter is applied server side
      let!(:linus) do
        create(:person, first_name: 'Linus', last_name: 'Pauling',
                        name_abbreviation: 'lip', email: 'linus@pauling.org')
      end
      # account_active has to be set after create, before_create forces it back to true for a Person
      let!(:locked_user) do
        create(:person, locked_at: Time.current).tap { |person| person.update!(account_active: false) }
      end

      def response_user_ids
        parsed_json_response['users'].map { |json_user| json_user['id'] }
      end

      it 'filters on the full name over the whole result set' do
        get '/api/v1/admin/users', params: { name: 'us Paul' }

        expect(response).to have_http_status(:ok)
        expect(response_user_ids).to eq([linus.id])
      end

      # The full abbreviation: factory abbreviations come from a sequence, so a
      # two-letter fragment like 'LI' can also match another user, depending on
      # how many users earlier specs created. They all start with 'a' for the
      # first ~3,000 users, so none can contain 'lip'.
      it 'filters on the name abbreviation' do
        get '/api/v1/admin/users', params: { initials: 'LIP' }

        expect(response_user_ids).to eq([linus.id])
      end

      it 'filters on the email' do
        get '/api/v1/admin/users', params: { email: 'pauling.org' }

        expect(response_user_ids).to eq([linus.id])
      end

      it 'filters on the user type' do
        get '/api/v1/admin/users', params: { type: 'Admin' }

        expect(response_user_ids).to eq([admin.id])
      end

      it 'filters on locked accounts' do
        get '/api/v1/admin/users', params: { locked: true }

        expect(response_user_ids).to eq([locked_user.id])
      end

      it 'counts a NULL account_active as inactive' do
        get '/api/v1/admin/users', params: { account_active: false }

        expect(response_user_ids).to contain_exactly(admin.id, locked_user.id)
      end

      it 'combines filters and reports the filtered total' do
        expected_count = User.where(account_active: true).where.not(id: linus.id).count

        # every :person is a "John Doe", so the name filter keeps them all but drops the admin and linus
        get '/api/v1/admin/users', params: { name: 'John', account_active: true }

        expect(response.headers['X-Total'].to_i).to eq(expected_count)
        expect(response_user_ids).not_to include(admin.id, linus.id, locked_user.id)
      end
    end
  end

  describe 'PUT /api/v1/admin/users/:id/resetPassword' do
    context 'when sending reset instructions (random=false)' do
      it 'returns success and the user email when the mail is delivered' do
        expect_any_instance_of(User).to receive(:send_reset_password_instructions).and_return(true)

        put "/api/v1/admin/users/#{user.id}/resetPassword", params: { random: false }

        expect(response).to have_http_status(:ok)
        expect(parsed_json_response['rp']).to be_truthy
        expect(parsed_json_response['email']).to eq(user.email)
      end

      it 'returns success when SMTP cleanup raises Net::ReadTimeout after delivery' do
        expect_any_instance_of(User).to receive(:send_reset_password_instructions).and_raise(Net::ReadTimeout)

        put "/api/v1/admin/users/#{user.id}/resetPassword", params: { random: false }

        expect(response).to have_http_status(:ok)
        expect(parsed_json_response['rp']).to be_truthy
        expect(parsed_json_response['email']).to eq(user.email)
      end

      it 'lets unrelated mail-delivery errors propagate' do
        expect_any_instance_of(User).to receive(:send_reset_password_instructions)
          .and_raise(Net::SMTPAuthenticationError, 'bad credentials')

        # The endpoint only rescues timeout-shaped errors, so this one escapes the request.
        expect do
          put "/api/v1/admin/users/#{user.id}/resetPassword", params: { random: false }
        end.to raise_error(Net::SMTPAuthenticationError)
      end
    end
  end
end
