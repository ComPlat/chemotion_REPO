# frozen_string_literal: true

require 'rails_helper'

# The test environment sets allow_forgery_protection = false, so nothing else in
# the suite would notice if this regressed. These examples turn it back on.
#
# Only the rejections are asserted. Accepting a valid token cannot be exercised
# from a request spec: Rails mints the token into the session while rendering a
# page, and no page here renders without node_modules, which the testrb CI job
# does not install. The header the SPA sends is the one Rails reads --
# request_forgery_protection.rb:303 uses request.x_csrf_token, i.e.
# HTTP_X_CSRF_TOKEN.
RSpec.describe 'CSRF protection', type: :request do
  let(:password) { 'Str0ngPassw0rd!' }
  let!(:user) { create(:person, password: password, password_confirmation: password) }

  around do |example|
    original = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    example.run
    ActionController::Base.allow_forgery_protection = original
  end

  def sign_in_without_protection
    ActionController::Base.allow_forgery_protection = false
    post user_session_path, params: { user: { login: user.name_abbreviation, password: password } }
    ActionController::Base.allow_forgery_protection = true
  end

  it 'checks every request, not only the JSON ones', :aggregate_failures do
    callbacks = ApplicationController._process_action_callbacks
                                     .select { |callback| callback.filter == :verify_authenticity_token }

    expect(callbacks.size).to eq(1)
    expect(callbacks.first.instance_variable_get(:@if)).to be_empty
    expect(ApplicationController.forgery_protection_strategy)
      .to eq(ActionController::RequestForgeryProtection::ProtectionMethods::Exception)
  end

  # Without this, an attacker's page can log a victim into an account the
  # attacker controls, and everything the victim then files lands in it.
  it 'rejects a login posted without a token' do
    expect do
      post user_session_path, params: { user: { login: user.name_abbreviation, password: password } }
    end.to raise_error(ActionController::InvalidAuthenticityToken)
  end

  it 'rejects a logout sent without a token' do
    sign_in_without_protection

    expect { delete destroy_user_session_path }.to raise_error(ActionController::InvalidAuthenticityToken)
  end

  # Browsers post these with no token, so the controller skips verification.
  it 'leaves the CSP violation report endpoint open' do
    expect do
      post '/csp-violation-report', params: '{}', headers: { 'CONTENT_TYPE' => 'application/json' }
    end.not_to raise_error
  end
end
