(module
  ;; Wasm 3.0 branch-hinted Biot-Savart viscous core desingularization & far-field guard
  ;; Vatistas n=2 core factor: 1.0 / sqrt(|r1 x r2|^4 + (rc^2 * |r0|^2)^2)
  ;; Cold branch: exact vortex core collapse (|r1 x r2|^2 + rc_sq * r0_sq < eps) -> returns 0.0
  (func (export "uvlm_vatistas_denom")
    (param $r0_sq f64) (param $cross_sq f64) (param $rc_sq f64)
    (result f64)
    (local $reg f64)
    (local $d2 f64)
    (local.set $reg (f64.mul (local.get $rc_sq) (local.get $r0_sq)))
    (local.set $d2
      (f64.add
        (f64.mul (local.get $cross_sq) (local.get $cross_sq))
        (f64.mul (local.get $reg) (local.get $reg))))
    (@metadata.code.branch_hint "\01")
    (if (result f64) (f64.gt (local.get $d2) (f64.const 1.0e-18))
      (then (f64.div (f64.const 1.0) (f64.sqrt (local.get $d2))))
      (else (f64.const 0.0))
    )
  )

  ;; Branch-hinted wake far-field cutoff check (likely active near/mid wake = 1, rare far cutoff = 0)
  (func (export "uvlm_wake_active") (param $dist_sq f64) (param $cutoff_sq f64) (result i32)
    (@metadata.code.branch_hint "\01")
    (if (result i32) (f64.le (local.get $dist_sq) (local.get $cutoff_sq))
      (then (i32.const 1))
      (else (i32.const 0))
    )
  )
)
