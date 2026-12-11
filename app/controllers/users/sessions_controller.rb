# frozen_string_literal: true

module Users
  class SessionsController < Devise::SessionsController
    def new
      @username = params[:login]
      @invalid = params[:invalid]
      @expired = params[:expired]
      super
    end

    def create
      requested_user = find_requested_user

      return render_otp_required if otp_required_for_user?(requested_user) &&
                                    requested_user.valid_password?(params[:user][:password])

      super do |resource|
        # custom logic after successful login
        Rails.logger.info("Login success: #{resource.id}")
      end
    end

    # DELETE /resource/sign_out
    def destroy
      # Log the logout attempt for security auditing
      Rails.logger.info("Logout: user #{current_user&.id} from IP #{request.remote_ip}")

      # Sign out the user first (this also clears remember_me tokens),
      # then drop every remaining session entry.
      Devise.sign_out_all_scopes ? sign_out : sign_out(resource_name)
      reset_session

      # Prevent the logged-out response from being cached
      response.headers['Cache-Control'] = 'no-store'

      respond_to do |format|
        format.json { head :no_content }
        format.html { redirect_to after_sign_out_path_for(resource_name) }
        format.all { head :no_content }
      end
    end

    private

    def after_sign_out_path_for(_resource_or_scope)
      # Not welcome_path: config/routes.rb redirects /welcome to /home/welcome
      # and calls that one canonical, so going through it costs a second hop.
      '/home/welcome'
    end

    def otp_required_for_user?(user)
      user&.otp_required_for_login && otp_missing_or_invalid?(user)
    end

    def find_requested_user
      User.where(name_abbreviation: params[:user][:login])
          .or(User.where(email: params[:user][:login]))
          .take
    end

    def otp_missing_or_invalid?(user)
      otp_attempt = params[:user][:otp_attempt]

      # OTP missing
      return true if otp_attempt.blank?

      # OTP invalid
      return true unless user.validate_and_consume_otp!(otp_attempt)

      false
    end

    def render_otp_required(error: nil)
      response = { otp_required: true, otp_wrong: params[:user][:otp_attempt].present? }
      response[:error] = error if error
      render json: response, status: :unauthorized
    end
  end
end
