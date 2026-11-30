module Auth
  # The OAuth connect flow (CON-001 section 1.2). /auth/kit starts it and needs the admin password, so a stranger
  # cannot connect their own Kit account. The callback is the address Kit sends the browser back to: it cannot carry
  # a password, so the single-use state nonce is its only guard. Nothing here ever shows a token, a code or a state.
  class KitController < Admin::BaseController
    skip_before_action :authenticate, only: :callback

    # Put a fresh random state in the session and send the browser to Kit's consent screen.
    def authorize
      return render(:not_configured, status: 503) unless Kit::OAuth.configured?

      state = SecureRandom.urlsafe_base64(32)
      session[:kit_oauth_state] = state
      redirect_to Kit::OAuth.authorize_url(state: state), allow_other_host: true
    end

    def callback
      stored = session.delete(:kit_oauth_state) # single use: gone whether or not it matches
      return render(:expired, status: 422) unless state_matches?(params[:state], stored)
      return render(:refused, status: 422) if params[:error].present? # the owner clicked deny; nothing is echoed
      return render(:expired, status: 422) if params[:code].blank?

      Kit::TokenManager.connect!(code: params[:code].to_s)
      redirect_to admin_path
    rescue Kit::InvalidGrant
      render :refused, status: 422
    rescue Kit::Unavailable, Kit::RateLimited
      render :unavailable, status: 503
    rescue Kit::Error
      render :unavailable, status: 502
    end

    private

    def state_matches?(given, stored)
      return false if given.blank? || stored.blank?

      secure_equal?(given.to_s, stored.to_s)
    end
  end
end
