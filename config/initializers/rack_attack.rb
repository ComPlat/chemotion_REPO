# frozen_string_literal: true

# Per-client-IP rate limiting for the public repository API.
#
# Why this exists
# ---------------
# On 2026-09-07 a crawler walked /api/v1/public/reactions and
# /api/v1/public/molecules with deep pagination. Each listing request took
# minutes. At 07:35:05-07:35:06 it issued five of them concurrently, which is
# exactly the size of the Puma thread pool (config/puma.rb runs 5 threads in a
# single worker), so the process logged nothing at all for the next 299 seconds
# -- including the local 30s `GET /about` healthcheck -- and Docker marked the
# `eln` service unhealthy. Shorter freezes from the same cause happened at
# 05:53:55 (133s) and 09:29:51 (184s).
#
# The slow query itself is fixed elsewhere. This file is the defence in depth:
# no single client may hold more than a fraction of the thread pool, however
# slow an individual request happens to be.
#
# Scope
# -----
# Only /api/v1/public/* is throttled. Authenticated ELN traffic never reaches
# these rules, so a logged-in user cannot be rate limited by this file.
module RackAttackConfig
  # Requests whose resolved client IP falls in one of these ranges are never
  # throttled. A private source address means ActionDispatch::RemoteIp could
  # not determine a real client -- the request came from the reverse proxy, the
  # docker network, or the container itself. In the 2026-09-07 log the
  # proxy's bucket carried 9,021 public API calls from *many* different end
  # users (peaking at 328/min), so throttling it would punish an aggregate of
  # innocent visitors. Traffic that genuinely has no forwarded client IP is
  # nginx's problem, not ours. Also covers the 127.0.0.1 `/about` healthcheck.
  PRIVATE_RANGES = %w[127.0.0.0/8 ::1 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 fc00::/7].freeze

  # Public API paths that are known to be expensive: the paginated listing
  # endpoints the 2026-09-07 crawler used.
  LISTING_PATHS = %r{\A/api/v1/public/(reactions|molecules)(\.\w+)?\z}.freeze

  PUBLIC_API_PREFIX = '/api/v1/public/'

  # Log at most one line per rule per client per window, plus a heartbeat every
  # HEARTBEAT_EVERY further hits, so a determined attacker cannot flood the log
  # with the evidence of being blocked.
  HEARTBEAT_EVERY = 100

  class << self
    # Off switch. Defaults to on everywhere except the test environment, where
    # the suite would otherwise trip over its own fixtures; the throttle specs
    # flip it on explicitly.
    def enabled?
      ENV.fetch('RACK_ATTACK_ENABLED') { Rails.env.test? ? 'false' : 'true' } == 'true'
    end

    # Every limit and window is ENV tunable so the numbers can be relaxed
    # without a deploy.
    def setting(name, default)
      Integer(ENV.fetch(name, default))
    rescue ArgumentError, TypeError
      default
    end

    # Extra IPs/CIDRs to exempt, comma separated, e.g. a partner institution
    # running a bulk harvest. See the note in the throttle section about
    # bulk harvests.
    def allowlisted_ranges
      @allowlisted_ranges ||= ENV.fetch('RACK_ATTACK_ALLOWLIST_IPS', '').split(',').filter_map do |entry|
        IPAddr.new(entry.strip)
      rescue IPAddr::Error
        nil
      end
    end

    def trust_private_ips?
      ENV.fetch('RACK_ATTACK_TRUST_PRIVATE_IPS', 'true') == 'true'
    end

    def safelisted_ranges
      @safelisted_ranges ||= (trust_private_ips? ? PRIVATE_RANGES.map { |r| IPAddr.new(r) } : []) + allowlisted_ranges
    end

    # Drops the memoised ENV-derived ranges. Only needed by specs that change
    # RACK_ATTACK_ALLOWLIST_IPS / RACK_ATTACK_TRUST_PRIVATE_IPS at runtime.
    def reset!
      @allowlisted_ranges = nil
      @safelisted_ranges = nil
    end

    def safelisted?(ip)
      return false if ip.blank?

      address = IPAddr.new(ip)
      safelisted_ranges.any? { |range| range.include?(address) }
    rescue IPAddr::Error
      false
    end

    # Dedicated file, in the style of config/initializers/repo_search.rb, so
    # the throttle history survives independently of the noisy container log.
    def logger
      @logger ||= ActiveSupport::Logger.new(Rails.root.join('log', 'rack_attack.log')).tap do |log|
        log.formatter = proc { |severity, time, _progname, msg| "[#{time.utc.iso8601}] #{severity.ljust(5)} #{msg}\n" }
      end
    end

    # Called once per throttled request. `count` is the running total inside the
    # current fixed window, so `count == limit + 1` is the first request over
    # the line and is the only one mirrored into the main Rails log.
    def log_throttle(request)
      data = request.env['rack.attack.match_data'] || {}
      count = data[:count].to_i
      first = count == data[:limit].to_i + 1
      return unless first || (count % HEARTBEAT_EVERY).zero?

      message = throttle_message(request, data, first)
      logger.warn(message)
      Rails.logger.warn("[rack-attack] #{message}") if first
    rescue StandardError => e
      # An unwritable log directory must never turn a 429 into a 500: this is
      # the layer that is supposed to keep the app alive.
      Rails.logger.warn("[rack-attack] could not log throttle: #{e.class}")
    end

    private

    def throttle_message(request, data, first)
      [
        first ? 'event=throttled' : 'event=throttled_still',
        "rule=#{request.env['rack.attack.matched']}",
        "ip=#{data[:discriminator]}",
        "count=#{data[:count]}/#{data[:limit]}",
        "period=#{data[:period]}s",
        "method=#{request.request_method}",
        "path=#{request.path}",
        "query=#{request.query_string.presence || '-'}",
      ].join(' ')
    end
  end
