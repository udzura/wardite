(module
  (memory 1)
  ;; A pair of unaligned addresses with nonzero high bits. Each load
  ;; supplies the address for the next iteration of the chain.
  (data (i32.const 1) "\09\00\00\00\01\00\00\00\01\00\00\00\01\00\00\00")
  (func (export "load") (param $rounds i32) (result i64) (local $addr i64)
    i64.const 4294967297 local.set $addr
    loop $again
      local.get $addr
      i32.wrap_i64 i64.load align=1
      i32.wrap_i64 i64.load align=1
      i32.wrap_i64 i64.load align=1
      i32.wrap_i64 i64.load align=1
      i32.wrap_i64 i64.load align=1
      i32.wrap_i64 i64.load align=1
      i32.wrap_i64 i64.load align=1
      i32.wrap_i64 i64.load align=1
      local.set $addr
      local.get $rounds i32.const 1 i32.sub local.tee $rounds br_if $again
    end
    local.get $addr)
  (func (export "store") (param $rounds i32) (result i64) (local $addr i64) (local $v i64)
    i64.const 4294967297 local.set $addr
    loop $again
      local.get $rounds i64.extend_i32_u local.set $v
      local.get $addr i32.wrap_i64 local.get $v i64.store align=1
      local.get $addr i32.wrap_i64 local.get $v i64.store offset=8 align=1
      local.get $addr i32.wrap_i64 local.get $v i64.store offset=16 align=1
      local.get $addr i32.wrap_i64 local.get $v i64.store offset=24 align=1
      local.get $addr i32.wrap_i64 local.get $v i64.store offset=32 align=1
      local.get $addr i32.wrap_i64 local.get $v i64.store offset=40 align=1
      local.get $addr i32.wrap_i64 local.get $v i64.store offset=48 align=1
      local.get $addr i32.wrap_i64 local.get $v i64.store offset=56 align=1
      local.get $rounds i32.const 1 i32.sub local.tee $rounds br_if $again
    end
    i32.const 57 i64.load align=1))
