# CalInvite 0.3.3 review for 1.0.0

Local audit inventory, not a list of proven vulnerabilities. Reproduced C1, C2, C3 and C6. GitHub reported one moderate selector-parser advisory in the example. Header impact depends on downstream handling. Verify each item before claiming resolution.

## Security
S1 Download method header injection risk
S2 Shared method allowlist
S3 Mailbox and recipient delimiter validation
S4 Meeting URL scheme and syntax
S5 Recurrence grammar and combinations
S6 Control characters and UTF-8
S7 UID validity and TEXT escaping
S8 Coordinates, sequence and alarm ranges
S9 Resource limits
S10 Unencoded unused attendee helper

## Correctness
C1 String cancel emits confirmed
C2 Sessions reuse UID
C3 Empty all-day ranges
C4 Timezone generated relative to today
C5 Historical and irregular transitions, silent failures
C6 Google double RRULE
C7 Yahoo drops links
C8 RSVP by method
C9 RFC 5546 method fields
C10 Calendar arithmetic
C11 Caller time mutation
C12 Session URL consistency

## API
A1 Cache settings removal
A2 Global BaseProvider removal
A3 Unused webhook_secret
A4 Typed validation errors
A5 Atomic updates
A6 Input types
A7 Provider duplication
A8 Runtime dependency review

## Features
F1 Recurrence builder
F2 EXDATE, RDATE and occurrence overrides
F3 Native dates
F4 Calendar collections
F5 Roles and resource types
F6 Conference metadata
F7 URI attachments
F8 Categories
F9 Status
F10 Structured alarms
F11 Capability discovery
F12 Session links

## Developer experience
D1 to_ics
D2 calendar_url
D3 calendar_urls
D4 Download metadata
D5 Attachment metadata
D6 Validation diagnostics
D7 Signatures
D8 Provider discovery

## Verification
T1 Independent parser
T2 Scheduling conformance
T3 Injection regressions
T4 DST and historical fixtures
T5 Google, Gmail, Outlook desktop/web/365, Apple Calendar/Mail, Thunderbird, Yahoo, iOS and Android client checks
T6 Update and cancellation lifecycle
T7 Ruby and ActiveSupport CI coverage
T8 Performance and randomized tests

## Example
E1 GHSA-rj75-hqrm-r3gf
E2 Meeting authorization
E3 Disable unverified inbound replies
E4 Prevent forged attendees
E5 Commit cancellation before queueing
E6 Lock revisions and prevent stale mail
E7 Organizer identity and mail abuse
E8 Privacy and integration tests

## Release
R1 Migration guide
R2 Provider matrix
R3 RFC limitations
R4 Rails and standalone examples
R5 RubyGems trusted publishing
R6 Required release checks and protected main
R7 Dependency auditing and package tests
R8 Support policy and SemVer

Keep OAuth, inbound processing, storage, caches, delivery, scheduling engines, executable alarms and network fetching outside the gem. Verify release candidate before stable publication.

## Release verification — 2026-12-17

Released v1.0.0 from main 0d74ce2 after the owner manually merged PR #47 and approved publication. No GitHub review was recorded. All main workflows passed after retrying Pages. Tag workflow 50106805448 published the gem and documentation. Verified the public package, 84 gem tests and 9 Rails tests. No open Dependabot alerts at verification time. Only main remains.

## Remaining verification and operational limits

- T5: Generated and independently parsed fixtures under tmp/1.0.0-acceptance. Real calendar and mail clients have not been tested. Import the schedule into a disposable calendar and verify local times across the March DST change, the excluded occurrence and the all-day event. Check request, update and cancellation in sequence using controlled test accounts. Do not send to fixture addresses.
- R5: The workflow supports OIDC using the RUBYGEMS_TRUSTED_PUBLISHING repository variable. Configure the publisher for DashAPI-ai/cal-invite and main.yml on RubyGems before enabling it. This release used the existing credential. Retire the token only after verifying OIDC.
- R6: The publication workflow gates tests, lint, audit, package and main/tag identity. Branch protection was unchanged. No public prerelease was published.
- C5/C9: Timezone forecast without UNTIL covers ten additional years. Supported scheduling profiles are documented in CONFIGURATION.md. No claim of full RFC certification or third-party UI compatibility.
- S9/T8: Input and serialization limits and randomized Unicode coverage are included. No production load benchmark or independent security assessment was performed.
- GitHub warns that some Pages actions targeting Node 20 now run on Node 24. Deployments succeeded.
