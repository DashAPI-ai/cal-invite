# frozen_string_literal: true

require "rubygems/package"
require "tmpdir"

package = Gem::Package.new(ARGV.fetch(0))
abort "Unexpected gem" unless package.spec.name == "cal-invite"
abort "Private development files included" if package.spec.files.any? { |f| f.start_with?("Example/", "V1-FINDINGS") }

Dir.mktmpdir do |directory|
  package.extract_files(directory)
  $LOAD_PATH.unshift(File.join(directory, "lib"))
  require "cal_invite"
  source = CalInvite::Event.instance_method(:to_ics).source_location.first
  abort "Loaded checkout instead of packaged gem" unless File.identical?(source, File.join(directory, "lib/cal_invite/event.rb"))
  abort "Version mismatch" unless CalInvite::VERSION == package.spec.version.to_s
  abort "ActiveSupport loaded" if defined?(ActiveSupport)

  event = CalInvite::Event.new(title: "Demo", all_day: true, start_date: Date.new(2027, 1, 1))
  abort "Calendar serialization failed" unless event.to_ics.end_with?("END:VCALENDAR\r\n")
  parsed = CalInvite::Calendar.parse(event.to_ics, strict: true).first
  abort "Calendar parse failed" unless parsed.events.first.uid.to_s == event.uid
  calendar = CalInvite::Calendar.new
  task = CalInvite::Todo.new(summary: "Packaged task")
  calendar.add(task)
  imported = CalInvite::Calendar.parse(calendar.to_ics, strict: true).first.todos.first
  abort "Typed component failed" unless imported.is_a?(CalInvite::Todo) && imported.uid == task.uid
  abort "icalendar loaded at runtime" if defined?(Icalendar)
  abort "Provider smoke test failed" unless event.calendar_urls.size == 4
end
