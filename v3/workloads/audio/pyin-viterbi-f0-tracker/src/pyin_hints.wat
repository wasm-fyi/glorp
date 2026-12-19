(module
  ;; Branch-hinted pYIN candidate gate & typed-function-reference Beta prior evaluator
  (type $PriorKernel (func (param i32 i32) (result i32)))
  (table $prior_tbl 2 (ref null $PriorKernel))
  (elem (i32.const 0) (ref $PriorKernel)
    (ref.func $beta_voiced_kernel)
    (ref.func $beta_octave_penalty_kernel)
  )

  (func $beta_voiced_kernel (type $PriorKernel) (param $cmndf_q i32) (param $jump_q i32) (result i32)
    ;; Penalize high CMNDF aperiodicity and pitch jump quadratically in Q10
    (i32.sub
      (i32.const 1024)
      (i32.add
        (i32.shr_s (i32.mul (local.get $cmndf_q) (local.get $cmndf_q)) (i32.const 10))
        (i32.shr_s (i32.mul (local.get $jump_q) (local.get $jump_q)) (i32.const 11))))
  )

  (func $beta_octave_penalty_kernel (type $PriorKernel) (param $cmndf_q i32) (param $jump_q i32) (result i32)
    (i32.sub
      (i32.const 512)
      (i32.add
        (i32.mul (local.get $cmndf_q) (i32.const 2))
        (local.get $jump_q)))
  )

  ;; Evaluates whether a frame/candidate pair takes the hot voiced continuity path (1),
  ;; octave-jump-penalized path (2), or cold silence/unvoiced bailout (0).
  (func (export "pyin_viterbi_gate_hinted")
    (param $rms_q i32)
    (param $cmndf_q i32)
    (param $jump_q i32)
    (result i32)
    (local $fn (ref $PriorKernel))
    (local $slot i32)

    ;; Cold path: silence / sub-threshold RMS energy
    (@metadata.code.branch_hint "\00")
    (if (i32.lt_s (local.get $rms_q) (i32.const 12))
      (then (return (i32.const 0)))
    )

    ;; Cold path: large octave-like semitone jump (>= 9 semitones * 16 = 144)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_s (local.get $jump_q) (i32.const 144))
      (then (local.set $slot (i32.const 1)))
      (else (local.set $slot (i32.const 0)))
    )

    (local.set $fn (ref.as_non_null (table.get $prior_tbl (local.get $slot))))
    (call_ref $PriorKernel (local.get $cmndf_q) (local.get $jump_q) (local.get $fn))
  )
)
