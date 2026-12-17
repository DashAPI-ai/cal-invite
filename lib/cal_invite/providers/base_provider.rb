# frozen_string_literal: true

module CalInvite
  module Providers
    # Base class for calendar providers that implements common functionality
    # and defines the interface that all providers must implement.
    #
    # @abstract Subclass and override {#generate} to implement a calendar provider
    class BaseProvider
      attr_reader :event, :method

      # Initialize a new calendar provider
      #
      # @param event [CalInvite::Event] The event to generate a calendar URL for
      # @param method [Symbol, String, nil] The iCalendar METHOD (:publish or :request). Only
      #   meaningful to the ics-family providers; URL-based providers ignore it.
      def initialize(event, method: nil)
        @event = event
        @method = method.nil? ? nil : Scheduling.normalize(method)
      end

      # Generate a calendar URL or content for the event.
      # This method must be implemented by all provider subclasses.
      #
      # @abstract
      # @return [String] The generated calendar URL or content
      # @raise [NotImplementedError] if the provider class doesn't implement this method
      def generate
        raise NotImplementedError, "#{self.class} must implement #generate"
      end

      protected

      # URL encode a string for use in calendar URLs
      #
      # @param str [#to_s] The string to encode
      # @return [String] The URL encoded string
      def url_encode(str)
        URI.encode_www_form_component(str.to_s)
      end

      # Format the event description
      # @return [String, nil] The formatted description or nil if no content
      def format_description
        parts = []
        parts << event.description if event.description
        parts << "Notes: #{event.notes}" if event.notes
        parts.join("\n\n")
      end

      # Get just the physical location
      # @return [String, nil] The location or nil if not present
      def format_location
        event.location
      end

      # Get the URL for virtual meetings
      # @return [String, nil] The URL or nil if not present
      def format_url
        event.url || event.conference&.transform_keys(&:to_sym)&.fetch(:url)
      end

      # Format description including URL if present
      # @return [String, nil] The formatted description with URL
      def format_description_with_url
        parts = []
        description = format_description
        parts << description unless description.empty?
        parts << "Virtual Meeting URL: #{format_url}" if format_url
        parts.join("\n\n")
      end

      # Get the list of attendees if showing attendees is enabled
      # @return [Array<String, Hash>] The list of attendees (email strings or
      #   { email:, name:, partstat: } hashes) or empty array if disabled/none present
      def attendees_list
        return [] unless event.show_attendees && event.attendees&.any?
        event.attendees
      end

      # Plain email addresses for all attendees, regardless of whether they were
      # given as strings or { email:, name:, partstat: } hashes.
      # @return [Array<String>]
      def attendee_emails
        attendees_list.map { |attendee| attendee_email(attendee) }
      end

      # @param attendee [String, Hash] An attendee as given in Event#attendees
      # @return [String] The attendee's email address
      def attendee_email(attendee)
        attendee.is_a?(Hash) ? attendee_hash_value(attendee, :email) : attendee.to_s
      end

      # Reads `key` from an attendee hash, trying both symbol and string keys.
      # Unlike `attendee[:key] || attendee["key"]`, this doesn't misread an
      # explicit `false` value (e.g. `rsvp: false`) as "not set".
      #
      # @param attendee [Hash] An attendee hash
      # @param key [Symbol] The key to read
      # @return [Object, nil]
      def attendee_hash_value(attendee, key)
        return nil unless attendee.is_a?(Hash)
        return attendee[key] if attendee.key?(key)

        attendee[key.to_s]
      end

      PARTSTAT_VALUES = {
        accepted: "ACCEPTED",
        declined: "DECLINED",
        tentative: "TENTATIVE",
        needs_action: "NEEDS-ACTION",
        delegated: "DELEGATED"
      }.freeze

      # Formats a full ATTENDEE property line for iCalendar output.
      #
      # @param attendee [String, Hash] An email string, or a hash like
      #   { email:, name:, partstat:, rsvp: } for a display name, specific RSVP
      #   status, and/or an explicit RSVP override. `rsvp:` is rarely needed —
      #   e.g. a "registration confirmed" invite where the recipient is already
      #   `partstat: :accepted` and nothing is actually being requested, so
      #   `rsvp: false` suppresses `RSVP=TRUE` even under `method: :request`.
      # @return [String] The formatted ATTENDEE line
      def attendee_line(attendee)
        email = attendee_email(attendee)
        name = attendee_hash_value(attendee, :name)
        partstat_key = attendee_hash_value(attendee, :partstat)
        rsvp_override = attendee_hash_value(attendee, :rsvp)

        cn = name ? ";CN=#{quoted_param(name)}" : ""
        partstat = PARTSTAT_VALUES[partstat_key&.to_sym] || "NEEDS-ACTION"
        rsvp = method == :request && rsvp_override != false ? ";RSVP=TRUE" : ""
        role = Validation::ROLES.fetch((attendee_hash_value(attendee, :role) || :required).to_sym)
        type = (attendee_hash_value(attendee, :cutype) || :individual).to_s.upcase
        "ATTENDEE;CUTYPE=#{type};ROLE=#{role};PARTSTAT=#{partstat}#{rsvp}#{cn}#{person_params(attendee)}:mailto:#{email}"
      end

      # Format the ORGANIZER property for iCalendar output. Like attendees, the
      # organizer may be a plain email string or an { email:, name: } hash.
      # @return [String, nil] The formatted ORGANIZER line, or nil if no organizer is set
      def organizer_line
        organizer = event.organizer
        return nil unless organizer

        email = attendee_email(organizer)
        return nil if email.nil? || email.empty?

        name = attendee_hash_value(organizer, :name)
        cn = name ? ";CN=#{quoted_param(name)}" : ""
        "ORGANIZER#{cn}#{person_params(organizer)}:mailto:#{email}"
      end

      def person_params(person)
        params = +""
        %i[sent_by delegated_to delegated_from member].each do |key|
          addresses = attendee_hash_value(person, key)
          next unless addresses
          values = Array(addresses).map { |email| quoted_param("mailto:#{email}") }
          params << ";#{key.to_s.upcase.tr('_', '-')}=#{values.join(',')}"
        end
        directory = attendee_hash_value(person, :directory)
        language = attendee_hash_value(person, :language)
        params << ";DIR=#{quoted_param(directory)}" if directory
        params << ";LANGUAGE=#{language}" if language
        params
      end

      # The value for the calendar-level METHOD property. RFC 5545 spells this
      # method "DECLINECOUNTER" (one word) despite `:decline_counter` reading more
      # naturally as a Ruby symbol.
      # @return [String] e.g. "REQUEST", "DECLINECOUNTER"
      def method_value
        Scheduling::METHODS.fetch(method)
      end

      # The STATUS property, driven by the iCalendar METHOD in use.
      # @return [String] "STATUS:CANCELLED" for :cancel, "STATUS:CONFIRMED" otherwise
      def status_line
        method == :cancel ? "STATUS:CANCELLED" : "STATUS:#{(event.status || :confirmed).to_s.upcase}"
      end

      # Converts a time to local wall-clock time for the event's timezone, for use in
      # a `DTSTART;TZID=...`/`DTEND;TZID=...` property. Falls back to the time as given
      # (unconverted) when the timezone isn't a TZInfo-recognized identifier (e.g. 'UTC'
      # or a raw offset string), matching each provider's prior behavior for those cases.
      #
      # @param time [Time] The time to convert (interpreted as UTC)
      # @return [Time] The local wall-clock time
      def local_wall_time(time)
        CalInvite::IcalTimezone.local_time(event.timezone, time) || time
      end


      def geo_line
        return nil unless event.geo

        "GEO:#{Validation.coordinates(event.geo).join(';')}"
      end

      def sequence_line
        "SEQUENCE:#{Validation.integer(event.sequence, 'sequence')}"
      end

      # The TRANSP property, from Event#busy (default true).
      # @return [String] "TRANSP:OPAQUE" (busy) or "TRANSP:TRANSPARENT" (free)
      def transp_line
        event.busy == false ? "TRANSP:TRANSPARENT" : "TRANSP:OPAQUE"
      end

      VISIBILITY_VALUES = %w[PUBLIC PRIVATE CONFIDENTIAL].freeze

      # The CLASS property, from Event#visibility (default :public).
      # @return [String] e.g. "CLASS:PUBLIC"
      # @raise [ArgumentError] if visibility isn't :public, :private, or :confidential
      def class_line
        value = (event.visibility || :public).to_s.upcase
        unless VISIBILITY_VALUES.include?(value)
          raise ArgumentError, "visibility must be one of :public, :private, :confidential (got #{event.visibility.inspect})"
        end

        "CLASS:#{value}"
      end

      # Quotes a parameter value (e.g. CN) and escapes it per RFC 6868, so a display
      # name can't close the quoted string and inject parameters, or break the line.
      #
      # @param value [#to_s] The raw parameter value
      # @return [String] The quoted, escaped value
      def quoted_param(value)
        escaped = value.to_s.gsub(/\^|"|\r\n|[\r\n]/) { |match| { '^' => '^^', '"' => "^'" }.fetch(match, '^n') }
        %("#{escaped}")
      end

      # The RRULE property, from Event#rrule, if set.
      # @return [String, nil] e.g. "RRULE:FREQ=WEEKLY;COUNT=5", or nil if no rrule is set
      def rrule_line
        rule = event.normalized_rule
        "RRULE:#{rule}" if rule
      end

      # Builds display, audio and email alarms from Event#reminders.
      # @return [Array<String>] iCalendar lines, one VALARM block per reminder, or [] if none
      def valarm_lines
        return [] unless event.reminders&.any?

        event.reminders.flat_map do |item|
          data = Validation.alarm(item)
          action = data.fetch(:action, :display).to_s.upcase
          trigger = if data[:at]
                      "TRIGGER;VALUE=DATE-TIME:#{format_timestamp(data[:at])}"
                    else
                      relation = ";RELATED=END" if data[:related_to].to_s == "end"
                      "TRIGGER#{relation}:-PT#{data[:minutes_before].to_i}M"
                    end
          lines = ["BEGIN:VALARM", trigger, "ACTION:#{action}"]
          lines << "DESCRIPTION:#{escape_text(data[:description] || 'Reminder')}" unless action == "AUDIO"
          lines << "SUMMARY:#{escape_text(data[:summary])}" if data[:summary]
          Array(data[:attendees]).each { |email| lines << "ATTENDEE:mailto:#{email}" }
          lines << "ATTACH:#{data[:attachment]}" if data[:attachment]
          if data[:repeat]
            lines << "REPEAT:#{data[:repeat].to_i}" << "DURATION:PT#{data[:interval].to_i}M"
          end
          lines << "UID:#{escape_text(data[:uid])}" if data[:uid]
          lines << "ACKNOWLEDGED:#{format_timestamp(data[:acknowledged])}" if data[:acknowledged]
          lines << "END:VALARM"
        end
      end

      IMPORTANCE_VALUES = { low: ["9", "0"], normal: ["5", "1"], high: ["1", "2"] }.freeze

      # Standard RFC 5545 PRIORITY plus Outlook's non-standard
      # X-MICROSOFT-CDO-IMPORTANCE, from Event#importance (:low/:normal/:high). Safe
      # to always include: RFC 5545 requires unrecognized X- properties be ignored
      # by compliant parsers, so this has no effect outside Outlook.
      # @return [Array<String>] 0, 1, or 2 lines
      def importance_lines
        return ["PRIORITY:#{event.priority.to_i}"] if event.priority
        values = IMPORTANCE_VALUES[event.importance&.to_sym]
        return [] unless values

        priority, importance = values
        ["PRIORITY:#{priority}", "X-MICROSOFT-CDO-IMPORTANCE:#{importance}"]
      end

      # Outlook's non-standard X-MICROSOFT-CDO-BUSYSTATUS, mirroring Event#busy.
      # Included alongside the standard TRANSP property since some Outlook versions
      # honor this one more reliably.
      # @return [String] e.g. "X-MICROSOFT-CDO-BUSYSTATUS:BUSY"
      def busystatus_line
        "X-MICROSOFT-CDO-BUSYSTATUS:#{event.busy == false ? "FREE" : "BUSY"}"
      end

      # Outlook's non-standard X-MICROSOFT-DISALLOW-COUNTER, from Event#allow_counter
      # (default true). Set Event#allow_counter = false to hide Outlook's "Propose
      # New Time" action — the practical lever for "prevent attendee-initiated
      # reschedules" on Outlook specifically; other clients don't expose an
      # equivalent control and ignore this property.
      # @return [String, nil] "X-MICROSOFT-DISALLOW-COUNTER:TRUE", or nil if counters are allowed
      def disallow_counter_line
        return nil if event.allow_counter != false

        "X-MICROSOFT-DISALLOW-COUNTER:TRUE"
      end
    end
  end
end
