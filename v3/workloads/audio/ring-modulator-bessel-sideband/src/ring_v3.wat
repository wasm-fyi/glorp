(module
  (import "env" "memory" (memory $m0 i64 1))

  ;; Wasm 3.0 Exception tags for ultrasonic clip/NaN fault recovery
  (tag $tag_clip_fault (param i32))
  (tag $tag_bad_mode (param i32))

  ;; Typed function reference table for 3 nonlinear ring-modulator transfer kernels:
  ;;   0: Pure balanced carrier multiply: x * c
  ;;   1: Bessel FM sideband carrier with asymmetric 2nd-order warmth: x * c + 0.12 * x * x * c
  ;;   2: Diode-bridge Parker ring nonlinearity: x * c * (1 / (1 + 0.35 * |x - c|))
  (type $ModKernel (func (param f32 f32 f32) (result f32)))
  (table $mod_tbl 3 (ref null $ModKernel))
  (elem (i32.const 0) (ref $ModKernel)
    (ref.func $kern_pure)
    (ref.func $kern_bessel)
    (ref.func $kern_diode)
  )

  (func $kern_pure (type $ModKernel) (param $x f32) (param $c f32) (param $drive f32) (result f32)
    (f32.mul (f32.mul (local.get $x) (local.get $c)) (local.get $drive))
  )

  (func $kern_bessel (type $ModKernel) (param $x f32) (param $c f32) (param $drive f32) (result f32)
    (local $y f32)
    (local.set $y (f32.mul (f32.mul (local.get $x) (local.get $c)) (local.get $drive)))
    (f32.add (local.get $y) (f32.mul (f32.const 0.12) (f32.mul (local.get $x) (local.get $y))))
  )

  (func $kern_diode (type $ModKernel) (param $x f32) (param $c f32) (param $drive f32) (result f32)
    (local $diff f32)
    (local $denom f32)
    (local.set $diff (f32.abs (f32.sub (local.get $x) (local.get $c))))
    (local.set $denom (f32.add (f32.const 1.0) (f32.mul (f32.const 0.35) (local.get $diff))))
    (f32.div (f32.mul (f32.mul (local.get $x) (local.get $c)) (local.get $drive)) (local.get $denom))
  )

  ;; Inner evaluator that throws $tag_clip_fault if peak > 1.85 or $tag_bad_mode if mode >= 3
  (func $eval_sample_checked
    (param $x f32)
    (param $c f32)
    (param $drive f32)
    (param $mode i32)
    (param $idx i32)
    (result f32)
    (local $fn (ref $ModKernel))
    (local $out f32)

    (if (i32.ge_u (local.get $mode) (i32.const 3))
      (then (throw $tag_bad_mode (local.get $mode)))
    )
    (local.set $fn (ref.as_non_null (table.get $mod_tbl (local.get $mode))))
    (local.set $out (call_ref $ModKernel (local.get $x) (local.get $c) (local.get $drive) (local.get $fn)))
    (if (f32.gt (f32.abs (local.get $out)) (f32.const 1.85))
      (then (throw $tag_clip_fault (local.get $idx)))
    )
    (local.get $out)
  )

  ;; Process `count` oversampled samples in memory64 using call_ref + try_table clip recovery.
  ;; Returns count of caught clip-fault soft-limiter recoveries.
  (func (export "ringmod_v3_process_buf")
    (param $sig_ptr i64)
    (param $car_ptr i64)
    (param $out_ptr i64)
    (param $count i32)
    (param $mode i32)
    (param $drive f32)
    (result i32)
    (local $i i32)
    (local $off i64)
    (local $x f32)
    (local $c f32)
    (local $y f32)
    (local $faults i32)

    (local.set $i (i32.const 0))
    (local.set $faults (i32.const 0))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $count)))
        (local.set $off (i64.shl (i64.extend_i32_s (local.get $i)) (i64.const 2)))
        (local.set $x (f32.load $m0 (i64.add (local.get $sig_ptr) (local.get $off))))
        (local.set $c (f32.load $m0 (i64.add (local.get $car_ptr) (local.get $off))))

        (block $after_try
          (block $on_bad_mode (result i32)
            (block $on_clip (result i32)
              (try_table (result f32)
                (catch $tag_clip_fault $on_clip)
                (catch $tag_bad_mode $on_bad_mode)
                (call $eval_sample_checked
                  (local.get $x) (local.get $c) (local.get $drive) (local.get $mode) (local.get $i))
              )
              (local.set $y)
              (f32.store $m0 (i64.add (local.get $out_ptr) (local.get $off)) (local.get $y))
              (br $after_try)
            )
            ;; Caught $tag_clip_fault: soft-clip clamp to +/- 1.0
            (drop)
            (local.set $faults (i32.add (local.get $faults) (i32.const 1)))
            (local.set $y (f32.mul (local.get $x) (local.get $c)))
            (if (f32.gt (local.get $y) (f32.const 1.0)) (then (local.set $y (f32.const 1.0))))
            (if (f32.lt (local.get $y) (f32.const -1.0)) (then (local.set $y (f32.const -1.0))))
            (f32.store $m0 (i64.add (local.get $out_ptr) (local.get $off)) (local.get $y))
            (br $after_try)
          )
          ;; Caught $tag_bad_mode
          (drop)
          (local.set $faults (i32.add (local.get $faults) (i32.const 1)))
          (f32.store $m0 (i64.add (local.get $out_ptr) (local.get $off)) (f32.const 0.0))
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $faults)
  )
)
