# CalInvite

![CalInvite: calendar invitations for Ruby. Google, Outlook, Apple, Yahoo, .ics](assets/social/cal-invite-github.webp)

Read and edit iCalendar files, parse RSVP replies, publish subscription feeds and generate "add to calendar" links and `.ics` calendar invites from Ruby, for Google Calendar, Outlook, Outlook 365, Yahoo, Apple Calendar, and any client that reads iCalendar files.

[![Gem Version](https://img.shields.io/gem/v/cal-invite)](https://rubygems.org/gems/cal-invite)
![Build Status](https://github.com/DashAPI-ai/cal-invite/actions/workflows/main.yml/badge.svg)
![License](https://img.shields.io/github/license/DashAPI-ai/cal-invite.svg)

**New in CalInvite 2.0** — You can now read an incoming invitation, edit it and export it again. The [calendar guide](CALENDARS.md) covers recurring events, embedded timezones, RSVP replies and subscription feeds. Existing 1.0 event calls still work. See the [upgrade guide](UPGRADING.md) for migration details.

Use `CalInvite::Event` to create an invitation or provider link from your own data. Use `CalInvite::Calendar.parse` to work with an existing file and preserve its identifiers and timestamps.

## Contents

- [Reading and editing calendars](CALENDARS.md)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Read and edit an invitation](#read-and-edit-an-invitation)
- [Create a task with a reminder](#create-a-task-with-a-reminder)
- [Recurring meetings and schedules](#recurring-meetings-and-schedules)
- [Providers](#providers)
- [More examples](#more-examples)
- [Serving a downloadable .ics file](#serving-a-downloadable-ics-file)
- [Sending email invites with RSVP](#sending-email-invites-with-rsvp)
- [Things to know](#things-to-know)
- [Upgrading to v2.0.0](UPGRADING.md)
- [Documentation](#documentation)
- [Development](#development)
- [Sponsor](#sponsor)

## Installation

The examples here target the upcoming 2.0 release. Check the published version before installing the 2.x series.

CalInvite is published on [RubyGems](https://rubygems.org/gems/cal-invite). It requires Ruby 3.0 or newer. It runs standalone with TZInfo and URI. Rails applications can use the same API.

```ruby
# Gemfile
gem "cal-invite", "~> 2.0"
```

```bash
bundle install
```

## Quick start

```ruby
require "cal_invite"

event = CalInvite::Event.new(
  title: "Team Meeting",
  start_time: Time.utc(2026, 11, 2, 15, 0),   # always pass UTC
  end_time:   Time.utc(2026, 11, 2, 16, 0),
  timezone: "America/New_York",               # how the time is displayed
  description: "Weekly sync",
  location: "Conference Room A",              # physical place
  url: "https://zoom.us/j/123456789"          # virtual meeting link
)

event.calendar_url(:google)  # => "https://calendar.google.com/calendar/render?action=TEMPLATE&..."
event.to_ics                         # => "BEGIN:VCALENDAR\r\n..." (.ics file content)
```

## Read and edit an invitation

```ruby
# Continue with the event from Quick start, or use File.binread("meeting.ics").
calendar = CalInvite::Calendar.parse(event.to_ics, strict: true).fetch(0)
meeting = calendar.events.fetch(0)
meeting.summary = "Team meeting and demo"
updated_ics = calendar.to_ics
```

This example edits the first event in one calendar. For an attachment with multiple calendars, iterate over every result. Before sending a meeting revision, update SEQUENCE and DTSTAMP.

Use `CalInvite::Calendar.parse_reply(decoded_part)` for one attendee response. See [Reading and editing calendars](CALENDARS.md) for timezones, safe reply handling, Rails subscriptions, tasks, journals and free/busy periods. CalInvite requires no separate iCalendar gem.

## Create a task with a reminder

```ruby
task = CalInvite::Todo.new(summary: "Review proposal", dtstart: Time.utc(2027, 4, 1, 12))
task.add(CalInvite::Alarm.new(action: :display, trigger: "-PT15M", description: "Gather notes"))
schedule = CalInvite::Calendar.new(name: "Project")
schedule.add(task)
schedule.to_ics
```

The [calendar guide](CALENDARS.md) also covers Journal, FreeBusy, Timezone, binary attachments and typed property values.

## Recurring meetings and schedules

```ruby
event.update_attributes(
  recurrence: { frequency: :weekly, days: [:monday], count: 6 },
  exception_dates: [Time.utc(2026, 11, 9, 15)],
  reminders: [{ minutes_before: 15, description: "Open the agenda" }]
)

holiday = CalInvite::Event.new(title: "Office closed", all_day: true, start_date: Date.new(2026, 11, 9))
schedule = CalInvite::Calendar.new(name: "Team schedule")
schedule.add_event(event).add_event(holiday)
File.binwrite("team.ics", schedule.to_ics)

event.calendar_urls(providers: [:google, :office365])
CalInvite.supports?(:google, :recurrence) # true
```

Use the file for the full schedule. Google links include the recurrence rule but omit exceptions. See the [provider matrix](CONFIGURATION.md#provider-capabilities).

## Providers

| Provider     | Returns | Notes |
|--------------|---------|-------|
| `:google`    | URL | Opens Google Calendar's "add event" page. |
| `:outlook`   | URL | Outlook.com (personal accounts). |
| `:office365` | URL | Outlook on the web for work/school (Microsoft 365) accounts. |
| `:yahoo`     | URL | One URL per session for multi-day events, separated by newlines. |
| `:ics`       | `.ics` content | Standard iCalendar file; works with Apple Calendar, Thunderbird, Proton, Fastmail and others. |
| `:ical`      | `.ics` content | Same content as `:ics`; kept for Apple Calendar naming. |

Only `:ics` and `:ical` support the `method:` option (omitted by default, or `:publish`, `:request`, `:cancel`, `:reply`, `:counter`, `:decline_counter`). Any other provider name raises `ArgumentError`.

## More examples

```ruby
# Attendees: email strings, or hashes with a display name and RSVP status
CalInvite::Event.new(
  title: "Planning",
  start_time: Time.utc(2026, 11, 2, 15), end_time: Time.utc(2026, 11, 2, 16),
  attendees: ["bob@example.com", { email: "ada@example.com", name: "Ada", partstat: :accepted }],
  show_attendees: true
)

# All-day event
CalInvite::Event.new(title: "Company Offsite", start_time: Time.utc(2026, 12, 4), all_day: true)

# Recurring event, with a reminder 15 minutes before
CalInvite::Event.new(
  title: "Standup",
  start_time: Time.utc(2026, 11, 2, 14), end_time: Time.utc(2026, 11, 2, 14, 15),
  timezone: "Europe/Paris",
  rrule: "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR",
  reminders: [15]
)

# Multi-day event with separate sessions
CalInvite::Event.new(
  title: "Training Workshop",
  multi_day_sessions: [
    { start_time: Time.utc(2026, 3, 1, 13), end_time: Time.utc(2026, 3, 1, 22) },
    { start_time: Time.utc(2026, 3, 2, 14), end_time: Time.utc(2026, 3, 2, 18) }
  ],
  timezone: "America/New_York",
  location: "Training Center"
)
```

Use `event.calendar_urls(:google)` for an array of session links. With the legacy `generate_calendar_url` method, `:ics`, `:ical` and `:yahoo` produce one entry per session. Google and Outlook can only show one range, so they show the whole span, from the first session's start to the last session's end.

Every attribute (`organizer`, `geo`, `busy`, `visibility`, `importance`, `calendar_name`, ...) is listed in [CONFIGURATION.md](CONFIGURATION.md#event-attributes).

## Serving a downloadable .ics file

```ruby
# app/controllers/events_controller.rb
def calendar
  event = CalInvite::Event.new(...)
  file = event.calendar_attachment(filename: "event.ics")
  send_data file.content, type: file.content_type, filename: file.filename, disposition: "attachment"
end
```

## Sending email invites with RSVP

A plain `.ics` attachment opens as a file. To have mail clients show it as a meeting invite with Accept/Decline buttons, you need three things: an `organizer`, `method: :request`, and a matching `method=REQUEST` on the attachment's content type.

```ruby
event = CalInvite::Event.new(
  title: "Design Review",
  start_time: Time.utc(2026, 11, 2, 15), end_time: Time.utc(2026, 11, 2, 16),
  organizer: { name: "Jane Doe", email: "jane@example.com" },
  attendees: ["guest@example.com"],
  show_attendees: true
)

# In your ActionMailer method:
file = event.calendar_attachment(method: :request)
attachments[file.filename] = { mime_type: file.content_type, content: file.content }
```

Save `event.uid`. To reschedule or cancel later, rebuild the event with the same `uid` and a higher `sequence`, then send `method: :request` again (for a reschedule) or `method: :cancel`. See [Updating and cancelling invites](CONFIGURATION.md#updating-and-cancelling-invites). The [Rails example](https://github.com/DashAPI-ai/cal-invite/tree/main/Example/calendar_app) demonstrates private invitations, updates and cancellations.

## Things to know

- Pass `start_time` and `end_time` as UTC `Time`s. `timezone` only controls how the time is displayed. It must be `"UTC"` or an IANA name such as `"America/New_York"`, and defaults to `CalInvite.configuration.timezone` (`"UTC"`).
- Put the physical place in `location` and the video-call link in `url`. Each provider formats them its own way.
- Invalid input raises `ArgumentError`: a misspelled attribute (`locaton:`), an unknown timezone, an end time before the start time, or an unsupported provider.
- CalInvite parses decoded RSVP attachments. Your application handles mail delivery and sender verification. It also can't set options that exist only in the Google and Microsoft APIs, such as guest permissions. See [Tracking RSVPs](CONFIGURATION.md#tracking-rsvps-what-the-gem-does-and-doesnt-do).
- Output is cheap to build, so nothing is cached and it's generated fresh on every call. To cache it in your app, or answer repeat downloads with `304 Not Modified`, see [CACHING.md](CACHING.md).

Global settings:

```ruby
# config/initializers/cal_invite.rb
CalInvite.configure do |config|
  config.timezone = "America/New_York"   # default for events that don't set one
end
```

## Upgrading to v2.0.0

Existing 1.0 event calls keep working. Read the [upgrade guide](UPGRADING.md) and [release notes](RELEASE_NOTES.md) for the new parser and feed options.

## Documentation

- [CONFIGURATION.md](CONFIGURATION.md): every attribute, provider and option, plus guides for email invites, updates and cancellations, RSVP status, COUNTER proposals, and timezones.
- [API reference](https://dashapi-ai.github.io/cal-invite/): generated from the YARD comments (`bundle exec rake rdoc` builds it locally).
- [CACHING.md](CACHING.md): caching output in plain Ruby, Rails, Sinatra, Hanami and Grape, including HTTP caching for `.ics` feeds.
- [CHANGELOG.md](CHANGELOG.md): release history.

## Development

```bash
bin/setup                                                  # install dependencies
bundle exec rake test                                      # full suite (+ coverage report in coverage/)
bundle exec rake test TEST=test/cal_invite/event_test.rb   # one file
bin/console                                                # IRB with the local lib/ loaded
```

To try unreleased changes in the [example Rails app](https://github.com/DashAPI-ai/cal-invite/tree/main/Example/calendar_app#readme), temporarily replace the published dependency with `gem "cal-invite", path: "../../"` and run `bundle install`. Switch it back before committing.

To release, bump `lib/cal_invite/version.rb`, update `CHANGELOG.md`, merge to `main`, and push a `vX.Y.Z` tag. CI then runs the tests, publishes the gem to RubyGems and deploys the docs.

## Contributing

Bug reports and pull requests are welcome on [GitHub](https://github.com/DashAPI-ai/cal-invite). Please add tests for your change and run `bundle exec rake test` before opening a PR. To report a security issue, see [SECURITY.md](SECURITY.md). Everyone taking part in the project is expected to follow the [code of conduct](CODE_OF_CONDUCT.md).

## Sponsor

CalInvite is sponsored by [DashAPI](https://dashapi.ai).

<a href="https://dashapi.ai">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/sponsors/dashapi-logo-dark.svg">
    <img src="assets/sponsors/dashapi-logo-light.svg" alt="DashAPI" width="140">
  </picture>
</a>

## License

Released under the [MIT License](https://opensource.org/licenses/MIT).
