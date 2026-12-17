# frozen_string_literal: true

module CalInvite
  Attachment = Struct.new(:filename, :content_type, :content, :headers)
  Reply = Struct.new(:uid, :sequence, :organizer, :attendee, :partstat, :recurrence_id, keyword_init: true)

  # A downloadable calendar containing events, tasks, journals or availability.
  class Calendar
    # @param source [String, IO] decoded iCalendar data
    # @param strict [Boolean] check required properties and component constraints
    # @return [Array<Component>] editable calendars in input order
    def self.parse(source, strict: false)
      Parser.new.parse(source, strict: strict)
    end

    # Read one attendee response. Authenticate the sender and check the stored
    # UID, organizer, attendee and sequence before applying it.
    # @return [Reply]
    def self.parse_reply(source)
      calendars = parse(source, strict: true)
      calendar = calendars.first
      unless calendars.one? && calendar.ip_method.to_s.casecmp?("REPLY") && calendar.events.one?
        raise ParseError, "Expected one REPLY event"
      end
      raise ParseError, "Unexpected reply components" unless calendar.children.all? { |child| %w[VEVENT VTIMEZONE].include?(child.name) }
      item = calendar.events.first
      Validation.uid(item.uid.to_s)
      person = item.attendee.first
      statuses = person&.ical_params&.fetch("partstat", [])
      unless item.attendee.one? && statuses.one? && %w[ACCEPTED DECLINED TENTATIVE DELEGATED].include?(statuses.first.upcase)
        raise ParseError, "Expected one responding attendee and participation status"
      end
      [item.organizer, person].each do |address|
        raise ParseError, "Expected mailto address" unless address.to_s.match?(/\Amailto:/i)
        Validation.mailbox(address.to_s[7..], "reply")
      end
      Reply.new(uid: item.uid.to_s, sequence: item.sequence&.to_i || 0, organizer: item.organizer.to_s[7..],
                attendee: person.to_s[7..], partstat: statuses.first.downcase.to_sym, recurrence_id: item.recurrence_id)
    rescue ValidationError => error
      raise ParseError, error.message
    end

    # @param name [String, nil] display name
    # @param prodid [String, nil] product identifier overriding the global setting
    # @param metadata [Hash] calendar properties including refresh_interval in seconds
    def initialize(name: nil, prodid: nil, **metadata)
      @name = name
      @prodid = prodid
      @metadata = Validation.options(metadata, %i[uid description last_modified url categories color image
                                                   refresh_interval source custom_properties])
      @events = []
      @document = Component.new
    end

    # @param event [Event] Event to include in this calendar
    # @return [Calendar]
    def add_event(event)
      raise ValidationError, "Expected an Event" unless event.is_a?(Event)
      @events << event
      self
    end

    # @param type [String] e.g. VTODO, VJOURNAL, VFREEBUSY or VTIMEZONE
    # @return [Component] editable child
    def add(type, **attributes, &block)
      name = type.is_a?(Component) ? type.name : type.to_s.upcase
      raise ValidationError, "Use add_event for VEVENT" if name == "VEVENT"
      @document.add(type, **attributes, &block)
    end

    # @return [String] one VCALENDAR document
    def to_ics
      children = @document.children
      raise ValidationError, "Calendar is empty" if @events.empty? && children.empty?
      children.each(&:validate!)
      zones = children.select { |item| item.name == "VTIMEZONE" }.map { |item| item.tzid.to_s }
      if zones.uniq.size != zones.size || @events.any? { |item| !item.all_day && zones.include?(item.timezone) }
        raise ValidationError, "Duplicate timezone"
      end
      Providers::Ics.new(@events.first).generate(events: @events, name: @name, prodid: @prodid,
                                                metadata: @metadata, children: children)
    end
  end
end
