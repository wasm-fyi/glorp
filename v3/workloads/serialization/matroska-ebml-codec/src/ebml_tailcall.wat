(module
  ;; Wasm 3.0 mutual tail-call (`return_call`) helpers for EBML CRC-32 bit-folding & VINT bit-width counting
  (func $crc_bit_even (param $crc i32) (param $rem i32) (result i32)
    (if (i32.le_s (local.get $rem) (i32.const 0))
      (then (return (local.get $crc)))
    )
    (if (i32.and (local.get $crc) (i32.const 1))
      (then
        (return_call $crc_bit_odd
          (i32.xor (i32.shr_u (local.get $crc) (i32.const 1)) (i32.const 0xEDB88320))
          (i32.sub (local.get $rem) (i32.const 1)))
      )
    )
    (return_call $crc_bit_even
      (i32.shr_u (local.get $crc) (i32.const 1))
      (i32.sub (local.get $rem) (i32.const 1)))
  )

  (func $crc_bit_odd (param $crc i32) (param $rem i32) (result i32)
    (if (i32.le_s (local.get $rem) (i32.const 0))
      (then (return (local.get $crc)))
    )
    (if (i32.and (local.get $crc) (i32.const 1))
      (then
        (return_call $crc_bit_odd
          (i32.xor (i32.shr_u (local.get $crc) (i32.const 1)) (i32.const 0xEDB88320))
          (i32.sub (local.get $rem) (i32.const 1)))
      )
    )
    (return_call $crc_bit_even
      (i32.shr_u (local.get $crc) (i32.const 1))
      (i32.sub (local.get $rem) (i32.const 1)))
  )

  (func (export "ebml_crc32_step_tail") (param $crc i32) (param $byte i32) (result i32)
    (return_call $crc_bit_even
      (i32.xor (local.get $crc) (i32.and (local.get $byte) (i32.const 0xFF)))
      (i32.const 8))
  )

  ;; Mutual tail-call container depth/CRC state mixer for EBML master element verification
  (func $tree_mix_a (param $acc i64) (param $id i32) (param $depth i32) (result i64)
    (if (i32.le_s (local.get $depth) (i32.const 0))
      (then (return (local.get $acc)))
    )
    (return_call $tree_mix_b
      (i64.mul
        (i64.xor (local.get $acc) (i64.extend_i32_u (local.get $id)))
        (i64.const 1099511628211))
      (i32.rotl (local.get $id) (i32.const 5))
      (i32.sub (local.get $depth) (i32.const 1)))
  )

  (func $tree_mix_b (param $acc i64) (param $id i32) (param $depth i32) (result i64)
    (if (i32.le_s (local.get $depth) (i32.const 0))
      (then (return (local.get $acc)))
    )
    (return_call $tree_mix_a
      (i64.xor (local.get $acc) (i64.shl (i64.extend_i32_u (local.get $id)) (i64.const 13)))
      (i32.xor (local.get $id) (i32.const 0x1A45DFA3))
      (i32.sub (local.get $depth) (i32.const 1)))
  )

  (func (export "ebml_tail_mix") (param $acc i64) (param $id i32) (param $depth i32) (result i64)
    (return_call $tree_mix_a (local.get $acc) (local.get $id) (local.get $depth))
  )
)
