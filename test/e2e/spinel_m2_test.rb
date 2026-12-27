# frozen_string_literal: true

require_relative '../support/test_helper'
require 'open3'
require_relative '../support/efflorescence_helper'
require_relative '../support/efflorescence_m2_cases'

class WarditeSpinelM2Test < Test::Unit::TestCase
  include EfflorescenceHelper
  ROOT = File.expand_path('../..', __dir__)
  MODES = [[], ['--mir-disable', 'all'], ['--mir-disable', 'frames'], ['--mir-profile']].freeze

  def setup
    @binary = ENV['WARDITE_SPINEL_BIN']
    omit 'Run make spinel-test to test the native executable' unless @binary
    assert File.executable?(@binary)
  end

  def with_wasm(wat)
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'input.wasm')
      File.binwrite(file, compile_efflorescence_wat(wat))
      yield file
    end
  end

  test 'M2 globals snapshots and recursive calls in every native configuration' do
    with_wasm(EfflorescenceM2Cases::GLOBAL_WAT) do |file|
      MODES.each do |mode|
        [['get', [], 7], ['snapshot', [], -1], ['recursive', [3], 24], ['fixed', [], -1]].each do |export, args, expected|
          out, err, status = Open3.capture3(@binary, '--new-engine', *mode, '--invoke', export, '--', file, *args.map(&:to_s))
          assert status.success?, err
          assert_equal '', out
          assert_include err, "return value: I32(#{expected})\n"
        end
      end
    end
  end

  attribute :spinel_compile, true
  test 'M2 byte widths endpoint traps and unchanged memory on native API' do
    with_wasm(EfflorescenceM2Cases::MEMORY_WAT) do |file|
      Dir.mktmpdir do |dir|
        worker = File.join(dir, 'm2-memory')
        output, status = Open3.capture2e(ENV.fetch('SPINEL', 'spinel'), '--strict-require', '-O2',
          "-I#{ROOT}/lib", File.join(ROOT, 'test/spinel/efflorescence_m2_memory.rb'), '-o', worker)
        assert status.success?, output
        output, status = Open3.capture2e(worker, file)
        assert status.success?, output
        assert_equal "M2 memory passed\n", output
      end
    end
  end

  attribute :spinel_compile, true
  test 'M2 grow zeroing limits and subsequent calls on native API' do
    with_wasm(EfflorescenceM2Cases::GROW_WAT) do |file|
      Dir.mktmpdir do |dir|
        worker = File.join(dir, 'm2-grow')
        output, status = Open3.capture2e(ENV.fetch('SPINEL', 'spinel'), '--strict-require', '-O2',
          "-I#{ROOT}/lib", File.join(ROOT, 'test/spinel/efflorescence_m2_grow.rb'), '-o', worker)
        assert status.success?, output
        output, status = Open3.capture2e(worker, file)
        assert status.success?, output
        assert_equal "M2 grow passed\n", output
      end
      MODES.each do |mode|
        out, err, status = Open3.capture3(@binary, '--new-engine', *mode, '--invoke', 'callee', file)
        assert status.success?, err
        assert_equal '', out
        assert_include err, "return value: I32(53)\n"
      end
    end
    with_wasm('(module (memory 0) (func (export "grow") (param i32) (result i32) local.get 0 memory.grow))') do |file|
      [1, 65537, 0xffffffff].zip([0, -1, -1]).each do |delta, expected|
        _, err, status = Open3.capture3(@binary, '--new-engine', '--invoke', 'grow', '--', file, delta.to_s)
        assert status.success?, err
        assert_include err, "return value: I32(#{expected})\n"
      end
    end
  end

  attribute :spinel_compile, true
  test 'M2 bulk overlap masks consumed segments and failed operations on native API' do
    with_wasm(EfflorescenceM2Cases::BULK_WAT) do |file|
      Dir.mktmpdir do |dir|
        worker = File.join(dir, 'm2-bulk')
        output, status = Open3.capture2e(ENV.fetch('SPINEL', 'spinel'), '--strict-require', '-O2',
          "-I#{ROOT}/lib", File.join(ROOT, 'test/spinel/efflorescence_m2_bulk.rb'), '-o', worker)
        assert status.success?, output
        output, status = Open3.capture2e(worker, file)
        assert status.success?, output
        assert_equal "M2 bulk passed\n", output
      end
    end
  end

  attribute :spinel_compile, true
  test 'scalar loads see memory grown by a host that can reenter the guest' do
    with_wasm(<<~WAT) do |file|
      (module (import "env" "grow" (func $grow (param i32)))
        (memory 1 4)
        (data (i32.const 0) "\\fe")
        (func (export "read") (param i32) (result i64) local.get 0 i64.load8_u)
        (func (export "run") (param i32) (result i64)
          i32.const 0 i64.load8_u
          local.get 0 call $grow
          local.get 0 i64.load8_u i64.add))
    WAT
      Dir.mktmpdir do |dir|
        worker = File.join(dir, 'm2-host-grow')
        output, status = Open3.capture2e(ENV.fetch('SPINEL', 'spinel'), '--strict-require', '-O2',
          "-I#{ROOT}/lib", File.join(ROOT, 'test/spinel/efflorescence_m2_host_grow.rb'), '-o', worker)
        assert status.success?, output
        output, status = Open3.capture2e(worker, file)
        assert status.success?, output
        assert_equal "M2 host grow passed\n", output
      end
    end
  end

  test 'active binary data segments overwrite earlier bytes across a memory page boundary' do
    with_wasm(<<~WAT) do |file|
      (module (memory 2)
        (data (i32.const 65534) "\\ff\\00\\80\\12")
        (data (i32.const 65535) "\\01\\fe")
        (data (i32.const 131072) "")
        (func (export "load") (result i32) i32.const 65534 i32.load))
    WAT
      [[], ['--new-engine']].each do |options|
        _, stderr, status = Open3.capture3(@binary, *options, '--invoke', 'load', '--', file)
        assert status.success?, stderr
        assert_include stderr, "return value: I32(#{0x12fe01ff})\n"
      end
    end
  end

  attribute :spinel_compile, true
  test 'M2 start Store exports EH trap recovery and frame reuse on native API' do
    with_wasm(EfflorescenceM2Cases::INTEGRATION_WAT) do |file|
      Dir.mktmpdir do |dir|
        worker = File.join(dir, 'm2-integration')
        output, status = Open3.capture2e(ENV.fetch('SPINEL', 'spinel'), '--strict-require', '-O2',
          "-I#{ROOT}/lib", File.join(ROOT, 'test/spinel/efflorescence_m2_integration.rb'), '-o', worker)
        assert status.success?, output
        output, status = Open3.capture2e(worker, file)
        assert status.success?, output
        assert_equal "M2 integration passed\n", output
      end
    end
  end

  attribute :spinel_compile, true
  test 'M2 foundation shared initialization and checked byte ranges on native API' do
    wat = '(module (memory 1) (data (i32.const 11) "\ff\c3\a9") (global i32 (i32.const 11)))'
    with_wasm(wat) do |file|
      Dir.mktmpdir do |dir|
        worker = File.join(dir, 'm2-api')
        output, status = Open3.capture2e(ENV.fetch('SPINEL', 'spinel'), '--strict-require', '-O2',
          "-I#{ROOT}/lib", File.join(ROOT, 'test/spinel/efflorescence_m2.rb'), '-o', worker)
        assert status.success?, output
        output, status = Open3.capture2e(worker, file)
        assert status.success?, output
        assert_equal "M2 foundation passed\n", output
      end
    end
  end
end
