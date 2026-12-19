(module
  ;; Separated 64K-entry 4-byte dictionary table in auxiliary memory 1 (memory64: 4 x 64KiB = 256KiB)
  (memory $dict_mem i64 4)

  (func (export "dict_reset")
    (memory.fill $dict_mem (i64.const 0) (i32.const 0) (i64.const 262144))
  )

  (func (export "dict_probe_and_update") (param $h i32) (param $word i32) (result i32)
    (local $addr i64)
    (local.set $addr
      (i64.shl
        (i64.and (i64.extend_i32_u (local.get $h)) (i64.const 65535))
        (i64.const 2)))
    (if (i32.eq (i32.load $dict_mem (local.get $addr)) (local.get $word))
      (then (return (i32.const 1)))
    )
    (i32.store $dict_mem (local.get $addr) (local.get $word))
    (i32.const 0)
  )

  (func (export "dict_lookup") (param $h i32) (result i32)
    (i32.load $dict_mem
      (i64.shl
        (i64.and (i64.extend_i32_u (local.get $h)) (i64.const 65535))
        (i64.const 2)))
  )

  (func (export "dict_store") (param $h i32) (param $word i32)
    (i32.store $dict_mem
      (i64.shl
        (i64.and (i64.extend_i32_u (local.get $h)) (i64.const 65535))
        (i64.const 2))
      (local.get $word))
  )
)
