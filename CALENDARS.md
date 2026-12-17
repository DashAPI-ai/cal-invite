# Reading and editing calendars

CalInvite 2.0 reads decoded iCalendar content from a String or IO. It uses Ruby's standard library and requires no separate calendar gem. It never opens a URL, executes an alarm or connects to a mailbox.

## Moving from Icalendar::Calendar.parse

Replace the parser call with `CalInvite::Calendar.parse`. The result is an array because one attachment can contain several calendars. Each calendar and its children are editable `CalInvite::Component` objects.

```ruby
require "cal_invite"

calendars = File.open("invite.ics", "rb") { |file| CalInvite::Calendar.parse(file) }
calendars.each do |calendar|
  puts calendar.ip_method.to_s
  calendar.events.each do |event|
    puts [event.uid, event.sequence, event.status, event.organizer].map(&:to_s)
    puts event.dtstart&.raw, event.dtend&.raw, event.recurrence_id&.raw
    puts event.dtstart&.ical_params&.fetch("tzid", nil)
    puts event.rrule.map(&:to_s)
    puts "Has reminders" if event.has_alarm?
    event.attendee.each do |person|
      puts [person.to_s, person.ical_params["cn"], person.ical_params["partstat"]].inspect
    end
  end
end
```

Single properties return a `CalInvite::Value` or nil. Repeated properties such as `attendee`, `rrule` and `comment` return arrays, one entry per content line. Component lists include `events`, `todos`, `journals`, `freebusys`, `timezones` and `alarms`. Use `values("X-TEAM")` for arbitrary properties. Parameter names are lowercase and their values are arrays, including for one address. Use `ip_method`, `ip_class` and `ip_name` for METHOD, CLASS and NAME.

