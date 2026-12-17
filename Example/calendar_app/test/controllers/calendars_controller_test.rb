require "test_helper"

class CalendarsControllerTest < ActionDispatch::IntegrationTest
  test "index shows the installed gem and the combined download" do
    get calendars_index_url
    assert_response :success
    assert_select "h1", /CalInvite #{Regexp.escape(CalInvite::VERSION)}/
    assert_select "a[href=?]", schedule_calendars_path
  end

  test "team schedule includes a date and a recurring meeting across the DST change" do
    travel_to Time.utc(2027, 3, 1, 16) do
      get schedule_calendars_url
      assert_response :success
      assert_equal "text/calendar", response.media_type
      assert_equal 2, response.body.scan("BEGIN:VEVENT").size
      assert_includes response.body, "DTSTART;VALUE=DATE:20270311"
      assert_includes response.body, "DTEND;VALUE=DATE:20270312"
      assert_includes response.body, "DTSTART;TZID=America/Los_Angeles:20270308T100000"
      assert_includes response.body, "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4"
      assert_includes response.body, "EXDATE;TZID=America/Los_Angeles:20270322T100000"
      assert_includes response.body, "TRIGGER:-PT15M"
      refute_includes response.body, "METHOD:"
    end
  end

  test "only the RSVP example emits a request and matching MIME parameter" do
    get download_ics_calendars_url(event_type: "rsvp", provider: "ical")
    assert_response :success
    assert_includes response.body, "METHOD:REQUEST"
    assert_match(/method="?REQUEST/i, response.headers["Content-Type"])

    get download_ics_calendars_url(event_type: "simple", method: "request")
    assert_response :success
    refute_includes response.body, "METHOD:"
    refute_includes response.headers["Content-Type"], "method="
  end
end
