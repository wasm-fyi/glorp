(module
  ;; Wasm 3.0 extended-const global initializers (arithmetic in constant expressions)
  (global $ar_hdr_stride i32 (i32.mul (i32.const 12) (i32.const 5)))
  (global $ar_magic_hash i32 (i32.add (i32.const 0x213c6100) (i32.const 0x72)))

  (func (export "ar_header_stride") (result i32)
    (global.get $ar_hdr_stride)
  )

  (func (export "ar_magic_seed") (result i32)
    (global.get $ar_magic_hash)
  )
)
