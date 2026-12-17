require "test_helper"

class MeetingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    # The test environment uses :null_store; these tests need a real cache.
    @password = ENV["CAL_INVITE_ADMIN_PASSWORD"]
    ENV["CAL_INVITE_ADMIN_PASSWORD"] = "demo-test"
    @auth = { "HTTP_AUTHORIZATION" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "demo-test") }
    @original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new

    @meeting = Meeting.create!(
      title: "Design review",
      start_time: Time.utc(2026, 11, 2, 15), end_time: Time.utc(2026, 11, 2, 16),
      timezone: "America/New_York",
      organizer_name: "Jane Doe", organizer_email: "jane@example.com"
    )
    @attendee = @meeting.meeting_attendees.create!(email: "guest@example.com")
  end

  teardown do
    ENV["CAL_INVITE_ADMIN_PASSWORD"] = @password
    Rails.cache = @original_cache
  end

  test "the meetings page links to each meeting's .ics download" do
    get meetings_url, headers: @auth

    assert_response :success
    assert_select "a[href=?]", meeting_path(@meeting, format: :ics), text: "Download .ics"
  end

  test "serves the meeting as an .ics file" do
    get meeting_url(@meeting, format: :ics), headers: @auth

    assert_response :success
    assert_equal "text/calendar", response.media_type
    assert_includes response.body, "UID:#{@meeting.uid}"
    refute_includes response.body, "METHOD:"
    assert_includes response.headers["Cache-Control"], "private"
    assert response.headers["ETag"].present?
  end

  test "answers 304 when the client's copy is current" do
    get meeting_url(@meeting, format: :ics), headers: @auth
    get meeting_url(@meeting, format: :ics), headers: @auth.merge("If-None-Match" => response.headers["ETag"])

    assert_response :not_modified
    assert_empty response.body
  end

  test "reuses the cached .ics until the meeting changes" do
    get meeting_url(@meeting, format: :ics), headers: @auth
    first = response.body

    # A fresh generation would carry a new DTSTAMP; the cached copy keeps it.
    travel 1.minute do
      get meeting_url(@meeting, format: :ics), headers: @auth
    end

    assert_equal first, response.body
  end

  test "an attendee's RSVP change expires the ETag and the cached .ics" do
    get meeting_url(@meeting, format: :ics), headers: @auth
    etag = response.headers["ETag"]

    travel 1.second do
      @attendee.update!(partstat: "accepted")
      get meeting_url(@meeting, format: :ics), headers: @auth.merge("If-None-Match" => etag)
    end

    assert_response :success
    assert_includes response.body, "PARTSTAT=ACCEPTED"
  end

  test "a cancelled meeting is served as a cancellation with a higher sequence" do
    get meeting_url(@meeting, format: :ics), headers: @auth
    etag = response.headers["ETag"]

    travel 1.second do
      @meeting.cancel!
      get meeting_url(@meeting, format: :ics), headers: @auth.merge("If-None-Match" => etag)
    end

    assert_response :success
    assert_includes response.body, "METHOD:CANCEL"
    assert_includes response.body, "SEQUENCE:1"
  end

  test "meeting access requires credentials" do
    get meetings_url
    assert_response :unauthorized
    post cancel_meeting_url(@meeting)
    assert_response :unauthorized
    assert_equal 0, @meeting.reload.sequence
  end

  test "private invitation, revision guard and final cancellation" do
    @meeting.meeting_attendees.create!(email: "other@example.com")
    mail = MeetingMailer.invite(@attendee, 0).message
    assert_equal [@attendee.email], mail.to
    refute_includes mail.attachments.first.decoded, "other@example.com"
    @meeting.cancel!
    assert_nil MeetingMailer.invite(@attendee, 0).message.subject
    content = MeetingMailer.invite(@attendee, 1).message.attachments.first.decoded
    assert_includes content, "METHOD:CANCEL"
    assert_includes content, "SEQUENCE:1"
    assert_raises(ActiveRecord::RecordInvalid) { @meeting.cancel! }
  end
end