end

# The app sits behind nginx. config.action_dispatch.trusted_proxies is not set,
# so ActionDispatch::RemoteIp uses its built-in trusted set, which already
# contains 10.0.0.0/8 -- where the nginx address lies. That is why the
# production log shows real client IPs rather than the proxy. Rack::Attack is mounted after
# ActionDispatch::RemoteIp in the middleware stack, so reusing Rails' answer
# here keys the throttle on the same IP the logs show. Rack::Request#ip has its
# own, different trusted-proxy list; do not rely on it.
module Rack
  class Attack
    class Request < ::Rack::Request
      def client_ip
        @client_ip ||= ActionDispatch::Request.new(env).remote_ip.to_s
      rescue ActionDispatch::RemoteIp::IpSpoofAttackError
        # A forged X-Forwarded-For should be throttled, not crash the middleware.
        @client_ip = ip.to_s
      end

      def public_api?
        path.start_with?(RackAttackConfig::PUBLIC_API_PREFIX)
      end

      def public_listing?
        RackAttackConfig::LISTING_PATHS.match?(path)
      end
    end
  end
end

Rack::Attack.enabled = RackAttackConfig.enabled?

# Single-process, in-memory counters.
#
# Rack::Attack defaults to Rails.cache. That is the wrong store here twice over:
# development.rb sets :null_store (every throttle would silently never fire) and
# production.rb leaves config.cache_store commented out, so production falls
# back to the on-disk :file_store -- a filesystem round trip on every public
# request. There is no Redis or Memcached in the Gemfile.
#
# Each Puma worker keeps its own counters, so a client's effective allowance is
# somewhere between `limit` (all its requests land on one worker) and
# `limit * WEB_CONCURRENCY` (spread evenly). The thread pool grows by the same
# factor, so the share of the pool one client can hold is unchanged -- see the
# listing burst rule below. The limits are therefore expressed per worker and
# need no adjustment when WEB_CONCURRENCY changes. Making them exact would need a
# store shared across processes, and there is no Redis or Memcached in the
# Gemfile; the file store Rails.cache falls back to cannot increment atomically.
Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new(size: 4.megabytes)

