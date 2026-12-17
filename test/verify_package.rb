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
  abort "Version mismatch" unless CalInvite::VERSION == package.spec.version.to_s
  abort "ActiveSupport loaded" if defined?(ActiveSupport)

  event = CalInvite::Event.new(title: "Demo", all_day: true, start_date: Date.new(2027, 1, 1))
  abort "Calendar serialization failed" unless event.to_ics.end_with?("END:VCALENDAR\r\n")
  abort "Provider smoke test failed" unless event.calendar_urls.size == 4
end
