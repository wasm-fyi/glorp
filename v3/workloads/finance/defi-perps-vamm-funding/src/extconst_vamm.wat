(module
  ;; Wasm 3.0 extended-const perpetual risk & vAMM funding parameters
  (global $max_funding_bps i32
    (i32.add
      (i32.mul (i32.const 12) (i32.const 20))
      (i32.sub (i32.const 65) (i32.const 5))
    )
  )
  (global $maint_margin_bps i32
    (i32.add
      (i32.mul (i32.const 25) (i32.const 20))
      (i32.const 125)
    )
  )
  (global $ins_reserve_floor i64
    (i64.mul
      (i64.add (i64.const 150000) (i64.const 100000))
      (i64.add (i64.const 80) (i64.const 20))
    )
  )

  ;; Clamp funding rate (in bps * 100) using nontrapping-fptoint and extended-const bounds
  (func (export "vamm_clamp_funding_bps_x100") (param $raw_bps_x100 f64) (result i32)
    (local $q i32)
    (local $lim i32)
    (local.set $q (i32.trunc_sat_f64_s (local.get $raw_bps_x100)))
    (local.set $lim (i32.mul (global.get $max_funding_bps) (i32.const 100)))
    (if (result i32) (i32.gt_s (local.get $q) (local.get $lim))
      (then (local.get $lim))
      (else
        (if (result i32) (i32.lt_s (local.get $q) (i32.sub (i32.const 0) (local.get $lim)))
          (then (i32.sub (i32.const 0) (local.get $lim)))
          (else (local.get $q))
        )
      )
    )
  )

  (func (export "vamm_maint_margin_bps") (result i32)
    (global.get $maint_margin_bps)
  )

  (func (export "vamm_ins_floor") (result i64)
    (global.get $ins_reserve_floor)
  )
)
