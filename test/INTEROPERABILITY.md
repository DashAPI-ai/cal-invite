# CalInvite 2.0.0 audit

December 17, 2026 · Ruby 4.0.8 · packaged gem

## Inbound files

Public test files were selected by PRODID and deduplicated by content. The sample includes deliberately invalid and modified fixtures. These results describe the sample. They cannot predict acceptance rates for live mail.

| Producer family | Files | Read and re-exported | Also passed strict validation |
| --- | ---: | ---: | ---: |
| Apple Calendar and iCal | 26 | 24 | 16 |
| Google Calendar | 21 | 19 | 14 |
| Outlook | 4 | 3 | 3 |
| Microsoft Exchange and CDO | 13 | 11 | 6 |
| Mozilla including Thunderbird | 9 | 8 | 2 |
| Total | 73 | 65 | 41 |

The check parsed each file, exported with `strict: false`, reparsed and compared normalized content lines. It then ran document validation. The eight read failures included invalid dates, an empty EXDATE, an unmatched END, broken parameter quoting, a malformed RRULE and a relative URL. Keep strict validation enabled for outbound documents. Permissive reading alone does not establish a trustworthy invitation.

The audit added handling for escaped Apple map titles, legacy sound names and alarm timestamps, Google birthday dates, Exchange 1601 observance placeholders and historical Thunderbird local UNTIL cutoffs. All six unique Thunderbird alarm samples resolved to the TZInfo instant for their first zoned event. Their nonstandard cutoff values still fail strict validation.

Of 45 first starts sampled by file and distinct TZID, 29 matched TZInfo, 10 resolved with embedded rules without an IANA comparison and five could not resolve (two date-only starts, a blank zone and two unmapped Windows display names). One invalid Apple OZMovies fixture defines Sydney transitions starting in 2006 with a prior offset of zero. For its 2003 event the embedded definition disagrees with TZInfo. Check source timezone coverage before using historical instants.

## Outbound and security checks

Mozilla ical.js independently read eight exports covering plain downloads, all six scheduling methods and a feed containing a task, alarm, journal and free/busy report. Checks included the UTC start, recurrence count, duration, attendee, UID, summary, method and feed component presence. No live client UI, email delivery or RSVP synchronization tests were performed.

A deterministic 5,000-case mutation run on a reply returned a reply or ParseError for every case. This checks exception handling only. The parser now limits expanded parameter and list values across the input. The offline regression cases live in `test/cal_invite/client_compatibility_test.rb`.

Bundler Audit with ruby-advisory-db revision c2de64013901a1004960c1c4c9762fbf88da00dc reported no known advisories in the main lockfile, Rails 8.1 test bundle or example application. Local untracked Rails 6.0, 7.0 and 8.0 compatibility lockfiles produced 90, 76 and 67 findings respectively, including [Active Storage](https://github.com/advisories/GHSA-f3w6-w445-fwh9) and [websocket-driver](https://github.com/advisories/GHSA-pf93-24xc-xgxc) critical advisories in each. These test bundles are excluded from the gem. Keep them isolated, refresh dependencies where supported and audit the exact deployed application lockfile.

## Public fixture sources

The audit used regular .ics files up to 500,000 bytes with Apple, Google, Mozilla, Lightning, Thunderbird, Microsoft or Outlook product identifiers. External files and parsers are excluded from the gem and the regression suite.

- [Mozilla ical.js](https://github.com/mozilla-comm/ical.js/tree/e6b2e61930d819ff72a7e5b399d52c8b92131106)
- [Python iCalendar test data](https://github.com/collective/icalendar/tree/6764f519c2f5b49057d867639de7031e01e106e1)
- [ical4j](https://github.com/ical4j/ical4j/tree/0d90ce298ff11c2a2ce9e9abca024c8a5f6813c7)
- [node-ical](https://github.com/jens-maus/node-ical/tree/8905deaa573c8398e3c40c8b01decf8876775c79)
