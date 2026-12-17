# frozen_string_literal: true

module CalInvite
  # Embedded VTIMEZONE definitions. Resolve explicit transitions and yearly
  # STANDARD/DAYLIGHT observances without registering a process-wide timezone.
  class Timezone < Component
    TYPE = "VTIMEZONE"
    RULE_FIELDS = %w[FREQ INTERVAL COUNT UNTIL BYMONTH BYDAY BYMONTHDAY BYSETPOS WKST].freeze

    # @param instant [Time] absolute instant
    # @return [Integer] seconds east of UTC
    def offset_at(instant)
      utc = Validation.timestamp(instant).getutc
      changes = transitions(utc.year + 1)
      change = changes.reverse_each.find { |at, _, _| at <= utc }
      change ? change.last : changes.first[1]
    end

    # @return [Time] local time with the applicable numeric offset
    def utc_to_local(instant)
      instant.getlocal(offset_at(instant))
    end

    # RFC 5545 uses the first occurrence of a repeated hour and the offset
    # before a forward jump for a nonexistent hour.
    # @param local [DateTime, Time] wall clock, ignoring its numeric offset
    # @return [Time] UTC instant
    def local_to_utc(local)
      unless local.is_a?(Time) || local.is_a?(DateTime)
        raise ValidationError, "Expected a local date-time"
      end
      wall = Time.utc(local.year, local.month, local.day, local.hour, local.min, local.sec)
      changes = transitions(wall.year + 1)
      change = changes.reverse_each.find { |at, before, after| at + [before, after].max <= wall }
      wall - (change ? change.last : changes.first[1])
    end

    private

    def transitions(last_year)
      validate_tree!(true)
      changes = []
      budget = 10_000
      children.each do |part|
        before = part.tzoffsetfrom.seconds
        after = part.tzoffsetto.seconds
        first = part.dtstart.value
        # Exchange uses 1601-01-01 as a lower bound for annual rules. It
        # can give both observances the same instant outside their BYMONTH.
        months = part.rrule.first&.parts&.fetch("BYMONTH", nil)
        placeholder = first.to_date == Date.new(1601, 1, 1) && months && !months.split(",").map(&:to_i).include?(1)
        dates = part.rdate.flat_map(&:entries)
        dates << first unless placeholder
        budget -= dates.size
        raise InvalidTimezoneError, "Too many transitions" if budget.negative?
        dates.each { |wall| changes << [wall.to_time.utc - before, before, after] }
        part.rrule.each do |rule|
          unless rule.frequency == "YEARLY" && (rule.parts.keys - RULE_FIELDS).empty?
            raise InvalidTimezoneError, "Unsupported timezone recurrence"
          end
          cutoff = rule.parts["UNTIL"] && Value.parse_date(rule.parts["UNTIL"])
          cutoff = cutoff.to_time.utc - before if cutoff.is_a?(DateTime)
          remaining = rule.parts["COUNT"]&.to_i
          remaining -= 1 if remaining && !placeholder
          first.year.step(last_year, rule.interval) do |year|
            break if remaining == 0 || (cutoff && year > cutoff.year + 1)
            budget -= 1
            raise InvalidTimezoneError, "Too many transition years" if budget.negative?
            rule_dates(rule.parts, first, year).each do |date|
              wall = Time.utc(year, date.month, date.day, first.hour, first.min, first.sec)
              next if wall <= first.to_time.utc
              instant = wall - before
              break if remaining == 0 || (cutoff && instant > cutoff)
              changes << [instant, before, after]
              remaining -= 1 if remaining
              budget -= 1
              raise InvalidTimezoneError, "Too many transitions" if budget.negative?
            end
          end
        end
      end
      sorted = changes.uniq.sort_by(&:first)
      raise InvalidTimezoneError, "No timezone transitions" if sorted.empty?
      if sorted.each_cons(2).any? { |a, b| a.first == b.first }
        raise InvalidTimezoneError, "Conflicting timezone transitions"
      end
      sorted
    end

    def rule_dates(parts, first, year)
      months = parts.fetch("BYMONTH", first.month.to_s).split(",").map(&:to_i).uniq
      weekdays = parts["BYDAY"]&.split(",")&.uniq
      month_days = parts["BYMONTHDAY"]&.split(",")&.map(&:to_i)&.uniq
      if !parts["BYMONTH"] && (weekdays || month_days)
        raise InvalidTimezoneError, "Timezone day selectors require BYMONTH"
      end
      dates = months.flat_map do |month|
        last = Date.new(year, month, -1).day
        days = if weekdays
                 weekdays.flat_map do |selector|
                   weekday = Recurrence::DAYS.index(selector[-2..]) + 1
                   start = 1 + (weekday - Date.new(year, month, 1).cwday) % 7
                   matches = start.step(last, 7).to_a
                   ordinal = selector.to_i
                   ordinal.zero? ? matches : [matches[ordinal.positive? ? ordinal - 1 : ordinal]].compact
                 end
               elsif month_days
                 (1..last).to_a
               else
                 [first.day].select { |day| day <= last }
               end
        days &= month_days.map { |d| d.positive? ? d : last + d + 1 } if month_days
        days.map { |day| Date.new(year, month, day) }
      end.uniq.sort
      return dates unless parts["BYSETPOS"]

      parts["BYSETPOS"].split(",").filter_map do |position|
        index = position.to_i
        dates[index.positive? ? index - 1 : index]
      end.uniq.sort
    end
  end
end
