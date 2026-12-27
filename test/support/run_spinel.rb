# frozen_string_literal: true

# Missing binaries would turn the native suite into omissions or CRuby tests.
abort "Expected an executable WARDITE_SPINEL_BIN" unless File.executable?(ENV.fetch("WARDITE_SPINEL_BIN", ""))

Dir[File.expand_path("../e2e/spinel*_test.rb", __dir__)].each { |path| require path }
