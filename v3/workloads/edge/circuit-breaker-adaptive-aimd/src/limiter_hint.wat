(module
  ;; Branch-hinted, multivalue, tail-call circuit-breaker admission & limit clamp kernel.
  ;; Internal multivalue helper returns (admitted: i32, next_state: i32).
  ;; cb_state: 0=CLOSED, 1=OPEN, 2=HALF_OPEN
  (func $admit_mv
        (param $cb_state i32) (param $inflight i32) (param $limit_f f64)
        (param $cooldown_rem i32) (param $half_open_probes i32)
        (result i32 i32)
    (local $limit_i i32)
    ;; Non-trapping float-to-int clamp for limit
    (local.set $limit_i (i32.trunc_sat_f64_s (local.get $limit_f)))

    ;; Fast path: CLOSED circuit breaker (most common -> branch_hint "\01")
    (@metadata.code.branch_hint "\01")
    (if (i32.eq (local.get $cb_state) (i32.const 0))
      (then
        ;; Shedding when inflight >= limit is relatively uncommon -> "\00"
        (@metadata.code.branch_hint "\00")
        (if (i32.ge_s (local.get $inflight) (local.get $limit_i))
          (then (return (i32.const 0) (i32.const 0)))
        )
        (return (i32.const 1) (i32.const 0))
      )
    )

    ;; OPEN state: transition to HALF_OPEN once cooldown reaches 0
    (@metadata.code.branch_hint "\00")
    (if (i32.eq (local.get $cb_state) (i32.const 1))
      (then
        (if (i32.le_s (local.get $cooldown_rem) (i32.const 0))
          (then (return (i32.const 1) (i32.const 2)))
        )
        (return (i32.const 0) (i32.const 1))
      )
    )

    ;; HALF_OPEN state: admit bounded probe count
    (if (i32.lt_s (local.get $half_open_probes) (i32.const 4))
      (then (return (i32.const 1) (i32.const 2)))
    )
    (return (i32.const 0) (i32.const 2))
  )

  ;; Tail-recursive retry/clamp helper (uses Wasm 3.0 return_call)
  (func $clamp_limit_rec (param $val i32) (param $lo i32) (param $hi i32) (result i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.lt_s (local.get $val) (local.get $lo))
      (then (return_call $clamp_limit_rec (local.get $lo) (local.get $lo) (local.get $hi)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.gt_s (local.get $val) (local.get $hi))
      (then (return_call $clamp_limit_rec (local.get $hi) (local.get $lo) (local.get $hi)))
    )
    (local.get $val)
  )

  (func (export "limiter_admit_check")
        (param $cb_state i32) (param $inflight i32) (param $limit_f f64)
        (param $cooldown_rem i32) (param $half_open_probes i32)
        (result i32)
    (local $admitted i32)
    (local $next_state i32)
    (call $admit_mv
      (local.get $cb_state) (local.get $inflight) (local.get $limit_f)
      (local.get $cooldown_rem) (local.get $half_open_probes))
    (local.set $next_state)
    (local.set $admitted)
    (i32.or (i32.shl (local.get $admitted) (i32.const 8))
            (i32.and (local.get $next_state) (i32.const 255)))
  )

  (func (export "limiter_clamp_i32") (param $val i32) (param $lo i32) (param $hi i32) (result i32)
    (return_call $clamp_limit_rec (local.get $val) (local.get $lo) (local.get $hi))
  )
)
