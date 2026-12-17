# frozen_string_literal: true

# lib/cal_invite/event.rb
# Represents a calendar event with all its attributes and generation capabilities.
#
# @attr_accessor [String] title The title of the event
# @attr_accessor [Time] start_time The start time of the event (defaults to the earliest multi_day_sessions start)
# @attr_accessor [Time] end_time The end time of the event (defaults to the latest multi_day_sessions end)
# @attr_accessor [String] description The description of the event
# @attr_accessor [String] location The location of the event
# @attr_accessor [String] url The URL associated with the event
# @attr_accessor [Array<String, Hash>] attendees Attendees as email strings, or hashes like
#   { email:, name:, partstat: } for a display name and/or a specific RSVP status
#   (:accepted, :declined, :tentative, :needs_action, :delegated)
# @attr_accessor [String] timezone The timezone for the event
# @attr_accessor [Boolean] show_attendees Whether to include attendees in calendar invites
# @attr_accessor [String] notes Additional notes for the event
# @attr_accessor [Array<Hash>] multi_day_sessions Sessions for multi-day events
# @attr_accessor [Boolean] all_day Whether this is an all-day event
# @attr_accessor [String, Hash] organizer The event organizer: an email string, or e.g. { name: "Jane Doe", email: "jane@example.com" }
# @attr_accessor [String] uid Stable RFC 5545 UID identifying this event across its lifecycle
# @attr_accessor [Integer] sequence RFC 5545 SEQUENCE number; bump on every REQUEST/CANCEL update
# @attr_accessor [Array<Float>, Hash] geo Location coordinates, e.g. [37.4595, -122.1418] or { lat:, lng: }
# @attr_accessor [Array<Integer, Hash>] reminders Minute offsets or alarm options, one VALARM per entry
# @attr_accessor [Boolean] busy Whether this event should show as busy (true) or free (false) on free/busy lookups
# @attr_accessor [Symbol, String] visibility :public, :private, or :confidential
# @attr_accessor [String] rrule A raw RFC 5545 recurrence rule value, e.g. "FREQ=WEEKLY;COUNT=5"
# @attr_accessor [String] calendar_name Calendar-level display name (X-WR-CALNAME)
# @attr_accessor [Symbol, String] importance :low, :normal, or :high — maps to the standard
#   PRIORITY property and, for Outlook specifically, X-MICROSOFT-CDO-IMPORTANCE
# @attr_accessor [Boolean] allow_counter Whether attendees may propose a new time. When set to
#   false, emits X-MICROSOFT-DISALLOW-COUNTER — the one client-specific lever available for
#   this; other clients don't expose an equivalent control
module CalInvite
  class Event
    ATTRIBUTES = %i[title description location url attendees timezone show_attendees notes
                    multi_day_sessions all_day organizer uid sequence geo reminders busy
                    visibility rrule calendar_name importance allow_counter start_date end_date
                    recurrence exception_dates additional_dates recurrence_id conference
                    attachments categories status duration priority created_at last_modified
                    contact resources comments related_to color image request_status custom_properties prodid].freeze
    attr_accessor(*ATTRIBUTES)
    attr_writer :start_time, :end_time

    # The event start. Without an explicit value, a multi-day event spans
    # from its earliest session start, so single-event URL providers (Google,
    # Outlook, Office 365) show the overall range.
    #
    # @return [Time, nil]
    def start_time
      @start_time || multi_day_sessions&.map { |session| session[:start_time] }&.compact&.min
    end

    # The event end. Without an explicit value, a multi-day event ends at its
    # latest session end.
    #
    # @return [Time, nil]
    def end_time
      return @start_time + Validation.positive(duration, "duration") if duration && @start_time.is_a?(Time)
      @end_time || multi_day_sessions&.map { |session| session[:end_time] }&.compact&.max
    end

    # Initializes a new Event instance with the given attributes.
    #
    # @param attributes [Hash] The attributes to initialize the event with
    # @option attributes [String] :title The event title
    # @option attributes [Time] :start_time The event start time. Optional with :multi_day_sessions
    #   (defaults to the earliest session start).
    # @option attributes [Time] :end_time The event end time. Optional with :multi_day_sessions
    #   (defaults to the latest session end).
    # @option attributes [String] :description The event description
    # @option attributes [String] :location The event location
    # @option attributes [String] :url The event URL
    # @option attributes [Array<String>] :attendees The event attendees
    # @option attributes [String] :timezone The event timezone. Defaults to
    #   CalInvite.configuration.timezone ('UTC' unless configured).
    # @option attributes [Boolean] :show_attendees (false) Whether to show attendees
    # @option attributes [String] :notes Additional notes
    # @option attributes [Array<Hash>] :multi_day_sessions Multi-day session details
    # @option attributes [Boolean] :all_day (false) Whether it's an all-day event
    # @option attributes [String, Hash] :organizer The event organizer: an email string, or e.g. { name: "Jane Doe", email: "jane@example.com" }
    # @option attributes [String] :uid A stable identifier for this event. If omitted, a random one
    #   is generated and memoized on this instance. To update or cancel a previously sent invite,
    #   you MUST pass the same :uid used originally — mail/calendar clients match REQUEST/CANCEL
    #   messages to an existing event by UID, not by content.
    # @option attributes [Integer] :sequence (0) RFC 5545 SEQUENCE number. Increment it yourself
    #   each time you re-send a REQUEST or a CANCEL for the same :uid.
    # @option attributes [Array<Float>, Hash] :geo Location coordinates, e.g. [37.4595, -122.1418]
    #   or { lat:, lng: }
    # @option attributes [Array<Integer, Hash>] :reminders Minutes before start or hashes with minutes_before and description
    # @option attributes [Boolean] :busy (true) Whether this event shows as busy on free/busy lookups
    # @option attributes [Symbol, String] :visibility (:public) :public, :private, or :confidential
    # @option attributes [String] :rrule A raw RFC 5545 recurrence rule value, e.g. "FREQ=WEEKLY;COUNT=5"
    # @option attributes [String] :calendar_name Calendar-level display name (X-WR-CALNAME)
    # @option attributes [Symbol, String] :importance :low, :normal, or :high
    # @option attributes [Boolean] :allow_counter (true) false emits X-MICROSOFT-DISALLOW-COUNTER
    #
    # @raise [ArgumentError] If required attributes are missing or invalid, or a key isn't an Event attribute
    # @option attributes [Date] :start_date First day of an all-day event
    # @option attributes [Date] :end_date Exclusive end day
    # @option attributes [Hash] :recurrence Structured alternative to rrule
    # @option attributes [Array<Date, Time>] :exception_dates Omitted occurrences
    # @option attributes [Array<Date, Time>] :additional_dates Extra occurrences
    # @option attributes [Date, Time] :recurrence_id Original occurrence being replaced
    # @option attributes [Hash] :conference Meeting URL, label and features
    # @option attributes [Array<Hash>] :attachments URI attachments
    # @option attributes [Array<String>] :categories Event categories
    # @option attributes [Symbol] :status Confirmed, tentative or cancelled
    # @option attributes [Integer] :duration Seconds instead of end_time
    # @option attributes [Integer] :priority RFC priority from 0 through 9
    # @option attributes [Time] :created_at Creation timestamp
    # @option attributes [Time] :last_modified Revision timestamp
    # @option attributes [String] :contact Event contact
    # @option attributes [Array<String>] :resources Required resources
    # @option attributes [Array<String>] :comments Separate comments
    # @option attributes [String] :related_to Related event UID
    # @option attributes [String] :color CSS color name
    # @option attributes [String] :image HTTP(S) image URL
    # @option attributes [Hash] :request_status Scheduling code and description
    # @option attributes [Hash] :custom_properties X- properties with TEXT values
    # @option attributes [String] :prodid Calendar product ID for individual exports
    def initialize(attributes = {})
      @show_attendees = @all_day = false
      @timezone = CalInvite.configuration&.timezone || 'UTC'
      @multi_day_sessions = []
      @uid = generate_uid
      @sequence = 0
      @busy = @allow_counter = true
      @visibility = :public
      assign_attributes(attributes)
      @start_date = Date.today if all_day && !start_date && !@start_time
      validate!
    end

    # Generates a calendar URL (or, for the ics/ical/ics_content providers, raw
    # iCalendar content) for the specified provider.
    #
    # @param provider [Symbol, String] One of {CalInvite::Providers::SUPPORTED_PROVIDERS}
    #   (`:ics_content` is also accepted as a legacy alias of `:ics`)
    # @param method [Symbol, String, nil] The iCalendar METHOD to use (:publish, :request, :cancel,
    #   :reply, :counter, or :decline_counter). Only honored by the ics-family providers
    #   (ics, ical, ics_content); ignored by URL-based providers.
    #   - :request (with an {#organizer} set) produces an invite that mail clients
    #     (Gmail, Outlook, Apple Mail) recognize and render with Accept/Decline
    #     actions rather than as a plain attachment.
    #   - :cancel produces a cancellation (STATUS:CANCELLED) for a previously sent
    #     :request. Reuse the same {#uid} and bump {#sequence} so clients match it
    #     to the original invite instead of creating a new event.
    #   - :reply carries an attendee's own PARTSTAT back to the organizer.
    #   - :counter carries an attendee's proposed new {#start_time}/{#end_time} back
    #     to the organizer, keeping the original {#uid}/{#sequence}. Client support for
    #     rendering this as an actionable UI is inconsistent — see CONFIGURATION.md's
    #     "Attendee-proposed reschedules (COUNTER)".
    #   - :decline_counter is the organizer rejecting a :counter proposal.
    # @return [String] The generated calendar URL or content
    # @raise [ArgumentError] If required event attributes are missing or the provider is unsupported
    #
    # @example Generate a Google Calendar URL
    #   event.generate_calendar_url(:google)
    #
    # @example Generate an Outlook Calendar URL
    #   event.generate_calendar_url(:outlook)
    #
    # @example Generate an RFC 5545 meeting request for emailing as an invite
    #   event.organizer = { name: "Jane Doe", email: "jane@example.com" }
    #   event.generate_calendar_url(:ics, method: :request)
    #
    # @example Cancel a previously sent invite
    #   event.uid = "the-original-uid@cal-invite"  # must match the original REQUEST
    #   event.sequence = 1                          # incremented from the original
    #   event.generate_calendar_url(:ics, method: :cancel)
    def generate_calendar_url(provider, method: nil)
      validate!
      provider_class_for(provider).new(self, method: method).generate
    end

    # Updates the event attributes with new values.
    #
    # @param new_attributes [Hash] The new attributes to update
    # @return [Event] the updated event
    # @raise [ArgumentError] If a key isn't an Event attribute (nothing is changed), or the updated attributes make the event invalid
    #
    # @example Update event title and time
    #   event.update_attributes(
    #     title: "Updated Meeting",
    #     start_time: Time.now + 3600
    #   )
    def update_attributes(new_attributes)
      candidate = dup
      candidate.send(:assign_attributes, new_attributes)
      candidate.validate!
      assign_attributes(new_attributes)
      self
    end

    # @param method [Symbol, String, nil] Optional scheduling method
    # @return [String] serialized iCalendar content
    def to_ics(method: nil)
      generate_calendar_url(:ics, method: method)
    end

    # @param provider [Symbol, String] web provider
    # @return [String] a single web link
    def calendar_url(provider)
      raise UnsupportedProviderError, "Expected a web provider" unless URL_PROVIDERS.include?(provider.to_s.to_sym)
      raise ValidationError, "Use calendar_urls for multiple Yahoo sessions" if provider.to_s == "yahoo" && multi_day_sessions.size > 1
      generate_calendar_url(provider)
    end

    # @param provider [Symbol, String, nil] single provider for per-session links
    # @param providers [Array<Symbol>] providers included in the hash
    # @return [Hash, Array<String>] links by provider, or one link per session for a named provider
    def calendar_urls(provider = nil, providers: URL_PROVIDERS)
      validate!
      unless provider
        return providers.to_h do |key|
          [key, multi_day_sessions.any? ? calendar_urls(key) : calendar_url(key)]
        end
      end
      return [calendar_url(provider)] if multi_day_sessions.empty?

      multi_day_sessions.map do |session|
        dup.update_attributes(multi_day_sessions: [], start_time: session[:start_time],
                              end_time: session[:end_time]).calendar_url(provider)
      end
    end

    # @param method [Symbol, String, nil] optional scheduling method
    # @param filename [String] attachment name to sanitize
    # @return [Attachment] content and matching MIME metadata
    def calendar_attachment(method: nil, filename: "meeting.ics")
      headers = Providers::IcsDownload.headers(filename, method: method)
      Attachment.new(Providers::IcsDownload.sanitize_filename(filename), headers.fetch("Content-Type"),
                     to_ics(method: method), headers)
    end

    # @return [Array<Date>] start and exclusive end dates
    def date_range
      first = start_date || start_time&.to_date || Date.today
      last = end_date || end_time&.to_date
      [first, last && last != first ? last : first + 1]
    end

    def normalized_rule
      raise InvalidRecurrenceError, "Choose recurrence or rrule" if recurrence && rrule
      raw = recurrence ? Recurrence.build(recurrence) : rrule
      Recurrence.normalize(raw, all_day) if raw
    end

    def session_uid(index)
      multi_day_sessions.fetch(index)[:uid] || "#{uid}-session-#{index + 1}"
    end

    # @return [Array<String>] first validation failure, if any
    def validation_errors
      validate!
      []
    rescue ValidationError => error
      [error.message]
    end

    def valid?
      validation_errors.empty?
    end

    private

    # Generates a stable unique identifier for this event.
    # Format: timestamp-randomhex@cal-invite
    #
    # @return [String] The generated UID
    def generate_uid
      "#{Time.now.to_i}-#{SecureRandom.hex(8)}@cal-invite"
    end

    # Legacy provider symbols that still resolve; `:ics_content` has produced the
    # same output as `:ics` since IcsContent became a subclass of Ics.
    PROVIDER_ALIASES = { ics_content: :ics }.freeze

    # Resolves a provider symbol to its class, accepting only
    # {CalInvite::Providers::SUPPORTED_PROVIDERS} (plus {PROVIDER_ALIASES}).
    #
    # @param provider [Symbol, String] The provider name
    # @return [Class] The provider class
    # @raise [ArgumentError] If the provider isn't supported
    def provider_class_for(provider)
      key = provider.to_s.to_sym
      key = PROVIDER_ALIASES.fetch(key, key)
      unless CalInvite::Providers::SUPPORTED_PROVIDERS.include?(key)
        raise UnsupportedProviderError,
              "Unsupported provider #{provider.inspect}; supported: #{CalInvite::Providers::SUPPORTED_PROVIDERS.join(', ')}"
      end

      CalInvite::Providers.const_get(capitalize_provider(key.to_s), false)
    end

    # Capitalizes each part of the provider name.
    #
    # @param string [String] The provider name to capitalize
    # @return [String] The capitalized provider name
    # @example
    #   capitalize_provider('google_calendar') # => "GoogleCalendar"
    def capitalize_provider(string)
      string.split('_').map(&:capitalize).join
    end

    public

    # @raise [ValidationError] when event fields cannot be serialized safely
    def validate!
      raise ValidationError, "Title is required" unless title.is_a?(String) && !title.empty?
      [title, description, location, calendar_name, notes].compact.each { |v| Validation.text(v, "TEXT", multiline: true) }
      raise ValidationError, "Title is required" if title.strip.empty?
      unless timezone.is_a?(String) && timezone.valid_encoding? && timezone.ascii_only? && IcalTimezone.valid?(timezone)
        raise InvalidTimezoneError, "Unknown timezone #{timezone.inspect}: use UTC or an IANA identifier"
      end
      [all_day, busy, show_attendees, allow_counter].each do |flag|
        raise ValidationError, "Expected boolean" unless [true, false].include?(flag)
      end
      [url, organizer, geo, conference, rrule, recurrence, importance, status].each do |value|
        raise ValidationError, "Expected a value or nil" if value == false
      end
      Validation.uid(uid)
      Validation.url(url) if url
      Validation.integer(sequence, "sequence")
      validate_dates!
      normalized_rule
      validate_options!
      true
    rescue EncodingError, ArgumentError => error
      raise if error.is_a?(ValidationError)
      raise ValidationError, error.message
    end

    private

    def validate_dates!
      raise ValidationError, "Invalid sessions" unless multi_day_sessions.is_a?(Array) && multi_day_sessions.size <= 1000
      unless duration.nil?
        Validation.positive(duration, "duration")
        raise ValidationError, "Duration requires a single timed start without end_time" if all_day || @end_time || multi_day_sessions.any?
      end
      if all_day
        raise ValidationError, "All-day sessions are ambiguous" if multi_day_sessions.any?
        raise ValidationError, "Choose dates or times" if (start_date || end_date) && (@start_time || @end_time)
        [start_date, end_date].compact.each { |d| raise ValidationError, "Expected Date" unless d.instance_of?(Date) }
        [@start_time, @end_time].compact.each { |d| raise ValidationError, "Expected date or time" unless d.respond_to?(:to_date) }
        validate_time_order!(*date_range, "End date")
      else
        raise ValidationError, "Dates require all_day" if start_date || end_date
        ids = multi_day_sessions.each_with_index.map do |session, index|
          label = "Session #{index + 1}"
          unless session.is_a?(Hash) && session[:start_time] && session[:end_time]
            raise ValidationError, "#{label} requires start_time and end_time"
          end
          validate_time_order!(session[:start_time], session[:end_time], "#{label} end_time")
          Validation.uid(session_uid(index))
        end
        raise ValidationError, "Duplicate session UID" if ids.uniq.size != ids.size
        raise ValidationError, "Start time is required for non-all-day events" unless start_time
        raise ValidationError, "End time is required for non-all-day events" unless end_time
        validate_time_order!(start_time, end_time, "End time")
      end
      [exception_dates, additional_dates, [recurrence_id].compact].compact.each do |dates|
        unless dates.is_a?(Array) && dates.size <= 1000 && dates.all? { |d| all_day ? d.instance_of?(Date) : d.is_a?(Time) }
          raise InvalidRecurrenceError, "Occurrence types must match DTSTART"
        end
      end
      raise InvalidRecurrenceError, "Overrides cannot define a series" if recurrence_id && (rrule || recurrence || additional_dates || exception_dates)
    end

    def validate_options!
      Validation.metadata(color: color, image: image, last_modified: last_modified, custom_properties: custom_properties)
      Validation.prodid(prodid) unless prodid.nil?
      Validation.timestamp(created_at) unless created_at.nil?
      Validation.text(contact, "contact", multiline: true) unless contact.nil?
      Validation.uid(related_to) unless related_to.nil?
      unless priority.nil?
        raise ValidationError, "Choose priority or importance" if importance
        raise ValidationError, "Priority exceeds 9" if Validation.integer(priority, "priority") > 9
      end
      unless request_status.nil?
        details = Validation.options(request_status, %i[code description])
        unless Validation.text(details[:code], "status code").match?(/\A\d+\.\d+(?:\.\d+)?\z/)
          raise ValidationError, "Invalid request status"
        end
        Validation.text(details[:description], "request status", multiline: true)
      end
      [attendees, reminders, attachments, categories, resources, comments].compact.each do |items|
        raise ValidationError, "Expected an array of at most 1000 entries" unless items.is_a?(Array) && items.size <= 1000
      end
      [categories, resources, comments].compact.each { |items| items.each { |v| Validation.text(v, "TEXT", multiline: true) } }
      Array(attachments).each do |entry|
        item = Validation.options(entry, %i[url content_type])
        Validation.url(item[:url])
        if item[:content_type] && !item[:content_type].to_s.match?(%r{\A[\w.+-]+/[\w.+-]+\z})
          raise ValidationError, "Invalid attachment type"
        end
      end
      if conference
        details = Validation.options(conference, %i[url label features])
        Validation.url(details[:url])
        Validation.text(details[:label], "label", multiline: true) if details[:label]
        features = Array(details[:features]).map { |v| v.to_s.upcase }
        raise ValidationError, "Invalid conference feature" unless (features - %w[AUDIO VIDEO CHAT FEED MODERATOR PHONE SCREEN]).empty?
      end
      Array(reminders).each { |item| Validation.alarm(item) }
      raise ValidationError, "Invalid status" if status && !%w[confirmed tentative cancelled].include?(status.to_s)
      raise ValidationError, "Invalid visibility" unless %w[public private confidential].include?(visibility.to_s.downcase)
      raise ValidationError, "Invalid importance" if importance && !%w[low normal high].include?(importance.to_s)
      Validation.coordinates(geo) if geo
      Array(attendees).each { |person| Validation.person(person, "ATTENDEE") }
      Validation.person(organizer, "ORGANIZER") if organizer
    end

    def assign_attributes(attributes)
      Validation.options(attributes, ATTRIBUTES + %i[start_time end_time]).each do |key, value|
        if key == :multi_day_sessions && value.is_a?(Array)
          raise ValidationError, "Too many sessions" if value.size > 1000
          value = value.map { |session| Validation.options(session, %i[start_time end_time uid]) }
        end
        public_send("#{key}=", value)
      end
    end

    def validate_time_order!(first, last, label)
      unless all_day || (first.is_a?(Time) && last.is_a?(Time))
        raise ValidationError, "Expected Time values"
      end
      ordered = all_day ? last > first : last.to_i > first.to_i
      raise ValidationError, "#{label} must be after start time" unless ordered
    end
  end
end
