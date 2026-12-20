# frozen_string_literal: true

module AtomicCases
  # Exercise the complete integer family with a nonzero static offset.
  # Every operation checks the returned old value and the actual memory.
  def atomic_matrix
    checks = []
    { "i32" => [32, 8, 16], "i64" => [64, 8, 16, 32] }.each do |type, widths|
      widths.each do |width|
        narrow = width < type.delete_prefix("i").to_i
        suffix = narrow ? width.to_s : ""
        unsigned = narrow ? "_u" : ""
        mask = (1 << width) - 1
        put = "i32.const 0 #{type}.const -1 #{type}.atomic.store#{suffix} offset=8"
        load = "i32.const 0 #{type}.atomic.load#{suffix}#{unsigned} offset=8"
        check = -> (value) { "#{type}.const #{value & mask} #{type}.ne if unreachable end" }
        checks << "#{put} #{load} #{check.call(mask)}"
        { "add" => 1, "sub" => -3, "and" => 2, "or" => -1, "xor" => -3, "xchg" => 2, "cmpxchg" => 2 }.each do |op, expected|
          operands = op == "cmpxchg" ? "#{type}.const -1 #{type}.const 2" : "#{type}.const 2"
          rmw = "#{type}.atomic.rmw#{suffix}.#{op}#{unsigned} offset=8"
          checks << "#{put} i32.const 0 #{operands} #{rmw} #{check.call(mask)} #{load} #{check.call(expected)}"
          next unless op == "cmpxchg"
          checks << "i32.const 0 #{type}.const 3 #{type}.const 4 #{rmw} #{check.call(2)} #{load} #{check.call(2)}"
        end
      end
    end
    <<~WAT
      (module (memory 1 2 shared)
        (func (export "run") (result i32)
          #{checks.join("\n")}
          atomic.fence
          i32.const 0 i32.const 1 memory.atomic.notify if unreachable end
          i32.const 0 i32.const 0 i64.const 0 memory.atomic.wait32 i32.const 2 i32.ne if unreachable end
          i32.const 0 i64.const 1 i64.const -1 memory.atomic.wait64 i32.const 1 i32.ne if unreachable end
          i32.const 42))
    WAT
  end

  THREADS = <<~WAT
    (module
      (import "env" "memory" (memory 1 2 shared))
      (func (export "add") (result i32)
        i32.const 0 i32.const 1 i32.atomic.rmw.add)
      (func (export "notify") (param i32 i32) (result i32)
        local.get 0 local.get 1 memory.atomic.notify)
      (func (export "wait") (param i32 i64) (result i32)
        local.get 0 i32.const 0 local.get 1 memory.atomic.wait32)
      (func (export "wait64") (param i32 i64) (result i32)
        local.get 0 i64.const 0 local.get 1 memory.atomic.wait64)
      (func (export "grow") (result i32) i32.const 1 memory.grow)
      (func (export "read") (param i32) (result i32) local.get 0 i32.atomic.load)
      (func (export "store") (param i32 i32) local.get 0 local.get 1 i32.store))
  WAT
end
