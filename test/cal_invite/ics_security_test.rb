# frozen_string_literal: true

# test/cal_invite/ics_security_test.rb
require 'test_helper'

module CalInvite
  # Untrusted strings must never be able to break out of their content line
  # (or their quoted parameter) and inject properties into generated .ics files.
  class IcsSecurityTest < Minitest::Test
    INJECTION = "\r\nATTENDEE:mailto:attacker@evil.com\r\nX-INJECTED:1"

    def build_event(attrs = {})
      Event.new({
        title: "Meeting",
        start_time: Time.utc(2026, 11, 1, 15),
        end_time: Time.utc(2026, 11, 1, 16),
        show_attendees: true
      }.merge(attrs))
    end

    # Unfolds (RFC 5545 §3.1) before splitting, as a calendar client would.
    def content_lines(ics)
      ics.gsub("\r\n ", "").split("\r\n")
    end

    def assert_no_injection(ics)
      lines = content_lines(ics)
      refute lines.any? { |l| l.start_with?("X-INJECTED", "ATTENDEE:mailto:attacker") }, "injected line found:\n#{ics}"
      refute lines.any? { |l| l.match?(/[\r\n]/) }, "bare CR/LF inside a content line"
    end

    def test_extended_text_and_parameter_escaping
      event = build_event(contact: INJECTION, resources: [INJECTION], comments: [INJECTION],
                          request_status: { code: "2.0", description: INJECTION },
                          custom_properties: { "X-NOTE" => INJECTION },
                          reminders: [{ action: :email, minutes_before: 10, summary: INJECTION,
                                        description: INJECTION, attendees: ["me@example.org"] }])
      calendar = Calendar.new(name: INJECTION, description: INJECTION, categories: [INJECTION],
                              custom_properties: { "X-FEED" => INJECTION }).add_event(event)
      assert_no_injection(calendar.to_ics)
      doc = Calendar.parse(calendar.to_ics).first
      doc.events.first.set("SUMMARY", INJECTION)
      doc.events.first.set("ORGANIZER", "mailto:host@example.org", cn: INJECTION)
      assert_no_injection(doc.to_ics)
    end

    def test_extended_structured_values_reject_injection
      %i[duration created_at last_modified related_to image priority prodid color].each do |key|
        assert_raises(ValidationError) { build_event(key => INJECTION) }
      end
      %i[sent_by delegated_from delegated_to member directory language].each do |key|
        assert_raises(ValidationError) { build_event(attendees: [{ email: "a@example.org", key => INJECTION }]) }
      end
      %i[uid repeat interval acknowledged at attachment].each do |key|
        assert_raises(ValidationError) { build_event(reminders: [{ action: :audio, minutes_before: 1, key => INJECTION }]) }
      end
      %i[uid prodid url source image color last_modified refresh_interval].each do |key|
        assert_raises(ValidationError) { Calendar.new(key => INJECTION).add_event(build_event).to_ics }
      end
      assert_raises(ValidationError) { build_event(request_status: { code: INJECTION, description: "OK" }) }
      %w[BEGIN X-WR-CALNAME X-MICROSOFT-CDO-IMPORTANCE X-BAD:1].each do |key|
        assert_raises(ValidationError) { build_event(custom_properties: { key => "bad" }) }
      end
      doc = Component.new("VTODO")
      assert_raises(ValidationError) { doc.set("BEGIN", "VALARM") }
      assert_raises(ValidationError) { doc.set("X-A", "a", INJECTION => "text") }
      assert_raises(ValidationError) { doc.set("DURATION", INJECTION) }
    end

    # --- TEXT values are escaped, never rejected ---

    def test_text_fields_escape_line_breaks
      %i[title description location notes calendar_name].each do |field|
        ics = build_event(field => "x#{INJECTION}").generate_calendar_url(:ics)
        assert_no_injection(ics)
      end
    end

    def test_lone_carriage_return_in_title_is_escaped
      ics = build_event(title: "Hi\rMETHOD:CANCEL").generate_calendar_url(:ics)
      assert_no_injection(ics)
      assert_includes content_lines(ics), "SUMMARY:Hi\\nMETHOD:CANCEL"
      assert_equal 0, content_lines(ics).count { |l| l.start_with?("METHOD:") }
    end

    def test_escape_text_follows_rfc5545
      ics = build_event(description: "C:\\path; a, b\r\nnext\rline\nend").generate_calendar_url(:ics)
      assert_includes content_lines(ics), "DESCRIPTION:C:\\\\path\\; a\\, b\\nnext\\nline\\nend"
    end

    # --- Parameter values (CN) are quoted and RFC 6868-escaped ---

    def test_attendee_name_cannot_inject_lines_or_parameters
      ics = build_event(
        attendees: [{ email: "a@example.com", name: %(Bob";ROLE=CHAIR#{INJECTION}) }]
      ).generate_calendar_url(:ics)

      assert_no_injection(ics)
      attendee = content_lines(ics).find { |l| l.start_with?("ATTENDEE") }
      assert_includes attendee, %(;CN="Bob^';ROLE=CHAIR^nATTENDEE:mailto:attacker@evil.com^nX-INJECTED:1":mailto:a@example.com)
    end

    def test_organizer_name_cannot_inject
      ics = build_event(organizer: { email: "o@example.com", name: "O^\"#{INJECTION}" }).generate_calendar_url(:ics)
      assert_no_injection(ics)
      assert_includes content_lines(ics).find { |l| l.start_with?("ORGANIZER") }, %(CN="O^^^'^nATTENDEE)
    end

    def test_plain_names_are_quoted_unchanged
      ics = build_event(attendees: [{ email: "a@example.com", name: "Ada Lovelace" }]).generate_calendar_url(:ics)
      assert_match(/;CN="Ada Lovelace":mailto:a@example.com\z/, content_lines(ics).find { |l| l.start_with?("ATTENDEE") })
    end

    # --- Non-TEXT values with line breaks are rejected ---

    def test_unescapable_values_with_line_breaks_raise
      cases = {
        "ATTENDEE" => { attendees: ["a@example.com#{INJECTION}"] },
        "ORGANIZER" => { organizer: { email: "o@example.com#{INJECTION}" } },
        "UID" => { uid: "abc#{INJECTION}" },
        "RRULE" => { rrule: "FREQ=DAILY#{INJECTION}" },
        "URL" => { url: "https://example.com/#{INJECTION}" }
      }

      cases.each do |property, attrs|
        error = assert_raises(ArgumentError, property) { build_event(attrs).generate_calendar_url(:ics) }
        assert_equal "#{property} value must not contain line breaks", error.message
      end
    end

    def test_string_organizer_with_line_breaks_raises
      error = assert_raises(ArgumentError) { build_event(organizer: "o@example.com#{INJECTION}").generate_calendar_url(:ics) }
      assert_equal "ORGANIZER value must not contain line breaks", error.message
    end

    def test_ical_and_ics_content_share_the_guard
      event = build_event
      event.uid = "abc#{INJECTION}"
      assert_raises(ArgumentError) { event.generate_calendar_url(:ical) }
      assert_raises(ArgumentError) { Providers::IcsContent.new(event).generate }
    end

    def test_url_is_not_text_escaped
      ics = build_event(url: "https://example.com/a,b;c").generate_calendar_url(:ics)
      assert_includes content_lines(ics), "URL:https://example.com/a,b;c"
    end

    # --- Enumerated / numeric values are validated ---

    def test_visibility_must_be_a_known_class
      assert_includes build_event(visibility: "private").generate_calendar_url(:ics), "CLASS:PRIVATE"
      assert_raises(ArgumentError) { build_event(visibility: "public#{INJECTION}").generate_calendar_url(:ics) }
      assert_raises(ArgumentError) { build_event(visibility: "secret").generate_calendar_url(:ics) }
    end

    def test_geo_must_be_numeric
      assert_includes build_event(geo: ["37.5", -122.25]).generate_calendar_url(:ics), "GEO:37.5;-122.25"
      assert_raises(ArgumentError) { build_event(geo: ["1#{INJECTION}", "2"]).generate_calendar_url(:ics) }
      assert_raises(ArgumentError) { build_event(geo: { lat: "north", lng: 2 }).generate_calendar_url(:ics) }
    end

    def test_sequence_must_be_an_integer
      assert_includes build_event(sequence: "3").generate_calendar_url(:ics), "SEQUENCE:3"
      assert_raises(ArgumentError) { build_event(sequence: "1;X").generate_calendar_url(:ics) }
    end

    def test_unsafe_header_methods_never_reach_mime_or_calendar
      ["request#{INJECTION}", "publish;extra", "invalid"].each do |bad|
        assert_raises(InvalidMethodError) { Providers::IcsDownload.headers("file.ics", method: bad) }
        assert_raises(InvalidMethodError) { build_event.to_ics(method: bad) }
      end
    end

    def test_new_properties_and_parameters
      item = build_event(categories: ["x,y", INJECTION], conference: { url: "https://example.org",
                         label: INJECTION, features: [:video] },
                         attachments: [{ url: "https://example.org/a", content_type: "application/pdf" }],
                         reminders: [{ minutes_before: 2, description: INJECTION }])
      ics = item.to_ics
      assert_no_injection(ics)
      assert_includes ics, "CATEGORIES:x\\,y"
      assert_includes ics, "ATTACH;FMTTYPE=application/pdf:"
      assert_includes ics, "CONFERENCE;VALUE=URI;FEATURE=VIDEO"
      assert_includes ics, "TRIGGER:-PT2M"
    end

    def test_invalid_inputs_fail_before_serialization
      [{ url: "file:///tmp/test" }, { url: "https://user:pass@example.org" },
       { organizer: "a@example.org?cc=other@example.org" }, { attendees: ["a@x.org,b@y.org"] },
       { attendees: [{ email: "a@x.org", role: INJECTION }] }, { geo: [91, 180] },
       { reminders: ["bad"] }, { sequence: 2**31 }, { categories: ["\x00"] },
       { title: "\xff".b }, { conference: { url: "https://example.org", features: [INJECTION] } },
       { attachments: [{ url: "https://example.org", content_type: INJECTION }] },
       { recurrence_id: INJECTION }, { exception_dates: [INJECTION] }, { additional_dates: [INJECTION] },
       { status: INJECTION }, { uid: " " }].each do |attrs|
        assert_raises(ValidationError, attrs.inspect) { build_event(attrs) }
      end
    end
  end
end
