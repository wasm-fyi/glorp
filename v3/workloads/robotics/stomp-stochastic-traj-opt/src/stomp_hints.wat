(module
  (import "env" "memory" (memory $m0 1))

  ;; Wasm 3.0 branch-hinting (@metadata.code.branch_hint) + relaxed-simd rollout audit
  (func (export "stomp_hinted_rollout_audit")
    (param $costs_ptr i32) (param $n_rollouts i32) (param $n_wp i32) (result i64)
    (local $total i32)
    (local $i i32)
    (local $ptr i32)
    (local $v v128)
    (local $acc v128)
    (local $lane f32)
    (local $sum f64)

    (local.set $total (i32.mul (local.get $n_rollouts) (local.get $n_wp)))
    (local.set $i (i32.const 0))
    (local.set $ptr (local.get $costs_ptr))
    (local.set $acc (f32x4.splat (f32.const 0.0)))

    (block $done
      (loop $lp
        (i32.ge_u (local.get $i) (local.get $total))
        (@metadata.code.branch_hint "\00")
        (br_if $done)

        (local.set $v (v128.load $m0 (local.get $ptr)))
        (local.set $lane (f32x4.extract_lane 0 (local.get $v)))

        ;; Hint: rollout cost is overwhelmingly finite and under penalty threshold
        (f32.lt (local.get $lane) (f32.const 1e6))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (local.set $acc
              (f32x4.relaxed_madd
                (local.get $v)
                (f32x4.splat (f32.const 0.25))
                (local.get $acc)))
          )
        )

        (local.set $ptr (i32.add (local.get $ptr) (i32.const 16)))
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (i32.lt_u (local.get $i) (local.get $total))
        (@metadata.code.branch_hint "\01")
        (br_if $lp)
      )
    )

    (local.set $sum
      (f64.add
        (f64.add
          (f64.promote_f32 (f32x4.extract_lane 0 (local.get $acc)))
          (f64.promote_f32 (f32x4.extract_lane 1 (local.get $acc))))
        (f64.add
          (f64.promote_f32 (f32x4.extract_lane 2 (local.get $acc)))
          (f64.promote_f32 (f32x4.extract_lane 3 (local.get $acc))))))
    (i64.trunc_sat_f64_u (f64.mul (local.get $sum) (f64.const 100.0)))
  )
)
