(module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Dedicated 64-bit secondary linear memory (32 pages = 2 MiB) storing Cairo trapezoid slabs.
  ;; Each trapezoid record = 32 bytes (4 x f64):
  ;;   +0: top_y (f64)
  ;;   +8: bot_y (f64)
  ;;  +16: avg_width = 0.5 * ((rx_top - lx_top) + (rx_bot - lx_bot)) (f64)
  ;;  +24: cx_mid    = 0.25 * (lx_top + rx_top + lx_bot + rx_bot) (f64)
  (memory $trap_slab i64 32)

  (global $TRAP_STRIDE i64 (i64.const 32))
  (global $trap_count (mut i64) (i64.const 0))

  (func (export "trap_slab_reset")
    (global.set $trap_count (i64.const 0))
    (memory.fill $trap_slab (i64.const 0) (i32.const 0) (i64.const 0x180000))
  )

  ;; Copy a batch of trapezoid records (32 bytes each) from primary memory $m0 into $trap_slab
  (func (export "trap_slab_append") (param $src_ptr i64) (param $count i64) (result i64)
    (local $cur i64)
    (local $dst i64)
    (local.set $cur (global.get $trap_count))
    (local.set $dst (i64.mul (local.get $cur) (global.get $TRAP_STRIDE)))
    (memory.copy $trap_slab $m0
      (local.get $dst)
      (local.get $src_ptr)
      (i64.mul (local.get $count) (global.get $TRAP_STRIDE)))
    (global.set $trap_count (i64.add (local.get $cur) (local.get $count)))
    (global.get $trap_count)
  )

  ;; Tail-recursive relaxed-SIMD area & x-moment integrator over $trap_slab[idx .. end)
  (func $integrate_traps_tail
    (param $idx i64)
    (param $end i64)
    (param $acc v128) ;; [sum_area, sum_cx_area]
    (result v128)
    (local $off i64)
    (local $v01 v128) ;; [top_y, bot_y]
    (local $v23 v128) ;; [avg_width, cx_mid]
    (local $dy f64)
    (local $area f64)
    (local $term v128)

    (if (i64.ge_u (local.get $idx) (local.get $end))
      (then (return (local.get $acc)))
    )

    (local.set $off (i64.mul (local.get $idx) (global.get $TRAP_STRIDE)))
    (local.set $v01 (v128.load $trap_slab (local.get $off)))
    (local.set $v23 (v128.load $trap_slab (i64.add (local.get $off) (i64.const 16))))

    (local.set $dy
      (f64.sub
        (f64x2.extract_lane 1 (local.get $v01))
        (f64x2.extract_lane 0 (local.get $v01))))
    (local.set $area (f64.mul (local.get $dy) (f64x2.extract_lane 0 (local.get $v23))))
    (local.set $term (f64x2.splat (local.get $area)))

    ;; [acc.area + area * 1.0, acc.moment + area * cx_mid]
    (return_call $integrate_traps_tail
      (i64.add (local.get $idx) (i64.const 1))
      (local.get $end)
      (f64x2.relaxed_madd
        (local.get $term)
        (f64x2.replace_lane 0 (local.get $v23) (f64.const 1.0))
        (local.get $acc)))
  )

  (func (export "trap_slab_integrate_slice") (param $start i64) (param $count i64) (result f64)
    (local $res v128)
    (local.set $res
      (call $integrate_traps_tail
        (local.get $start)
        (i64.add (local.get $start) (local.get $count))
        (v128.const f64x2 0.0 0.0)))
    (f64.add
      (f64x2.extract_lane 0 (local.get $res))
      (f64.mul (f64.const 0.001) (f64x2.extract_lane 1 (local.get $res))))
  )
)
