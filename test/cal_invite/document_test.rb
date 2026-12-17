# frozen_string_literal: true

require "test_helper"
require "stringio"

module CalInvite
  class DocumentTest < Minitest::Test
    def setup
      @start = Time.utc(2027, 4, 1, 13)
      @event = Event.new(title: "Meet, discuss; decide", start_time: @start, duration: 3600,
                         organizer: { email: "host@example.org", sent_by: "admin@example.org" },
                         attendees: [{ email: "one@example.org", name: 'Jane "J", Doe: MD', partstat: :accepted,
                                       language: "en-US", directory: "https://example.org/team",
                                       delegated_from: "other@example.org", delegated_to: "next@example.org",
                                       member: %w[a@example.org b@example.org] }],
                         sequence: 2, show_attendees: true)
    end

    def test_read_and_modify
      @event.update_attributes(timezone: "America/New_York", rrule: "FREQ=WEEKLY;COUNT=3", reminders: [5])
      raw = @event.to_ics(method: :request)
      calendars = Calendar.parse(StringIO.new(raw * 2), strict: true)
      assert_equal 2, calendars.size
      cal = calendars.first
      item = cal.events.first
      assert_equal "REQUEST", cal.ip_method
      assert item.has_alarm?
      assert_equal @event.uid, item.uid.to_s
      assert_equal @event.title, item.summary.to_s
      assert_equal "CONFIRMED", item.status.to_s
      assert_equal 2, item.sequence.value
      assert_equal "PT3600S", item.duration.to_s
      assert_nil item.dtend
      assert_includes @event.calendar_url(:google), "20270401T140000Z"
      assert_equal ["America/New_York"], item.dtstart.ical_params["tzid"]
      assert_equal 9, item.dtstart.value.hour
      assert_equal ["mailto:admin@example.org"], item.organizer.ical_params["sent-by"]
      params = item.attendee.first.ical_params
      assert_equal ['Jane "J", Doe: MD'], params["cn"]
      assert_equal ["ACCEPTED"], params["partstat"]
      assert_equal ["mailto:other@example.org"], params["delegated-from"]
      assert_equal ["mailto:next@example.org"], params["delegated-to"]
      assert_equal ["mailto:a@example.org", "mailto:b@example.org"], params["member"]
      assert_equal ["en-US"], params["language"]
      assert_equal ["https://example.org/team"], params["dir"]
      assert_equal [@event.rrule], item.rrule.map(&:to_s)
      assert_equal 1, item.alarms.size
      assert_equal 1, cal.timezones.size
      item.summary = "Revised"
      assert_includes cal.to_ical, "SUMMARY:Revised\r\n"
      assert_equal params, Calendar.parse(cal.to_ics).first.events.first.attendee.first.ical_params
    end

    def test_reply
      @event.recurrence_id = @start
      raw = @event.to_ics(method: :reply)
      response = Calendar.parse_reply(raw)
      assert_equal @event.uid, response.uid
      assert_equal 2, response.sequence
      assert_equal @start, response.recurrence_id.value
      assert_equal "host@example.org", response.organizer
      assert_equal "one@example.org", response.attendee
      assert_equal :accepted, response.partstat
      [raw * 2, raw.sub("REPLY", "REQUEST"), raw.sub("ACCEPTED", "UNKNOWN"),
       raw.sub("SEQUENCE:2", "SEQUENCE;VALUE=DATE:20270401"),
       raw.sub("ACCEPTED", "ACCEPTED,DECLINED"),
       raw.sub("END:VEVENT", "ATTENDEE;PARTSTAT=ACCEPTED:mailto:two@example.org\r\nEND:VEVENT"),
       raw.sub("SEQUENCE:2", "SEQUENCE:2\nSEQUENCE:3"), raw.sub("ORGANIZER", "X-ORGANIZER")].each do |bad|
        assert_raises(ParseError) { Calendar.parse_reply(bad) }
      end
    end

    def test_incoming_mail
      raw = <<~ICS
        BEGIN:VCALENDAR
        METHOD:REQUEST
        BEGIN:VEVENT
        DTSTART;TZID="Europe/Paris":20270401T130000
        DTEND;TZID=Europe/Paris:20270401T140000
        attendee;cn="A: B, C";partstat=TENTATIVE:mailto:jane@
         example.com
        SUMMARY:Café
        X-VENDOR:test
        END:VEVENT
        END:VCALENDAR
      ICS
      item = Calendar.parse(raw.b.sub("é".b, "\xC3\r\n \xA9".b)).first.events.first
      assert_equal "Café", item.summary.to_s
      assert_equal "mailto:jane@example.com", item.attendee.first.to_s
      assert_equal ["A: B, C"], item.attendee.first.ical_params["cn"]
      assert_equal ["Europe/Paris"], item.dtend.ical_params["tzid"]
      assert_equal 14, item.dtend.to_datetime.hour
      assert_equal "test", item.values("X-VENDOR").first.to_s
      assert_raises(ParseError) { Calendar.parse(raw, strict: true) }
      date = Date.new(2028, 2, 29)
      all_day = Event.new(title: "Leap", all_day: true, start_date: date)
      assert_equal date, Calendar.parse(all_day.to_ics, strict: true).first.events.first.dtstart.value
    end

    def test_extensions_and_subscription
      @event.update_attributes(created_at: @start, last_modified: @start, priority: 3, contact: "Help desk",
                               comments: ["Bring tea", "Bring cake"], resources: ["Desk", "Chair"],
                               related_to: "parent", request_status: { code: "2.0", description: "Success" },
                               image: "https://example.org/logo", color: "blue",
                               custom_properties: { "X-TEAM-ID" => "abc" })
      feed = Calendar.new(name: "News", uid: "feed", description: "Announcements", color: "red",
                          categories: ["Talks"], last_modified: @start, image: @event.image,
                          url: "https://example.org", source: "https://example.org/news.ics", refresh_interval: 900)
      raw = feed.add_event(@event).to_ics
      cal = Calendar.parse(raw, strict: true).first
      assert_equal "News", cal.ip_name.to_s
      assert_equal "feed", cal.uid.to_s
      assert_equal "PT900S", cal.refresh_interval.to_s
      assert_equal "https://example.org/news.ics", cal.source.to_s
      assert_equal @start, cal.last_modified.value
      item = cal.events.first
      assert_equal @start, item.created.value
      assert_equal "Help desk", item.contact.first.to_s
      assert_equal "parent", item.related_to.first.to_s
      assert_equal ["Bring tea", "Bring cake"], item.comment.map(&:to_s)
      assert_equal "Desk,Chair", item.resources.first.raw
      assert_equal "2.0;Success", item.request_status.first.raw
      assert_equal "abc", item.values("X-TEAM-ID").first.to_s
      assert_equal "blue", item.color.to_s
      assert_equal @event.image, item.image.first.to_s
      assert_includes raw, "PRIORITY:3\r\n"
    end

    def test_alarms
      @event.reminders = [{ minutes_before: 5, related_to: :end, repeat: 2, interval: 1 },
                          { action: :audio, at: @start, attachment: "https://example.org/tone", acknowledged: @start },
                          { action: :email, summary: "Hi", attendees: ["one@example.org"], minutes_before: 30 }]
      alarms = Calendar.parse(@event.to_ics, strict: true).first.events.first.alarms
      assert_equal %w[DISPLAY AUDIO EMAIL], alarms.map { |a| a.action.to_s }
      assert_equal ["END"], alarms.first.trigger.ical_params["related"]
      assert_equal 2, alarms.first.repeat.to_i
      assert_equal "PT1M", alarms.first.duration.to_s
      assert_equal @start, alarms[1].trigger.value
      assert_equal @start, alarms[1].acknowledged.value
      assert_equal "mailto:one@example.org", alarms.last.attendee.first.to_s
      assert_empty Calendar.parse(@event.to_ics(method: :cancel)).first.events.first.alarms
    end

    def test_components
      calendar = Calendar.new
      %w[VTODO VJOURNAL VFREEBUSY].each do |type|
        child = calendar.add(type)
        child.uid = type
        child.dtstamp = @start
        child.summary = "Notes" unless type == "VFREEBUSY"
        child.due = @start + 60 if type == "VTODO"
        child.append("FREEBUSY", "20270401T130000Z/PT1H", fbtype: "BUSY") if type == "VFREEBUSY"
      end
      zone = calendar.add("VTIMEZONE")
      zone.tzid = "Office"
      zone.add("STANDARD") do |period|
        period.dtstart = "20270101T000000"
        period.tzoffsetfrom = "+0100"
        period.tzoffsetto = "+0100"
      end
      raw = calendar.to_ics
      doc = Calendar.parse(raw, strict: true).first
      assert_equal @start + 60, doc.todos.first.due.value
      assert_equal "Notes", doc.journals.first.summary.to_s
      assert_equal ["BUSY"], doc.freebusys.first.freebusy.first.ical_params["fbtype"]
      assert_equal "+0100", doc.timezones.first.standards.first.tzoffsetto.to_s
      assert_includes doc.to_ics, "BEGIN:VTODO\r\n"
    end

    def test_prodid
      assert_includes @event.to_ics, "PRODID:-//CalInvite//EN"
      CalInvite.configure { |config| config.prodid = "-//DashAPI//Dashee//EN" }
      assert_includes @event.to_ics, "PRODID:-//DashAPI//Dashee//EN"
      @event.prodid = "Personal"
      assert_includes @event.to_ics, "PRODID:Personal"
      assert_includes Calendar.new(prodid: "Team").add_event(@event).to_ics, "PRODID:Team"
    ensure
      CalInvite.reset_configuration!
    end

    def test_strict_property_checks_and_types
      doc = Calendar.parse(@event.to_ics).first
      item = doc.events.first
      item.append("X-BOOL", "TRUE", value: "BOOLEAN")
      item.append("X-NUM", "-12", value: "INTEGER")
      item.append("X-RATIO", "2.5", value: "FLOAT")
      item.append("EXDATE", "20270401T130000Z,20270402T130000Z", value: "DATE-TIME")
      imported = Calendar.parse(doc.to_ics, strict: true).first.events.first
      assert_equal true, imported.values("X-BOOL").first.value
      assert_equal(-12, imported.values("X-NUM").first.value)
      assert_equal 2.5, imported.values("X-RATIO").first.value
      assert_equal [@start, @start + 86400], imported.exdate.first.value
      %w[DUE:20270403T000000Z PRIORITY:10 DTEND:20270401T140000Z DTSTART:20270401T000000Z
         RRULE:FREQ=NOPE X-BOOL;VALUE=BOOLEAN:INVALID].each do |line|
        bad = doc.to_ics.sub("END:VEVENT", "#{line}\r\nEND:VEVENT")
        assert_raises(ParseError) { Calendar.parse(bad, strict: true) }
      end
      assert_raises(ValidationError) { CalInvite.configure { |c| c.prodid = "a\nb" } }
    end

    def test_errors
      [ { duration: 0 }, { end_time: @start + 60 }, { priority: 10 }, { priority: 2, importance: :low },
        { reminders: [{ minutes_before: 5, repeat: 2 }] }, { reminders: [{ action: :email, at: @start }] },
        { reminders: [{ minutes_before: 1, at: @start }] } ].each do |attrs|
        assert_raises(ValidationError) { @event.update_attributes(attrs) }
      end
      assert_equal @start + 3600, @event.end_time
      ["", "\xff".b, "END:VCALENDAR", "BEGIN:VCALENDAR", "BEGIN:VCALENDAR\nEND:VEVENT",
       "BEGIN:VCALENDAR\nBEGIN:VALARM", "BEGIN:VCALENDAR\nTITLE;CN=\"a:b\nEND:VCALENDAR",
       "BEGIN:VCALENDAR\nDTSTART:20270230\nEND:VCALENDAR", "X" * (Parser::LIMIT + 1)].each do |bad|
        assert_raises(ParseError) { Calendar.parse(bad) }
      end
    end
  end
end
