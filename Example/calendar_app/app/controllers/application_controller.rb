class ApplicationController < ActionController::Base
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  private

  # The demo has one administrator. Fail closed unless explicitly configured.
  def require_demo_admin
    password = ENV["CAL_INVITE_ADMIN_PASSWORD"]
    return head :forbidden if password.blank?

    authenticate_or_request_with_http_basic do |user, supplied|
      user == "admin" && ActiveSupport::SecurityUtils.secure_compare(password, supplied)
    end
  end
end