Rack::Attack.safelist('trusted networks') { |req| RackAttackConfig.safelisted?(req.client_ip) }

# General public API budget.
#
# Burst -- 60 requests / 10s. A repository page load fans out 8-10 public API
# calls in the same second; the busiest ordinary clients in the incident log
# peaked at 10-13 req/s and 24 req/10s. 60/10s leaves roughly 5x headroom over a
# single page load while still capping one client at 6 req/s sustained.
Rack::Attack.throttle(
  'public_api/burst',
  limit: RackAttackConfig.setting('RACK_ATTACK_PUBLIC_BURST_LIMIT', 60),
  period: RackAttackConfig.setting('RACK_ATTACK_PUBLIC_BURST_PERIOD', 10),
) { |req| req.client_ip if req.public_api? }

# Sustained -- 600 requests / 5min (2 req/s average). Ordinary clients in the
# log stayed at or below 114 public requests per 5 minutes, the vast majority
# under 20. The 2026-09-07 crawler reached 897 in its worst 5 minutes.
#
# NB two hosts in the same log would also cross this line: one sent 20,167
# POSTs to /api/v1/public/search in an 8.5 minute burst on 2026-09-06 (~2,500
# per minute), the other 2,118. Both are university networks and look
# like a deliberate bulk harvest or load test rather than abuse. If they are
# ours, exempt them with RACK_ATTACK_ALLOWLIST_IPS rather than raising the limit
# for everyone.
Rack::Attack.throttle(
  'public_api/sustained',
  limit: RackAttackConfig.setting('RACK_ATTACK_PUBLIC_LIMIT', 600),
  period: RackAttackConfig.setting('RACK_ATTACK_PUBLIC_PERIOD', 300),
) { |req| req.client_ip if req.public_api? }

# The expensive listing endpoints, much tighter.
#
# Burst -- 3 requests / 10s. This is the rule that would have prevented the
# outage: it caps one client at 3 of any worker's 5 threads on these endpoints,
# so at least 2 of that worker's threads remain for the healthcheck and for real
# users no matter how slow the query is. Of the five concurrent hits at
# 07:35:05, two would have been refused in microseconds and the freeze could not
# have formed.
#
# 3 rather than 2 because 3 is the highest 10s peak any well-behaved client
# reached in the incident log: one client walked the molecules listing 125
# times over 18 hours and touched 3 inside one window. Of 74 client IPs only
# that one and the crawler (18/10s) go above 2. Human paging through the
# repository UI is one click every few seconds, well inside this.
Rack::Attack.throttle(
  'public_api/listing/burst',
  limit: RackAttackConfig.setting('RACK_ATTACK_LISTING_BURST_LIMIT', 3),
  period: RackAttackConfig.setting('RACK_ATTACK_LISTING_BURST_PERIOD', 10),
) { |req| req.client_ip if req.public_listing? }

# Sustained -- 30 listing requests / 5min. The crawler managed 47 in its worst
# 5 minutes; the busiest genuine client managed 15.
Rack::Attack.throttle(
  'public_api/listing/sustained',
  limit: RackAttackConfig.setting('RACK_ATTACK_LISTING_LIMIT', 30),
  period: RackAttackConfig.setting('RACK_ATTACK_LISTING_PERIOD', 300),
) { |req| req.client_ip if req.public_listing? }

Rack::Attack.throttled_responder = lambda do |request|
  match_data = request.env['rack.attack.match_data'] || {}
  period = match_data[:period].to_i
  retry_after = period.positive? ? period - (match_data[:epoch_time].to_i % period) : 60
  body = { error: 'Too many requests', retry_after: retry_after }.to_json

  [429, { 'Content-Type' => 'application/json', 'Retry-After' => retry_after.to_s }, [body]]
end

ActiveSupport::Notifications.subscribe('throttle.rack_attack') do |_name, _start, _finish, _id, payload|
  RackAttackConfig.log_throttle(payload[:request])
end
