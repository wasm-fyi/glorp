(module
  ;; Wasm 3.0 extended-const global initializers for QLFC range-coder & block strides
  (global $qlfc_prob_tot i32 (i32.mul (i32.const 128) (i32.const 128)))
  (global $qlfc_table_stride i32 (i32.add (i32.mul (i32.const 16) (i32.const 17)) (i32.const 4)))

  (func (export "qlfc_const_params") (result i32)
    (i32.xor (global.get $qlfc_prob_tot) (i32.shl (global.get $qlfc_table_stride) (i32.const 16)))
  )
)
