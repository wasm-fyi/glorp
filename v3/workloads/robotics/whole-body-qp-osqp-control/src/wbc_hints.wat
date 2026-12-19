(module
  (import "main" "memory" (memory $m0 1))

  ;; Branch-hinted OSQP box projection: projects z[i] = clamp(v[i], l[i], u[i])
  ;; and records active-set state (0=interior, 1=lower, 2=upper, 3=equality).
  ;; Lower/upper clamping is expected to occur less often than interior points once warm-started.
  (func (export "wbc_clamp_box_hinted")
    (param $z_ptr i32) (param $v_ptr i32) (param $l_ptr i32) (param $u_ptr i32)
    (param $m i32) (param $mask_ptr i32) (result i32)
    (local $i i32)
    (local $off i32)
    (local $v f64)
    (local $lo f64)
    (local $hi f64)
    (local $active i32)

    (local.set $i (i32.const 0))
    (local.set $active (i32.const 0))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_s (local.get $i) (local.get $m)))
        (local.set $off (i32.shl (local.get $i) (i32.const 3)))
        (local.set $v (f64.load $m0 (i32.add (local.get $v_ptr) (local.get $off))))
        (local.set $lo (f64.load $m0 (i32.add (local.get $l_ptr) (local.get $off))))
        (local.set $hi (f64.load $m0 (i32.add (local.get $u_ptr) (local.get $off))))

        (@metadata.code.branch_hint "\00")
        (if (f64.lt (local.get $v) (local.get $lo))
          (then
            (f64.store $m0 (i32.add (local.get $z_ptr) (local.get $off)) (local.get $lo))
            (i32.store8 $m0 (i32.add (local.get $mask_ptr) (local.get $i)) (i32.const 1))
            (local.set $active (i32.add (local.get $active) (i32.const 1)))
          )
          (else
            (@metadata.code.branch_hint "\00")
            (if (f64.gt (local.get $v) (local.get $hi))
              (then
                (f64.store $m0 (i32.add (local.get $z_ptr) (local.get $off)) (local.get $hi))
                (i32.store8 $m0 (i32.add (local.get $mask_ptr) (local.get $i)) (i32.const 2))
                (local.set $active (i32.add (local.get $active) (i32.const 1)))
              )
              (else
                (f64.store $m0 (i32.add (local.get $z_ptr) (local.get $off)) (local.get $v))
                (i32.store8 $m0 (i32.add (local.get $mask_ptr) (local.get $i)) (i32.const 0))
              )
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $active)
  )

  ;; Branch-hinted convergence predicate (unlikely during early ADMM steps)
  (func (export "wbc_check_converged_hinted")
    (param $rp f64) (param $rd f64) (param $eps_p f64) (param $eps_d f64) (result i32)
    (@metadata.code.branch_hint "\00")
    (if (result i32)
      (i32.and (f64.le (local.get $rp) (local.get $eps_p)) (f64.le (local.get $rd) (local.get $eps_d)))
      (then (i32.const 1))
      (else (i32.const 0))
    )
  )
)
