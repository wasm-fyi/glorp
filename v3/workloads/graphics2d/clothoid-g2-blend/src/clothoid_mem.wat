(module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Dedicated 64-bit secondary linear memory (16 pages = 1 MiB) storing sampled clothoid frames:
  ;;   +0: x (f64)
  ;;   +8: y (f64)
  ;;  +16: kappa (f64)
  ;;  +24: ds (f64)
  (memory $curve_mem i64 16)

  (global $SAMPLE_STRIDE i64 (i64.const 32))

  (func (export "clothoid_mem_reset")
    (memory.fill $curve_mem (i64.const 0) (i32.const 0) (i64.const 0x80000))
  )

  (func (export "clothoid_mem_store_samples") (param $slot i64) (param $src_ptr i64) (param $count i64)
    (local $dst i64)
    (local.set $dst (i64.mul (local.get $slot) (i64.const 4096)))
    (memory.copy $curve_mem $m0
      (local.get $dst)
      (local.get $src_ptr)
      (i64.mul (local.get $count) (global.get $SAMPLE_STRIDE)))
  )

  ;; Tail-recursive relaxed-SIMD integrator computing [arc_len, bending_energy]
  ;; where bending_energy = sum kappa^2 * ds
  (func $integrate_energy_tail
    (param $base i64)
    (param $idx i64)
    (param $count i64)
    (param $acc v128) ;; [arc_len, bending_energy]
    (result v128)
    (local $off i64)
    (local $kd v128)   ;; [kappa, ds]
    (local $kappa f64)
    (local $ds f64)
    (local $terms v128) ;; [1.0, kappa^2]

    (if (i64.ge_u (local.get $idx) (local.get $count))
      (then (return (local.get $acc)))
    )

    (local.set $off (i64.add (local.get $base) (i64.mul (local.get $idx) (global.get $SAMPLE_STRIDE))))
    (local.set $kd (v128.load $curve_mem (i64.add (local.get $off) (i64.const 16))))
    (local.set $kappa (f64x2.extract_lane 0 (local.get $kd)))
    (local.set $ds (f64x2.extract_lane 1 (local.get $kd)))
    (local.set $terms (f64x2.replace_lane 1 (v128.const f64x2 1.0 0.0) (f64.mul (local.get $kappa) (local.get $kappa))))

    (return_call $integrate_energy_tail
      (local.get $base)
      (i64.add (local.get $idx) (i64.const 1))
      (local.get $count)
      (f64x2.relaxed_madd
        (f64x2.splat (local.get $ds))
        (local.get $terms)
        (local.get $acc)))
  )

  (func (export "clothoid_mem_eval_energy") (param $slot i64) (param $count i64) (result f64)
    (local $base i64)
    (local $res v128)
    (local.set $base (i64.mul (local.get $slot) (i64.const 4096)))
    (local.set $res (call $integrate_energy_tail (local.get $base) (i64.const 0) (local.get $count) (v128.const f64x2 0.0 0.0)))
    ;; Weighted combination: arc_len + 10.0 * bending_energy
    (f64.add
      (f64x2.extract_lane 0 (local.get $res))
      (f64.mul (f64.const 10.0) (f64x2.extract_lane 1 (local.get $res))))
  )
)
