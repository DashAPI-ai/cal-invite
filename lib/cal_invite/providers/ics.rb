# frozen_string_literal: true

# lib/cal_invite/providers/ics.rb
module CalInvite
  module Providers
    # Generic ICS provider for generating standard iCalendar (.ics) files.
    # This provider generates ICS files that are compatible with most calendar applications.
    # Supports all-day events, regular events, and multi-day sessions with proper timezone handling.
    #
    # This is the single RFC 5545 generator for the gem: {Ical} and {IcsContent}
    # are subclasses kept for their public names and produce identical output.
    #
    # @example Creating a regular event ICS file
    #   event = CalInvite::Event.new(
    #     title: "Team Meeting",
    #     start_time: Time.now,
    #     end_time: Time.now + 3600,
    #     timezone: 'America/New_York'
    #   )
    #   ics = CalInvite::Providers::Ics.new(event)
    #   ics_content = ics.generate
    #
    # @example Creating an all-day event ICS file
    #   event = CalInvite::Event.new(
    #     title: "Company Holiday",
    #     all_day: true,
    #     start_time: Date.today,
    #     end_time: Date.today + 1
    #   )
    #   ics_content = CalInvite::Providers::Ics.new(event).generate
    #
    # @example Creating a multi-day event ICS file
    #   event = CalInvite::Event.new(
    #     title: "Conference",
    #     multi_day_sessions: [
    #       { start_time: Time.parse("2024-04-01 09:00"), end_time: Time.parse("2024-04-01 17:00") },
    #       { start_time: Time.parse("2024-04-02 09:00"), end_time: Time.parse("2024-04-02 17:00") }
    #     ]
    #   )
    #   ics_content = CalInvite::Providers::Ics.new(event).generate
    class Ics < BaseProvider
      # Generates the complete ICS calendar content with proper calendar properties.
      # Handles all event types: all-day, regular, and multi-day sessions.
      #
      # @param events [Array<Event>] events to serialize
      # @param name [String, nil] optional calendar name
      # @return [String] The complete ICS calendar content in iCalendar format
      # @param prodid [String, nil] product identifier
      # @param metadata [Hash] calendar-level properties
      # @param children [Array<Component>] additional calendar components
      def generate(events: [event], name: event.calendar_name, prodid: event.prodid, metadata: {}, children: [])
        events.each(&:validate!)
        Validation.text(name, "calendar name", multiline: true) if name
        Validation.metadata(metadata)
        prodid = (CalInvite.configuration || Configuration.new).prodid if prodid.nil?
        calendar_lines = [
          "BEGIN:VCALENDAR",
          "VERSION:2.0",
          "PRODID:#{escape_text(Validation.prodid(prodid))}",
          "CALSCALE:GREGORIAN"
        ]
        calendar_lines << "METHOD:#{method_value}" if method

        if name
          calendar_lines << "NAME:#{escape_text(name)}" << "X-WR-CALNAME:#{escape_text(name)}"
        end
        %i[uid description url source].each do |key|
          next unless metadata[key]
          value = %i[url source].include?(key) ? metadata[key] : escape_text(metadata[key])
          calendar_lines << "#{key.to_s.upcase}:#{value}"
        end
        if metadata[:refresh_interval]
          calendar_lines << "REFRESH-INTERVAL;VALUE=DURATION:PT#{metadata[:refresh_interval].to_i}S"
        end
        add_metadata(calendar_lines, metadata)
        events.reject(&:all_day).group_by(&:timezone).each do |zone, grouped|
          calendar_lines.concat(IcalTimezone.vtimezone_lines(zone, grouped)) unless IcalTimezone.utc?(zone)
        end

        identities = {}
        children.each do |child|
          next if child.name == "VTIMEZONE"

          key = [child.uid.to_s, child.recurrence_id&.value]
          raise ValidationError, "Duplicate calendar component" if identities.key?(key)
          identities[key] = true
        end
        remaining_bytes = 16 * 1024 * 1024
        events.each do |item|
          provider = self.class.new(item, method: method)
          provider.components do |uid, lines|
            remaining_bytes -= lines.sum(&:bytesize)
            raise ValidationError, "Calendar exceeds 16 MiB" if remaining_bytes.negative?
            key = [uid, item.recurrence_id]
            raise ValidationError, "Duplicate calendar event" if identities.key?(key)
            identities[key] = true
            calendar_lines.concat(lines)
          end
        end

        children.each { |child| calendar_lines.concat(child.content_lines) }
        calendar_lines << "END:VCALENDAR"
        serialize(calendar_lines)
      end

      # Validate and fold lines for generated and imported documents alike.
      def serialize(calendar_lines)
        raise ValidationError, "Calendar exceeds 16 MiB" if calendar_lines.sum(&:bytesize) > 16 * 1024 * 1024
        ensure_single_line_values!(calendar_lines)
        calendar_lines.map { |line| fold_line(line) }.join("\r\n") + "\r\n"
      end

      protected

      def components
        if method
          raise ValidationError, "Scheduling requires an organizer" unless event.organizer
          raise ValidationError, "Scheduling requires visible attendees" if method != :publish && attendees_list.empty?
          if %i[reply counter decline_counter].include?(method) && attendees_list.size != 1
            raise ValidationError, "Expected one responding attendee"
          end
          if method != :publish && event.status && (event.status.to_s == "cancelled") != (method == :cancel)
            raise ValidationError, "Conflicting method and status"
          end
        end
        if event.all_day
          yield event.uid, generate_all_day_event
        elsif event.multi_day_sessions.any?
          event.multi_day_sessions.each_with_index do |session, index|
            uid = event.session_uid(index)
            yield uid, generate_vevent(session[:start_time], session[:end_time], uid)
          end
        else
          yield event.uid, generate_vevent(event.start_time, event.end_time, event.uid)
        end
      end

      private

      # Maximum content line length in octets, excluding the CRLF (RFC 5545 §3.1).
      MAX_LINE_OCTETS = 75

      # Folds a content line longer than 75 octets into CRLF + single-space
      # continuation lines (RFC 5545 §3.1). Splits only between characters, so a
      # multi-byte UTF-8 character is never cut in half.
      #
      # @param line [String] A single unfolded content line
      # @return [String] The folded line (unchanged if already short enough)
      def fold_line(line)
        return line if line.bytesize <= MAX_LINE_OCTETS

        segments = [+""]
        line.each_char do |char|
          segments << +" " if segments.last.bytesize + char.bytesize > MAX_LINE_OCTETS
          segments.last << char
        end
        segments.join("\r\n")
      end

      # Last line of defense against content-line injection: a CR or LF inside a
      # value would end the line and let the rest of the value be parsed as new
      # properties/components. TEXT values are escaped before reaching here, so
      # this only fires for unescaped values (UID, URL, RRULE, emails, ...).
      #
      # @param lines [Array<String>] The content lines about to be joined
      # @raise [ArgumentError] if any line contains a CR or LF
      # @return [void]
      def ensure_single_line_values!(lines)
        line = lines.find { |l| l.match?(/[\r\n]/) }
        return unless line

        raise ArgumentError, "#{line[/\A[A-Z-]+/]} value must not contain line breaks"
      end

      # Generates an all-day event component (VEVENT) with appropriate formatting.
      # Defaults to today (and a one-day span) when start/end times are omitted.
      #
      # @return [Array<String>] Array of iCalendar format lines for the all-day event
      def generate_all_day_event
        start_date, end_date = event.date_range
        vevent = [
          "BEGIN:VEVENT",
          "UID:#{escape_text(event.uid)}",
          "DTSTAMP:#{format_timestamp(Time.now.utc)}",
          "DTSTART;VALUE=DATE:#{format_date(start_date)}",
          "DTEND;VALUE=DATE:#{format_date(end_date)}",
          "SUMMARY:#{escape_text(event.title)}"
        ]
        add_optional_fields(vevent)
        vevent << "END:VEVENT"
        vevent
      end

      # Generates a regular or multi-day session event component (VEVENT).
      #
      # @param start_time [Time] The event start time
      # @param end_time [Time] The event end time
      # @param uid [String] stable session or event identifier
      # @return [Array<String>] Array of iCalendar format lines for the event
      def generate_vevent(start_time, end_time, uid)
        vevent = [
          "BEGIN:VEVENT",
          "UID:#{escape_text(uid)}",
          "DTSTAMP:#{format_timestamp(Time.now.utc)}",
          date_time_line("DTSTART", start_time),
          event.duration ? "DURATION:PT#{event.duration.to_i}S" : date_time_line("DTEND", end_time),
          "SUMMARY:#{escape_text(event.title)}"
        ]
        add_optional_fields(vevent)
        vevent << "END:VEVENT"
        vevent
      end

      # Adds optional fields to the event component if they exist.
      # Handles description, location, URL, geo, organizer, attendees, recurrence,
      # visibility/busy status, and reminders.
      #
      # @param vevent [Array<String>] The current event lines array
      # @return [void]
      def add_optional_fields(vevent)
        vevent << "DESCRIPTION:#{escape_text(format_description)}" unless format_description.empty?
        add_metadata(vevent, categories: event.categories, last_modified: event.last_modified, image: event.image,
                     color: event.color, custom_properties: event.custom_properties)
        vevent << "CREATED:#{format_timestamp(event.created_at)}" if event.created_at
        vevent << "CONTACT:#{escape_text(event.contact)}" if event.contact
        vevent << "RELATED-TO:#{escape_text(event.related_to)}" if event.related_to
        Array(event.comments).each { |comment| vevent << "COMMENT:#{escape_text(comment)}" }
        if event.resources&.any?
          vevent << "RESOURCES:#{event.resources.map { |v| escape_text(v) }.join(',')}"
        end
        if event.request_status
          details = event.request_status.transform_keys(&:to_sym)
          vevent << "REQUEST-STATUS:#{details[:code]};#{escape_text(details[:description])}"
        end
        Array(event.attachments).each do |attachment|
          item = attachment.transform_keys(&:to_sym)
          type = ";FMTTYPE=#{item[:content_type]}" if item[:content_type]
          vevent << "ATTACH#{type}:#{item.fetch(:url)}"
        end
        if event.conference
          info = event.conference.transform_keys(&:to_sym)
          features = Array(info[:features]).map { |v| v.to_s.upcase }
          params = +"VALUE=URI"
          params << ";FEATURE=#{features.join(',')}" if features.any?
          params << ";LABEL=#{quoted_param(info[:label])}" if info[:label]
          vevent << "CONFERENCE;#{params}:#{info.fetch(:url)}"
        end
        { "EXDATE" => event.exception_dates, "RDATE" => event.additional_dates,
          "RECURRENCE-ID" => [event.recurrence_id].compact }.each do |property, dates|
          Array(dates).each do |date|
            vevent << (event.all_day ? "#{property};VALUE=DATE:#{format_date(date)}" : date_time_line(property, date))
          end
        end

        if location = format_location
          vevent << "LOCATION:#{escape_text(location)}"
        end

        if url = format_url
          # URL is a URI value, not TEXT: RFC 5545 escaping would corrupt it.
          vevent << "URL:#{url}"
        end

        vevent << geo_line if event.geo

        if organizer = organizer_line
          vevent << organizer
        end

        attendees_list.each { |attendee| vevent << attendee_line(attendee) } unless method == :publish

        rule = rrule_line
        vevent << rule if rule
        vevent << sequence_line
        vevent << status_line unless %i[reply counter decline_counter].include?(method)
        vevent << transp_line
        vevent << busystatus_line
        vevent << class_line
        vevent.concat(importance_lines)
        vevent << disallow_counter_line if disallow_counter_line
        vevent.concat(valarm_lines) if method.nil? || %i[publish request].include?(method)
      end

      def add_metadata(lines, data)
        if data[:categories]&.any?
          lines << "CATEGORIES:#{data[:categories].map { |v| escape_text(v) }.join(',')}"
        end
        lines << "LAST-MODIFIED:#{format_timestamp(data[:last_modified])}" if data[:last_modified]
        lines << "IMAGE;VALUE=URI:#{data[:image]}" if data[:image]
        lines << "COLOR:#{data[:color]}" if data[:color]
        data[:custom_properties]&.each { |key, value| lines << "#{key}:#{escape_text(value)}" }
      end

      # Formats a time object as an UTC timestamp in iCalendar format.
      #
      # @param time [Time] The time to format
      # @return [String] The formatted UTC timestamp (YYYYMMDDTHHmmSSZ)
      def format_timestamp(time)
        time.getutc.strftime("%Y%m%dT%H%M%SZ")
      end

      # Formats a time object as a date string in iCalendar format.
      #
      # @param time [Time] The time to format
      # @return [String] The formatted date (YYYYMMDD)
      def format_date(time)
        time.strftime("%Y%m%d")
      end

      # Builds a DTSTART/DTEND line: a `Z`-suffixed UTC timestamp for UTC events,
      # otherwise local wall-clock time referencing the event's VTIMEZONE.
      #
      # @param name [String] The property name ("DTSTART" or "DTEND")
      # @param time [Time] The time to format (UTC)
      # @return [String] The content line
      def date_time_line(name, time)
        if CalInvite::IcalTimezone.utc?(event.timezone)
          "#{name}:#{format_timestamp(time)}"
        else
          "#{name};TZID=#{event.timezone}:#{format_local_timestamp(time)}"
        end
      end

      # Formats a time object as a local timestamp in iCalendar format.
      # Converts from UTC to the event's timezone; times are expected to be in
      # UTC already.
      #
      # @param time [Time] The time to format
      # @return [String] The formatted local time (YYYYMMDDTHHmmSS)
      def format_local_timestamp(time)
        local_wall_time(time).strftime("%Y%m%dT%H%M%S")
      end

      def escape_text(text)
        Ics.escape_text(text)
      end

      # Escapes a TEXT value per RFC 5545 §3.3.11: backslash, semicolon and comma
      # are backslash-escaped, and any line break (CRLF, CR or LF) becomes `\n`.
      #
      # @param text [String, nil] The text to escape
      # @return [String] The escaped text, or empty string if input was nil
      def self.escape_text(text)
        return '' if text.nil?

        text.to_s.gsub(/\r\n|[\r\n\\;,]/) { |match| match.match?(/[\r\n]/) ? '\\n' : "\\#{match}" }
      end
    end
  end
end
