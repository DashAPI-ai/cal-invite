# frozen_string_literal: true

require "strscan"

module CalInvite
  class ParseError < ValidationError; end

  # Reads raw calendar data, never an email envelope, URL or file path.
  class Parser
    LIMIT = 16 * 1024 * 1024

    def parse(source, strict: false)
      data = source.respond_to?(:read) ? source.read(LIMIT + 1) : source
      raise ParseError, "Expected calendar data up to 16 MiB" unless data.is_a?(String) && data.bytesize <= LIMIT
      # Unfold before decoding. Some mail clients fold inside UTF-8 characters.
      text = data.b.gsub(/\r?\n[ \t]/, "").force_encoding("UTF-8")
      raise ParseError, "Invalid UTF-8" unless text.valid_encoding?
      calendars = []
      stack = []
      # Limit expansion into Ruby objects across the whole input as well as
      # per line. A byte limit alone allows millions of tiny parameter values.
      remaining = 100_000
      text.delete_prefix("\uFEFF").each_line.with_index(1) do |line, number|
        raise ParseError, "Too many calendar lines" if number > 100_000
        line = line.delete_suffix("\n").delete_suffix("\r")
        next if line.empty?
        Validation.text(line, "calendar line")
        scanner = StringScanner.new(line)
        key = scanner.scan(/[a-zA-Z0-9-]+/)&.upcase
        raise ParseError, "Missing property name" unless key
        params = read_params(scanner, key)
        remaining -= params.values.sum(&:size)
        raise ParseError, "Expected colon" unless scanner.scan(/:/)
        raw = scanner.rest
        remaining -= raw.count(",") + 1 if %w[RDATE EXDATE FREEBUSY].include?(key) || params["value"]&.first&.casecmp?("PERIOD")
        raise ParseError, "Too many calendar values" if remaining.negative?
        case key
        when "BEGIN"
          raise ParseError, "Invalid component" unless params.empty?
          if stack.empty?
            raise ParseError, "Expected VCALENDAR" unless raw.casecmp?("VCALENDAR")
            calendars << Component.new
            stack << calendars.last
          else
            stack << stack.last.add(raw, importing: true)
          end
        when "END"
          raise ParseError, "Unmatched END" unless params.empty? && stack.last&.name&.casecmp?(raw)
          stack.pop
        else
          raise ParseError, "Property outside component" if stack.empty?
          stack.last.send(:import, key, raw, params)
        end
      end
      raise ParseError, "Incomplete calendar" if calendars.empty? || !stack.empty?
      calendars.each(&:validate!) if strict
      calendars
    rescue ValidationError => error
      raise ParseError, error.message
    end

    private

    def read_params(scanner, property)
      params = {}
      count = 0
      while scanner.scan(/;/)
        key = scanner.scan(/[a-zA-Z0-9-]+/)&.downcase
        raise ParseError, "Invalid parameter" unless key && !params.key?(key) && scanner.scan(/=/)
        params[key] = []
        loop do
          count += 1
          raise ParseError, "Too many parameter values" if count > 4096
          value = if scanner.scan(/"/)
                    quoted = scanner.scan(/[^"]*/)
                    raise ParseError, "Unclosed quote" unless scanner.scan(/"/)
                    quoted
                  elsif property == "X-APPLE-STRUCTURED-LOCATION" && key == "x-title"
                    # Apple uses backslash escapes in some unquoted map titles.
                    scanner.scan(/(?:\\[;,:]|[^";:,])*/).gsub(/\\([;,:])/, '\1')
                  else
                    scanner.scan(/[^";:,]*/)
                  end
          params[key] << value.gsub(/\^[nN^']/) { |s| { "^^" => "^", "^'" => '"' }.fetch(s, "\n") }
          break unless scanner.scan(/,/)
        end
      end
      params
    end
  end
end
