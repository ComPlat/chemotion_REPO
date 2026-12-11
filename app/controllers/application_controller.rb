class ApplicationController < ActionController::Base
  # One call only. A second protect_from_forgery re-registers the same
  # before_action, and ActiveSupport callback chains de-duplicate by filter, so
  # the conditional call replaced this one instead of adding to it: CSRF was
  # checked only when the request format was JSON, and even then the strategy
  # was :null_session, which never raises. Every HTML and */* state-changing
  # request went unprotected, POST /users/sign_in included.
  #
  # The Grape API under /api/v1 is not an ActionController and is unaffected;
  # it authenticates from the session or a JWT.
  protect_from_forgery with: :exception
  before_action :authenticate_user!

  before_action :configure_permitted_parameters, if: :devise_controller?

  # Runs ahead of authenticate_user!, so the headers are also set on responses
  # that halt the filter chain.
  prepend_before_action :set_no_store_headers

  protected

  def configure_permitted_parameters
    devise_parameter_sanitizer.permit(:sign_up, keys: [
      :email, :first_name, :last_name, :name_abbreviation, :provider, :uid,
      affiliations_attributes: [
        :country,
        :organization,
        :department,
        :group
      ],
    ])
    devise_parameter_sanitizer.permit(:sign_in) do |u|
      u.permit(:login, :password, :remember_me)
    end

    devise_parameter_sanitizer.permit(:account_update, keys: [
      :email
    ])
  end

  private

  # A rendered page can hold the signed-in user's data, so it must not survive
  # in the browser cache after logout. Assets and API responses keep their own
  # caching; the static security headers live in config/application.rb.
  def set_no_store_headers
    return unless request.format.html?

    response.headers['Cache-Control'] = 'no-store'
    response.headers['Pragma'] = 'no-cache'
    response.headers['Expires'] = '0'
  end
end
