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

      allowed = field == "ATTENDEE" ? %i[email name partstat rsvp role cutype] : %i[email name]
      data = options(value, allowed)
      mailbox(data[:email], field)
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
