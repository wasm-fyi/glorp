(module
  (import "env" "memory" (memory $mem0 1))

  ;; Typed function reference for wall-function closure returning multivalue (pk_wall, eps_wall)
  (type $wall_law_t (func (param f64 f64 f64 f64 f64) (result f64 f64)))

  (table $wall_table 2 (ref null $wall_law_t))
  (elem (table $wall_table) (i32.const 0) (ref null $wall_law_t)
    (ref.func $wall_viscous) (ref.func $wall_loglaw))

  (tag $exn_realizability (param f64))

  ;; Viscous sublayer wall law: y+ < 11.2 -> linear shear
  (func $wall_viscous (type $wall_law_t)
    (param $u_tan f64) (param $k_val f64) (param $y_w f64) (param $rho f64) (param $mu0 f64)
    (result f64 f64)
    (local $tau_w f64)
    (local $pk f64)
    (local $eps_w f64)
    (local.set $tau_w
      (f64.div
        (f64.mul (local.get $mu0) (local.get $u_tan))
        (f64.max (local.get $y_w) (f64.const 1e-4))))
    (local.set $pk
      (f64.div
        (f64.mul (local.get $tau_w) (local.get $u_tan))
        (f64.max (local.get $y_w) (f64.const 1e-4))))
    (local.set $eps_w
      (f64.div
        (f64.mul (f64.const 0.1643) (f64.mul (local.get $k_val) (f64.sqrt (f64.max (local.get $k_val) (f64.const 1e-6)))))
        (f64.mul (f64.const 0.41) (f64.max (local.get $y_w) (f64.const 1e-4)))))
    (local.get $pk)
    (local.get $eps_w)
  )

  ;; Turbulent log-law wall function: tau_w = rho * C_mu^0.25 * sqrt(k) * u_tan / (ln(E*y+)/kappa)
  (func $wall_loglaw (type $wall_law_t)
    (param $u_tan f64) (param $k_val f64) (param $y_w f64) (param $rho f64) (param $mu0 f64)
    (result f64 f64)
    (local $sqrt_k f64)
    (local $u_tau f64)
    (local $tau_w f64)
    (local $pk f64)
    (local $eps_w f64)
    (local.set $sqrt_k (f64.sqrt (f64.max (local.get $k_val) (f64.const 1e-6))))
    ;; C_mu^(1/4) = 0.5477225575
    (local.set $u_tau (f64.mul (f64.const 0.5477225575) (local.get $sqrt_k)))
    ;; Approximate log-law denominator ~ 5.8 + 0.41 * y_w / (mu0 + 1e-4)
    (local.set $tau_w
      (f64.div
        (f64.mul (local.get $rho) (f64.mul (local.get $u_tau) (local.get $u_tan)))
        (f64.const 6.25)))
    (local.set $pk
      (f64.div
        (f64.mul (local.get $tau_w) (local.get $u_tau))
        (f64.mul (f64.const 0.41) (f64.max (local.get $y_w) (f64.const 1e-4)))))
    (local.set $eps_w
      (f64.div
        (f64.mul (local.get $u_tau) (f64.mul (local.get $u_tau) (local.get $u_tau)))
        (f64.mul (f64.const 0.41) (f64.max (local.get $y_w) (f64.const 1e-4)))))
    (local.get $pk)
    (local.get $eps_w)
  )

  ;; Dispatch wall function via Wasm 3.0 call_ref + multivalue return
  (func (export "rans_wall_law_step")
    (param $mode i32) (param $u_tan f64) (param $k_val f64) (param $y_w f64)
    (param $rho f64) (param $mu0 f64) (param $out_eps_ptr i32)
    (result f64)
    (local $fn (ref null $wall_law_t))
    (local $pk f64)
    (local $eps_w f64)
    (local.set $fn (table.get $wall_table (i32.and (local.get $mode) (i32.const 1))))
    (call_ref $wall_law_t
      (local.get $u_tan) (local.get $k_val) (local.get $y_w) (local.get $rho) (local.get $mu0)
      (ref.as_non_null (local.get $fn))
    )
    (local.set $eps_w)
    (local.set $pk)
    (f64.store $mem0 (local.get $out_eps_ptr) (local.get $eps_w))
    (local.get $pk)
  )

  (func $update_or_throw
    (param $val f64) (param $rhs f64) (param $ap f64)
    (param $floor_v f64) (param $ceil_v f64)
    (result f64)
    (local $next f64)
    (local.set $next (f64.div (local.get $rhs) (f64.max (local.get $ap) (f64.const 1e-9))))
    (if (f64.lt (local.get $next) (local.get $floor_v))
      (then (throw $exn_realizability (local.get $floor_v)))
    )
    (if (f64.gt (local.get $next) (local.get $ceil_v))
      (then (throw $exn_realizability (local.get $ceil_v)))
    )
    (local.get $next)
  )

  ;; Guarded k/eps update catching realizability exceptions via try_table
  (func (export "rans_guarded_keps_update")
    (param $val f64) (param $rhs f64) (param $ap f64)
    (param $floor_v f64) (param $ceil_v f64) (param $ctr_ptr i32)
    (result f64)
    (local $clamped f64)
    (local $cnt i64)
    (local.set $clamped
      (block $caught (result f64)
        (try_table (catch $exn_realizability $caught)
          (return
            (call $update_or_throw
              (local.get $val) (local.get $rhs) (local.get $ap)
              (local.get $floor_v) (local.get $ceil_v))
          )
        )
        (local.get $val)
      )
    )
    (local.set $cnt (i64.load $mem0 (local.get $ctr_ptr)))
    (i64.store $mem0 (local.get $ctr_ptr) (i64.add (local.get $cnt) (i64.const 1)))
    ;; Blend old value with clamped bound for smooth recovery
    (f64.add
      (f64.mul (f64.const 0.5) (local.get $val))
      (f64.mul (f64.const 0.5) (local.get $clamped)))
  )
)
