# Calendar App Example

This example application demonstrates how to use the [cal-invite](https://github.com/DashAPI-ai/cal-invite) gem to generate calendar invites across multiple platforms. The app shows different types of calendar events and how to integrate them with various calendar providers.

## Access and delivery

Use CalInvite 1.x. Calendar previews are public. Meeting management and test mail require HTTP Basic authentication over HTTPS or localhost. Set `CAL_INVITE_ADMIN_PASSWORD` to a strong secret and sign in as `admin`. Without a password these endpoints return 403. Set `CAL_INVITE_ORGANIZER` to an address you control before enabling delivery. The demo defaults to organizer@example.com.

Each invite includes only its recipient. Administrative downloads include the full guest list. Revisions use a lock and sequence check. Workers skip obsolete messages. No inbound reply endpoint is exposed. For multi-user deployments replace the single administrator with application authentication and record-level authorization.

## Installation

Run these commands in `Example/calendar_app` with Ruby, Bundler, Node.js and npm installed.

```sh
bundle install
npm ci --ignore-scripts
bin/rails db:prepare
bin/dev
```

For an existing installation run `bundle update cal-invite --conservative` and repeat `npm ci --ignore-scripts`. See the [1.0.0 upgrade guide](../../UPGRADING.md). The app uses the published `cal-invite` 1.x gem. For local gem development switch to the commented path dependency temporarily and restore the published dependency before committing.

Tailwind CSS 4 provides container queries. The forms and typography plugins come from npm. Typography pins an older selector parser, so the package override keeps the patched 6.x version. Run `bin/rails tailwindcss:build` and `bin/rails test` after dependency updates.

## Try the examples

- Download the team schedule to import a weekly meeting and a company holiday from one file. The third Monday is excluded. The schedule uses `CalInvite::Calendar`.
- Compare the recurring event’s web links with its file. Web providers vary in their support for rules, exceptions and alarms.
- Open the all-day event to see an exclusive end date without a time conversion.
- Download the RSVP example and inspect the matching `METHOD:REQUEST` and MIME method parameter. Ordinary downloads omit both.
- Try the basic, video and full-feature examples to compare physical locations, meeting URLs and guest lists.

## Generating invitations

```ruby
event = CalInvite::Event.new(
  title: "Weekly planning",
  start_time: Time.utc(2027, 3, 8, 18),
  end_time: Time.utc(2027, 3, 8, 18, 30),
  timezone: "America/Los_Angeles",
  recurrence: { frequency: :weekly, days: [:monday], count: 4 },
  exception_dates: [Time.utc(2027, 3, 22, 17)]
)

event.calendar_url(:google)
event.to_ics
file = event.calendar_attachment(filename: "planning.ics")
```

The meeting stays at 10 AM Pacific when daylight saving time begins. See `CalendarsController#download_ics` for preserving the MIME method in Rails responses and `MeetingMailer#invite` for sending a private request or cancellation.

## Contributing

Feel free to submit issues and enhancement requests through the main [cal-invite repository](https://github.com/DashAPI-ai/cal-invite).

## License

This example application is available as open source under the terms of the MIT License.
