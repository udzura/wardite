# frozen_string_literal: true

require_relative "../support/test_helper"
require_relative "../support/efflorescence_helper"
require_relative "../support/atomic_cases"

class WarditeSpinelAtomicTest < Test::Unit::TestCase
  include EfflorescenceHelper
  include AtomicCases

  attribute :spinel_compile, true, keep: true

  test "native atomics and shared memory across instances" do
    binary = ENV["WARDITE_SPINEL_BIN"]
    omit "Run make spinel-test to test the native executable" unless binary
    root = File.expand_path("../..", __dir__)
    Dir.mktmpdir("wardite-spinel-atomic") do |dir|
      file = File.join(dir, "atomic.wasm")
      File.binwrite(file, compile_efflorescence_wat(atomic_matrix))
      2.times do
        output, status = Open3.capture2e(binary, "--mir-cache", dir, "--invoke", "run", file)
        assert status.success?, output
        assert_include output, "I32(42)"
      end
      File.binwrite(file, compile_efflorescence_wat(THREADS))
      worker = File.join(dir, "worker")
      output, status = Open3.capture2e(ENV.fetch("SPINEL", "spinel"), "--strict-require", "-O2",
        "-I#{root}/lib", File.join(root, "test/spinel/atomic.rb"), "-o", worker)
      assert status.success?, output
      output, status = Open3.capture2e({"SPINEL_WORKERS" => "2"}, worker, file)
      assert status.success?, output
      assert_include output, "shared memory passed"
    end
  end
end
