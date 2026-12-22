# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"
require_relative "support/efflorescence_helper"

class EfflorescenceStackLimitsTest < Test::Unit::TestCase
  include EfflorescenceHelper
  VM = Wardite::Efflorescence::VM

  test "the default fits Prism startup without changing the frame limit" do
    assert_equal 1_048_576, VM::MAX_CALLER_SLOTS
    assert_equal 8192, VM::MAX_CALL_FRAMES
  end

  test "the constant is read once at load time and must be positive" do
    ["37", "0", "-1"].each do |value|
      code = "WARDITE_MAX_CALLER_SLOTS = #{value}\n" + <<~RUBY
        require "wardite"
        puts Wardite::Efflorescence::VM::MAX_CALLER_SLOTS
      RUBY
      output, status = Open3.capture2e({"WARDITE_MAX_CALLER_SLOTS" => "99"},
        RbConfig.ruby, "-I#{File.expand_path('../lib', __dir__)}", "-e", code)
      if value == "37"
        assert_predicate status, :success?, output
        assert_equal "37\n", output
      else
        assert_false status.success?
        assert_include output, "WARDITE_MAX_CALLER_SLOTS must be positive"
      end
    end
  end
end
