(module
  (import "main" "memory" (memory $m0 1))
  ;; Auxiliary memory64 plastic state archive (per-element alpha_p & peak Von Mises stress)
  (memory $hist64 i64 2)

  ;; Wasm 3.0 exception tag for inverted/degenerate element Jacobian det(F) <= min_det
  (tag $tag_bad_det (param f64))
  (global $invert_caught (mut i32) (i32.const 0))

  ;; Typed function reference signature for hardening law:
  ;;   (sigma_y0, H_mod, alpha_p) -> current yield stress sigma_y
  (type $hardening_fn (func (param f64 f64 f64) (result f64)))

  ;; Linear isotropic hardening: sigma_y = sigma_y0 + H * alpha_p
  (func $hard_linear (type $hardening_fn) (param $sy0 f64) (param $h f64) (param $alpha f64) (result f64)
    (f64.add (local.get $sy0) (f64.mul (local.get $h) (local.get $alpha)))
  )

  ;; Voce-like rational saturation hardening: sigma_y = sigma_y0 + H * alpha / (1 + 8 * alpha) + 0.12 * H * alpha
  (func $hard_saturation (type $hardening_fn) (param $sy0 f64) (param $h f64) (param $alpha f64) (result f64)
    (local $sat f64)
    (local.set $sat
      (f64.div
        (f64.mul (local.get $h) (local.get $alpha))
        (f64.add (f64.const 1.0) (f64.mul (f64.const 8.0) (local.get $alpha)))))
    (f64.add
      (local.get $sy0)
      (f64.add (local.get $sat) (f64.mul (f64.const 0.12) (f64.mul (local.get $h) (local.get $alpha)))))
  )

  (elem declare func $hard_linear $hard_saturation)

  (func (export "plastic_v3_reset")
    (global.set $invert_caught (i32.const 0))
    (memory.fill $hist64 (i64.const 0) (i32.const 0) (i64.const 16384))
  )

  ;; Evaluates yield stress using Wasm 3.0 `call_ref` on typed function references
  (func (export "eval_yield_stress") (param $law i32) (param $sy0 f64) (param $h f64) (param $alpha f64) (result f64)
    (local $fn (ref $hardening_fn))
    (if (result (ref $hardening_fn)) (i32.eq (local.get $law) (i32.const 0))
      (then (ref.func $hard_linear))
      (else (ref.func $hard_saturation))
    )
    (local.set $fn)
    (call_ref $hardening_fn
      (local.get $sy0)
      (local.get $h)
      (local.get $alpha)
      (local.get $fn))
  )

  (func $check_det_inner (param $det f64) (param $min_det f64) (result f64)
    (if (f64.le (local.get $det) (local.get $min_det))
      (then (throw $tag_bad_det (local.get $det)))
    )
    (local.get $det)
  )

  ;; Guards element Jacobian det(F) via Wasm 3.0 `try_table` exception handling
  (func (export "guard_jacobian_det") (param $det f64) (param $min_det f64) (result f64)
    (local $bad f64)
    (block $on_bad (result f64)
      (try_table (catch $tag_bad_det $on_bad)
        (return (call $check_det_inner (local.get $det) (local.get $min_det)))
      )
      (unreachable)
    )
    (local.set $bad)
    (global.set $invert_caught (i32.add (global.get $invert_caught) (i32.const 1)))
    (local.get $min_det)
  )

  ;; Stores element plastic equivalent strain & Von Mises stress into memory64 archive
  (func (export "archive_elem_state") (param $elem_id i32) (param $alpha_p f64) (param $vm_stress f64)
    (local $addr i64)
    (local.set $addr (i64.shl (i64.extend_i32_u (i32.and (local.get $elem_id) (i32.const 1023))) (i64.const 4)))
    (f64.store $hist64 (local.get $addr) (local.get $alpha_p))
    (f64.store $hist64 (i64.add (local.get $addr) (i64.const 8)) (local.get $vm_stress))
  )

  (func (export "archive_digest") (param $num_elems i32) (result i64)
    (local $i i32)
    (local $addr i64)
    (local $h i64)
    (local $a i64)
    (local $s i64)
    (local.set $h (i64.const 0xcbf29ce484222325))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $num_elems)))
        (local.set $addr (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 4)))
        (local.set $a (i64.trunc_sat_f64_s (f64.mul (f64.load $hist64 (local.get $addr)) (f64.const 1000000.0))))
        (local.set $s (i64.trunc_sat_f64_s (f64.load $hist64 (i64.add (local.get $addr) (i64.const 8)))))
        (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $a)) (i64.const 1099511628211)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $s)) (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i64.xor (local.get $h) (i64.extend_i32_s (global.get $invert_caught)))
  )
)
