# frozen_string_literal: true

# Demonstrates the persistence pattern CalInvite expects host apps to own:
# a stable `uid` (generated once, reused on every subsequent send) and a
# `sequence` counter (bumped on every reschedule/cancel). See
# CONFIGURATION.md's "Updating and cancelling invites" for the underlying
# iCalendar rules this maps to.
class Meeting < ApplicationRecord
  has_many :meeting_attendees, dependent: :destroy

  validates :title, :start_time, :end_time, :organizer_name, :organizer_email, presence: true

  before_validation :assign_uid, on: :create

  # Builds the CalInvite::Event for this meeting's *current* state, reusing
  # the persisted uid/sequence so mail clients tie it back to prior sends.
  def to_cal_event(recipients: meeting_attendees)
    CalInvite::Event.new(
      title: title,
      start_time: start_time.utc,
      end_time: end_time.utc,
      location: location,
      url: video_url.presence,
      description: description,
      timezone: timezone,
      organizer: { name: organizer_name, email: organizer_email },
      attendees: recipients.map { |a| { email: a.email, name: a.name, partstat: a.partstat.to_sym } },
      show_attendees: true,
      uid: uid,
      sequence: sequence
    )
  end

  validate :valid_calendar

  def revise!(attributes, expected: sequence)
    with_lock do
      raise ActiveRecord::RecordInvalid.new(self) if status == "cancelled" || sequence.to_s != expected.to_s
      update!(attributes.to_h.merge(sequence: sequence + 1))
    end
  end

  def cancel!(expected: sequence)
    revise!({ status: "cancelled" }, expected: expected)
  end

  def queue_invitations
    revision = sequence
    ActiveRecord.after_all_transactions_commit do
      meeting_attendees.each do |recipient|
        MeetingMailer.invite(recipient, revision).deliver_later
      end
    end
  end

  private

  def valid_calendar
    return unless start_time && end_time
    to_cal_event
  rescue CalInvite::ValidationError => error
    errors.add(:base, error.message)
  end

  def assign_uid
    self.uid ||= "#{SecureRandom.uuid}@cal-invite-example"
  end
end
