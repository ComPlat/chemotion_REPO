# frozen_string_literal: true

# Decides whether the session and remember-me cookies may carry the Secure flag.
#
# Rails.env is the wrong test. Serving production over plain HTTP is a supported
# deployment here -- config.force_ssl is commented out in
# config/environments/production.rb and .env.production.example ships
# PUBLIC_URL='http://sld.tld'. A browser silently discards a Secure cookie that
# arrives from an insecure origin, so on such an instance the login would appear
# to succeed and then bounce back to the sign-in page forever, with nothing in
# the logs. Follow the scheme the deployment actually serves instead.
#
# Set SECURE_COOKIES=true to force the flag on behind a TLS-terminating proxy
# that leaves PUBLIC_URL http, or SECURE_COOKIES=false to force it off.
module SecureCookies
  TRUTHY = %w[true t yes y on 1].freeze
  FALSY = %w[false f no n off 0].freeze

  class << self
    def enabled?
      case ENV.fetch('SECURE_COOKIES', nil).to_s.strip.downcase
      when *TRUTHY then true
      when *FALSY then false
      else detected?
      end
    end

    private

    # An unrecognised value falls through to detection rather than silently
    # turning the flag off: SECURE_COOKIES=1 used to disable Secure on an HTTPS
    # deployment, which is the downgrade this file exists to prevent.
    def detected?
      Rails.application.config.force_ssl || public_url_https?
    end

    def public_url_https?
      URI.parse(ENV.fetch('PUBLIC_URL', '').to_s).scheme == 'https'
    rescue URI::InvalidURIError
      false
    end
  end
end
