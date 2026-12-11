# frozen_string_literal: true

require 'rails_helper'

RSpec.describe DeviseFailureApp do
  # A GET from fetch() -- Accept: */*, a navigational format to Devise -- that
  # trips the session timeout. It goes through Warden::Manager, which rewrites
  # PATH_INFO before calling the failure app, as it does in production.
  def stored_location_after_timeout(path)
    inner = ->(_env) { throw :warden, scope: :user, message: :timeout }
    manager = Warden::Manager.new(inner) do |config|
      config.failure_app = described_class
      config.default_scope = :user
    end
    env = Rack::MockRequest.env_for(path, 'HTTP_ACCEPT' => '*/*')
    env['rack.session'] = {}
    manager.call(env)
    env['rack.session']['user_return_to']
  end

  it 'is the failure app Warden uses' do
    expect(Devise.warden_config.failure_app).to eq(described_class)
  end

  it 'does not remember an API path as the post-login destination' do
    expect(stored_location_after_timeout('/api/v1/public/omniauth_providers.json')).to be_nil
  end

  it 'still remembers a page path' do
    expect(stored_location_after_timeout('/mydb')).to eq('/mydb')
  end
end
