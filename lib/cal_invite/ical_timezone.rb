# frozen_string_literal: true

require 'tzinfo'
require 'date'

# lib/cal_invite/ical_timezone.rb
module CalInvite
  # Generates explicit observances using the installed TZInfo database.
  # @api private
  module IcalTimezone
    module_function

    # Whether `tzid` means UTC (case-insensitive 'UTC'), which needs no VTIMEZONE:
    # times are emitted as `Z`-suffixed UTC timestamps instead.
    #
    # @param tzid [String, nil] The timezone identifier
    # @return [Boolean]
    def utc?(tzid)
      tzid.to_s.upcase == 'UTC'
    end

    # Whether `tzid` is usable as an event timezone: UTC or a TZInfo-recognized
    # IANA identifier (e.g. "America/New_York"). Raw offsets like "+01:00" aren't:
    # they have no VTIMEZONE definition.
    #
    # @param tzid [String, nil] The timezone identifier
    # @return [Boolean]
    def valid?(tzid)
      return true if utc?(tzid)
      return false if tzid.nil? || tzid.to_s.strip.empty?

      TZInfo::Timezone.get(tzid.to_s)
      true
    rescue TZInfo::InvalidTimezoneIdentifier
      false
    end

    def local_time(tzid, time)
      TZInfo::Timezone.get(tzid).utc_to_local(time.getutc)
    end

    # Include an initial offset and each actual transition in the covered interval.
    # Open-ended series have a finite ten-year forecast, refreshed on export.
    def vtimezone_lines(tzid, events)
      zone = TZInfo::Timezone.get(tzid)
      times = events.flat_map do |event|
        [event.start_time, event.end_time, event.recurrence_id, *event.exception_dates,
         *event.additional_dates, *event.multi_day_sessions.flat_map { |s| s.values_at(:start_time, :end_time) }].compact
      end
      first = Time.utc(times.min.getutc.year - 1)
      last_year = times.max.getutc.year + 1
      events.each do |event|
        rule = event.normalized_rule
        next unless rule
        limit = rule[/UNTIL=(\d{4})/, 1]
        last_year = [last_year, limit ? limit.to_i + 1 : event.end_time.year + 11].max
      end
      raise ValidationError, "Timezone span exceeds 200 years" if last_year - first.year > 200
      initial = zone.period_for_utc(first)
      lines = ["BEGIN:VTIMEZONE", "TZID:#{tzid}"]
      lines.concat(observance(first, initial, initial))
      zone.transitions_up_to(Time.utc(last_year), first).each do |change|
        lines.concat(observance(change.at.to_time.getutc, change.previous_offset, change.offset))
      end
      lines << "END:VTIMEZONE"
    end

    def observance(time, previous, current)
      kind = current.dst? ? "DAYLIGHT" : "STANDARD"
      wall = time + previous.utc_total_offset
      ["BEGIN:#{kind}", "DTSTART:#{wall.strftime('%Y%m%dT%H%M%S')}",
       "TZOFFSETFROM:#{format_offset(previous.utc_total_offset)}",
       "TZOFFSETTO:#{format_offset(current.utc_total_offset)}",
       "TZNAME:#{current.abbreviation}", "END:#{kind}"]
    end

    def format_offset(seconds)
      hours, remainder = seconds.abs.divmod(3600)
      minutes, secs = remainder.divmod(60)
      format("%s%02d%02d", seconds.negative? ? "-" : "+", hours, minutes) +
        (secs.zero? ? "" : format("%02d", secs))
    end
  end
end
