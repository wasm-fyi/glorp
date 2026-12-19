(module
  ;; Extended-const fixed-basis fractional denominators (Envoy HUNDRED=100, TEN_THOUSAND=10000, MILLION=1000000)
  (global $BASIS_100    i32 (i32.const 100))
  (global $BASIS_10K    i32 (i32.add (i32.mul (i32.const 100) (i32.const 100)) (i32.const 0)))
  (global $BASIS_1M     i32 (i32.mul (i32.mul (i32.const 100) (i32.const 100)) (i32.const 100)))

  ;; Multivalue Envoy fixed-basis fault decision kernel:
  ;; Returns (triggered: i32, scaled_jitter_ms: i32)
  (func $classify_fault_mv
        (param $prng_u32 i32) (param $num i32) (param $denom_kind i32)
        (param $base_val i32) (param $jitter_f f64)
        (result i32 i32)
    (local $denom i32)
    (local $sample i32)
    (local $jitter_i i32)

    (if (i32.eq (local.get $denom_kind) (i32.const 0))
      (then (local.set $denom (global.get $BASIS_100)))
      (else
        (if (i32.eq (local.get $denom_kind) (i32.const 1))
          (then (local.set $denom (global.get $BASIS_10K)))
          (else (local.set $denom (global.get $BASIS_1M)))
        )
      )
    )

    (local.set $sample (i32.rem_u (local.get $prng_u32) (local.get $denom)))
    (if (i32.lt_u (local.get $sample) (local.get $num))
      (then
        ;; Non-trapping float-to-int conversion for deterministic jitter scaling
        (local.set $jitter_i (i32.trunc_sat_f64_s (local.get $jitter_f)))
        (return (i32.const 1) (i32.add (local.get $base_val) (local.get $jitter_i)))
      )
    )
    (return (i32.const 0) (i32.const 0))
  )

  ;; Scalar C/AS-ABI wrapper unpacking (triggered << 24) | (value & 0xFFFFFF)
  (func (export "eval_fault_basis")
        (param $prng_u32 i32) (param $num i32) (param $denom_kind i32)
        (param $base_val i32) (param $jitter_f f64)
        (result i32)
    (local $trig i32)
    (local $val i32)
    (call $classify_fault_mv
      (local.get $prng_u32) (local.get $num) (local.get $denom_kind)
      (local.get $base_val) (local.get $jitter_f))
    (local.set $val)
    (local.set $trig)
    (i32.or (i32.shl (local.get $trig) (i32.const 24))
            (i32.and (local.get $val) (i32.const 16777215)))
  )
)
