# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "minitest/autorun"

# Configure SimpleCov
require "simplecov"
SimpleCov.start do
  respond_to?(:skip) ? skip("/test/") : add_filter("/test/")
  enable_coverage :branch
end

require "cal_invite"

# Reset configuration before tests
CalInvite.reset_configuration!

# Set up CalInvite configuration for tests
CalInvite.configure do |config|
  config.timezone = 'UTC'
end
