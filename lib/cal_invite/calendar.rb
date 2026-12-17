# frozen_string_literal: true

module CalInvite
  Attachment = Struct.new(:filename, :content_type, :content, :headers)

  # One downloadable calendar containing independent events or recurrence overrides.
  class Calendar
    def initialize(name: nil)
      @name = name
      @events = []
    end

    # @param event [Event] Event to include in this calendar
    # @return [Calendar]
    def add_event(event)
      raise ValidationError, "Expected an Event" unless event.is_a?(Event)
      @events << event
      self
    end

    # @return [String] one VCALENDAR document
    def to_ics
      raise ValidationError, "Calendar is empty" if @events.empty?
      Providers::Ics.new(@events.first).generate(events: @events, name: @name)
    end
  end
end
