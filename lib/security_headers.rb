# frozen_string_literal: true

# Sets the static security headers on every response.
#
# config.action_dispatch.default_headers only reaches responses built by
# ActionDispatch::Response.create. ActionController::Metal builds its response
# with ActionDispatch::Response.new instead, so the Warden failure app -- the
# redirect an unauthenticated request gets -- would otherwise answer without any
# of these headers. Running as middleware covers those responses too.
class SecurityHeaders
  # X-Frame-Options stays at SAMEORIGIN, not DENY. The structure editor is a
  # same-origin iframe -- config/structure_editors.yml points Ketcher at
  # '/editors/ketcher2/standalone/index.html', rendered by KetcherEditor.js --
  # and this middleware runs above ActionDispatch::Static, so DENY would reach
  # that document too and stop molecule drawing everywhere.
  # X-XSS-Protection is switched off on purpose. The legacy auditor is gone from
  # every current browser and 'mode=block' is an XS-Leak vector, which is why
  # Rails 7 also defaults it to '0'.
  HEADERS = {
    'X-Frame-Options' => 'SAMEORIGIN',
    'X-Content-Type-Options' => 'nosniff',
    'X-XSS-Protection' => '0',
    'X-Download-Options' => 'noopen',
    'X-Permitted-Cross-Domain-Policies' => 'none',
    'Referrer-Policy' => 'strict-origin-when-cross-origin',
  }.freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    status, headers, body = @app.call(env)
    [status, headers.merge(HEADERS), body]
  end
end
