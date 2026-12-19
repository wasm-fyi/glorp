(module
  (import "main" "memory" (memory $m0 i64 1))
  (memory $qoi_slab i64 8)

  (func (export "slab_reset")
    (memory.fill $qoi_slab (i64.const 0) (i32.const 0) (i64.const 524288))
  )

  (func (export "slab_write") (param $slab_off i64) (param $m0_ptr i64) (param $len i64)
    (memory.copy $qoi_slab $m0 (local.get $slab_off) (local.get $m0_ptr) (local.get $len))
  )

  (func (export "slab_read") (param $m0_ptr i64) (param $slab_off i64) (param $len i64)
    (memory.copy $m0 $qoi_slab (local.get $m0_ptr) (local.get $slab_off) (local.get $len))
  )

  (func (export "slab_hash") (param $slab_off i64) (param $len i64) (result i64)
    (local $i i64)
    (local $h i64)
    (local.set $h (i64.const 14695981039346656037))
    (local.set $i (i64.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load8_u $qoi_slab (i64.add (local.get $slab_off) (local.get $i))))
            (i64.const 1099511628211)
          )
        )
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
