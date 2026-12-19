(module
  (import "env" "memory" (memory $mem i64 1))

  ;; Typed function reference signature for nonlinear triode curve evaluators
  (type $curve_fn (func (param f64 f64 f64) (result f64)))

  ;; Wasm 3.0 exception tags for tube overdrive / Newton divergence recovery
  (tag $tag_grid_overdrive (param i32 f64))
  (tag $tag_newton_fallback (param i32 f64))

  (table $curve_tbl 3 (ref null $curve_fn))

  ;; Mode 0: Linear-pass triode current with soft saturation
  (func $curve_nominal (type $curve_fn) (param $vgk f64) (param $ip f64) (param $ig_sat f64) (result f64)
    (local.get $ip)
  )

  ;; Mode 1: High-plate-current asymmetric soft knee; throws if extreme current
  (func $curve_overdrive (type $curve_fn) (param $vgk f64) (param $ip f64) (param $ig_sat f64) (result f64)
    (local $excess f64)
    (if (f64.gt (local.get $ip) (f64.const 0.025))
      (then
        (throw $tag_grid_overdrive (i32.const 1) (local.get $ip))
      )
    )
    ;; Soft compression above 8 mA: 0.008 + (ip - 0.008) / (1 + 40*(ip - 0.008))
    (local.set $excess (f64.sub (local.get $ip) (f64.const 0.008)))
    (f64.add
      (f64.const 0.008)
      (f64.div
        (local.get $excess)
        (f64.add (f64.const 1.0) (f64.mul (f64.const 40.0) (local.get $excess)))
      )
    )
  )

  ;; Mode 2: Fallback passive clamp triggered when Newton hits singular Jacobian
  (func $curve_fallback (type $curve_fn) (param $vgk f64) (param $ip f64) (param $ig_sat f64) (result f64)
    (throw $tag_newton_fallback (i32.const 2) (local.get $vgk))
  )

  (elem (table $curve_tbl) (i32.const 0) (ref $curve_fn)
    (ref.func $curve_nominal)
    (ref.func $curve_overdrive)
    (ref.func $curve_fallback)
  )

  (func $dispatch_tail (param $mode i32) (param $vgk f64) (param $ip f64) (param $ig_sat f64) (result f64)
    (local $fn (ref $curve_fn))
    (local.set $fn
      (ref.as_non_null
        (table.get $curve_tbl
          (i32.rem_u (local.get $mode) (i32.const 3))
        )
      )
    )
    (return_call_ref $curve_fn (local.get $vgk) (local.get $ip) (local.get $ig_sat) (local.get $fn))
  )

  ;; Exported entry called by triode_solver.cpp inside Newton loop
  (func (export "wdf_eval_nonlinear_exn")
    (param $mode i32) (param $vgk f64) (param $ip f64) (param $ig_sat f64) (result f64)
    (local $code i32)
    (local $val f64)
    (block $on_fallback (result i32 f64)
      (block $on_overdrive (result i32 f64)
        (try_table
          (catch $tag_grid_overdrive $on_overdrive)
          (catch $tag_newton_fallback $on_fallback)
          (return
            (call $dispatch_tail
              (local.get $mode)
              (local.get $vgk)
              (local.get $ip)
              (local.get $ig_sat)
            )
          )
        )
      )
      ;; Caught $tag_grid_overdrive: clamp plate current smoothly to 12AX7 emission ceiling
      (local.set $val)
      (local.set $code)
      (return (f64.const 0.0155))
    )
    ;; Caught $tag_newton_fallback: passive bounded estimate
    (local.set $val)
    (local.set $code)
    (f64.mul (f64.const 0.0005) (f64.add (f64.const 1.0) (f64.max (f64.const -0.9) (f64.min (f64.const 3.0) (local.get $val)))))
  )
)
