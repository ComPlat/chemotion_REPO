# frozen_string_literal: true

require 'rails_helper'

# Guards config/initializers/rack_attack.rb -- the per-IP throttle added after
# the 2026-09-07 outage, where five concurrent /api/v1/public/reactions requests
# from one crawler consumed the whole 5-thread Puma pool for 299 seconds.
describe 'Public API rate limiting', type: :request do
  # Never safelisted: TEST-NET-3 / TEST-NET-2 are public, routable-looking
  # addresses, unlike the 127.0.0.1 that request specs use by default.
  let(:client_ip) { '203.0.113.10' }
  let(:other_ip) { '198.51.100.20' }
  let(:cheap_public_path) { '/api/v1/public/ping' }
  let(:listing_path) { '/api/v1/public/molecules' }

  def from(ip, path = cheap_public_path, extra = {})
    get path, headers: { 'REMOTE_ADDR' => ip }.merge(extra)
  end

  # Rack::Attack counts into fixed windows derived from `Time.now.to_i`, so a
  # loop that sends `limit + 1` requests is only reliable if it stays inside one
  # window. On a slow runner the loop can straddle a boundary, the counter
  # restarts and the last request comes back 2xx instead of 429 -- which is
  # exactly how this file failed in CI while passing locally. Pin the clock so
  # every example counts into a single window.
  before do
    freeze_time
    Rack::Attack.enabled = true
    Rack::Attack.cache.store.clear
    RackAttackConfig.reset!
  end

  after do
    Rack::Attack.enabled = false
    Rack::Attack.cache.store.clear
    RackAttackConfig.reset!
  end

  describe 'the general public API budget' do
    let(:burst_limit) { Rack::Attack.throttles['public_api/burst'].limit }

    it 'lets a normal page-load fan-out through untouched' do
      10.times { from(client_ip) }

      expect(response).to have_http_status(:no_content)
    end

    it 'answers 429 once the burst limit is exceeded' do
      (burst_limit + 1).times { from(client_ip) }

      expect(response).to have_http_status(:too_many_requests)
    end

    it 'sends a Retry-After header with the 429' do
      (burst_limit + 1).times { from(client_ip) }

      expect(response.headers['Retry-After'].to_i).to be_between(1, 300)
    end

    it 'counts each client separately' do
      (burst_limit + 1).times { from(client_ip) }
      from(other_ip)

      expect(response).to have_http_status(:no_content)
    end
  end

  describe 'the expensive listing endpoints' do
    let(:listing_limit) { Rack::Attack.throttles['public_api/listing/burst'].limit }

    # Rack::Attack sits in front of Grape, so the throttle counts a listing
    # request whatever the endpoint would have answered. Sending an
    # over-the-cap `page` lets these examples exercise the throttle without
    # running the multi-minute listing query itself: the requests inside the
    # budget stop at the page guard with 400, the one over it never gets that
    # far and is refused with 429 by the middleware.
    def listing_request(ip)
      get listing_path, params: { page: PaginationGuardHelpers.max_page + 1 },
                        headers: { 'REMOTE_ADDR' => ip }
    end

    # The 2026-09-07 crawler fired five of these in two seconds. Only the first
    # `listing_limit` may reach the app; the rest must be refused in the
    # middleware so the remaining Puma threads stay free.
    it 'refuses a concurrent burst of deep-pagination hits' do
      (listing_limit + 1).times { listing_request(client_ip) }

      expect(response).to have_http_status(:too_many_requests)
    end

    it 'lets the requests inside the listing budget reach the app' do
      listing_limit.times { listing_request(client_ip) }

      expect(response).to have_http_status(:bad_request)
    end

    it 'counts listing clients separately' do
      (listing_limit + 1).times { listing_request(client_ip) }
      listing_request(other_ip)

      expect(response).to have_http_status(:bad_request)
    end

    it 'is much tighter than the general public budget' do
      expect(listing_limit).to be < Rack::Attack.throttles['public_api/burst'].limit
    end

    it 'does not spend the listing budget on other public endpoints' do
      (listing_limit + 1).times { from(client_ip, cheap_public_path) }

      expect(response).to have_http_status(:no_content)
    end
  end

  describe 'client IP resolution behind nginx' do
    let(:burst_limit) { Rack::Attack.throttles['public_api/burst'].limit }
    let(:proxied) { { 'REMOTE_ADDR' => '10.10.1.1', 'HTTP_X_FORWARDED_FOR' => '198.51.100.77' } }

    # nginx forwards from a 10.0.0.0/8 address, which ActionDispatch::RemoteIp
    # already trusts. The throttle must key on the forwarded client, not on the
    # proxy, otherwise every visitor shares one bucket.
    it 'throttles the forwarded client, not the proxy' do
      (burst_limit + 1).times { get cheap_public_path, headers: proxied }

      expect(response).to have_http_status(:too_many_requests)
    end

    it 'still admits a different client behind the same proxy' do
      (burst_limit + 1).times { get cheap_public_path, headers: proxied }
      get cheap_public_path, headers: proxied.merge('HTTP_X_FORWARDED_FOR' => '198.51.100.78')

      expect(response).to have_http_status(:no_content)
    end

    # A private source address means no real client could be determined -- the
    # request came from the proxy itself, the docker network or the healthcheck.
    # That bucket aggregates many users and must not be throttled.
    it 'never throttles a request that resolves to a private address' do
      (burst_limit + 1).times { from('10.10.1.1') }

      expect(response).to have_http_status(:no_content)
    end
  end

  describe 'scope' do
    let(:burst_limit) { Rack::Attack.throttles['public_api/burst'].limit }

    # Authenticated ELN traffic must never hit these rules.
    it 'leaves non-public API paths alone' do
      (burst_limit + 1).times do
        get '/api/v1/collections/roots', headers: { 'REMOTE_ADDR' => client_ip }
      end

      expect(response).to have_http_status(:unauthorized)
    end

    # Deliberately an unrouted path rather than a real page: every HTML page
    # renders layouts/application, whose stylesheet_link_tag compiles the asset
    # pipeline, and that fails in CI on an unrelated ag-grid sass error.
    # Rack::Attack sits in front of the router, so an unrouted path still passes
    # through the throttle, and `show_exceptions = false` in the test env means
    # reaching the router raises. Every request raising is the proof that none
    # of them was answered with a 429 by the middleware.
    it 'leaves non-API paths alone' do
      (burst_limit + 1).times do
        expect { get '/not-an-eln-route', headers: { 'REMOTE_ADDR' => client_ip } }
          .to raise_error(ActionController::RoutingError)
      end
    end
  end

  describe 'the off switch' do
    let(:burst_limit) { Rack::Attack.throttles['public_api/burst'].limit }

    it 'passes everything through when disabled' do
      Rack::Attack.enabled = false
      (burst_limit + 1).times { from(client_ip) }

      expect(response).to have_http_status(:no_content)
    end
  end
end
