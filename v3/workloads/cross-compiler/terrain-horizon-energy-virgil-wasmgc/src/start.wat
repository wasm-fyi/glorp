(module
  (import "virgil" "entry" (func $initialize (result i32)))
  (func $start
    call $initialize
    drop)
  (start $start))
