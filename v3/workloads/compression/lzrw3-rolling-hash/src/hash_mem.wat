(module
  (import "main" "memory" (memory $m0 i64 1))
  ;; Dedicated 64-bit multi-memory segment isolating the 4096-entry LZRW3 raw pointer table (32 KiB)
  ;; plus a 32 KiB isolated scratch copy buffer.
  (memory $dict_mem i64 1)

  ;; Bulk-memory zero-reset of all 4096 x 64-bit dictionary pointers (32768 bytes)
  (func (export "dict_reset")
    (memory.fill $dict_mem (i64.const 0) (i32.const 0) (i64.const 32768))
  )

  (func (export "dict_get") (param $idx i32) (result i64)
    (i64.load $dict_mem (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 3)))
  )

  (func (export "dict_set") (param $idx i32) (param $ptr i64)
    (i64.store $dict_mem (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 3)) (local.get $ptr))
  )

  ;; Digest over active dictionary pointers in $dict_mem
  (func (export "dict_digest") (result i64)
    (local $i i32)
    (local $h i64)
    (local $v i64)
    (local.set $h (i64.const 0xcbf29ce484222325))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 4096)))
        (local.set $v (i64.load $dict_mem (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 3))))
        (if (i64.ne (local.get $v) (i64.const 0))
          (then
            (local.set $h
              (i64.mul
                (i64.xor (local.get $h) (i64.add (local.get $v) (i64.extend_i32_u (local.get $i))))
                (i64.const 0x100000001b3)
              )
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
