# frozen_string_literal: true

# Hard upper bound on the `page` parameter of the public repository API.
#
# Deep pagination is expensive -- the offset has to be counted through before a
# single row can be returned -- and it has no legitimate use. In the
# 2026-09-07 incident log 92% of all page values were <= 50 and 98% were <= 200;
# everything above that was a single crawler probing with round numbers and
# powers of two (500, 1000, 2048, 65536, ... up to 200000). Rejecting those in a
# `before` hook costs a string-to-integer conversion instead of a multi-minute
# query.
#
# This is deliberately a Grape `before` hook rather than a `params` validation:
# it applies to every public endpoint at once, including any added later, and it
# runs before Grape coerces or validates anything.
module PaginationGuardHelpers
  extend Grape::API::Helpers

  PUBLIC_API_PREFIX = '/api/v1/public/'

  # Generous by design. The repository UI pages at per_page 10-20, so 1000 pages
  # still covers a complete walk of the largest published collection; the point
  # is only to reject the absurd values cheaply. Tunable without a deploy.
  DEFAULT_MAX_PAGE = 1000

  def self.max_page
    @max_page ||= Integer(ENV.fetch('PUBLIC_API_MAX_PAGE', DEFAULT_MAX_PAGE))
  rescue ArgumentError, TypeError
    @max_page = DEFAULT_MAX_PAGE
  end

  def self.reset!
    @max_page = nil
  end

  # Rejects `page` values above the cap with 400 before any query runs. Only
  # guards the public API; authenticated ELN pagination is untouched.
  def enforce_public_page_cap!
    return unless request.path.start_with?(PUBLIC_API_PREFIX)

    requested = requested_page_param
    return if requested.nil? || requested <= PaginationGuardHelpers.max_page

    error!(
      "page must not exceed #{PaginationGuardHelpers.max_page}",
      400,
    )
  end

  private

  # Reads the raw, un-coerced value. Grape has not validated params yet at
  # `before` time, so anything can be in here; a non-numeric value is left alone
  # for the endpoint's own param validation to report.
  def requested_page_param
    raw = params[:page]
    return if raw.blank? || raw.is_a?(Array) || raw.is_a?(Hash)

    value = raw.to_s.strip
    return unless value.match?(/\A\d+\z/)

    value.to_i
  end
end
