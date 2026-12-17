# frozen_string_literal: true

module CalInvite
  # Mutable calendar document or nested component. Use set for single values,
  # append for repeated properties, and add for child components.
  class Component
    CHILDREN = {
      "VCALENDAR" => %w[VEVENT VTODO VJOURNAL VFREEBUSY VTIMEZONE],
      "VEVENT" => %w[VALARM], "VTODO" => %w[VALARM],
      "VTIMEZONE" => %w[STANDARD DAYLIGHT]
    }.freeze
    REQUIRED = {
      "VCALENDAR" => %w[VERSION PRODID], "VEVENT" => %w[UID DTSTAMP],
      "VTODO" => %w[UID DTSTAMP], "VJOURNAL" => %w[UID DTSTAMP],
      "VFREEBUSY" => %w[UID DTSTAMP], "VTIMEZONE" => %w[TZID],
      "STANDARD" => %w[DTSTART TZOFFSETFROM TZOFFSETTO],
      "DAYLIGHT" => %w[DTSTART TZOFFSETFROM TZOFFSETTO], "VALARM" => %w[ACTION TRIGGER]
    }.freeze
    MULTIPLE = %w[ATTENDEE ATTACH CATEGORIES COMMENT CONTACT RESOURCES RRULE RDATE EXDATE
                  RELATED-TO REQUEST-STATUS FREEBUSY TZNAME IMAGE CONFERENCE].freeze
    DATES = %w[DTSTART DTEND DTSTAMP CREATED LAST-MODIFIED RECURRENCE-ID COMPLETED DUE ACKNOWLEDGED].freeze
    NUMBERS = %w[SEQUENCE PRIORITY REPEAT PERCENT-COMPLETE].freeze
    TEXT = %w[UID PRODID SUMMARY DESCRIPTION LOCATION COMMENT CONTACT RESOURCES RELATED-TO
              CATEGORIES NAME TZNAME TZID].freeze
    COMMON = %w[UID DTSTAMP ORGANIZER URL ATTENDEE COMMENT CONTACT REQUEST-STATUS DTSTART].freeze
    ENTRY = (COMMON + %w[CLASS CREATED DESCRIPTION LAST-MODIFIED RECURRENCE-ID SEQUENCE STATUS SUMMARY
                         ATTACH CATEGORIES EXDATE RELATED-TO RDATE RRULE COLOR IMAGE]).freeze
    MEETING = (ENTRY + %w[DURATION GEO LOCATION PRIORITY RESOURCES CONFERENCE]).freeze
    OBSERVANCE = %w[DTSTART TZOFFSETFROM TZOFFSETTO RRULE COMMENT RDATE TZNAME].freeze
    PROPERTIES = {
      "VCALENDAR" => %w[PRODID VERSION CALSCALE METHOD NAME DESCRIPTION UID LAST-MODIFIED URL CATEGORIES
                        REFRESH-INTERVAL SOURCE COLOR IMAGE],
      "VEVENT" => MEETING + %w[DTEND TRANSP],
      "VTODO" => MEETING + %w[DUE COMPLETED PERCENT-COMPLETE],
      "VJOURNAL" => ENTRY,
      "VFREEBUSY" => COMMON + %w[FREEBUSY DTEND],
      "VALARM" => %w[ACTION TRIGGER DESCRIPTION SUMMARY REPEAT DURATION ATTENDEE ATTACH UID ACKNOWLEDGED],
      "VTIMEZONE" => %w[TZID LAST-MODIFIED TZURL],
      "STANDARD" => OBSERVANCE, "DAYLIGHT" => OBSERVANCE
    }.freeze

    TYPES = {
      "DURATION" => %w[DURATION], "REFRESH-INTERVAL" => %w[DURATION],
      "TRIGGER" => %w[DURATION DATE-TIME], "FREEBUSY" => %w[PERIOD],
      "TZOFFSETFROM" => %w[UTC-OFFSET], "TZOFFSETTO" => %w[UTC-OFFSET],
      "RRULE" => %w[RECUR], "ATTACH" => %w[URI BINARY], "IMAGE" => %w[URI BINARY],
      "ATTENDEE" => %w[CAL-ADDRESS], "ORGANIZER" => %w[CAL-ADDRESS],
      "RDATE" => %w[DATE-TIME DATE PERIOD], "EXDATE" => %w[DATE-TIME DATE]
    }.merge(NUMBERS.to_h { |k| [k, %w[INTEGER]] },
            (TEXT + %w[METHOD STATUS ACTION]).to_h { |k| [k, %w[TEXT]] },
            %w[URL SOURCE TZURL CONFERENCE].to_h { |k| [k, %w[URI]] },
            DATES.to_h { |k| [k, %w[DATE-TIME DATE]] }).freeze

    attr_reader :name

    # @param name [String, nil] RFC component name, e.g. VTODO
    # @param attributes [Hash] property names and values
    # @param importing [Boolean] suppress generated defaults on import
    def initialize(name = nil, importing: false, **attributes)
      @name = (name || (self.class == Component ? "VCALENDAR" : self.class::TYPE)).to_s.upcase.freeze
      if self.class != Component && @name != self.class::TYPE
        raise ValidationError, "Conflicting component type"
      end
      raise ValidationError, "Unsupported component" unless REQUIRED.key?(@name)
      @properties = {}
      @children = []
      return if importing

      if %w[VTODO VJOURNAL VFREEBUSY].include?(@name)
        self.uid = SecureRandom.uuid
        self.dtstamp = Time.now.utc
      end
      attributes.each do |field, value|
        key = field.to_s.upcase.tr("_", "-")
        raise ValidationError, "Unknown #{field}" unless PROPERTIES.fetch(@name).include?(key)
        if MULTIPLE.include?(key) && value.is_a?(Array)
          value.each { |entry| append(key, entry) }
        else
          set(key, value)
        end
      end
    end

    { events: "VEVENT", todos: "VTODO", journals: "VJOURNAL", freebusys: "VFREEBUSY",
      timezones: "VTIMEZONE", alarms: "VALARM", standards: "STANDARD", daylights: "DAYLIGHT" }.each do |key, type|
      define_method(key) { @children.select { |child| child.name == type } }
      define_method("has_#{key.to_s.delete_suffix('s')}?") { @children.any? { |child| child.name == type } }
    end

    PROPERTIES.values.flatten.uniq.each do |property|
      key = property.downcase.tr("-", "_")
      key = "ip_#{key}" if %w[method class name].include?(key)
      define_method(key) { MULTIPLE.include?(property) ? values(property) : values(property).first }
      define_method("#{key}=") { |value| set(property, value) }
    end

    def children
      @children.dup
    end

    # @return [Array<Value>] all occurrences of a property
    def values(key)
      @properties.fetch(key.to_s.upcase, []).dup
    end

    # @return [Component] newly attached child
    def add(type, importing: false, **attributes)
      child = if type.is_a?(Component)
                raise ValidationError, "Unexpected attributes" unless attributes.empty?
                type
              else
                token = type.to_s.upcase
                TYPES_BY_NAME.fetch(token, Component).new(token, importing: importing, **attributes)
              end
      raise ValidationError, "Invalid child of #{name}" unless CHILDREN.fetch(name, []).include?(child.name)
      yield child if block_given?
      @children << child
      child
    end

    # Encode binary bytes for a binary ATTACH or IMAGE value.
    def attach_binary(bytes, content_type:, property: "ATTACH")
      unless %w[ATTACH IMAGE].include?(property) && bytes.is_a?(String) && bytes.bytesize <= 750_000 &&
             content_type.is_a?(String) && content_type.match?(%r{\A[\w.+-]+/[\w.+-]+\z})
        raise ValidationError, "Invalid binary attachment"
      end
      append(property, [bytes].pack("m0"), value: "BINARY", encoding: "BASE64", fmttype: content_type)
    end

    # Replace a property. Pass nil to remove it.
    def set(key, value, params = {})
      key = key.to_s.upcase
      if value.nil?
        @properties.delete(key)
      else
        @properties[key] = [build_value(key, value, params)]
      end
      self
    end

    # Add a property without removing its earlier occurrences.
    def append(key, value, params = {})
      key = key.to_s.upcase
      item = build_value(key, value, params)
      (@properties[key] ||= []) << item
      self
    end

    # @return [String] serialized document or component
    def to_ics(strict: true)
      validate! if strict
      Providers::Ics.new(nil).serialize(content_lines)
    end
    alias to_ical to_ics

    # @api private
    def content_lines
      lines = ["BEGIN:#{name}"]
      @properties.each do |key, items|
        items.each do |item|
          params = item.ical_params.map do |param, entries|
            encoded = entries.map do |entry|
              escaped = entry.gsub(/\^|"|\r\n|[\r\n]/) { |c| { "^" => "^^", '"' => "^'" }.fetch(c, "^n") }
              escaped.match?(/[;:,]/) ? %("#{escaped}") : escaped
            end
            ";#{param.upcase}=#{encoded.join(',')}"
          end
          lines << "#{key}#{params.join}:#{item.raw}"
        end
      end
      @children.each { |child| lines.concat(child.content_lines) }
      lines << "END:#{name}"
    end

    private

    def import(key, raw, params)
      (@properties[key] ||= []) << decode(key, raw, params, imported: true)
    end

    def build_value(key, value, params)
      unless key.match?(/\A[A-Z0-9-]+\z/) && !%w[BEGIN END].include?(key)
        raise ValidationError, "Invalid property"
      end
      raise ValidationError, "Invalid parameters" unless params.is_a?(Hash)
      if key == "TRIGGER" && (value.is_a?(Time) || value.is_a?(DateTime)) && params.empty?
        params = { value: "DATE-TIME" }
      end
      if value.is_a?(Value)
        return decode(key, value.raw, params.empty? ? value.ical_params : params)
      end
      if key == "ACTION" && value.is_a?(Symbol)
        value = value.to_s.upcase
      end
      raw = case value
            when Time then value.getutc.strftime("%Y%m%dT%H%M%SZ")
            when DateTime then value.new_offset(0).strftime("%Y%m%dT%H%M%SZ")
            when Date
              params = params.merge("value" => "DATE")
              value.strftime("%Y%m%d")
            else
              explicit = (params[:value] || params["value"]).to_s.upcase
              if explicit == "TEXT" || (explicit.empty? && (TEXT.include?(key) || key.start_with?("X-")))
                Providers::Ics.escape_text(Validation.text(value.to_s, key, multiline: true))
              else
                Validation.text(value.to_s, key).dup
              end
            end
      decode(key, raw, params)
    end

    def decode(key, raw, params, imported: false)
      raise ValidationError, "Invalid parameters" unless params.is_a?(Hash)
      normalized = Hash.new { |hash, key| hash[key.to_s.downcase] unless key == key.to_s.downcase }
      params.each do |param, entries|
        token = param.to_s.downcase
        unless token.match?(/\A[a-z0-9-]+\z/) && !normalized.key?(token) && !Array(entries).empty?
          raise ValidationError, "Invalid parameter"
        end
        normalized[token] = Array(entries).map { |v| Validation.text(v, token, multiline: true).dup.freeze }.freeze
      end
      %w[value tzid].each do |param|
        raise ValidationError, "Multiple #{param} values" if normalized[param] && !normalized[param].one?
      end
      explicit = normalized["value"]&.first&.upcase
      allowed = TYPES[key]
      if explicit && allowed && !allowed.include?(explicit)
        raise ValidationError, "Invalid #{key} value type"
      end
      type = explicit || allowed&.first
      # Preserve legacy alarm data for inspection without treating a local
      # trigger as UTC or resolving an Apple sound name as a network address.
      if imported && name == "VALARM"
        if key == "ATTACH" && type == "URI" && raw.match?(/\A[\w -]{1,128}\z/)
          return Value.new(raw, normalized, raw)
        end
        if key == "TRIGGER" && !explicit && raw.match?(/\A\d{8}T\d{6}Z?\z/)
          return Value.new(raw, normalized, Value.parse_date(raw))
        end
      end
      value = if type == "PERIOD"
                raise ValidationError, "Invalid periods" if raw.empty? || raw.count(",") >= 1000
                periods = raw.split(",", -1).map { |v| Value::Period.new(v).freeze }
                periods.one? ? periods.first : periods
              elsif type == "DURATION"
                Value::Duration.new(raw)
              elsif type == "UTC-OFFSET"
                Value::UtcOffset.new(raw)
              elsif type == "RECUR"
                Value::Rule.new(raw)
              elsif type == "BINARY"
                Value.binary(raw, normalized)
              elsif type == "URI"
                Value::Link.new(raw)
              elsif type == "CAL-ADDRESS"
                Value::Address.new(raw)
              elsif %w[RDATE EXDATE].include?(key) && type != "PERIOD"
                raise ValidationError, "Too many dates" if raw.count(",") >= 1000
                dates = raw.split(",", -1).map do |date|
                  # Older Google birthday exports append Z to bare RDATE dates.
                  date = date.delete_suffix("Z") if imported && key == "RDATE" && date.match?(/\A\d{8}Z\z/)
                  Value.parse_date(date).freeze
                end
                raise ValidationError, "Expected dates" if dates.empty?
                dates.one? ? dates.first : dates
              elsif DATES.include?(key) || %w[DATE DATE-TIME].include?(type)
                Value.parse_date(raw)
              elsif NUMBERS.include?(key)
                Validation.integer(raw, key)
              elsif type == "BOOLEAN"
                raise ValidationError, "Invalid boolean" unless %w[TRUE FALSE].include?(raw.upcase)
                raw.casecmp?("TRUE")
              elsif type == "INTEGER"
                raise ValidationError, "Invalid integer" unless raw.match?(/\A[+-]?\d{1,10}\z/) && raw.to_i.between?(-2_147_483_648, 2_147_483_647)
                raw.to_i
              elsif type == "FLOAT"
                number = Float(raw, exception: false)
                raise ValidationError, "Invalid float" unless number&.finite?
                number
              elsif TEXT.include?(key) || key.start_with?("X-") || type == "TEXT"
                raw.gsub(/\\[nN,;\\]/) { |s| s.match?(/[nN]/) ? "\n" : s[-1] }
              else
                raw
              end
      Value.new(raw, normalized, value)
    end
  end
end
