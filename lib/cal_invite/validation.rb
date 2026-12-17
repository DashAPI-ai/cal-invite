# frozen_string_literal: true

module CalInvite
  class ValidationError < ArgumentError; end
  class UnsupportedProviderError < ValidationError; end
  class InvalidTimezoneError < ValidationError; end
  class InvalidRecurrenceError < ValidationError; end
  class InvalidMethodError < ValidationError; end

  module Scheduling
    METHODS = %i[publish request cancel reply counter decline_counter].to_h do |key|
      [key, key.to_s.delete('_').upcase.freeze]
    end.freeze

    def self.normalize(value)
      raise InvalidMethodError, "Invalid calendar method" unless value.to_s.ascii_only? && value.to_s.bytesize <= 15
      key = value.to_s.downcase.to_sym
      return key if METHODS.key?(key)
      return :decline_counter if key == :declinecounter

      raise InvalidMethodError, "Unsupported calendar method"
    end
  end

  module Validation
    module_function

    def text(value, field, multiline: false)
      unless value.is_a?(String) && value.bytesize <= 1_048_576 &&
             (value.ascii_only? || value.encoding == Encoding::UTF_8) && value.valid_encoding? &&
             !value.match?(/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/)
        raise ValidationError, "Invalid #{field} text"
      end
      if !multiline && value.match?(/[\r\n]/)
        raise ValidationError, "#{field} value must not contain line breaks"
      end
      value
    end

    def uid(value)
      raise ValidationError, "Invalid UID" if text(value, "UID").strip.empty? || value.bytesize > 1024
      value
    end

    def url(value)
      uri = URI.parse(text(value, "URL"))
      return value if uri.is_a?(URI::HTTP) && uri.hostname && !uri.userinfo && uri.port.between?(1, 65_535)

      raise ValidationError, "Expected an HTTP(S) URL without credentials"
    rescue URI::Error
      raise ValidationError, "Invalid URL"
    end

    def mailbox(value, field)
      email = text(value, field)
      local, domain = email.split("@", 2)
      unless email.bytesize <= 254 && domain && local.bytesize.between?(1, 64) &&
             local.match?(/\A[a-zA-Z0-9_+'-]+(?:\.[a-zA-Z0-9_+'-]+)*\z/) &&
             domain.split(".", -1).all? { |label| label.match?(/\A[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\z/) } &&
             !domain.empty?
        raise ValidationError, "Invalid #{field} mailbox"
      end
      email
    end

    ROLES = { required: "REQ-PARTICIPANT", optional: "OPT-PARTICIPANT",
              chair: "CHAIR", non_participant: "NON-PARTICIPANT" }.freeze

    def person(value, field)
      return mailbox(value, field) unless value.is_a?(Hash)

      allowed = %i[email name sent_by directory language]
      allowed += %i[partstat rsvp role cutype delegated_to delegated_from member] if field == "ATTENDEE"
      data = options(value, allowed)
      mailbox(data[:email], field)
      mailbox(data[:sent_by], field) if data.key?(:sent_by)
      url(data[:directory]) if data.key?(:directory)
      if data.key?(:language) && !text(data[:language], "language").match?(/\A[a-zA-Z]{1,8}(?:-[a-zA-Z0-9]{1,8})*\z/)
        raise ValidationError, "Invalid language"
      end
      %i[delegated_to delegated_from member].each do |key|
        list(Array(data[key])).each { |address| mailbox(address, field) } if data.key?(key)
      end
      text(data[:name], "CN", multiline: true) if data[:name]
      raise ValidationError, "Invalid RSVP" unless [nil, false, true].include?(data[:rsvp])
      raise ValidationError, "Invalid role" unless ROLES.key?(data.fetch(:role, :required).to_s.to_sym)
      unless %w[individual group resource room unknown].include?(data.fetch(:cutype, :individual).to_s)
        raise ValidationError, "Invalid attendee type"
      end
      unless %w[accepted declined tentative needs_action delegated].include?(data.fetch(:partstat, :needs_action).to_s)
        raise ValidationError, "Invalid participation status"
      end
    end

    def coordinates(geo)
      pair = geo.is_a?(Hash) ? options(geo, %i[lat lng]).values_at(:lat, :lng) : geo
      if pair.is_a?(Array) && pair.size == 2
        lat, lng = pair.map { |n| Float(n, exception: false) }
        return [lat, lng] if lat && lng && lat.between?(-90, 90) && lng.between?(-180, 180)
      end
      raise ValidationError, "Invalid coordinates"
    end

    def integer(value, field)
      unless (value.is_a?(Integer) || value.is_a?(String)) && value.to_s.match?(/\A\d{1,10}\z/) && value.to_i <= 2_147_483_647
        raise ValidationError, "Invalid #{field} integer"
      end
      value.to_i
    end

    def positive(value, field)
      number = integer(value, field)
      raise ValidationError, "#{field} must be positive" if number.zero?
      number
    end

    def timestamp(value)
      raise ValidationError, "Expected timestamp" unless value.is_a?(Time)
      value
    end

    def prodid(value)
      raise ValidationError, "Empty PRODID" if text(value, "PRODID").strip.empty?
      value
    end

    def metadata(data)
      uid(data[:uid]) unless data[:uid].nil?
      text(data[:description], "description", multiline: true) unless data[:description].nil?
      timestamp(data[:last_modified]) unless data[:last_modified].nil?
      %i[url source image].each { |key| url(data[key]) unless data[key].nil? }
      positive(data[:refresh_interval], "refresh interval") unless data[:refresh_interval].nil?
      unless data[:color].nil? || text(data[:color], "color").match?(/\A[a-zA-Z]{1,32}\z/)
        raise ValidationError, "Expected a named color"
      end
      unless data[:categories].nil?
        list(data[:categories]).each { |item| text(item, "category", multiline: true) }
      end
      custom = data[:custom_properties]
      return if custom.nil?
      raise ValidationError, "Invalid extensions" unless custom.is_a?(Hash) && custom.size <= 1000
      custom.each do |key, value|
        unless key.is_a?(String) && key.match?(/\AX-[A-Z0-9-]{1,100}\z/) && !key.start_with?("X-MICROSOFT-", "X-WR-")
          raise ValidationError, "Invalid or reserved X- property"
        end
        text(value, key, multiline: true)
      end
    end

    def list(items)
      raise ValidationError, "Expected 1 to 1000 items" unless items.is_a?(Array) && items.size.between?(1, 1000)
      items
    end

    def alarm(item)
      data = item.is_a?(Hash) ? options(item, %i[action minutes_before at related_to description repeat interval
                                                  summary attendees attachment acknowledged uid]) : { minutes_before: item }
      action = data.fetch(:action, :display).to_s
      raise ValidationError, "Invalid alarm action" unless %w[display audio email].include?(action)
      if data.key?(:at)
        timestamp(data[:at])
        raise ValidationError, "Conflicting alarm triggers" if data.key?(:minutes_before) || data.key?(:related_to)
      else
        integer(data[:minutes_before], "reminder")
        raise ValidationError, "Invalid trigger relation" unless %w[start end].include?(data.fetch(:related_to, :start).to_s)
      end
      if data.key?(:repeat) || data.key?(:interval)
        positive(data[:repeat], "repeat")
        positive(data[:interval], "interval")
      end
      timestamp(data[:acknowledged]) if data.key?(:acknowledged)
      uid(data[:uid]) if data.key?(:uid)
      if action == "email"
        text(data[:summary], "summary", multiline: true)
        list(data[:attendees]).each { |email| mailbox(email, "alarm") }
      elsif data.key?(:summary) || data.key?(:attendees)
        raise ValidationError, "Only email alarms have recipients and a summary"
      end
      if data.key?(:attachment)
        raise ValidationError, "Display alarms cannot attach files" if action == "display"
        url(data[:attachment])
      end
      if data.key?(:description)
        raise ValidationError, "Audio alarm cannot have description" if action == "audio"
        text(data[:description], "alarm", multiline: true)
      end
      data
    end

    def options(value, allowed)
      raise ValidationError, "Expected a hash" unless value.is_a?(Hash)
      result = value.transform_keys { |key| key.to_s.to_sym }
      unknown = result.keys - allowed
      raise ValidationError, "Unknown attribute(s): #{unknown.join(', ')}" unless unknown.empty?
      raise ValidationError, "Duplicate keys" unless result.size == value.size
      result
    end
  end
end
