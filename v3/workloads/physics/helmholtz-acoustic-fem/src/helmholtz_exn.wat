(module
  (import "env" "memory" (memory $m0 i64 1))

  ;; Wasm 3.0 extended-const global for Helmholtz frequency table salt
  (global $helmholtz_salt i32
    (i32.add
      (i32.mul (i32.const 343) (i32.const 2048))
      (i32.const 0x2a1b3c4d)))

  (func (export "helmholtz_extconst_tag") (result i32)
    (global.get $helmholtz_salt))

  ;; Wasm 3.0 Exception tags for Arnoldi happy/near breakdown and GMRES divergence
  (tag $tag_arnoldi_breakdown (param i32))
  (tag $tag_gmres_diverge (param i32))

  (func $check_arnoldi_inner (param $h_subdiag f64) (param $tol f64) (param $res_ratio f64) (result i32)
    (if (f64.lt (f64.abs (local.get $h_subdiag)) (local.get $tol))
      (then (throw $tag_arnoldi_breakdown (i32.const 1)))
    )
    (if (f64.gt (local.get $res_ratio) (f64.const 8.0))
      (then (throw $tag_gmres_diverge (i32.const 2)))
    )
    (i32.const 0)
  )

  ;; Guarded Wasm 3.0 try_table dispatcher returning:
  ;;   0 = clean Arnoldi vector
  ;;   1 = invariant subspace / breakdown caught (exit Arnoldi early cleanly)
  ;;   2 = residual spike caught
  (func (export "helmholtz_guarded_solve_check")
    (param $h_subdiag f64) (param $tol f64) (param $res_ratio f64) (result i32)
    (block $on_diverge (result i32)
      (block $on_breakdown (result i32)
        (try_table (result i32)
          (catch $tag_arnoldi_breakdown $on_breakdown)
          (catch $tag_gmres_diverge $on_diverge)
          (call $check_arnoldi_inner (local.get $h_subdiag) (local.get $tol) (local.get $res_ratio))
        )
        (return)
      )
      (return)
    )
    (return)
  )

  ;; Wasm 3.0 Typed Function References for Robin / Sommerfeld / Porous boundary impedance dispatch
  (type $bc_eval_fn (func (param f64 f64) (result f64)))

  (func $bc_inlet_fn (type $bc_eval_fn) (param $k f64) (param $y f64) (result f64)
    ;; Smooth transverse duct admittance profile
    (f64.add (f64.const 1.0) (f64.mul (f64.const 0.04) (f64.mul (local.get $y) (local.get $y))))
  )

  (func $bc_outlet_fn (type $bc_eval_fn) (param $k f64) (param $y f64) (result f64)
    ;; Pure Sommerfeld radiation normalized admittance = 1.0
    (f64.const 1.0)
  )

  (func $bc_porous_fn (type $bc_eval_fn) (param $k f64) (param $y f64) (result f64)
    ;; Frequency-dependent Delany-Bazley style porous liner admittance factor
    (f64.div
      (f64.const 0.45)
      (f64.add (f64.const 1.0) (f64.mul (f64.const 0.015) (local.get $k)))
    )
  )

  (elem declare func $bc_inlet_fn $bc_outlet_fn $bc_porous_fn)

  (table $bc_table 4 (ref null $bc_eval_fn))
  (elem (table $bc_table) (i32.const 1) (ref null $bc_eval_fn)
    (ref.func $bc_inlet_fn)
    (ref.func $bc_outlet_fn)
    (ref.func $bc_porous_fn)
  )

  (func (export "helmholtz_eval_bc_ref") (param $bc_kind i32) (param $k f64) (param $y f64) (result f64)
    (local $fn (ref null $bc_eval_fn))
    (if (i32.or (i32.lt_s (local.get $bc_kind) (i32.const 1)) (i32.gt_s (local.get $bc_kind) (i32.const 3)))
      (then (return (f64.const 0.0)))
    )
    (local.set $fn (table.get $bc_table (local.get $bc_kind)))
    (if (ref.is_null (local.get $fn))
      (then (return (f64.const 0.0)))
    )
    (call_ref $bc_eval_fn (local.get $k) (local.get $y) (ref.as_non_null (local.get $fn)))
  )
)
