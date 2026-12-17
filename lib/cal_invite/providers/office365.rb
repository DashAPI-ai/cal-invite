# frozen_string_literal: true

module CalInvite
  module Providers
    # Office 365 uses the Outlook compose fields on a different host.
    class Office365 < Outlook
      private

      def format_time(time)
        url_encode(super)
      end

      def build_url(params)
        "https://outlook.office.com/calendar/deeplink/compose?#{params.map { |k, v| "#{k}=#{v}" }.join('&')}"
      end
    end
  end
end
