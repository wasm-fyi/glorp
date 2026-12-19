(module
  (import "main" "memory" (memory $m0 1))
  (memory $zlib_slab 8)
  (memory $frame_slab 8)

  (func (export "slab_reset")
    (memory.fill $zlib_slab (i32.const 0) (i32.const 0) (i32.const 262144))
    (memory.fill $frame_slab (i32.const 0) (i32.const 0) (i32.const 262144))
  )

  (func (export "slab_zlib_write_from_m0") (param $slab_off i32) (param $m0_ptr i32) (param $len i32)
    (memory.copy $zlib_slab $m0 (local.get $slab_off) (local.get $m0_ptr) (local.get $len))
  )

  (func (export "slab_zlib_read_to_m0") (param $m0_ptr i32) (param $slab_off i32) (param $len i32)
    (memory.copy $m0 $zlib_slab (local.get $m0_ptr) (local.get $slab_off) (local.get $len))
  )

  (func (export "slab_frame_write_from_m0") (param $slab_off i32) (param $m0_ptr i32) (param $len i32)
    (memory.copy $frame_slab $m0 (local.get $slab_off) (local.get $m0_ptr) (local.get $len))
  )

  (func (export "slab_frame_read_to_m0") (param $m0_ptr i32) (param $slab_off i32) (param $len i32)
    (memory.copy $m0 $frame_slab (local.get $m0_ptr) (local.get $slab_off) (local.get $len))
  )

  (func (export "slab_frame_copy") (param $dst_off i32) (param $src_off i32) (param $len i32)
    (memory.copy $frame_slab $frame_slab (local.get $dst_off) (local.get $src_off) (local.get $len))
  )

  (func (export "slab_frame_clear_rect")
    (param $base_off i32) (param $cw i32) (param $rx i32) (param $ry i32) (param $rw i32) (param $rh i32)
    (local $y i32)
    (local $row_off i32)
    (local.set $y (i32.const 0))
    (block $done
      (loop $row_loop
        (br_if $done (i32.ge_u (local.get $y) (local.get $rh)))
        (local.set $row_off
          (i32.add
            (local.get $base_off)
            (i32.shl
              (i32.add
                (i32.mul (i32.add (local.get $ry) (local.get $y)) (local.get $cw))
                (local.get $rx)
              )
              (i32.const 2)
            )
          )
        )
        (memory.fill $frame_slab (local.get $row_off) (i32.const 0) (i32.shl (local.get $rw) (i32.const 2)))
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $row_loop)
      )
    )
  )

  (func (export "slab_frame_hash") (param $base_off i32) (param $len i32) (result i64)
    (local $i i32)
    (local $h i64)
    (local.set $h (i64.const 14695981039346656037))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load8_u $frame_slab (i32.add (local.get $base_off) (local.get $i))))
            (i64.const 1099511628211)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
