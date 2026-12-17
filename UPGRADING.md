# Upgrading CalInvite to v2.0.0

From 1.0, update your Gemfile to `gem "cal-invite", "~> 2.0"` and run `bundle update cal-invite`. Existing event calls need no changes. Named calendars now emit NAME alongside X-WR-CALNAME. Refresh cached exports and snapshots if necessary.

To migrate an existing reader, replace `Icalendar::Calendar.parse(data)` with `CalInvite::Calendar.parse(data)`. Review [value types, timezones and reply checks](CALENDARS.md) against representative mail attachments before removing the old gem. CalInvite has no dependency on it.

## Upgrading from 0.3.x

This guide covers the move from 0.3.x to 1.0.0. If you are coming from 0.2.x, first review the [0.3.0 changes](CHANGELOG.md) for stricter attribute, timezone and time-range validation.

## 1. Update the gem and initializer

Use the published 1.x series in your Gemfile.

```ruby
gem "cal-invite", "~> 1.0"
```

```sh
bundle update cal-invite --conservative
bundle exec ruby -rcal_invite -e 'puts CalInvite::VERSION'
```

Remove `cache_store`, `cache_prefix`, `cache_expires_in` and `webhook_secret` from initializers. Keep the timezone setting if you use it.

```ruby
CalInvite.configure do |config|
  config.timezone = "America/New_York"
end
```

Use [application caching](CACHING.md) for repeated downloads. Authenticate inbound requests in your application. Replace references to the global `::BaseProvider` with `CalInvite::Providers::BaseProvider`.

CalInvite no longer loads ActiveSupport. In standalone Ruby, declare and require any ActiveSupport extensions you use, or switch to standard Ruby methods such as `Time.now.utc`.

## 2. Choose a download or scheduling message

For a file that a user imports, omit the method. In 0.3.x the default was `METHOD:PUBLISH`. In 1.0.0 the default omits the property and the MIME method parameter. Remove any code that appends a trailing newline. The file already ends with CRLF.

```ruby
require "cal_invite"

event = CalInvite::Event.new(
  title: "Planning",
  start_time: Time.utc(2027, 1, 4, 15),
  end_time: Time.utc(2027, 1, 4, 16)
)

File.binwrite("planning.ics", event.to_ics)
google_link = event.calendar_url(:google)
```

The existing `generate_calendar_url` API still works. Use `event.calendar_urls(:google)` for an array of session links. Use `event.calendar_urls` for a hash keyed by web provider.

| Intent | Method | Required input |
|---|---|---|
| Download a calendar | Omit | Valid event |
| Publish an announcement | `:publish` | Organizer. Attendees are omitted. |
| Invite, reschedule or cancel | `:request` or `:cancel` | Organizer, attendees and `show_attendees: true` |
| Respond or negotiate | `:reply`, `:counter` or `:decline_counter` | Organizer and one visible attendee |

Only requests can emit `RSVP=TRUE`. Use `rsvp: false` on an attendee to suppress the prompt. Ensure each recipient is authorized to see all visible attendees.

## 3. Preserve meeting identity and MIME metadata

For a meeting you have already sent, load the saved UID and sequence before making changes. Increment the sequence when the organizer reschedules or cancels. A new UID can create a duplicate meeting.

```ruby
event.update_attributes(
  uid: "planning-42@example.org", # replace with the saved UID
  sequence: 2,                   # replace with the next revision
  organizer: "host@example.org",
  attendees: [{ email: "guest@example.org", role: :optional }],
  show_attendees: true
)

file = event.calendar_attachment(method: :request, filename: "planning.ics")
# In an Action Mailer method
attachments[file.filename] = { mime_type: file.content_type, content: file.content }
```

For a cancellation use `:cancel` with the same UID and a newer revision. Persist the revision before queueing the email. Verify that the MIME method matches the calendar body in the delivered message.

## 4. Check dates and independent sessions

Use UTC Time objects for timed events. For a one-day event pass a Date without adding 86,400 seconds. An explicit end date is exclusive. An equal start and end becomes one day.

```ruby
holiday = CalInvite::Event.new(
  title: "Office closed", all_day: true, start_date: Date.new(2027, 1, 18)
)
```

Each timed session now gets its own UID. Generated IDs depend on the parent UID and session order. Give each session a persistent `uid:` if you reorder or remove sessions. Check previously imported schedules before resending because 0.3.x used one UID across sessions.

Choose either `recurrence:` or `rrule:`. For exclusions and replacements, use dates or times matching the original start type. See [configuration and provider support](CONFIGURATION.md) for the timezone forecast and provider limitations.

## 5. Validate existing data before rollout

- Convert empty optional values to nil. Use separate plain ASCII mailboxes and UTF-8 display names, plus absolute HTTP or HTTPS meeting links without credentials.
- Check boolean flags, geographic ranges, nonnegative integer sequences and reminder minutes. Invalid updates preserve the previous event.
- Rescue `CalInvite::ValidationError` for invalid input. Existing `ArgumentError` handlers still work.
- Test a plain import, a request, a reschedule and a cancellation in a test calendar. Confirm the same meeting is updated and removed. Check one all-day event and a recurrence across a daylight-saving transition.
- Refresh cached 0.3.x downloads. Keep saved UIDs, session IDs and sequence numbers across deployment and rollback.

For the full feature list, see the [1.0.0 release notes](RELEASE_NOTES.md).
