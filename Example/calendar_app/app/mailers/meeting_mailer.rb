# frozen_string_literal: true

# Sends real RFC 5545 meeting requests/cancellations for a Meeting record.
#
# The two things that must agree for Gmail/Outlook/Apple Mail to render
# Accept/Decline actions (or process a cancellation) instead of a plain
# attachment: the METHOD inside the .ics content, and the `method=` parameter
# on the attachment's Content-Type header. See CONFIGURATION.md's "Email
# meeting invites (RSVP-capable)".
class MeetingMailer < ApplicationMailer
  def invite(recipient, revision)
    @meeting = recipient.meeting.reload
    return unless @meeting.sequence == revision

    method = @meeting.status == "cancelled" ? :cancel : :request
    event = @meeting.to_cal_event(recipients: [recipient])
    file = event.calendar_attachment(method: method)
    attachments[file.filename] = { mime_type: file.content_type, content: file.content }

    mail(to: recipient.email, from: @meeting.organizer_email,
         subject: method == :cancel ? "Cancelled: #{@meeting.title}" : @meeting.title)
  end
end
