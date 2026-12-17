# frozen_string_literal: true

module CalInvite
  # Process-wide defaults for newly created events.
  class Configuration
    attr_reader :timezone

    def initialize
      @timezone = 'UTC'
    end

    # @param timezone [String] UTC or an IANA identifier
    def timezone=(timezone)
      @timezone = timezone.to_s
    end
  end
end
