(module
  (import "env" "memory" (memory $m0 1))

  ;; Wasm 3.0 exception tag for Nyquist / pole-stability guard on modal oscillators
  (tag $tag_nyquist (param f32))
  (global $clamped_modes (mut i32) (i32.const 0))

  ;; Typed function reference signature for contact impulse exciter kernels:
  ;;   (sample_idx, event_start_sample, param) -> contact_force
  (type $exciter_fn (func (param i32 i32 f32) (result f32)))

  ;; 0: Hertzian rigid-body impact pulse (half-sine of duration `param` samples)
  (func $excite_hertzian (type $exciter_fn) (param $n i32) (param $t0 i32) (param $dur f32) (result f32)
    (local $dt f32)
    (local $u f32)
    (local.set $dt (f32.convert_i32_s (i32.sub (local.get $n) (local.get $t0))))
    (if (i32.or (f32.lt (local.get $dt) (f32.const 0.0)) (f32.ge (local.get $dt) (local.get $dur)))
      (then (return (f32.const 0.0)))
    )
    ;; Parabolic approximation to sin(pi * u) = 4 * u * (1 - u)
    (local.set $u (f32.div (local.get $dt) (local.get $dur)))
    (f32.mul (f32.const 4.0) (f32.mul (local.get $u) (f32.sub (f32.const 1.0) (local.get $u))))
  )

  ;; 1: Stribeck stick-slip friction scrape micro-asperity impulse train
  (func $excite_scrape (type $exciter_fn) (param $n i32) (param $t0 i32) (param $period f32) (result f32)
    (local $dt f32)
    (local $phase i32)
    (local $p_int i32)
    (local.set $dt (f32.convert_i32_s (i32.sub (local.get $n) (local.get $t0))))
    (if (f32.lt (local.get $dt) (f32.const 0.0))
      (then (return (f32.const 0.0)))
    )
    (local.set $p_int (i32.trunc_sat_f32_s (local.get $period)))
    (if (i32.le_s (local.get $p_int) (i32.const 1))
      (then (local.set $p_int (i32.const 16)))
    )
    (local.set $phase (i32.rem_u (i32.sub (local.get $n) (local.get $t0)) (local.get $p_int)))
    (if (result f32) (i32.lt_u (local.get $phase) (i32.const 3))
      (then (f32.mul (f32.const 0.35) (f32.sub (f32.const 1.0) (f32.mul (f32.convert_i32_s (local.get $phase)) (f32.const 0.3)))))
      (else (f32.const 0.02))
    )
  )

  ;; 2: Brittle shatter impulse spike
  (func $excite_shatter (type $exciter_fn) (param $n i32) (param $t0 i32) (param $decay f32) (result f32)
    (local $dt i32)
    (local.set $dt (i32.sub (local.get $n) (local.get $t0)))
    (if (i32.or (i32.lt_s (local.get $dt) (i32.const 0)) (i32.ge_s (local.get $dt) (i32.const 12)))
      (then (return (f32.const 0.0)))
    )
    (f32.div (local.get $decay) (f32.add (f32.const 1.0) (f32.convert_i32_s (local.get $dt))))
  )

  (elem declare func $excite_hertzian $excite_scrape $excite_shatter)

  (func (export "modal_v3_reset")
    (global.set $clamped_modes (i32.const 0))
  )

  ;; Dispatches contact exciter via Wasm 3.0 `call_ref` on typed function reference
  (func (export "modal_eval_exciter") (param $kind i32) (param $n i32) (param $t0 i32) (param $param f32) (result f32)
    (local $fn (ref $exciter_fn))
    (if (result (ref $exciter_fn)) (i32.eq (local.get $kind) (i32.const 0))
      (then (ref.func $excite_hertzian))
      (else
        (if (result (ref $exciter_fn)) (i32.eq (local.get $kind) (i32.const 1))
          (then (ref.func $excite_scrape))
          (else (ref.func $excite_shatter))
        )
      )
    )
    (local.set $fn)
    (call_ref $exciter_fn
      (local.get $n)
      (local.get $t0)
      (local.get $param)
      (local.get $fn))
  )

  (func $nyquist_check_inner (param $freq f32) (param $max_freq f32) (result f32)
    (if (f32.ge (local.get $freq) (local.get $max_freq))
      (then (throw $tag_nyquist (local.get $freq)))
    )
    (local.get $freq)
  )

  ;; Guards modal eigenfrequencies against Nyquist aliasing via Wasm 3.0 `try_table`
  (func (export "modal_guard_nyquist") (param $freq f32) (param $max_freq f32) (result f32)
    (local $bad f32)
    (block $on_alias (result f32)
      (try_table (catch $tag_nyquist $on_alias)
        (return (call $nyquist_check_inner (local.get $freq) (local.get $max_freq)))
      )
      (unreachable)
    )
    (local.set $bad)
    (global.set $clamped_modes (i32.add (global.get $clamped_modes) (i32.const 1)))
    (f32.mul (local.get $max_freq) (f32.const 0.96))
  )

  (func (export "modal_clamped_count") (result i32)
    (global.get $clamped_modes)
  )
)
