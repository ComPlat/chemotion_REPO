# frozen_string_literal: true

# Be sure to restart your server when you modify this file.

require Rails.root.join('lib/secure_cookies')

# No expire_after: the cookie stays a browser-session cookie, so closing the
# browser on a shared workstation ends the session. Inactivity is enforced
# server-side by Devise :timeoutable (see config/initializers/devise.rb), which
# a client cannot extend by holding the cookie.
Rails.application.config.session_store(
  :cookie_store,
  key: '_chemotion_session',
  httponly: true, # keep the session cookie out of reach of JavaScript
  secure: SecureCookies.enabled?,
  same_site: :lax, # not sent on cross-site subrequests
)
