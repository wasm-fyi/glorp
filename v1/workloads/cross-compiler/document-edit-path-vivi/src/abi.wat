(module
  (import "fixture" "init" (func $init))
  (import "fixture" "tick" (func $tick))
  (import "fixture" "memory" (memory 28))
  (func (export "benchmark") (result i32)
    (call $init)
    (call $tick)
    (i32.load (i32.const 1048576)))
)