- `raw` preserves the unfolded wire value. Use it for recurrence rules, lists, periods, offsets and durations.
- `value` returns decoded text, an Integer for numeric fields like SEQUENCE, an array for a line with several recurrence dates, a Date for an all-day start, a UTC Time for a Z timestamp or a DateTime holding the local wall clock. Explicit BOOLEAN, INTEGER and FLOAT extension values also have Ruby types. The DateTime's zero offset is a placeholder. Read TZID before converting. A floating time has no TZID.
- Call `calendar.utc_time(event.dtstart)` to resolve a UTC or timezone-qualified timestamp. See [Resolving a wall clock](#resolving-a-wall-clock) for custom definitions and daylight-saving behavior.
- The API covers the invite fields above. Applications using other gems' object classes, recurrence expansion or timezone conversion methods should review those calls before switching.

## Editing a document

```ruby
calendar = calendars.fetch(0)
event = calendar.events.fetch(0)
event.summary = "Updated agenda"
event.set("LOCATION", "Board room", language: "en")
event.append("COMMENT", "Arrive early")
event.set("X-TEAM", nil) # remove all occurrences
updated = calendar.to_ics
```

Use `set` to replace a property or `append` to add a value. Supply a Time for UTC, a Date for a DATE value, or a local wire string with a TZID parameter. For example, `event.set("DTSTART", "20270401T090000", tzid: "Office")`. Property order, folding and parameter quoting can change on export. Preserve the original bytes separately for signed mail. Update SEQUENCE and DTSTAMP before sending a revision.

Parsing accepts LF or CRLF, folded lines, quoted parameters, RFC 6868 escapes, and UTF-8. Input limits are 16 MiB, 100,000 logical lines and 1 MiB per unfolded line, 4,096 parameter values per line, 1,000 dates or periods per list and 100,000 parameter values and list entries combined per input. Invalid structure raises `CalInvite::ParseError`. Pass `strict: true` to check supported component properties, required fields, duplicate singletons, dates and common conflicts. The same checks run on document export by default. Use `to_ics(strict: false)` to preserve unfamiliar properties. Strict validation covers the supported subset and does not certify full RFC or scheduling compliance.

## Applying a reply

Extract the decoded text/calendar MIME part in your mail receiver. For one responding attendee on one event, use the checked shortcut.

```ruby
reply = CalInvite::Calendar.parse_reply(decoded_part)
# reply.uid, reply.sequence, reply.recurrence_id, reply.organizer,
# reply.attendee, reply.partstat (e.g. :accepted)
```

Authenticate the delivery and sender. Match the organizer, event UID, occurrence, attendee and current sequence to your records. Reject stale and replayed responses before writing in a transaction. The shortcut expects a single METHOD:REPLY, explicit PARTSTAT and mailto addresses. Missing SEQUENCE means zero. Use the general parser for multi-event replies. CalInvite does not verify identities, process MIME or store responses.

## Publishing a subscription in Rails

Serve the calendar at a stable HTTPS URL. Set the refresh interval in seconds. Clients choose when to refresh. Use persistent event UIDs and keep private feeds behind appropriate access controls.

```ruby
def show
  feed = CalInvite::Calendar.new(
    name: "Public talks", uid: "talks@example.org",
    description: "Upcoming lectures", categories: ["Lectures"],
    url: "https://example.org/talks", source: "https://example.org/talks.ics",
    refresh_interval: 3600, color: "blue", image: "https://example.org/logo.png",
    prodid: "-//DashAPI//Dashee//EN"
  )
  Talk.published.find_each do |talk|
    feed.add_event(CalInvite::Event.new(
      uid: "talk-#{talk.id}@example.org", title: talk.title,
      start_time: talk.starts_at.utc, end_time: talk.ends_at.utc,
      last_modified: talk.updated_at.utc
    ))
  end
  send_data feed.to_ics, type: "text/calendar; charset=utf-8",
            disposition: "inline", filename: "talks.ics"
end
```

The collection must contain at least one component. Supply calendar-level `last_modified:` for a feed revision or `custom_properties:` for X- fields. A name emits both NAME and X-WR-CALNAME. See [caching](CACHING.md) for HTTP validators.

## Tasks, journals, availability and custom timezones

Use the same classes to build a calendar or edit imported components. New tasks, journal entries and availability reports get a UID and UTC timestamp. Supply your persisted values when updating an existing record. Parsing never invents missing identifiers.

```ruby
calendar = CalInvite::Calendar.new(name: "Project")
stamp = Time.utc(2027, 4, 1, 12)
task = CalInvite::Todo.new(uid: "task@example.org", summary: "Review proposal",
                           dtstart: stamp, due: stamp + 7200, percent_complete: 25)
task.add(CalInvite::Alarm.new(action: :display, trigger: "-PT15M",
                              description: "Gather notes"))
calendar.add(task)
calendar.add(CalInvite::Journal.new(description: "Proposal received", dtstart: stamp))

availability = CalInvite::FreeBusy.new
availability.add_period(stamp, stamp + 3600, type: :busy_tentative)
calendar.add(availability)

zone = CalInvite::Timezone.new(tzid: "Office")
zone.add("STANDARD", dtstart: "20071104T020000", tzoffsetfrom: "-0400",
         tzoffsetto: "-0500", rrule: "FREQ=YEARLY;BYMONTH=11;BYDAY=1SU")
zone.add("DAYLIGHT", dtstart: "20070311T020000", tzoffsetfrom: "-0500",
         tzoffsetto: "-0400", rrule: "FREQ=YEARLY;BYMONTH=3;BYDAY=2SU")
calendar.add(zone)
task.set("DTSTART", "20270401T080000", tzid: "Office")
task.set("DUE", "20270401T100000", tzid: "Office")
ics = calendar.to_ics
```

Free/busy periods describe supplied availability. Supported types are `:busy`, `:free`, `:busy_tentative` and `:busy_unavailable`. The library performs no calendar queries. A Time trigger is absolute. For relative alarms use a signed duration, with `related: "END"` on TRIGGER when appropriate. The generic `calendar.add("VTODO")` block API remains available.

### Resolving a wall clock

```ruby
document = CalInvite::Calendar.parse(ics, strict: true).first
due = document.todos.first.due
document.utc_time(due)                  # 2027-04-01 14:00 UTC
office = document.timezones.first
office.offset_at(Time.utc(2027, 4, 1))  # -14400 seconds
office.utc_to_local(Time.utc(2027, 4, 1, 14))
office.local_to_utc(DateTime.new(2027, 4, 1, 10))
```

The resolver prefers embedded definitions, then looks up IANA identifiers in TZInfo. Verify historical coverage because the earliest embedded offset can disagree with IANA records. Exchange 1601 placeholders and historical Thunderbird local transition cutoffs are handled during conversion. Strict validation still requires UTC observance cutoffs. For embedded zones, a repeated local hour resolves to its first occurrence. A skipped hour uses the pre-transition offset per RFC 5545. A floating date-time requires an application-selected timezone. For IANA fallback, ambiguous or nonexistent local times raise `InvalidTimezoneError`.

Embedded definitions support DTSTART, explicit RDATEs and YEARLY transitions with INTERVAL, COUNT, UTC UNTIL, BYMONTH, BYDAY, BYMONTHDAY and BYSETPOS. Day selectors require BYMONTH. Resolution has a budget of 10,000 combined transition years and occurrences. Unsupported rule shapes raise `InvalidTimezoneError` during conversion. Use `Event.new(timezone: ...)` for regular IANA invitations.

### Property values

| Property | Accessors |
| --- | --- |
| DURATION or a relative TRIGGER | `seconds`, `days`, `clock_seconds`. The total assumes 24 hours per day. |
| TZOFFSETFROM, TZOFFSETTO | `seconds` east of UTC |
| RRULE | `frequency`, `interval`, `count`, `parts["BYDAY"]` |
| FREEBUSY, RDATE with VALUE=PERIOD | `entries` returns periods with `period_start` and either `explicit_end` or `duration` |
| ORGANIZER, ATTENDEE | `uri` and `email` for mailto addresses |
| URL, URI attachments and other links | `uri` returns a Ruby URI |
| ATTACH or IMAGE with VALUE=BINARY | `value` returns decoded bytes. `raw` retains the Base64 data. |

Use `task.attach_binary(bytes, content_type: "application/pdf")` for embedded files up to 750,000 bytes, or add `property: "IMAGE"` for an image. URI attachments remain the default for Event. Review imported URLs, attachments, participants and alarms before sharing an edited calendar. Treat decoded binary content as untrusted.
