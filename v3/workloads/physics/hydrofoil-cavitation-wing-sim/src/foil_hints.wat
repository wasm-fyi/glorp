(module
  ;; Branch-hinted cavitation inception classifier + tail-recursive relaxed-SIMD wake energy accumulator
  (func (export "foil_cavitation_branch_hint") (param $cp_neg f32) (param $sigma f32) (param $alpha f32) (result i32)
    ;; Cold branch: high-alpha/low-sigma suction spike causes cavitation inception
    (@metadata.code.branch_hint "\00")
    (if (f32.gt (local.get $cp_neg) (local.get $sigma))
      (then (return (i32.const 1)))
    )
    ;; Cold guard for extreme stall angle (> 0.35 rad)
    (@metadata.code.branch_hint "\00")
    (if (f32.gt (f32.abs (local.get $alpha)) (f32.const 0.35))
      (then (return (i32.const 1)))
    )
    (i32.const 0)
  )

  ;; Tail-recursive wake circulation & Biot-Savart energy digest using Wasm 3.0 return_call + f32x4.relaxed_madd
  (func $wake_tail_step (param $idx i32) (param $limit i32) (param $acc v128) (param $seed f32) (result f32)
    (local $v v128)
    (local $g f32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_s (local.get $idx) (local.get $limit))
      (then
        (return (f32.add
          (f32.add (f32x4.extract_lane 0 (local.get $acc)) (f32x4.extract_lane 1 (local.get $acc)))
          (f32.add (f32x4.extract_lane 2 (local.get $acc)) (f32x4.extract_lane 3 (local.get $acc)))
        ))
      )
    )
    (local.set $g (f32.mul (local.get $seed) (f32.convert_i32_s (i32.add (local.get $idx) (i32.const 1)))))
    (local.set $v (f32x4.replace_lane 0 (f32x4.splat (f32.const 0.001)) (local.get $g)))
    (return_call $wake_tail_step
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $limit)
      (f32x4.relaxed_madd (local.get $v) (f32x4.splat (f32.const 0.25)) (local.get $acc))
      (f32.mul (local.get $seed) (f32.const 0.985))
    )
  )

  (func (export "foil_wake_tail_energy") (param $n i32) (param $seed f32) (result f32)
    (return_call $wake_tail_step
      (i32.const 0)
      (local.get $n)
      (f32x4.splat (f32.const 0.0))
      (local.get $seed)
    )
  )
)
