(module
  (import "env" "memory" (memory $m0 i64 1))

  ;; Wasm 3.0 extended-const global expression for SF2 crossfade LUT base offset
  (global $XFADE_ADDR i64 (i64.add (i64.const 4096) (i64.const 256)))

  ;; Voice state struct offsets in memory64:
  ;;   +0:  i32 stage (0=IDLE, 1=DELAY, 2=ATTACK, 3=HOLD, 4=DECAY, 5=SUSTAIN, 6=RELEASE)
  ;;   +4:  i32 stage_samples_rem
  ;;   +8:  f32 env_level
  ;;  +12:  f32 env_delta
  ;;  +16:  f32 sustain_level
  ;;  +20:  i32 hold_len
  ;;  +24:  i32 decay_len
  ;;  +28:  i32 release_len
  (func (export "sf2_bh64_step_dahdsr") (param $vptr i64) (result f32)
    (local $stage i32)
    (local $rem i32)
    (local $lvl f32)
    (local $delta f32)
    (local $sust f32)

    (local.set $stage (i32.load $m0 (local.get $vptr)))
    ;; Cold path: idle voice
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $stage))
      (then (return (f32.const 0.0)))
    )

    (local.set $lvl (f32.load $m0 (i64.add (local.get $vptr) (i64.const 8))))

    ;; Hot path: steady sustain stage (no per-sample counter decrement)
    (@metadata.code.branch_hint "\01")
    (if (i32.eq (local.get $stage) (i32.const 5))
      (then (return (local.get $lvl)))
    )

    (local.set $rem (i32.load $m0 (i64.add (local.get $vptr) (i64.const 4))))
    (local.set $delta (f32.load $m0 (i64.add (local.get $vptr) (i64.const 12))))

    ;; Advance envelope level in Attack (2), Decay (4), Release (6)
    (if (i32.eq (local.get $stage) (i32.const 2))
      (then (local.set $lvl (f32.add (local.get $lvl) (local.get $delta))))
      (else
        (if (i32.or (i32.eq (local.get $stage) (i32.const 4)) (i32.eq (local.get $stage) (i32.const 6)))
          (then (local.set $lvl (f32.add (local.get $lvl) (local.get $delta))))
        )
      )
    )
    (if (f32.lt (local.get $lvl) (f32.const 0.0)) (then (local.set $lvl (f32.const 0.0))))
    (if (f32.gt (local.get $lvl) (f32.const 1.0)) (then (local.set $lvl (f32.const 1.0))))

    (local.set $rem (i32.sub (local.get $rem) (i32.const 1)))
    ;; Hot path: remain in current envelope stage
    (@metadata.code.branch_hint "\01")
    (if (i32.gt_s (local.get $rem) (i32.const 0))
      (then
        (i32.store $m0 (i64.add (local.get $vptr) (i64.const 4)) (local.get $rem))
        (f32.store $m0 (i64.add (local.get $vptr) (i64.const 8)) (local.get $lvl))
        (return (local.get $lvl))
      )
    )

    ;; Cold stage transition: Delay(1)->Attack(2)->Hold(3)->Decay(4)->Sustain(5), Release(6)->Idle(0)
    (if (i32.eq (local.get $stage) (i32.const 1))
      (then
        ;; Wait -> Attack handled by host helper or clamp
        (i32.store $m0 (local.get $vptr) (i32.const 2))
        (i32.store $m0 (i64.add (local.get $vptr) (i64.const 4)) (i32.const 128))
        (f32.store $m0 (i64.add (local.get $vptr) (i64.const 12)) (f32.const 0.0078125))
      )
      (else
        (if (i32.eq (local.get $stage) (i32.const 2))
          (then
            (local.set $lvl (f32.const 1.0))
            (i32.store $m0 (local.get $vptr) (i32.const 3))
            (i32.store $m0 (i64.add (local.get $vptr) (i64.const 4))
              (i32.load $m0 (i64.add (local.get $vptr) (i64.const 20))))
            (f32.store $m0 (i64.add (local.get $vptr) (i64.const 12)) (f32.const 0.0))
          )
          (else
            (if (i32.eq (local.get $stage) (i32.const 3))
              (then
                (local.set $sust (f32.load $m0 (i64.add (local.get $vptr) (i64.const 16))))
                (local.set $rem (i32.load $m0 (i64.add (local.get $vptr) (i64.const 24))))
                (i32.store $m0 (local.get $vptr) (i32.const 4))
                (i32.store $m0 (i64.add (local.get $vptr) (i64.const 4)) (local.get $rem))
                (f32.store $m0 (i64.add (local.get $vptr) (i64.const 12))
                  (f32.div (f32.sub (local.get $sust) (local.get $lvl)) (f32.convert_i32_s (local.get $rem))))
              )
              (else
                (if (i32.eq (local.get $stage) (i32.const 4))
                  (then
                    (local.set $lvl (f32.load $m0 (i64.add (local.get $vptr) (i64.const 16))))
                    (i32.store $m0 (local.get $vptr) (i32.const 5))
                    (f32.store $m0 (i64.add (local.get $vptr) (i64.const 12)) (f32.const 0.0))
                  )
                  (else
                    ;; Release finished -> Idle
                    (local.set $lvl (f32.const 0.0))
                    (i32.store $m0 (local.get $vptr) (i32.const 0))
                    (i32.store $m0 (i64.add (local.get $vptr) (i64.const 4)) (i32.const 0))
                  )
                )
              )
            )
          )
        )
      )
    )
    (f32.store $m0 (i64.add (local.get $vptr) (i64.const 8)) (local.get $lvl))
    (local.get $lvl)
  )

  ;; Branch-hinted crossfaded SoundFont2 sample loop interpolator in memory64.
  ;; Reads i16 PCM at $pcm_ptr, applies 4-point cubic Hermite interpolation, and
  ;; crossfades across [end_loop - 32 .. end_loop] back to start_loop on loop-wrap.
  (func (export "sf2_bh64_read_sample_looped")
    (param $pcm_ptr i64)
    (param $pos f64)
    (param $start_loop i32)
    (param $end_loop i32)
    (param $loop_mode i32)
    (result f32)
    (local $idx i32)
    (local $frac f32)
    (local $s0 f32)
    (local $s1 f32)
    (local $s2 f32)
    (local $s3 f32)
    (local $c0 f32)
    (local $c1 f32)
    (local $c2 f32)
    (local $c3 f32)
    (local $main_v f32)
    (local $xf_idx i32)
    (local $xf_alpha f32)
    (local $wrap_v f32)
    (local $dummy_addr i64)

    ;; Keep extended-const global observable
    (local.set $dummy_addr (global.get $XFADE_ADDR))

    (local.set $idx (i32.trunc_f64_s (local.get $pos)))
    (local.set $frac (f32.demote_f64 (f64.sub (local.get $pos) (f64.floor (local.get $pos)))))

    ;; Guard lower index >= 1
    (@metadata.code.branch_hint "\00")
    (if (i32.lt_s (local.get $idx) (i32.const 1))
      (then (local.set $idx (i32.const 1)))
    )

    ;; Load 4 signed 16-bit PCM neighbors normalized to [-1, 1]
    (local.set $s0 (f32.mul (f32.convert_i32_s (i32.load16_s $m0 (i64.add (local.get $pcm_ptr) (i64.shl (i64.extend_i32_s (i32.sub (local.get $idx) (i32.const 1))) (i64.const 1))))) (f32.const 3.0517578125e-5)))
    (local.set $s1 (f32.mul (f32.convert_i32_s (i32.load16_s $m0 (i64.add (local.get $pcm_ptr) (i64.shl (i64.extend_i32_s (local.get $idx)) (i64.const 1))))) (f32.const 3.0517578125e-5)))
    (local.set $s2 (f32.mul (f32.convert_i32_s (i32.load16_s $m0 (i64.add (local.get $pcm_ptr) (i64.shl (i64.extend_i32_s (i32.add (local.get $idx) (i32.const 1))) (i64.const 1))))) (f32.const 3.0517578125e-5)))
    (local.set $s3 (f32.mul (f32.convert_i32_s (i32.load16_s $m0 (i64.add (local.get $pcm_ptr) (i64.shl (i64.extend_i32_s (i32.add (local.get $idx) (i32.const 2))) (i64.const 1))))) (f32.const 3.0517578125e-5)))

    ;; Catmull-Rom 4-point cubic interpolation
    (local.set $c0 (local.get $s1))
    (local.set $c1 (f32.mul (f32.const 0.5) (f32.sub (local.get $s2) (local.get $s0))))
    (local.set $c2 (f32.add (f32.sub (local.get $s0) (f32.mul (f32.const 2.5) (local.get $s1))) (f32.sub (f32.mul (f32.const 2.0) (local.get $s2)) (f32.mul (f32.const 0.5) (local.get $s3)))))
    (local.set $c3 (f32.add (f32.mul (f32.const 0.5) (f32.sub (local.get $s3) (local.get $s0))) (f32.mul (f32.const 1.5) (f32.sub (local.get $s1) (local.get $s2)))))

    (local.set $main_v
      (f32.add (local.get $c0)
        (f32.mul (local.get $frac)
          (f32.add (local.get $c1)
            (f32.mul (local.get $frac)
              (f32.add (local.get $c2) (f32.mul (local.get $frac) (local.get $c3))))))))

    ;; Hot path: outside the 32-sample loop-end crossfade window
    (@metadata.code.branch_hint "\01")
    (if (i32.or (i32.eqz (local.get $loop_mode)) (i32.lt_s (local.get $idx) (i32.sub (local.get $end_loop) (i32.const 32))))
      (then (return (local.get $main_v)))
    )

    ;; Cold crossfade region near end_loop: blend smoothly into start_loop
    (local.set $xf_idx (i32.add (local.get $start_loop) (i32.sub (local.get $idx) (i32.sub (local.get $end_loop) (i32.const 32)))))
    (local.set $xf_alpha (f32.div (f32.convert_i32_s (i32.sub (local.get $idx) (i32.sub (local.get $end_loop) (i32.const 32)))) (f32.const 32.0)))
    (if (f32.gt (local.get $xf_alpha) (f32.const 1.0)) (then (local.set $xf_alpha (f32.const 1.0))))
    (if (f32.lt (local.get $xf_alpha) (f32.const 0.0)) (then (local.set $xf_alpha (f32.const 0.0))))
    (local.set $wrap_v (f32.mul (f32.convert_i32_s (i32.load16_s $m0 (i64.add (local.get $pcm_ptr) (i64.shl (i64.extend_i32_s (local.get $xf_idx)) (i64.const 1))))) (f32.const 3.0517578125e-5)))

    (f32.add
      (f32.mul (local.get $main_v) (f32.sub (f32.const 1.0) (local.get $xf_alpha)))
      (f32.mul (local.get $wrap_v) (local.get $xf_alpha)))
  )
)
