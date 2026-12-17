# frozen_string_literal: true

require "test_helper"

module CalInvite
  # Synthetic minimal cases based on the public corpus in test/INTEROPERABILITY.md.
  class ClientCompatibilityTest < Minitest::Test
    def calendar(lines)
      "BEGIN:VCALENDAR\nVERSION:2.0\nPRODID:Fixture\n#{lines}\nEND:VCALENDAR\n"
    end

    def meeting(extra, start = "DTSTART:20270101T100000Z")
      calendar("BEGIN:VEVENT\nUID:demo\nDTSTAMP:20270101T000000Z\n#{start}\n#{extra}\nEND:VEVENT")
    end

    def test_apple_structured_location
      input = meeting('X-APPLE-STRUCTURED-LOCATION;VALUE=URI;X-TITLE=Building A\; Room 1;X-APPLE-RADIUS=30:geo:48,14')
      doc = Calendar.parse(input, strict: true).first
      location = doc.events.first.values("X-APPLE-STRUCTURED-LOCATION").first
      assert_equal ["Building A; Room 1"], location.ical_params["x-title"]
      assert_equal "geo:48,14", location.raw
      assert_includes doc.to_ics, 'X-TITLE="Building A; Room 1"'
      assert_equal doc.content_lines, Calendar.parse(doc.to_ics, strict: true).first.content_lines
      assert_raises(ParseError) { Calendar.parse(meeting('SUMMARY;LANGUAGE=en\;extra:Hello')) }
    end

    def test_legacy_birthday_and_alarm_values_preserve_raw_data
      birthday = meeting("RDATE:20260101Z", "DTSTART;VALUE=DATE:20270101")
      date = Calendar.parse(birthday).first.events.first.rdate.first
      assert_equal Date.new(2026, 1, 1), date.value
      assert_equal "20260101Z", date.raw
      [birthday, meeting("BEGIN:VALARM\nACTION:AUDIO\nTRIGGER:-PT1H\nATTACH;VALUE=URI:Pop\nEND:VALARM"),
       meeting("BEGIN:VALARM\nACTION:AUDIO\nTRIGGER:20270101T090000\nEND:VALARM")].each do |input|
        doc = Calendar.parse(input).first
        assert_equal input, doc.to_ics(strict: false).gsub("\r\n", "\n")
        assert_raises(ParseError) { Calendar.parse(input, strict: true) }
      end
      assert_raises(ValidationError) { Alarm.new(attach: "Pop") }
    end

    def test_thunderbird_local_until
      input = calendar(<<~ICS.chomp)
        BEGIN:VTIMEZONE
        TZID:Old/Office
        BEGIN:DAYLIGHT
        DTSTART:19950326T020000
        TZOFFSETFROM:+0100
        TZOFFSETTO:+0200
        RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU;UNTIL=19960331T020000
        END:DAYLIGHT
        BEGIN:STANDARD
        DTSTART:19951029T030000
        TZOFFSETFROM:+0200
        TZOFFSETTO:+0100
        RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU
        END:STANDARD
        END:VTIMEZONE
      ICS
      zone = Calendar.parse(input).first.timezones.first
      assert_equal 7200, zone.offset_at(Time.utc(1996, 4))
      assert_equal 3600, zone.offset_at(Time.utc(1997, 4))
      assert_raises(ParseError) { Calendar.parse(input, strict: true) }
    end

    def test_exchange_placeholder_is_not_a_simultaneous_offset_change
      zone = Timezone.new(tzid: "Office")
      zone.add("STANDARD", dtstart: "16010101T030000", tzoffsetfrom: "+0200", tzoffsetto: "+0100",
               rrule: "FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU")
      zone.add("DAYLIGHT", dtstart: "16010101T020000", tzoffsetfrom: "+0100", tzoffsetto: "+0200",
               rrule: "FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU")
      assert_equal 3600, zone.offset_at(Time.utc(2027, 1))
      assert_equal 7200, zone.offset_at(Time.utc(2027, 7))
      zone.children.each { |part| part.dtstart = part.dtstart.raw.sub("1601", "2020") }
      assert_raises(InvalidTimezoneError) { zone.offset_at(Time.utc(2027)) }
    end

    def test_total_value_budget_and_ambiguous_framing
      line = "X-TEST;X-P=#{(['a'] * 4000).join(',')}:text\n"
      error = assert_raises(ParseError) { Calendar.parse(calendar(line * 26)) }
      assert_match(/Too many calendar values/, error.message)
      ['DTEND;TZID="Office:20270101T110000"', "EXDATE;VALUE=DATE:", "END:VCALENDARD",
       "X-TEST;A=one;A=two:text", "BEGIN:VALARM\nEND:VEVENT"].each do |line|
        assert_raises(ParseError) { Calendar.parse(meeting(line)) }
      end
    end
  end
end
