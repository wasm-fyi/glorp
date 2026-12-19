(module
  (import "env" "memory" (memory $m0 1))

  ;; Branch-hinted SILK VAD / voicing classifier + LSF ordering guard.
  ;; Returns:
  ;;   0 = unvoiced / silence (cold silence gate or high ZCR / low pitch gain)
  ;;   1 = voiced speech with valid strictly-increasing LSF vector
  ;;  -1 = degenerate / unstable LSF ordering (cold fallback path)
  (func (export "silk_classify_voicing_hinted")
    (param $frame_energy f32)
    (param $pitch_gain f32)
    (param $zcr f32)
    (param $lsf_ptr i32)
    (param $order i32)
    (result i32)
    (local $i i32)
    (local $prev f32)
    (local $cur f32)

    ;; Cold path: near-zero silence frame
    (@metadata.code.branch_hint "\00")
    (if (f32.lt (local.get $frame_energy) (f32.const 1.0e-5))
      (then (return (i32.const 0)))
    )

    ;; Verify strictly increasing LSF ordering in [0, pi]
    (local.set $prev (f32.const 0.0))
    (local.set $i (i32.const 0))
    (block $lsf_ok
      (loop $lp
        (br_if $lsf_ok (i32.ge_s (local.get $i) (local.get $order)))
        (local.set $cur (f32.load (i32.add (local.get $lsf_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (@metadata.code.branch_hint "\00")
        (if (f32.le (local.get $cur) (local.get $prev))
          (then (return (i32.const -1)))
        )
        (local.set $prev (local.get $cur))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )

    ;; Hot voiced path: strong periodic pitch correlation and moderate ZCR
    (@metadata.code.branch_hint "\01")
    (if (f32.gt (local.get $pitch_gain) (f32.const 0.42))
      (then
        (@metadata.code.branch_hint "\01")
        (if (f32.lt (local.get $zcr) (f32.const 0.45))
          (then (return (i32.const 1)))
        )
      )
    )
    (i32.const 0)
  )

  ;; Branch-hinted dead-zone excitation quantizer: counts active non-zero pulses.
  (func (export "silk_quant_excite_hinted")
    (param $res_ptr i32)
    (param $q_ptr i32)
    (param $n i32)
    (param $inv_step f32)
    (param $deadzone f32)
    (result i32)
    (local $i i32)
    (local $x f32)
    (local $ax f32)
    (local $q i32)
    (local $nz i32)

    (local.set $i (i32.const 0))
    (local.set $nz (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $x (f32.load (i32.add (local.get $res_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $ax (f32.abs (local.get $x)))
        ;; Majority of shaped residual samples fall inside deadzone at low bitrates
        (@metadata.code.branch_hint "\01")
        (if (f32.le (local.get $ax) (local.get $deadzone))
          (then
            (i32.store (i32.add (local.get $q_ptr) (i32.shl (local.get $i) (i32.const 2))) (i32.const 0))
          )
          (else
            (local.set $q
              (i32.trunc_sat_f32_s
                (f32.nearest
                  (f32.mul (local.get $x) (local.get $inv_step)))))
            (if (i32.gt_s (local.get $q) (i32.const 15))
              (then (local.set $q (i32.const 15)))
            )
            (if (i32.lt_s (local.get $q) (i32.const -15))
              (then (local.set $q (i32.const -15)))
            )
            (i32.store (i32.add (local.get $q_ptr) (i32.shl (local.get $i) (i32.const 2))) (local.get $q))
            (if (i32.ne (local.get $q) (i32.const 0))
              (then (local.set $nz (i32.add (local.get $nz) (i32.const 1))))
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $nz)
  )
)
