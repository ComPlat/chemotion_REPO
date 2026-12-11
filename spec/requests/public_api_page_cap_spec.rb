# frozen_string_literal: true

require 'rails_helper'

# Guards the `page` cap installed by PaginationGuardHelpers and wired into the
# shared `before` hook in app/api/api.rb. The 2026-09-07 crawler probed with
# page values up to 200000; every one of those had to be counted through by
# Postgres before a row came back.
describe 'Public API page cap', type: :request do
  let(:max_page) { PaginationGuardHelpers.max_page }
  let(:public_path) { '/api/v1/public/ping' }

  after { PaginationGuardHelpers.reset! }

  it 'rejects an absurd page value with 400' do
    get public_path, params: { page: 200_000 }

    expect(response).to have_http_status(:bad_request)
  end

  it 'names the cap in the error body' do
    get public_path, params: { page: max_page + 1 }

    expect(response.parsed_body['error']).to eq("page must not exceed #{max_page}")
  end

  it 'rejects without running the endpoint' do
    get public_path, params: { page: max_page + 1 }

    expect(response).not_to have_http_status(:no_content)
  end

  it 'allows a page value at the cap' do
    get public_path, params: { page: max_page }

    expect(response).to have_http_status(:no_content)
  end

  it 'allows ordinary pagination' do
    get public_path, params: { page: 3 }

    expect(response).to have_http_status(:no_content)
  end

  it 'ignores a request with no page param' do
    get public_path

    expect(response).to have_http_status(:no_content)
  end

  it 'leaves a non-numeric page to the endpoint own validation' do
    get public_path, params: { page: 'abc' }

    expect(response).to have_http_status(:no_content)
  end

  # Authenticated ELN pagination is untouched: the guard bails out before
  # `authenticate!`, so this is still a plain 401 rather than a 400.
  it 'does not cap non-public API paths' do
    get '/api/v1/collections/roots', params: { page: 200_000 }

    expect(response).to have_http_status(:unauthorized)
  end

  describe 'tuning' do
    before do
      PaginationGuardHelpers.reset!
      allow(ENV).to receive(:fetch).and_call_original
      allow(ENV).to receive(:fetch).with('PUBLIC_API_MAX_PAGE', PaginationGuardHelpers::DEFAULT_MAX_PAGE).and_return(5)
    end

    it 'honours PUBLIC_API_MAX_PAGE' do
      get public_path, params: { page: 6 }

      expect(response).to have_http_status(:bad_request)
    end
  end
end
