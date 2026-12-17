# frozen_string_literal: true

module CalInvite
  class Component
    # Validate component structure, mandatory fields and common conflicts.
    def validate!
      validate_tree!(false)
    end

    protected

    def validate_tree!(allow_local_cutoff)
      REQUIRED.fetch(name).each do |key|
        raise ValidationError, "Missing #{key} in #{name}" if values(key).first.to_s.strip.empty?
      end
      validate_properties!
      @children.each { |child| child.validate_tree!(allow_local_cutoff) }
      if %w[STANDARD DAYLIGHT].include?(name)
        [dtstart, *rdate].each do |item|
          unless !item.ical_params["tzid"] && item.entries.all? { |date| date.is_a?(DateTime) }
            raise ValidationError, "Expected local timezone transition"
          end
        end
        raise ValidationError, "Multiple timezone rules" if rrule.size > 1
      end
      if %w[VEVENT VTODO VJOURNAL STANDARD DAYLIGHT].include?(name)
        floating = STATUSES.key?(name) && dtstart&.value.is_a?(DateTime) && !dtstart.ical_params["tzid"]
        rrule.each do |rule|
          # Thunderbird exports some historical observance cutoffs in local time.
          local_cutoff = allow_local_cutoff && %w[STANDARD DAYLIGHT].include?(name) &&
                         rule.parts["UNTIL"]&.match?(/\A\d{8}T\d{6}\z/)
          Recurrence.normalize(rule.raw, dtstart&.value.instance_of?(Date), floating: floating || local_cutoff)
        end
      end
      if name == "VCALENDAR"
        raise ValidationError, "Invalid calendar" if version.to_s != "2.0" || @children.empty?
        identities = (events + todos + journals + freebusys).map { |item| [item.uid.to_s, item.recurrence_id&.raw] }
        raise ValidationError, "Duplicate event" unless identities.uniq.size == identities.size
        zones = timezones.map { |zone| zone.tzid.to_s }
        raise ValidationError, "Duplicate timezone" unless zones.uniq.size == zones.size
        if !ip_method && events.any? { |item| !item.dtstart }
          raise ValidationError, "Missing DTSTART"
        end
      elsif name == "VTIMEZONE"
        raise ValidationError, "Missing timezone observance" if @children.empty?
      elsif name == "VALARM"
        validate_alarm!
      elsif STATUSES.key?(name)
        validate_entry!
      end
      self
    end

    private

    STATUSES = {
      "VEVENT" => %w[TENTATIVE CONFIRMED CANCELLED],
      "VTODO" => %w[NEEDS-ACTION COMPLETED IN-PROCESS CANCELLED],
      "VJOURNAL" => %w[DRAFT FINAL CANCELLED]
    }.freeze
    PARAMETER_PROPERTIES = {
      "tzid" => %w[DTSTART DTEND DUE RECURRENCE-ID EXDATE RDATE],
      "sent-by" => %w[ATTENDEE ORGANIZER], "cn" => %w[ATTENDEE ORGANIZER],
      "dir" => %w[ATTENDEE ORGANIZER], "fbtype" => %w[FREEBUSY],
      "related" => %w[TRIGGER], "range" => %w[RECURRENCE-ID],
      "reltype" => %w[RELATED-TO]
    }.merge(%w[cutype delegated-to delegated-from member partstat role rsvp].to_h { |key| [key, %w[ATTENDEE]] }).freeze

    def validate_parameters!(key, item)
      params = item.ical_params
      params.each do |parameter, entries|
        properties = PARAMETER_PROPERTIES[parameter]
        next unless properties
        unless properties.include?(key) && entries.none?(&:empty?) &&
               (entries.one? || %w[member delegated-to delegated-from].include?(parameter))
          raise ValidationError, "Invalid #{parameter} parameter on #{key}"
        end
        case parameter
        when "dir", "sent-by", "member", "delegated-to", "delegated-from"
          entries.each { |entry| Value::Link.new(entry) }
        when "rsvp"
          raise ValidationError, "Invalid RSVP" unless %w[TRUE FALSE].include?(entries.first.upcase)
        when "range"
          raise ValidationError, "Invalid recurrence range" unless entries.first.casecmp?("THISANDFUTURE")
        when "related"
          raise ValidationError, "Invalid trigger relation" unless %w[START END].include?(entries.first.upcase)
        end
      end
      encoding = params["encoding"]
      if encoding && encoding.map(&:upcase) != ["8BIT"] && params["value"]&.first&.upcase != "BINARY"
        raise ValidationError, "Unexpected encoding"
      end
      if %w[IMAGE CONFERENCE REFRESH-INTERVAL].include?(key) && !params["value"]
        raise ValidationError, "Missing VALUE on #{key}"
      end
    end

    def validate_alarm!
      raise ValidationError, "Incomplete alarm repeat" if !!duration != !!repeat || (repeat && repeat.to_i.zero?)
      if trigger.ical_params["value"]&.first&.casecmp?("DATE-TIME")
        raise ValidationError, "Expected UTC trigger" unless trigger.raw.end_with?("Z") && !trigger.ical_params["related"]
      elsif !trigger.value.is_a?(Value::Duration)
        raise ValidationError, "Invalid trigger duration"
      end
      if attach.any? { |file| !file.value.is_a?(Value::Link) && file.ical_params["value"]&.first&.upcase != "BINARY" }
        raise ValidationError, "Expected an absolute alarm attachment URI"
      end
      case action.to_s.upcase
      when "DISPLAY"
        raise ValidationError, "Invalid display alarm" if !description || summary || attendee.any? || attach.any?
      when "AUDIO"
        raise ValidationError, "Invalid audio alarm" if description || summary || attendee.any? || attach.size > 1
      when "EMAIL"
        raise ValidationError, "Incomplete email alarm" unless description && summary && attendee.any?
      else
        raise ValidationError, "Unsupported alarm action" unless action.to_s.match?(/\AX-[A-Z0-9-]+\z/i)
      end
    end

    def validate_dates!
      %w[DTSTAMP CREATED LAST-MODIFIED COMPLETED ACKNOWLEDGED].each do |key|
        item = values(key).first
        raise ValidationError, "#{key} must be UTC" if item && !item.raw.end_with?("Z")
      end
      (DATES + %w[EXDATE RDATE]).each do |key|
        values(key).each do |item|
          type = item.ical_params["value"]&.first&.upcase || "DATE-TIME"
          if key == "RDATE" && item.raw.match?(/(?:\A|,)\d{8}Z(?:,|\z)/)
            raise ValidationError, "Unexpected UTC suffix on RDATE date"
          end
          item.entries.each do |date|
            expected = case date
                       when DateTime, Time then "DATE-TIME"
                       when Date then "DATE"
                       when Value::Period then "PERIOD"
                       end
            raise ValidationError, "Invalid #{key} type" unless type == expected
            if item.ical_params["tzid"] && (type == "DATE" || date.is_a?(Time))
              raise ValidationError, "Invalid TZID"
            end
            if dtstart && %w[RECURRENCE-ID EXDATE RDATE DTEND DUE].include?(key) &&
               dtstart.value.instance_of?(Date) != (type == "DATE")
              raise ValidationError, "Mismatched event dates"
            end
          end
        end
      end
      if dtstart && (finish = dtend || due) && dtstart.ical_params["tzid"] == finish.ical_params["tzid"] &&
         dtstart.value.class == finish.value.class && dtstart.value >= finish.value
        raise ValidationError, "End must follow start"
      end
      if duration && dtstart&.value.instance_of?(Date) && duration.raw.include?("T")
        raise ValidationError, "All-day duration requires days or weeks"
      end
      if name == "VFREEBUSY" && [dtstart, dtend].compact.any? { |date| !date.value.is_a?(Time) }
        raise ValidationError, "Free/busy boundaries require UTC"
      end
    end

    def validate_entry!
      if status && !STATUSES.fetch(name).include?(status.to_s.upcase)
        raise ValidationError, "Invalid #{name} status"
      end
      if transp && !%w[TRANSPARENT OPAQUE].include?(transp.to_s.upcase)
        raise ValidationError, "Invalid transparency"
      end
      Validation.coordinates(geo.raw.split(";", -1)) if geo
      raise ValidationError, "Invalid duration combination" if duration && (dtend || due || !dtstart)
      raise ValidationError, "Recurrence requires DTSTART" if !dtstart && (rrule.any? || rdate.any? || exdate.any?)
      alarms.each do |alarm|
        next unless alarm.trigger.value.is_a?(Value::Duration)
        if alarm.trigger.ical_params["related"]&.first&.casecmp?("END")
          raise ValidationError, "End-relative alarm needs end" unless dtend || due || duration
        elsif !dtstart
          raise ValidationError, "Relative alarm needs start"
        end
      end
    end

    def validate_properties!
      @properties.each do |key, items|
        next if key.start_with?("X-")
        raise ValidationError, "Unexpected #{key} in #{name}" unless PROPERTIES.fetch(name).include?(key)
        items.each { |item| validate_parameters!(key, item) }
        repeatable = MULTIPLE.include?(key) || (name == "VCALENDAR" && %w[NAME DESCRIPTION].include?(key)) ||
                     (name == "VJOURNAL" && key == "DESCRIPTION")
        raise ValidationError, "Duplicate #{key}" if !repeatable && items.size > 1
      end
      validate_dates!
      raise ValidationError, "Invalid priority" if priority && priority.to_i > 9
      raise ValidationError, "Invalid percent" if percent_complete && percent_complete.to_i > 100
      [duration, refresh_interval].compact.each do |item|
        raise ValidationError, "Invalid duration" unless item.value.is_a?(Value::Duration) && item.seconds.positive?
      end
      freebusy.each do |periods|
        periods.entries.each do |period|
          raise ValidationError, "Expected UTC period" unless period.period_start.is_a?(Time)
        end
      end
    end
  end
end
