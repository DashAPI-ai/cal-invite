# frozen_string_literal: true

require "delegate"

module CalInvite
  # A decoded property, its unfolded wire representation and its parameters.
  class Value < SimpleDelegator
    attr_reader :ical_params, :raw
    alias value __getobj__

    def initialize(raw, params, value)
      @raw = raw.freeze
      @ical_params = params.freeze
      super(value.freeze)
      freeze
    end

    # Individual entries of a list-valued property or a single scalar.
    def entries
      value.is_a?(Array) ? value : [value]
    end

    # Durations retain nominal days separately from exact clock seconds.
    class Duration < String
      attr_reader :days, :clock_seconds
      PATTERN = /\A([+-]?)P(?:(\d{1,10})W|(?=\d|T\d)(?:(\d{1,10})D)?(?:T(?=\d)(?:(\d{1,10})H)?(?:(\d{1,10})M)?(?:(\d{1,10})S)?)?)\z/.freeze

      def initialize(raw)
        super(raw)
        parts = PATTERN.match(raw)
        raise ValidationError, "Invalid duration" unless parts
        sign = parts[1] == "-" ? -1 : 1
        @days = sign * (parts[2].to_i * 7 + parts[3].to_i)
        @clock_seconds = sign * (parts[4].to_i * 3600 + parts[5].to_i * 60 + parts[6].to_i)
      end

      # @return [Integer] elapsed seconds assuming 24-hour days
      def seconds
        days * 86_400 + clock_seconds
      end
    end

    class UtcOffset < String
      attr_reader :seconds

      def initialize(raw)
        super(raw)
        match = /\A([+-])([01]\d|2[0-3])([0-5]\d)([0-5]\d)?\z/.match(raw)
        raise ValidationError, "Invalid UTC offset" unless match
        @seconds = match[2].to_i * 3600 + match[3].to_i * 60 + match[4].to_i
        if match[1] == "-"
          raise ValidationError, "Negative zero offset" if @seconds.zero?
          @seconds = -@seconds
        end
      end
    end

    # A period ends at an explicit date-time or after a positive duration.
    class Period < String
      attr_reader :period_start, :explicit_end, :duration

      def initialize(raw)
        super(raw)
        first, last = raw.split("/", 2)
        raise ValidationError, "Invalid period" unless last && first.include?("T")
        @period_start = Value.parse_date(first).freeze
        if last.start_with?("P", "+P")
          @duration = Duration.new(last).freeze
          raise ValidationError, "Empty period" unless duration.seconds.positive?
        else
          @explicit_end = Value.parse_date(last).freeze
          unless explicit_end.class == period_start.class && explicit_end > period_start
            raise ValidationError, "Invalid period end"
          end
        end
      end
    end

    class Rule < String
      attr_reader :parts

      def initialize(raw)
        super(raw)
        raise InvalidRecurrenceError, "Oversized rule" if raw.bytesize > 8192
        @parts = {}
        raw.upcase.split(";", -1).each do |entry|
          key, field = entry.split("=", 2)
          raise InvalidRecurrenceError, "Invalid rule field" if field.to_s.empty? || @parts.key?(key)
          @parts[key] = field.freeze
        end
        @parts.freeze
      end

      def frequency
        parts["FREQ"]
      end

      def interval
        parts.fetch("INTERVAL", "1").to_i
      end

      def count
        parts["COUNT"]&.to_i
      end
    end

    # Preserve URI spelling on export, including mailto address casing.
    class Link < String
      attr_reader :uri

      def initialize(raw)
        super(raw)
        @uri = URI.parse(raw).freeze
        raise ValidationError, "Expected absolute URI" unless uri.absolute?
      rescue URI::Error
        raise ValidationError, "Invalid URI"
      end
    end

    class Address < Link
      def email
        self[7..] if uri.scheme == "mailto"
      end
    end

    def self.parse_date(raw)
      case raw
      when /\A\d{8}\z/ then Date.strptime(raw, "%Y%m%d")
      when /\A\d{8}T\d{6}Z?\z/
        date = DateTime.strptime(raw, "%Y%m%dT%H%M%S")
        raise ValidationError, "Invalid clock time" unless date.strftime("%Y%m%dT%H%M%S") == raw.delete_suffix("Z")
        raw.end_with?("Z") ? date.to_time.utc : date
      else raise ValidationError, "Invalid calendar date"
      end
    rescue Date::Error
      raise ValidationError, "Invalid calendar date"
    end

    def self.binary(raw, params)
      raise ValidationError, "Expected BASE64 encoding" unless params["encoding"]&.map(&:upcase) == ["BASE64"]
      raw.unpack1("m0")
    rescue ArgumentError
      raise ValidationError, "Invalid BASE64 binary"
    end
  end
end
