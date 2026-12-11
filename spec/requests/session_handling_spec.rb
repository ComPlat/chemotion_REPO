# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Session handling', type: :request do
  let(:password) { 'Str0ngPassw0rd!' }
  let!(:user) { create(:person, password: password, password_confirmation: password) }

  def sign_in_user(remember_me: false)
    post user_session_path,
         params: { user: { login: user.name_abbreviation, password: password, remember_me: remember_me ? '1' : '0' } }
  end

  def authenticated?
    get '/api/v1/users/current.json'
    response.status == 200
  end

  def set_cookie_header
    Array(response.headers['Set-Cookie']).join("\n")
  end

  describe 'session cookie' do
    it 'is httponly and lax', :aggregate_failures do
      sign_in_user

      session_cookie = set_cookie_header.lines.find { |line| line.start_with?('_chemotion_session=') }

      expect(session_cookie).to include('HttpOnly')
      expect(session_cookie).to include('SameSite=Lax')
      # No expires=: a browser-session cookie, so closing the browser on a shared
      # workstation ends the session. Idle expiry is Devise :timeoutable's job.
      expect(session_cookie).not_to include('expires=')
    end
  end

  describe 'DELETE /users/sign_out' do
    it 'answers 204 to the SPA fetch so it can redirect' do
      sign_in_user

      delete destroy_user_session_path, headers: { 'HTTP_ACCEPT' => '*/*' }

      expect(response).to have_http_status(:no_content)
      expect(response.headers['Cache-Control']).to include('no-store')
    end

    it 'redirects browser navigation straight to the canonical welcome page' do
      sign_in_user

      delete destroy_user_session_path, headers: { 'HTTP_ACCEPT' => 'text/html' }

      expect(response).to redirect_to('/home/welcome')
    end

    it 'invalidates the session' do
      sign_in_user
      expect(authenticated?).to be true

      delete destroy_user_session_path, headers: { 'HTTP_ACCEPT' => '*/*' }

      expect(authenticated?).to be false
    end

    it 'expires the remember-me cookie and token' do
      sign_in_user(remember_me: true)
      expect(user.reload.remember_created_at).not_to be_nil

      delete destroy_user_session_path, headers: { 'HTTP_ACCEPT' => '*/*' }

      expect(set_cookie_header).to match(/remember_user_token=;/)
      expect(user.reload.remember_created_at).to be_nil
    end
  end

  describe 'DELETE /api/v1/users/sign_out' do
    it 'invalidates the session' do
      sign_in_user
      expect(authenticated?).to be true

      delete '/api/v1/users/sign_out'

      expect(response).to have_http_status(:no_content)
      expect(authenticated?).to be false
    end

    it 'expires the remember-me cookie, like the controller path does' do
      sign_in_user(remember_me: true)

      delete '/api/v1/users/sign_out'

      expect(set_cookie_header).to match(/remember_user_token=;/)
    end
  end

  describe 'API responses' do
    it 'are not stored by the browser, because they carry the user data' do
      sign_in_user

      get '/api/v1/users/current.json'

      expect(response).to have_http_status(:ok)
      expect(response.headers['Cache-Control']).to include('no-store')
    end

    # Grape runs `after` filters only on the success path, so this needs `finally`.
    it 'are not stored on error paths either' do
      get '/api/v1/users/current.json'

      expect(response).to have_http_status(:unauthorized)
      expect(response.headers['Cache-Control']).to include('no-store')
    end

    it 'leaves public endpoints cacheable' do
      get '/api/v1/public/ping'

      expect(response.headers['Cache-Control'].to_s).not_to include('no-store')
    end
  end

  describe 'timeout configuration' do
    it 'does not let the remember-me cookie outlive the inactivity timeout' do
      # Devise skips the :timeoutable check while a remember-me cookie is active,
      # so remember_for must not exceed timeout_in.
      expect(Devise.remember_for).to be <= Devise.timeout_in
    end

    it 'times out an idle session' do
      # Stub the timeout well below the session cookie's own lifetime. Travelling
      # past expire_after would end the session on cookie expiry alone and the
      # example would pass with :timeoutable removed.
      allow(Devise).to receive(:timeout_in).and_return(5.minutes)

      sign_in_user
      expect(authenticated?).to be true

      travel(6.minutes) do
        expect(authenticated?).to be false
      end
    end

    # An expired session costs one extra round trip: Devise's failure app sends a
    # timed-out GET back to the path it attempted, and the retry -- now without a
    # user -- gets the ordinary 401. fetch follows redirects on its own, so the
    # SPA still sees JSON. Pinned because a change that made the retry return
    # HTML would break every fetcher's .json() silently.
    it 'ends an expired API call on a JSON 401, one redirect later', :aggregate_failures do
      allow(Devise).to receive(:timeout_in).and_return(5.minutes)
      sign_in_user

      travel(6.minutes) do
        get '/api/v1/users/current.json'
        expect(response).to have_http_status(:found)

        follow_redirect!
        expect(response).to have_http_status(:unauthorized)
        expect(response.content_type).to include('application/json')
      end
    end

    it 'still serves public endpoints once the expired session is dropped' do
      allow(Devise).to receive(:timeout_in).and_return(5.minutes)
      sign_in_user

      travel(6.minutes) do
        get '/api/v1/public/ping'
        follow_redirect!

        expect(response).to have_http_status(:no_content)
      end
    end
  end

  # The no-store filter itself is covered in spec/controllers/application_controller_spec.rb.
  # Nothing here may render a view: the testrb CI job runs without `yarn install`, so a
  # template reaching into node_modules fails on a missing Sass import rather than on the
  # behaviour under test.
  describe 'security headers' do
    it 'are set on responses that never reach a controller action', :aggregate_failures do
      get '/mydb'

      expect(response).to have_http_status(:found)
      # SAMEORIGIN, not DENY: the Ketcher structure editor is a same-origin iframe.
      expect(response.headers['X-Frame-Options']).to eq('SAMEORIGIN')
      expect(response.headers['X-Content-Type-Options']).to eq('nosniff')
      expect(response.headers['Referrer-Policy']).to eq('strict-origin-when-cross-origin')
    end
  end
end
