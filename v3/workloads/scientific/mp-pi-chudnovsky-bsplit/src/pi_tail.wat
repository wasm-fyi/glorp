(module
  ;; Wasm 3.0 tail-call (return_call) + multi-value + extended-const BBP modular exponentiation
  (global $MOD_MASK i64 (i64.sub (i64.mul (i64.const 65536) (i64.const 65536)) (i64.const 1)))

  ;; Tail-recursive binary modular exponentiation: returns (base^exp mod m, step_count)
  (func $pow_mod_rec
    (param $base i64) (param $exp i64) (param $mod i64) (param $acc i64) (param $steps i32)
    (result i64 i32)
    (local $next_acc i64)
    (local $next_base i64)

    (if (i64.le_u (local.get $exp) (i64.const 0))
      (then (return (local.get $acc) (local.get $steps)))
    )

    (local.set $next_acc (local.get $acc))
    (if (i64.ne (i64.and (local.get $exp) (i64.const 1)) (i64.const 0))
      (then
        (local.set $next_acc
          (i64.rem_u (i64.mul (local.get $acc) (local.get $base)) (local.get $mod))
        )
      )
    )
    (local.set $next_base
      (i64.rem_u (i64.mul (local.get $base) (local.get $base)) (local.get $mod))
    )

    (return_call $pow_mod_rec
      (local.get $next_base)
      (i64.shr_u (local.get $exp) (i64.const 1))
      (local.get $mod)
      (local.get $next_acc)
      (i32.add (local.get $steps) (i32.const 1))
    )
  )

  (func (export "bbp_pow_mod_tail") (param $base i64) (param $exp i64) (param $mod i64) (result i64)
    (local $res i64)
    (local $steps i32)
    (if (i64.le_u (local.get $mod) (i64.const 1))
      (then (return (i64.const 0)))
    )
    (call $pow_mod_rec
      (i64.rem_u (local.get $base) (local.get $mod))
      (local.get $exp)
      (local.get $mod)
      (i64.and (i64.const 1) (global.get $MOD_MASK))
      (i32.const 0)
    )
    (local.set $steps)
    (local.set $res)
    (local.get $res)
  )
)
