(module
  (import "main" "memory" (memory $m0 1))

  ;; Tail-recursive Mahalanobis chi-squared outlier gate over n innovation distances^2.
  ;; Uses Wasm 3.0 branch-hinting (most VIO/odometry observations are inliers) and
  ;; tail-call (`return_call`) across observation batch entries.
  (func $chi2_gate_step
    (param $ptr i32) (param $idx i32) (param $n i32) (param $thresh f64) (param $mask i32)
    (result i32)
    (local $d2 f64)
    (local $next_mask i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_s (local.get $idx) (local.get $n))
      (then (return (local.get $mask)))
    )
    (local.set $d2
      (f64.load $m0 (i32.add (local.get $ptr) (i32.shl (local.get $idx) (i32.const 3)))))
    (local.set $next_mask (local.get $mask))
    (@metadata.code.branch_hint "\01")
    (if (f64.le (local.get $d2) (local.get $thresh))
      (then
        (local.set $next_mask
          (i32.or (local.get $mask) (i32.shl (i32.const 1) (local.get $idx))))
      )
    )
    (return_call $chi2_gate_step
      (local.get $ptr)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $n)
      (local.get $thresh)
      (local.get $next_mask))
  )

  (func (export "iekf_chi2_gate_tail")
    (param $ptr i32) (param $n i32) (param $thresh f64) (result i32)
    (return_call $chi2_gate_step
      (local.get $ptr) (i32.const 0) (local.get $n) (local.get $thresh) (i32.const 0))
  )

  ;; Tail-recursive small-angle sinc(theta) = sin(theta)/theta series for SO(3)/SE_2(3) exp
  (func $sinc_series_step
    (param $t2 f64) (param $k i32) (param $term f64) (param $acc f64) (result f64)
    (local $denom f64)
    (local $next_term f64)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_s (local.get $k) (i32.const 5))
      (then (return (local.get $acc)))
    )
    (local.set $denom
      (f64.convert_i32_s
        (i32.mul
          (i32.mul (i32.const 2) (local.get $k))
          (i32.add (i32.mul (i32.const 2) (local.get $k)) (i32.const 1)))))
    (local.set $next_term
      (f64.div (f64.mul (f64.neg (local.get $term)) (local.get $t2)) (local.get $denom)))
    (return_call $sinc_series_step
      (local.get $t2)
      (i32.add (local.get $k) (i32.const 1))
      (local.get $next_term)
      (f64.add (local.get $acc) (local.get $next_term)))
  )

  (func (export "iekf_sinc_series_tail") (param $theta2 f64) (result f64)
    (return_call $sinc_series_step (local.get $theta2) (i32.const 1) (f64.const 1.0) (f64.const 1.0))
  )
)
