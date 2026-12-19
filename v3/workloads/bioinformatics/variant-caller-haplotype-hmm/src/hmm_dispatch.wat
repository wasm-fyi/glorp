(module
  ;; Branch-hinted multivalue mantissa guard classifier for PairHMM DP rows.
  ;; Internal multivalue kernel returns (needs_rescale: i32, shift_dir: i32).
  (func $hmm_guard_classify_mv
        (param $min_lane f32) (param $max_lane f32)
        (param $low_thresh f32) (param $high_thresh f32)
        (result i32 i32)
    ;; Overflow is extremely rare -> branch_hint "\00"
    (@metadata.code.branch_hint "\00")
    (if (f32.gt (local.get $max_lane) (local.get $high_thresh))
      (then (return (i32.const 1) (i32.const -1)))
    )
    ;; Underflow happens occasionally across long reads -> branch_hint "\00"
    (@metadata.code.branch_hint "\00")
    (if (f32.lt (local.get $min_lane) (local.get $low_thresh))
      (then (return (i32.const 1) (i32.const 1)))
    )
    (return (i32.const 0) (i32.const 0))
  )

  ;; C-ABI wrapper unpacking the multivalue pair into (needs_rescale << 8) | (shift_dir & 0xFF)
  (func (export "hmm_guard_classify")
        (param $min_lane f32) (param $max_lane f32)
        (param $low_thresh f32) (param $high_thresh f32)
        (result i32)
    (local $needs i32)
    (local $dir i32)
    (call $hmm_guard_classify_mv
      (local.get $min_lane) (local.get $max_lane)
      (local.get $low_thresh) (local.get $high_thresh))
    (local.set $dir)
    (local.set $needs)
    (i32.or (i32.shl (local.get $needs) (i32.const 8))
            (i32.and (local.get $dir) (i32.const 255)))
  )
)
