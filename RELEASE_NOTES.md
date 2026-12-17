# CalInvite 2.0.0

Read and edit incoming invitations with [Calendar.parse](CALENDARS.md) and extract a single attendee response with Calendar.parse_reply. The native Ruby implementation keeps the existing runtime dependencies. The test suite also runs independently of the icalendar gem.

Version 2.0 expands CalInvite from invitation generation to editing whole calendar documents. The 1.0 Event API remains supported.

## New in 2.0

- Build and edit tasks, journals, availability and reminders with Todo, Journal, FreeBusy and Alarm. Parse typed periods, durations, offsets, rule fields, addresses, URIs and binary attachments.
- Resolve local times using embedded Timezone definitions. Explicit transitions and common YEARLY rules are supported. See the [guide](CALENDARS.md) for limits.
- Use strict validation for supported properties, alarm rules, date types and participant parameters. Check your own fixtures when migrating from another parser.
- Set PRODID globally or on an event or collection. The default remains `-//CalInvite//EN`.
- Publish subscriptions with calendar metadata, a source URL and refresh interval. Create tasks, journal entries, free/busy periods and custom timezone definitions.
- Specify duration in seconds, timestamps, contacts, resources, related events, priority, comments, request status, color, images and custom X- properties.
- Describe delegation, group membership and proxy senders. Schedule repeating, absolute, end-relative, audio or email alarms.

Read the [configuration examples](CONFIGURATION.md) and [upgrade guide](UPGRADING.md). Applications still handle mail delivery, authentication, revision checks and storage. Calendar clients decide which alarms and feed hints to honor.

## CalInvite 1.0.0

Build a conference schedule, send a recurring invitation or offer links to four web calendars from the same Ruby event. CalInvite runs without Rails or an ActiveSupport runtime dependency. It performs no network requests.

### What you can build

- Create recurring events with weekday names, exclusions, additional dates and individual replacements. Raw RRULE input remains available.
- Export a whole schedule through CalInvite::Calendar. Each independent session has a distinct UID.
- Generate provider links with calendar_urls and check feature support with CalInvite.supports?.
- Generate email attachments with matching calendar and MIME methods. Mark participants optional, add an agenda link, label a conference, set categories or customize display reminders.
- Use Date values for all-day events. The end date is exclusive, including across leap days and clock changes.

### Correctness and security

- Normalized scheduling methods prevent conflicting cancellation status and reject unexpected header values. Only requests ask for RSVP.
- Event validation checks mailboxes, URLs, recurrence rules, numeric ranges, text encoding and control characters. Failed updates leave the original event unchanged.
- Timezone definitions use transitions around the event dates. Time conversion leaves caller-owned objects untouched.
- Google recurrence links have one RRULE prefix. Yahoo links retain the virtual meeting URL across all event types.
- The Rails demo restricts meeting administration, sends separate invitations per recipient and rejects stale revisions. The illustrative inbound email endpoint has been removed.

### Migrating from 0.3.x

See the [v1.0.0 upgrade guide](UPGRADING.md) for code samples and rollout checks.

1. Remove cache_store, cache_prefix, cache_expires_in and webhook_secret from initializers. Keep caching and inbound verification in your application. Replace ::BaseProvider with CalInvite::Providers::BaseProvider. Require ActiveSupport explicitly if you use its extensions.
2. Omit the method for ordinary downloads. They now omit METHOD and the corresponding MIME parameter. Explicit PUBLISH requires an organizer and suppresses attendees. Other scheduling methods require an organizer, attendees and show_attendees set to true. REPLY, COUNTER and DECLINECOUNTER accept one attendee in this implementation. Save UID and sequence when sending invitations.
3. Supply individual plain ASCII mailboxes with optional separate Unicode display names. Use absolute HTTP or HTTPS URLs without credentials. Remove blank optional fields or pass nil. Set visibility, boolean flags and sequence explicitly to valid values. Handle CalInvite::ValidationError, a subclass of ArgumentError.
4. Pass UTC Time values for timed events, and Date values for start_date and end_date. A same-day end becomes the following date. Separate all-day events from timed sessions. Provide a persistent uid per session if ordering can change. Previous multi-session invitations shared one UID, so verify existing imports before resending.
5. Use either recurrence or rrule. Check the supported fields and timezone horizon in [CONFIGURATION.md](CONFIGURATION.md). Clients decide how they display optional metadata and invitation actions.
6. In the Rails demo set CAL_INVITE_ADMIN_PASSWORD and CAL_INVITE_ORGANIZER. Review the [example setup](https://github.com/DashAPI-ai/cal-invite/tree/main/Example/calendar_app#readme) before enabling mail delivery.

The existing generate_calendar_url API and the ical and ics_content aliases remain available. The documented 1.x public API follows semantic versioning. Provider endpoints and timezone data can change independently.
