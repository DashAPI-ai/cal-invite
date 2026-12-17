# test/cal_invite/configuration_test.rb
require 'test_helper'

module CalInvite
  class ConfigurationTest < Minitest::Test
    def test_removed_settings
      %i[cache_store cache_prefix cache_expires_in webhook_secret].each do |name|
        refute_respond_to Configuration.new, "#{name}="
      end
    end

    def test_cache_helpers_are_gone
      refute CalInvite.respond_to?(:fetch_from_cache)
      refute defined?(CalInvite::Caching)
    end
  end
end
