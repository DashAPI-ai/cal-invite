# frozen_string_literal: true

module CalInvite
  # Process-wide defaults for newly created events.
  class Configuration
    attr_reader :timezone
    attr_reader :prodid

    # @param value [String] product identifier for individual and collection exports
    def prodid=(value)
      @prodid = Validation.prodid(value).dup.freeze
    end

    def initialize
      @timezone = 'UTC'
      @prodid = "-//CalInvite//EN"
    end

    # @param timezone [String] UTC or an IANA identifier
    def timezone=(timezone)
      @timezone = timezone.to_s
    end
  end
end
