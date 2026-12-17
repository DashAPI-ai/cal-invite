# frozen_string_literal: true

module CalInvite
  # Shared normalization for Google and iCalendar recurrence rules.
  module Recurrence
    DAYS = %w[MO TU WE TH FR SA SU].freeze
    WEEKDAYS = %w[monday tuesday wednesday thursday friday saturday sunday].zip(DAYS).to_h.freeze
    FREQUENCIES = %w[SECONDLY MINUTELY HOURLY DAILY WEEKLY MONTHLY YEARLY].freeze
    RANGES = { "BYSECOND" => 0..60, "BYMINUTE" => 0..59, "BYHOUR" => 0..23,
               "BYMONTH" => 1..12, "BYMONTHDAY" => -31..31, "BYYEARDAY" => -366..366,
               "BYWEEKNO" => -53..53, "BYSETPOS" => -366..366 }.freeze

    module_function

    def build(options)
      opts = Validation.options(options, %i[frequency days interval count until months month_days positions])
      invalid! if opts.values.any? { |v| v.is_a?(Array) && v.size > 366 }
      days = Array(opts[:days]).map { |day| WEEKDAYS.fetch(day.to_s.downcase, day.to_s.upcase) }
      limit = opts[:until]
      limit = limit.getutc.strftime("%Y%m%dT%H%M%SZ") if limit.is_a?(Time)
      limit = limit.strftime("%Y%m%d") if limit.instance_of?(Date)
      fields = { FREQ: opts[:frequency].to_s.upcase, INTERVAL: opts[:interval],
                 BYDAY: opts.key?(:days) ? days : nil, BYMONTH: opts[:months],
                 BYMONTHDAY: opts[:month_days], BYSETPOS: opts[:positions],
                 COUNT: opts[:count], UNTIL: limit }
      fields.compact.map do |key, value|
        item = Array(value).join(",")
        invalid! if item.match?(/[;=]/)
        "#{key}=#{item}"
      end.join(";")
    end

    def normalize(raw, all_day, floating: false)
      rule = Validation.text(raw, "RRULE").upcase.delete_prefix("RRULE:")
      invalid! unless rule.bytesize.between?(1, 8192)
      fields = {}
      rule.split(";", -1).each do |part|
        key, value = part.split("=", 2)
        invalid! if fields.key?(key) || value.to_s.empty?
        fields[key] = value
      end
      freq = fields["FREQ"]
      invalid! unless FREQUENCIES.include?(freq)
      invalid! if fields["COUNT"] && fields["UNTIL"]
      invalid! if all_day && (%w[SECONDLY MINUTELY HOURLY].include?(freq) || (fields.keys & %w[BYHOUR BYMINUTE BYSECOND]).any?)
      invalid! if fields["BYMONTHDAY"] && freq == "WEEKLY"
      invalid! if fields["BYWEEKNO"] && freq != "YEARLY"
      invalid! if fields["BYYEARDAY"] && %w[DAILY WEEKLY MONTHLY].include?(freq)
      invalid! if fields["BYSETPOS"] && fields.keys.grep(/\ABY/).size == 1

      fields.each do |key, value|
        case key
        when "FREQ" then next
        when "COUNT", "INTERVAL"
          invalid! unless value.match?(/\A\d{1,10}\z/) && value.to_i.between?(1, 2_147_483_647)
        when "UNTIL"
          format = all_day ? "%Y%m%d" : "%Y%m%dT%H%M%SZ"
          format = "%Y%m%dT%H%M%S" if floating
          invalid! unless DateTime.strptime(value, format).strftime(format) == value
        when "WKST"
          invalid! unless DAYS.include?(value)
        when "BYDAY"
          value.split(",", -1).each do |day|
            next if DAYS.include?(day)
            invalid! unless %w[MONTHLY YEARLY].include?(freq) && !fields["BYWEEKNO"] &&
                            day.match?(/\A[+-]?\d{1,2}[A-Z]{2}\z/) && DAYS.include?(day[-2..]) &&
                            day.to_i.abs.between?(1, 53)
          end
        else
          range = RANGES[key]
          value.split(",", -1).each do |item|
            invalid! unless range && item.match?(/\A[+-]?\d{1,3}\z/) && range.cover?(item.to_i)
            invalid! if range.begin.negative? && item.to_i.zero?
          end
        end
      end
      rule
    rescue Date::Error
      invalid!
    end

    def invalid!
      raise InvalidRecurrenceError, "Invalid recurrence rule"
    end
  end
end
