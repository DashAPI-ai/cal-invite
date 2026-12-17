require 'securerandom'
require 'time'
require 'uri'

require 'cal_invite/version'
require 'cal_invite/configuration'
require 'cal_invite/ical_timezone'
require 'cal_invite/validation'
require 'cal_invite/recurrence'
require 'cal_invite/event'
require 'cal_invite/value'
require 'cal_invite/component'
require 'cal_invite/component_validation'
require 'cal_invite/timezone'
require 'cal_invite/components'
require 'cal_invite/parser'
require 'cal_invite/calendar'
require 'cal_invite/providers'

# The main module for the CalInvite gem. This module provides functionality for generating
# calendar invites across different calendar providers.
#
# @example Configure the gem
#   CalInvite.configure do |config|
#     config.timezone = 'America/New_York'
#   end
#
# @example Create and generate a calendar URL
#   event = CalInvite::Event.new(
#     title: "Team Meeting",
#     start_time: Time.now.utc,
#     end_time: Time.now + 3600
#   )
#   google_url = event.generate_calendar_url(:google)
#
module CalInvite
  class Error < StandardError; end

  URL_PROVIDERS = %i[google outlook office365 yahoo].freeze
  ICS_FEATURES = %i[recurrence exceptions attendees roles attachments conference reminders
                    categories sessions status busy visibility geo scheduling duration priority
                    created_at last_modified contact resources comments related_to color image
                    request_status delegation language custom_properties prodid].freeze

  class << self
    # @return [Array<Symbol>] canonical provider names
    def supported_providers
      Providers::SUPPORTED_PROVIDERS
    end

    # @return [Boolean] whether a provider serializes the given feature
    def supports?(provider, feature)
      key = provider.to_s.to_sym
      key = :ics if key == :ics_content
      return false unless supported_providers.include?(key)
      feature = feature.to_s.to_sym
      return true if %i[location url all_day].include?(feature)
      return ICS_FEATURES.include?(feature) if %i[ics ical].include?(key)
      return key == :google if feature == :recurrence
      return key != :yahoo if %i[attendees busy].include?(feature)

      feature == :sessions
    end

    # Returns the current configuration object.
    # @return [CalInvite::Configuration] The current configuration object
    attr_accessor :configuration

    # Configures the CalInvite gem through a block.
    #
    # @yield [config] The configuration object to be modified
    # @yieldparam config [CalInvite::Configuration] The configuration object
    # @return [void]
    #
    # @example
    #   CalInvite.configure do |config|
    #     config.timezone = 'UTC'
    #   end
    def configure
      self.configuration ||= Configuration.new
      yield(configuration)
    end

    # Resets the configuration to default values.
    #
    # @return [void]
    def reset_configuration!
      self.configuration = Configuration.new
    end
  end
end
