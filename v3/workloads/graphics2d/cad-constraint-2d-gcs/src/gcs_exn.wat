(module
  (import "env" "memory" (memory $m0 1))

  ;; Wasm 3.0 Exception tags for rank-deficient Jacobian pivot and LM step divergence
  (tag $tag_singular_pivot (param i32))
  (tag $tag_step_diverge (param i32))

  (func $validate_pivot_inner (param $pivot f64) (param $min_tol f64) (param $resid_ratio f64) (result i32)
    ;; Cold exception throw if Cholesky/QR pivot collapses below tolerance
    (if (f64.lt (f64.abs (local.get $pivot)) (local.get $min_tol))
      (then (throw $tag_singular_pivot (i32.const 1)))
    )
    ;; Cold exception throw if step residual diverges sharply (> 4x)
    (if (f64.gt (local.get $resid_ratio) (f64.const 4.0))
      (then (throw $tag_step_diverge (i32.const 2)))
    )
    (i32.const 0)
  )

  ;; Guarded Wasm 3.0 try_table dispatcher returning:
  ;;   0 = clean pivot & convergent step
  ;;   1 = singular pivot caught -> caller boosts LM lambda damping
  ;;   2 = divergent step caught -> caller rejects step & shrinks trust radius
  (func (export "gcs_guarded_pivot_check")
    (param $pivot f64) (param $min_tol f64) (param $resid_ratio f64) (result i32)
    (block $on_diverge (result i32)
      (block $on_singular (result i32)
        (try_table (result i32)
          (catch $tag_singular_pivot $on_singular)
          (catch $tag_step_diverge $on_diverge)
          (call $validate_pivot_inner (local.get $pivot) (local.get $min_tol) (local.get $resid_ratio))
        )
        (return)
      )
      ;; Caught $tag_singular_pivot -> return 1
      (return)
    )
    ;; Caught $tag_step_diverge -> return 2
    (return)
  )
)
