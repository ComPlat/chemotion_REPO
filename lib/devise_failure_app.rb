# frozen_string_literal: true

# Devise remembers the URL of an unauthenticated GET so the user can be sent
# back to it after signing in. fetch() calls from the SPA send Accept: */*,
# which Devise counts as a navigational format, so an API call that trips the
# session timeout -- /api/v1/public/omniauth_providers.json on the sign-in page,
# for instance -- became the post-login destination and the user landed on raw
# JSON. Nobody navigates to /api/ in a browser tab; never remember those paths.
# Warden rewrites PATH_INFO to /unauthenticated before calling this app, so the
# original path is only in attempted_path.
class DeviseFailureApp < Devise::FailureApp
  API_PATH_PREFIX = '/api/'

  protected

  def store_location!
    super unless attempted_path.to_s.start_with?(API_PATH_PREFIX)
  end
end
