(module
  (import "yard" "init" (func $init))
  (import "yard" "tick" (func $tick))
  (import "yard" "memory" (memory 17))
  (func (export "benchmark") (result i32)
    (local $round i32) (local $digest i32)
    (call $init)
    (local.set $digest (i32.const 17))
    (loop $simulate
      (call $tick)
      (local.set $digest
        (i32.rem_u
          (i32.add (i32.mul (local.get $digest) (i32.const 31)) (i32.load (i32.const 1048576)))
          (i32.const 16777213)))
      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $simulate (i32.lt_u (local.get $round) (i32.const 72)))
    )
    (local.get $digest)
  )
)
