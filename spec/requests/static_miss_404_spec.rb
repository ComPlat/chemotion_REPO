# frozen_string_literal: true

require 'rails_helper'

# Guards the test-only catch-all in config/routes.rb.
describe 'Missing static assets', type: :request do
  it 'answers 404 for a missing image instead of raising' do
    get '/images/repo/definitely-not-here.svg'
    expect(response).to have_http_status(:not_found)
  end

  it 'answers 404 for a missing workshop page' do
    get '/workshop/home.md'
    expect(response).to have_http_status(:not_found)
  end

  it 'still serves a file that exists' do
    get '/images/ghs/GHS01.svg'
    expect(response).to have_http_status(:ok)
  end

  it 'still raises for an unknown route that is not a file' do
    expect { get '/definitely/not/a/route' }.to raise_error(ActionController::RoutingError)
  end
end
