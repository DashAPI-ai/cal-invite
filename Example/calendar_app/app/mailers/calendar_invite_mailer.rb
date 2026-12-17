# frozen_string_literal: true

# app/mailers/calendar_invite_mailer.rb
class CalendarInviteMailer < ApplicationMailer
  def event_invitation(event)
    @event = event

    file = event.calendar_attachment(filename: "event.ics")
    attachments[file.filename] = { mime_type: file.content_type, content: file.content }

    mail(
      to: @event.attendees,
      subject: @event.title,
      content_type: "text/html"
    )
  end
end
