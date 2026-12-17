# frozen_string_literal: true
# app/controllers/calendars_controller.rb
class CalendarsController < ApplicationController
  before_action :require_demo_admin, only: :send_test_email
  rate_limit to: 5, within: 1.minute, only: :send_test_email

  def index
    @simple_event = create_simple_event
    @all_day_event = create_all_day_event
    @complete_event = create_complete_event
    @video_event = create_video_meeting_event
    @rsvp_event = create_rsvp_event
    @recurring_event = create_recurring_event
    # Order providers to show online calendars first, then downloads
    @providers = (CalInvite.supported_providers - [:ics, :ical]).sort + [:ical, :ics]
  end

  def download_ics
    event = case params[:event_type]
            when 'simple'
              create_simple_event
            when 'all_day'
              create_all_day_event
            when 'complete'
              create_complete_event
            when 'video'
              create_video_meeting_event
            when 'recurring'
              create_recurring_event
            when 'rsvp'
              create_rsvp_event
            else
              raise ActionController::RoutingError.new('Not Found')
            end

    return head :bad_request unless %w[ics ical].include?(params.fetch(:provider, "ics"))

    method = params[:event_type] == "rsvp" ? :request : nil
    file = event.calendar_attachment(method: method, filename: "#{event.title.parameterize}.ics")
    send_data file.content, filename: file.filename, type: :ics, disposition: "attachment"
    # Rails normalizes the MIME type in send_data and drops the scheduling method.
    response.set_header("Content-Type", file.content_type)
  end

  def schedule
    calendar = CalInvite::Calendar.new(name: "Team schedule")
    calendar.add_event(create_recurring_event).add_event(create_all_day_event)
    send_data calendar.to_ics, filename: "team-schedule.ics", type: "text/calendar", disposition: "attachment"
  end

  def send_test_email
    event = create_apple_park_event
    CalendarInviteMailer.event_invitation(event).deliver_now
    redirect_to calendars_path, notice: 'Test email sent successfully!'
  end

  private

  def create_simple_event
    start_time = 5.days.from_now.change(hour: 10)
    end_time = 5.days.from_now.change(hour: 12)
    pacific_time = TZInfo::Timezone.get('America/Los_Angeles')

    CalInvite::Event.new(
      title: "Meeting at Apple's Historical HQ",
      start_time: pacific_time.local_to_utc(start_time),
      end_time: pacific_time.local_to_utc(end_time),
      location: "1 Infinite Loop, Cupertino, CA 95014",
      timezone: "America/Los_Angeles"
    )
  end

  def create_all_day_event
    CalInvite::Event.new(
      title: "Company All-Day Event",
      start_date: Time.find_zone!("America/Los_Angeles").today + 10,
      all_day: true,
      description: "Join us for our annual company event!",
      location: "123 Main Street, San Francisco, CA 94105",
      timezone: "America/Los_Angeles"
    )
  end

  def create_recurring_event
    zone = Time.find_zone!("America/Los_Angeles")
    first = zone.today.next_occurring(:monday).in_time_zone(zone).change(hour: 10)
    CalInvite::Event.new(
      title: "Weekly planning",
      start_time: first.utc,
      end_time: (first + 30.minutes).utc,
      timezone: zone.tzinfo.identifier,
      recurrence: { frequency: :weekly, days: [:monday], count: 4 },
      exception_dates: [(first + 2.weeks).utc],
      categories: ["Planning"],
      reminders: [{ minutes_before: 15, description: "Review the agenda" }]
    )
  end

  def create_complete_event
    start_time = 15.days.from_now.change(hour: 14, min: 30)
    end_time = 15.days.from_now.change(hour: 16)
    pacific_time = TZInfo::Timezone.get('America/Los_Angeles')

    CalInvite::Event.new(
      title: "Full Feature Meeting Demo",
      start_time: pacific_time.local_to_utc(start_time),
      end_time: pacific_time.local_to_utc(end_time),
      description: "This is a demonstration of all available calendar invite features",
      location: "123 Lombard Street, San Francisco, CA 94105",
      url: "https://meet.google.com/demo",
      timezone: "America/Los_Angeles",
      attendees: ["demo@example.com", "test@example.com"],
      show_attendees: true,
      notes: "Please bring your laptop"
    )
  end

  def create_video_meeting_event
    start_time = 7.days.from_now.change(hour: 11)
    end_time = 7.days.from_now.change(hour: 11, min: 30)
    pacific_time = TZInfo::Timezone.get('America/Los_Angeles')

    CalInvite::Event.new(
      title: "Remote Standup (Video Call)",
      start_time: pacific_time.local_to_utc(start_time),
      end_time: pacific_time.local_to_utc(end_time),
      description: "Daily standup over video. No physical location, just a meeting link.",
      url: "https://meet.google.com/abc-defg-hij",
      timezone: "America/Los_Angeles",
      attendees: ["demo@example.com", "test@example.com"],
      show_attendees: true
    )
  end

  def create_rsvp_event
    start_time = 12.days.from_now.change(hour: 13)
    end_time = 12.days.from_now.change(hour: 14)
    pacific_time = TZInfo::Timezone.get('America/Los_Angeles')

    CalInvite::Event.new(
      title: "Product Roadmap Review (RSVP)",
      start_time: pacific_time.local_to_utc(start_time),
      end_time: pacific_time.local_to_utc(end_time),
      description: "An RFC 5545 meeting request. Mail clients render Accept/Decline actions for this invite.",
      url: "https://zoom.us/j/1234567890",
      timezone: "America/Los_Angeles",
      organizer: { name: "Jane Doe", email: "jane@example.com" },
      attendees: ["attendee@example.com"],
      show_attendees: true,
      notes: "This invite uses method: :request so recipients can RSVP directly from their inbox."
    )
  end

  def create_apple_park_event
    start_time = 5.days.from_now.change(hour: 9) # 9am PT
    end_time = 5.days.from_now.change(hour: 12)  # 12pm PT
    pacific_time = TZInfo::Timezone.get('America/Los_Angeles')

    CalInvite::Event.new(
      title: "Strategic Planning Meeting at Apple Park",
      start_time: pacific_time.local_to_utc(start_time),
      end_time: pacific_time.local_to_utc(end_time),
      description: <<~DESC,
        Join us for our quarterly strategic planning session at Apple Park.

        Agenda:
        9:00 AM - 9:30 AM: Welcome & Coffee
        9:30 AM - 10:30 AM: Q4 Performance Review
        10:30 AM - 10:45 AM: Break
        10:45 AM - 11:30 AM: 2025 Strategy Discussion
        11:30 AM - 12:00 PM: Action Items & Next Steps

        Please bring your laptop and any relevant materials.

        Security Notice:
        You will need to check in at the Apple Park Visitor Center.
        Please bring government-issued photo ID.
      DESC
      location: "Apple Park, 1 Apple Park Way, Cupertino, CA 95014",
      url: "https://example.com/meeting-details",
      timezone: "America/Los_Angeles",
      attendees: ["attendee@example.com"],
      show_attendees: true,
      notes: "Parking available at the Steve Jobs Theater parking structure."
    )
  end
end
