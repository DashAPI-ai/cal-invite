# frozen_string_literal: true

module CalInvite
  # Task with an optional start, due date and alarms.
  class Todo < Component
    TYPE = "VTODO"
  end

  # Journal entry with a timestamp and optional date.
  class Journal < Component
    TYPE = "VJOURNAL"
  end

  # Published UTC availability intervals.
  class FreeBusy < Component
    TYPE = "VFREEBUSY"

    # @param start_time [Time] beginning of the period
    # @param end_time [Time] exclusive end
    # @param type [Symbol] busy, free, busy_tentative or busy_unavailable
    # @return [FreeBusy]
    def add_period(start_time, end_time, type: :busy)
      kind = type.to_s.upcase.tr("_", "-")
      raise ValidationError, "Invalid free/busy type" unless %w[FREE BUSY BUSY-TENTATIVE BUSY-UNAVAILABLE].include?(kind)
      period = [start_time, end_time].map { |t| Validation.timestamp(t).getutc.strftime("%Y%m%dT%H%M%SZ") }
      append("FREEBUSY", period.join("/"), fbtype: kind)
    end
  end

  # Alarm for an imported event or task. A Time trigger is absolute.
  class Alarm < Component
    TYPE = "VALARM"
  end

  class Component
    TYPES_BY_NAME = [Todo, Journal, FreeBusy, Alarm, Timezone].to_h { |klass| [klass::TYPE, klass] }.freeze

    # @return [Time] resolve a UTC or timezone-qualified timestamp
    def utc_time(timestamp)
      raise ValidationError, "Expected date-time" unless timestamp.is_a?(Value)
      return timestamp.value if timestamp.value.is_a?(Time)
      id = timestamp.ical_params["tzid"]&.first
      raise InvalidTimezoneError, "Expected a timezone-qualified date-time" unless id && timestamp.value.is_a?(DateTime)
      zone = timezones.find { |item| item.tzid.to_s == id }
      return zone.local_to_utc(timestamp.value) if zone

      TZInfo::Timezone.get(id).local_to_utc(timestamp.value).to_time.utc
    rescue TZInfo::InvalidTimezoneIdentifier, TZInfo::PeriodNotFound, TZInfo::AmbiguousTime => error
      raise InvalidTimezoneError, error.message
    end
  end
end
