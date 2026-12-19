(module
  ;; Wasm 3.0 extended-const global initializers for DWP index alignment & version magic
  (global $dwp_align_base i32 (i32.add (i32.mul (i32.const 16) (i32.const 64)) (i32.const 24)))
  (global $dwp_slot_stride i32 (i32.sub (i32.mul (i32.const 5) (i32.const 8)) (i32.const 4)))

  (func (export "dwp_layout_magic") (result i32)
    (i32.xor (global.get $dwp_align_base) (i32.shl (global.get $dwp_slot_stride) (i32.const 16)))
  )
)
