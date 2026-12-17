# frozen_string_literal: true

require "test_helper"

module CalInvite
  class ReleaseTest < Minitest::Test
    def setup
      @start = Time.utc(2027, 1, 4, 17)
    end

    def event(**fields)
      Event.new({ title: "Demo", start_time: @start, end_time: @start + 3600 }.merge(fields))
    end

    def meeting
      event(organizer: "host@example.org", attendees: [{ email: "user@example.org", role: :optional,
            partstat: :accepted }], show_attendees: true, reminders: [30])
    end

    def test_lifecycle
      item = meeting
      original = item.uid
      item.update_attributes(sequence: 1, start_time: @start + 60)
      Scheduling::METHODS.each do |key, value|
        file = item.calendar_attachment(method: key.to_s, filename: "my file.ics")
        assert_equal "my_file.ics", file.filename
        assert_includes file.content_type, "method=#{value}"
        assert_includes file.content, "METHOD:#{value}\r\n"
        assert_includes file.content, "UID:#{original}\r\n"
        assert_includes file.content, "SEQUENCE:1\r\n"
        assert_equal key != :publish, file.content.include?("ATTENDEE;")
        assert_equal key == :request, file.content.include?("RSVP=TRUE")
        assert_equal key == :cancel, file.content.include?("STATUS:CANCELLED")
        assert_equal %i[publish request].include?(key), file.content.include?("BEGIN:VALARM")
      end
      assert_raises(ValidationError) { event.to_ics(method: :request) }
      item.update_attributes(attendees: [{ "email" => "a@example.org", "rsvp" => false }])
      refute_includes item.to_ics(method: :request), "RSVP=TRUE"
    end

    def test_updates_validate_before_commit
      item = event
      assert_raises(InvalidTimezoneError) { item.update_attributes(title: "Lost", timezone: "Nowhere/Invalid") }
      assert_equal "Demo", item.title
      assert item.valid?
      item.sequence = -2
      refute item.valid?
      assert_match(/sequence/, item.validation_errors.first)
    end

    def test_recurring_calendar
      item = event(recurrence: { frequency: :weekly, days: %i[monday wednesday], count: 12 },
                   exception_dates: [@start + 604800], additional_dates: [@start + 86400],
                   status: :tentative, timezone: "America/New_York")
      other = event(timezone: item.timezone, recurrence_id: @start, uid: item.uid, start_time: @start + 60)
      calendar = Calendar.new(name: "Demo").add_event(item).add_event(other)
      ics = calendar.to_ics
      assert_includes ics, "RRULE:FREQ=WEEKLY;BYDAY=MO,WE;COUNT=12"
      assert_includes ics, "STATUS:TENTATIVE"
      assert_includes ics, "EXDATE;TZID=America/New_York:20270111T120000"
      assert_includes ics, "RDATE;TZID=America/New_York:20270105T120000"
      assert_includes ics, "RECURRENCE-ID;TZID=America/New_York:20270104T120000"
      assert_equal 2, ics.scan("BEGIN:VEVENT\r\n").size
      assert_equal 1, ics.scan("BEGIN:VTIMEZONE\r\n").size
      parsed = Calendar.parse(ics, strict: true).fetch(0)
      assert_equal 2, parsed.events.size
      assert_equal 1, parsed.timezones.size
      assert_raises(ValidationError) { calendar.add_event(item).to_ics }
    end

    def test_google_rule_and_dates
      link = event(rrule: "RRULE:FREQ=DAILY").calendar_url(:google)
      assert_equal "RRULE:FREQ=DAILY", URI.decode_www_form(URI(link).query).to_h["recur"]
      first = Date.new(2028, 2, 29)
      item = Event.new(title: "Leap", all_day: true, start_date: first, end_date: first,
                       url: "https://example.org/join")
      assert_includes item.to_ics, "DTEND;VALUE=DATE:20280301"
      assert_includes item.calendar_url(:google), "20280229/20280301"
      assert_includes URI.decode_www_form(URI(item.calendar_url(:yahoo)).query).to_h["desc"], item.url
      assert_equal URL_PROVIDERS, item.calendar_urls.keys
      assert CalInvite.supports?(:google, :recurrence)
      refute CalInvite.supports?(:outlook, :recurrence)
    end

    def test_stable_sessions
      sessions = [0, 86400].map { |n| { start_time: @start + n, end_time: @start + n + 3600 } }
      sessions.last[:uid] = "explicit@example.org"
      item = Event.new(title: "Series", multi_day_sessions: sessions)
      uids = item.to_ics.scan(/^UID:(\S+)/).flatten
      assert_equal 2, uids.uniq.size
      assert_equal sessions.last[:uid], uids.last
      item.update_attributes(sequence: 2)
      assert_equal uids, item.to_ics.scan(/^UID:(\S+)/).flatten
      URL_PROVIDERS.each { |provider| assert_equal 2, item.calendar_urls(provider).uniq.size }
    end

    def test_invalid_rules
      %w[FREQ=INVALID FREQ=WEEKLY;COUNT=0 FREQ=MONTHLY;BYDAY=55MO FREQ=DAILY;UNTIL=20270230
         FREQ=YEARLY;BYMONTH=13 FREQ=DAILY;COUNT=2;UNTIL=20270707T000000Z
         FREQ=DAILY;INTERVAL=0 FREQ=DAILY;FREQ=MONTHLY].each do |rule|
        assert_raises(InvalidRecurrenceError, rule) { event(rrule: rule) }
      end
    end

    def test_timezones_use_event_dates_and_leave_times_alone
      time = Time.new(2006, 7, 1, 12, 0, 0, "+03:00").freeze
      %w[America/New_York America/Los_Angeles Europe/Paris Europe/London Asia/Kolkata
         Asia/Kathmandu Australia/Lord_Howe Australia/Sydney Africa/Casablanca
         Pacific/Apia Pacific/Auckland].each do |zone|
        item = event(start_time: time, end_time: time + 3600, timezone: zone)
        item.calendar_urls
        ics = item.to_ics
        assert_includes ics, "TZID:#{zone}"
        assert_includes ics, "DTSTART:20060402T020000" if zone == "America/New_York"
      end
      assert_equal 10800, time.utc_offset
    end

    def test_large_multilingual_roundtrip
      random = Random.new(42)
      text = Array.new(16_384) { ["a", "é", "字", "😀", ",", ";"].sample(random: random) }.join
      ics = event(description: text).to_ics
      assert ics.split("\r\n").all? { |line| line.bytesize <= 75 && line.valid_encoding? }
      assert_equal text, Calendar.parse(ics, strict: true).first.events.first.description.to_s
    end
  end
end
