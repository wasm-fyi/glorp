(module
  ;; Branch-hinted Kerr event-horizon & polar-axis guard
  (func (export "kerr_branch_classify") (param $r f64) (param $r_h f64) (param $th f64) (param $delta f64) (result i32)
    ;; Cold branch: photon crosses event horizon or reaches Delta <= 0
    (@metadata.code.branch_hint "\00")
    (if (f64.le (local.get $r) (f64.mul (local.get $r_h) (f64.const 1.03)))
      (then (return (i32.const 1)))
    )
    (@metadata.code.branch_hint "\00")
    (if (f64.le (local.get $delta) (f64.const 1.0e-5))
      (then (return (i32.const 1)))
    )
    (i32.const 0)
  )
)
