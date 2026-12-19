(module
  ;; ==========================================================================
  ;; Wasm 3.0 Typed Function Reference for Tail-Call Streaming Phase Handlers
  ;; Signature: (chunk_ptr, chunk_end, bitbuf_i64, nbits) -> status (0=need_more, 1=done)
  ;; ==========================================================================
  (type $phase_fn (func (param i32 i32 i64 i32) (result i32)))

  ;; Linear memory: 2 pages (128 KiB)
  ;;   0x0000 .. 0x3FFF : g_orig (4096 x i16 = 8192 B)
  ;;   0x4000 .. 0x7FFF : g_dec  (4096 x i16 = 8192 B)
  ;;   0x8000 .. 0xFFFF : g_stream (encoded Golomb-Rice bitstream, up to 32 KiB)
  (memory 2)

  ;; Typed function reference table of the 5 decoder continuation phases
  (table $phases 5 (ref null $phase_fn))
  (elem (table $phases) (i32.const 0) (ref null $phase_fn)
    (ref.func $phase_hdr)
    (ref.func $phase_unary)
    (ref.func $phase_escape)
    (ref.func $phase_rem)
    (ref.func $phase_emit)
  )

  ;; Layout constants
  (global $ORIG_BASE   i32 (i32.const 0))
  (global $DEC_BASE    i32 (i32.const 16384))
  (global $STREAM_BASE i32 (i32.const 32768))
  (global $TOTAL_SAMPS i32 (i32.const 4096))
  (global $SUB_LEN     i32 (i32.const 128))

  ;; Streaming decoder state (persisted across chunk suspensions, reset per round)
  (global $resume_fn    (mut (ref $phase_fn)) (ref.func $phase_hdr))
  (global $saved_bitbuf (mut i64) (i64.const 0))
  (global $saved_nbits  (mut i32) (i32.const 0))
  (global $cur_k        (mut i32) (i32.const 0))
  (global $cur_q        (mut i32) (i32.const 0))
  (global $cur_u        (mut i32) (i32.const 0))
  (global $sub_rem      (mut i32) (i32.const 0))
  (global $dec_idx      (mut i32) (i32.const 0))
  (global $sub_pos      (mut i32) (i32.const 0))
  (global $prev1        (mut i32) (i32.const 0))
  (global $prev2        (mut i32) (i32.const 0))
  (global $dec_hash     (mut i32) (i32.const -2128831035))
  (global $suspends     (mut i32) (i32.const 0))

  ;; Encoder bitstream state
  (global $enc_ptr    (mut i32) (i32.const 0))
  (global $enc_bitbuf (mut i64) (i64.const 0))
  (global $enc_nbits  (mut i32) (i32.const 0))

  ;; ==========================================================================
  ;; Encoder Helpers (LSB-first bit packing)
  ;; ==========================================================================
  (func $enc_put_bits (param $val i64) (param $n i32)
    (local $buf i64)
    (local $nb i32)
    (local $p i32)

    (local.set $buf (i64.or (global.get $enc_bitbuf) (i64.shl (local.get $val) (i64.extend_i32_u (global.get $enc_nbits)))))
    (local.set $nb (i32.add (global.get $enc_nbits) (local.get $n)))
    (local.set $p (global.get $enc_ptr))

    (block $done
      (loop $flush
        (br_if $done (i32.lt_u (local.get $nb) (i32.const 8)))
        (i32.store8 (local.get $p) (i32.wrap_i64 (local.get $buf)))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (local.set $buf (i64.shr_u (local.get $buf) (i64.const 8)))
        (local.set $nb (i32.sub (local.get $nb) (i32.const 8)))
        (br $flush)
      )
    )
    (global.set $enc_bitbuf (local.get $buf))
    (global.set $enc_nbits (local.get $nb))
    (global.set $enc_ptr (local.get $p))
  )

  (func $enc_flush
    (if (global.get $enc_nbits)
      (then
        (i32.store8 (global.get $enc_ptr) (i32.wrap_i64 (global.get $enc_bitbuf)))
        (global.set $enc_ptr (i32.add (global.get $enc_ptr) (i32.const 1)))
        (global.set $enc_bitbuf (i64.const 0))
        (global.set $enc_nbits (i32.const 0))
      )
    )
  )

  ;; Generate realistic correlated 16-bit sensor/audio waveforms across 32 subframes
  (func $generate_signal (param $seed i32)
    (local $sub i32)
    (local $i i32)
    (local $idx i32)
    (local $mode i32)
    (local $v i32)
    (local $vel i32)
    (local $rng i32)

    (local.set $rng (i32.xor (local.get $seed) (i32.const 0x6D2B79F5)))
    (local.set $sub (i32.const 0))
    (block $subs_done
      (loop $sub_lp
        (br_if $subs_done (i32.ge_u (local.get $sub) (i32.const 32)))
        (local.set $mode (i32.and (i32.add (local.get $sub) (local.get $seed)) (i32.const 3)))
        (local.set $v (i32.mul (i32.sub (i32.and (local.get $rng) (i32.const 31)) (i32.const 16)) (i32.const 4)))
        (local.set $vel (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 5)) (i32.const 7)) (i32.const 3)))

        (local.set $i (i32.const 0))
        (block $s_done
          (loop $s_lp
            (br_if $s_done (i32.ge_u (local.get $i) (global.get $SUB_LEN)))
            ;; Deterministic xorshift32 noise
            (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
            (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
            (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))

            (if (i32.eqz (local.get $mode))
              (then
                ;; Mode 0: Quiet nearly-constant baseline (k=0..1)
                (local.set $v (i32.add (local.get $v) (i32.sub (i32.and (local.get $rng) (i32.const 1)) (i32.const 0))))
              )
              (else
                (if (i32.eq (local.get $mode) (i32.const 1))
                  (then
                    ;; Mode 1: Smooth ramp + tiny jitter (2nd-order predictor nails it, k=1..2)
                    (local.set $v
                      (i32.add
                        (i32.add (local.get $v) (local.get $vel))
                        (i32.sub (i32.and (local.get $rng) (i32.const 3)) (i32.const 1))
                      )
                    )
                  )
                  (else
                    (if (i32.eq (local.get $mode) (i32.const 2))
                      (then
                        ;; Mode 2: Moderate oscillation + occasional impulse spike (triggers escape coding!)
                        (local.set $v
                          (i32.add
                            (local.get $v)
                            (i32.sub (i32.and (local.get $rng) (i32.const 15)) (i32.const 8))
                          )
                        )
                        (if (i32.eq (i32.and (local.get $i) (i32.const 31)) (i32.const 17))
                          (then (local.set $v (i32.add (local.get $v) (i32.const 420))))
                        )
                      )
                      (else
                        ;; Mode 3: Higher-variance sensor telemetry (k=4..6)
                        (local.set $v
                          (i32.add
                            (i32.add (local.get $v) (local.get $vel))
                            (i32.sub (i32.and (local.get $rng) (i32.const 63)) (i32.const 32))
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            ;; Clamp v into signed 16-bit safe range [-16000..16000]
            (if (i32.gt_s (local.get $v) (i32.const 16000)) (then (local.set $v (i32.const 16000))))
            (if (i32.lt_s (local.get $v) (i32.const -16000)) (then (local.set $v (i32.const -16000))))

            (local.set $idx (i32.add (i32.mul (local.get $sub) (global.get $SUB_LEN)) (local.get $i)))
            (i32.store16 (i32.add (global.get $ORIG_BASE) (i32.shl (local.get $idx) (i32.const 1))) (local.get $v))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $s_lp)
          )
        )
        (local.set $sub (i32.add (local.get $sub) (i32.const 1)))
        (br $sub_lp)
      )
    )
  )

  ;; Encode all 32 subframes with adaptive Rice parameter k + 2nd-order predictor
  ;; Returns total encoded byte length
  (func $encode_all (result i32)
    (local $sub i32)
    (local $i i32)
    (local $base_idx i32)
    (local $p1 i32)
    (local $p2 i32)
    (local $x i32)
    (local $pred i32)
    (local $r i32)
    (local $u i32)
    (local $sum_u i32)
    (local $mean_u i32)
    (local $k i32)
    (local $q i32)
    (local $rem i32)

    (global.set $enc_ptr (global.get $STREAM_BASE))
    (global.set $enc_bitbuf (i64.const 0))
    (global.set $enc_nbits (i32.const 0))

    (local.set $sub (i32.const 0))
    (block $subs_done
      (loop $sub_lp
        (br_if $subs_done (i32.ge_u (local.get $sub) (i32.const 32)))
        (local.set $base_idx (i32.mul (local.get $sub) (global.get $SUB_LEN)))

        ;; Pass 1: estimate optimal Rice parameter k from mean ZigZag residual
        (local.set $sum_u (i32.const 0))
        (local.set $p1 (i32.const 0))
        (local.set $p2 (i32.const 0))
        (local.set $i (i32.const 0))
        (block $est_done
          (loop $est_lp
            (br_if $est_done (i32.ge_u (local.get $i) (global.get $SUB_LEN)))
            (local.set $x
              (i32.load16_s (i32.add (global.get $ORIG_BASE) (i32.shl (i32.add (local.get $base_idx) (local.get $i)) (i32.const 1)))))
            (if (i32.eqz (local.get $i))
              (then (local.set $pred (i32.const 0)))
              (else
                (if (i32.eq (local.get $i) (i32.const 1))
                  (then (local.set $pred (local.get $p1)))
                  (else (local.set $pred (i32.sub (i32.shl (local.get $p1) (i32.const 1)) (local.get $p2))))
                )
              )
            )
            (local.set $r (i32.sub (local.get $x) (local.get $pred)))
            (local.set $u (i32.xor (i32.shl (local.get $r) (i32.const 1)) (i32.shr_s (local.get $r) (i32.const 31))))
            (local.set $sum_u (i32.add (local.get $sum_u) (local.get $u)))
            (local.set $p2 (local.get $p1))
            (local.set $p1 (local.get $x))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $est_lp)
          )
        )

        (local.set $mean_u (i32.shr_u (local.get $sum_u) (i32.const 7))) ;; / 128
        (if (i32.le_u (local.get $mean_u) (i32.const 1))
          (then (local.set $k (i32.const 0)))
          (else
            (local.set $k (i32.sub (i32.const 31) (i32.clz (local.get $mean_u))))
            (if (i32.gt_u (local.get $k) (i32.const 10)) (then (local.set $k (i32.const 10))))
          )
        )

        ;; Emit 16-bit subframe header: [k:4][count:12]
        (call $enc_put_bits
          (i64.extend_i32_u (i32.or (local.get $k) (i32.shl (global.get $SUB_LEN) (i32.const 4))))
          (i32.const 16)
        )

        ;; Pass 2: encode all 128 residuals in subframe
        (local.set $p1 (i32.const 0))
        (local.set $p2 (i32.const 0))
        (local.set $i (i32.const 0))
        (block $enc_done
          (loop $enc_lp
            (br_if $enc_done (i32.ge_u (local.get $i) (global.get $SUB_LEN)))
            (local.set $x
              (i32.load16_s (i32.add (global.get $ORIG_BASE) (i32.shl (i32.add (local.get $base_idx) (local.get $i)) (i32.const 1)))))
            (if (i32.eqz (local.get $i))
              (then (local.set $pred (i32.const 0)))
              (else
                (if (i32.eq (local.get $i) (i32.const 1))
                  (then (local.set $pred (local.get $p1)))
                  (else (local.set $pred (i32.sub (i32.shl (local.get $p1) (i32.const 1)) (local.get $p2))))
                )
              )
            )
            (local.set $r (i32.sub (local.get $x) (local.get $pred)))
            (local.set $u (i32.xor (i32.shl (local.get $r) (i32.const 1)) (i32.shr_s (local.get $r) (i32.const 31))))
            (local.set $q (i32.shr_u (local.get $u) (local.get $k)))

            (if (i32.ge_u (local.get $q) (i32.const 24))
              (then
                ;; Escape code: 24 ones + 0 bit (25 bits = 0x00FFFFFF) + 20-bit raw u
                (call $enc_put_bits (i64.const 0x00FFFFFF) (i32.const 25))
                (call $enc_put_bits (i64.extend_i32_u (i32.and (local.get $u) (i32.const 0xFFFFF))) (i32.const 20))
              )
              (else
                ;; Standard Golomb-Rice: q ones + 0 bit, then k remainder bits
                (call $enc_put_bits
                  (i64.sub (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $q))) (i64.const 1))
                  (i32.add (local.get $q) (i32.const 1))
                )
                (if (local.get $k)
                  (then
                    (local.set $rem (i32.and (local.get $u) (i32.sub (i32.shl (i32.const 1) (local.get $k)) (i32.const 1))))
                    (call $enc_put_bits (i64.extend_i32_u (local.get $rem)) (local.get $k))
                  )
                )
              )
            )

            (local.set $p2 (local.get $p1))
            (local.set $p1 (local.get $x))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $enc_lp)
          )
        )

        (local.set $sub (i32.add (local.get $sub) (i32.const 1)))
        (br $sub_lp)
      )
    )
    (call $enc_flush)
    (i32.sub (global.get $enc_ptr) (global.get $STREAM_BASE))
  )

  ;; ==========================================================================
  ;; Streaming Tail-Call Bit-State Machine (5 Typed Phase Continuation Handlers)
  ;; ==========================================================================

  ;; Phase 0: Read 16-bit subframe header [k:4][count:12]
  (func $phase_hdr (type $phase_fn)
    (param $ptr i32) (param $end i32) (param $buf i64) (param $nb i32) (result i32)
    (local $hdr i32)
    (local $next (ref null $phase_fn))

    (block $enough
      (loop $fill
        (br_if $enough (i32.ge_u (local.get $nb) (i32.const 16)))
        (if (i32.ge_u (local.get $ptr) (local.get $end))
          (then
            ;; Suspend across chunk boundary!
            (global.set $resume_fn (ref.func $phase_hdr))
            (global.set $saved_bitbuf (local.get $buf))
            (global.set $saved_nbits (local.get $nb))
            (global.set $suspends (i32.add (global.get $suspends) (i32.const 1)))
            (return (i32.const 0))
          )
        )
        (local.set $buf
          (i64.or (local.get $buf)
            (i64.shl (i64.load8_u (local.get $ptr)) (i64.extend_i32_u (local.get $nb)))))
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
        (local.set $nb (i32.add (local.get $nb) (i32.const 8)))
        (br $fill)
      )
    )

    (local.set $hdr (i32.and (i32.wrap_i64 (local.get $buf)) (i32.const 0xFFFF)))
    (local.set $buf (i64.shr_u (local.get $buf) (i64.const 16)))
    (local.set $nb (i32.sub (local.get $nb) (i32.const 16)))

    (global.set $cur_k (i32.and (local.get $hdr) (i32.const 15)))
    (global.set $sub_rem (i32.shr_u (local.get $hdr) (i32.const 4)))
    (global.set $sub_pos (i32.const 0))
    (global.set $prev1 (i32.const 0))
    (global.set $prev2 (i32.const 0))
    (global.set $cur_q (i32.const 0))

    ;; Tail-call Phase 1 ($phase_unary) via typed function table + return_call_ref!
    (local.set $next (table.get $phases (i32.const 1)))
    (return_call_ref $phase_fn
      (local.get $ptr) (local.get $end) (local.get $buf) (local.get $nb)
      (ref.as_non_null (local.get $next))
    )
  )

  ;; Phase 1: Decode unary quotient (count consecutive 1-bits until 0-bit)
  (func $phase_unary (type $phase_fn)
    (param $ptr i32) (param $end i32) (param $buf i64) (param $nb i32) (result i32)
    (local $q i32)
    (local $bit i32)
    (local $next (ref null $phase_fn))

    (local.set $q (global.get $cur_q))

    (block $got_zero
      (loop $lp
        (if (i32.eqz (local.get $nb))
          (then
            (if (i32.ge_u (local.get $ptr) (local.get $end))
              (then
                ;; Suspend mid-unary across chunk boundary!
                (global.set $cur_q (local.get $q))
                (global.set $resume_fn (ref.func $phase_unary))
                (global.set $saved_bitbuf (local.get $buf))
                (global.set $saved_nbits (i32.const 0))
                (global.set $suspends (i32.add (global.get $suspends) (i32.const 1)))
                (return (i32.const 0))
              )
            )
            (local.set $buf (i64.load8_u (local.get $ptr)))
            (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
            (local.set $nb (i32.const 8))
          )
        )
        (local.set $bit (i32.and (i32.wrap_i64 (local.get $buf)) (i32.const 1)))
        (local.set $buf (i64.shr_u (local.get $buf) (i64.const 1)))
        (local.set $nb (i32.sub (local.get $nb) (i32.const 1)))
        (br_if $got_zero (i32.eqz (local.get $bit)))
        (local.set $q (i32.add (local.get $q) (i32.const 1)))
        (br $lp)
      )
    )

    (global.set $cur_q (local.get $q))

    ;; Escape sentinel q == 24 -> tail-call Phase 2 ($phase_escape) via return_call_ref
    (if (i32.ge_u (local.get $q) (i32.const 24))
      (then
        (local.set $next (table.get $phases (i32.const 2)))
        (return_call_ref $phase_fn
          (local.get $ptr) (local.get $end) (local.get $buf) (local.get $nb)
          (ref.as_non_null (local.get $next))
        )
      )
    )

    ;; k == 0 -> skip remainder phase and return_call $phase_emit directly!
    (if (i32.eqz (global.get $cur_k))
      (then
        (global.set $cur_u (local.get $q))
        (return_call $phase_emit (local.get $ptr) (local.get $end) (local.get $buf) (local.get $nb))
      )
    )

    ;; Otherwise tail-call Phase 3 ($phase_rem) via typed table + return_call_ref
    (local.set $next (table.get $phases (i32.const 3)))
    (return_call_ref $phase_fn
      (local.get $ptr) (local.get $end) (local.get $buf) (local.get $nb)
      (ref.as_non_null (local.get $next))
    )
  )

  ;; Phase 2: Read 20-bit escaped residual value
  (func $phase_escape (type $phase_fn)
    (param $ptr i32) (param $end i32) (param $buf i64) (param $nb i32) (result i32)
    (block $enough
      (loop $fill
        (br_if $enough (i32.ge_u (local.get $nb) (i32.const 20)))
        (if (i32.ge_u (local.get $ptr) (local.get $end))
          (then
            (global.set $resume_fn (ref.func $phase_escape))
            (global.set $saved_bitbuf (local.get $buf))
            (global.set $saved_nbits (local.get $nb))
            (global.set $suspends (i32.add (global.get $suspends) (i32.const 1)))
            (return (i32.const 0))
          )
        )
        (local.set $buf
          (i64.or (local.get $buf)
            (i64.shl (i64.load8_u (local.get $ptr)) (i64.extend_i32_u (local.get $nb)))))
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
        (local.set $nb (i32.add (local.get $nb) (i32.const 8)))
        (br $fill)
      )
    )
    (global.set $cur_u (i32.and (i32.wrap_i64 (local.get $buf)) (i32.const 0xFFFFF)))
    (local.set $buf (i64.shr_u (local.get $buf) (i64.const 20)))
    (local.set $nb (i32.sub (local.get $nb) (i32.const 20)))

    (return_call $phase_emit (local.get $ptr) (local.get $end) (local.get $buf) (local.get $nb))
  )

  ;; Phase 3: Read k-bit binary remainder and combine u = (q << k) | rem
  (func $phase_rem (type $phase_fn)
    (param $ptr i32) (param $end i32) (param $buf i64) (param $nb i32) (result i32)
    (local $k i32)
    (local $rem i32)
    (local $next (ref null $phase_fn))

    (local.set $k (global.get $cur_k))
    (block $enough
      (loop $fill
        (br_if $enough (i32.ge_u (local.get $nb) (local.get $k)))
        (if (i32.ge_u (local.get $ptr) (local.get $end))
          (then
            (global.set $resume_fn (ref.func $phase_rem))
            (global.set $saved_bitbuf (local.get $buf))
            (global.set $saved_nbits (local.get $nb))
            (global.set $suspends (i32.add (global.get $suspends) (i32.const 1)))
            (return (i32.const 0))
          )
        )
        (local.set $buf
          (i64.or (local.get $buf)
            (i64.shl (i64.load8_u (local.get $ptr)) (i64.extend_i32_u (local.get $nb)))))
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
        (local.set $nb (i32.add (local.get $nb) (i32.const 8)))
        (br $fill)
      )
    )

    (local.set $rem
      (i32.and (i32.wrap_i64 (local.get $buf))
        (i32.sub (i32.shl (i32.const 1) (local.get $k)) (i32.const 1))))
    (local.set $buf (i64.shr_u (local.get $buf) (i64.extend_i32_u (local.get $k))))
    (local.set $nb (i32.sub (local.get $nb) (local.get $k)))

    (global.set $cur_u (i32.or (i32.shl (global.get $cur_q) (local.get $k)) (local.get $rem)))

    (local.set $next (table.get $phases (i32.const 4)))
    (return_call_ref $phase_fn
      (local.get $ptr) (local.get $end) (local.get $buf) (local.get $nb)
      (ref.as_non_null (local.get $next))
    )
  )

  ;; Phase 4: Un-ZigZag, apply 2nd-order linear predictor, emit sample, tail-loop!
  (func $phase_emit (type $phase_fn)
    (param $ptr i32) (param $end i32) (param $buf i64) (param $nb i32) (result i32)
    (local $u i32)
    (local $r i32)
    (local $sp i32)
    (local $pred i32)
    (local $x i32)
    (local $di i32)
    (local $next (ref null $phase_fn))

    (local.set $u (global.get $cur_u))
    (local.set $r (i32.xor (i32.shr_u (local.get $u) (i32.const 1)) (i32.sub (i32.const 0) (i32.and (local.get $u) (i32.const 1)))))

    (local.set $sp (global.get $sub_pos))
    (if (i32.eqz (local.get $sp))
      (then (local.set $pred (i32.const 0)))
      (else
        (if (i32.eq (local.get $sp) (i32.const 1))
          (then (local.set $pred (global.get $prev1)))
          (else (local.set $pred (i32.sub (i32.shl (global.get $prev1) (i32.const 1)) (global.get $prev2))))
        )
      )
    )

    (local.set $x (i32.add (local.get $pred) (local.get $r)))
    (local.set $di (global.get $dec_idx))
    (i32.store16 (i32.add (global.get $DEC_BASE) (i32.shl (local.get $di) (i32.const 1))) (local.get $x))

    (global.set $dec_hash
      (i32.mul (i32.xor (global.get $dec_hash) (i32.and (local.get $x) (i32.const 0xFFFF))) (i32.const 16777619)))

    (global.set $prev2 (global.get $prev1))
    (global.set $prev1 (local.get $x))
    (global.set $sub_pos (i32.add (local.get $sp) (i32.const 1)))
    (global.set $dec_idx (i32.add (local.get $di) (i32.const 1)))
    (global.set $sub_rem (i32.sub (global.get $sub_rem) (i32.const 1)))

    ;; Continue subframe via direct return_call $phase_unary
    (if (global.get $sub_rem)
      (then
        (global.set $cur_q (i32.const 0))
        (return_call $phase_unary (local.get $ptr) (local.get $end) (local.get $buf) (local.get $nb))
      )
    )

    ;; More subframes remaining -> tail-call Phase 0 ($phase_hdr) via typed table
    (if (i32.lt_u (global.get $dec_idx) (global.get $TOTAL_SAMPS))
      (then
        (local.set $next (table.get $phases (i32.const 0)))
        (return_call_ref $phase_fn
          (local.get $ptr) (local.get $end) (local.get $buf) (local.get $nb)
          (ref.as_non_null (local.get $next))
        )
      )
    )

    ;; All 4096 samples decoded!
    (global.set $saved_bitbuf (local.get $buf))
    (global.set $saved_nbits (local.get $nb))
    (i32.const 1)
  )

  ;; Stream encoded buffer in prime-sized uneven chunks (3,5,7,11,13,17,19,23) into tail-call decoder
  (func $decode_chunked (param $stream_len i32) (param $sched_seed i32) (result i32)
    (local $pos i32)
    (local $step_idx i32)
    (local $chunk_sz i32)
    (local $end i32)
    (local $done i32)

    ;; Reset decoder continuation state
    (global.set $resume_fn (ref.func $phase_hdr))
    (global.set $saved_bitbuf (i64.const 0))
    (global.set $saved_nbits (i32.const 0))
    (global.set $cur_k (i32.const 0))
    (global.set $cur_q (i32.const 0))
    (global.set $cur_u (i32.const 0))
    (global.set $sub_rem (i32.const 0))
    (global.set $dec_idx (i32.const 0))
    (global.set $sub_pos (i32.const 0))
    (global.set $prev1 (i32.const 0))
    (global.set $prev2 (i32.const 0))
    (global.set $dec_hash (i32.const -2128831035))

    (local.set $pos (i32.const 0))
    (local.set $step_idx (local.get $sched_seed))
    (local.set $done (i32.const 0))

    (block $exit
      (loop $feed
        (br_if $exit (local.get $done))
        (br_if $exit (i32.ge_u (local.get $pos) (local.get $stream_len)))

        ;; Prime-ish uneven chunk sizes: 3, 5, 7, 11, 13, 17, 19, 23
        (local.set $chunk_sz (i32.add (i32.const 3) (i32.mul (i32.and (local.get $step_idx) (i32.const 7)) (i32.const 3))))
        (local.set $end (i32.add (local.get $pos) (local.get $chunk_sz)))
        (if (i32.gt_u (local.get $end) (local.get $stream_len))
          (then (local.set $end (local.get $stream_len)))
        )

        ;; Resume exact saved phase continuation via typed call_ref!
        (local.set $done
          (call_ref $phase_fn
            (i32.add (global.get $STREAM_BASE) (local.get $pos))
            (i32.add (global.get $STREAM_BASE) (local.get $end))
            (global.get $saved_bitbuf)
            (global.get $saved_nbits)
            (global.get $resume_fn)
          )
        )

        (local.set $pos (local.get $end))
        (local.set $step_idx (i32.add (local.get $step_idx) (i32.const 1)))
        (br $feed)
      )
    )
    (local.get $done)
  )

  ;; Verify 100% lossless roundtrip reconstruction
  (func $verify_roundtrip (result i32)
    (local $i i32)
    (local $o i32)
    (local $d i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (global.get $TOTAL_SAMPS)))
        (local.set $o (i32.load16_s (i32.add (global.get $ORIG_BASE) (i32.shl (local.get $i) (i32.const 1)))))
        (local.set $d (i32.load16_s (i32.add (global.get $DEC_BASE) (i32.shl (local.get $i) (i32.const 1)))))
        (if (i32.ne (local.get $o) (local.get $d))
          (then (return (i32.const 0)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.const 1)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure & Idempotent)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $round i32)
    (local $acc i32)
    (local $slen i32)
    (local $ok i32)

    (global.set $suspends (i32.const 0))
    (local.set $acc (i32.const -2128831035))
    (local.set $round (i32.const 0))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $round) (i32.const 24)))

        (call $generate_signal (i32.add (i32.mul (local.get $round) (i32.const 131)) (i32.const 7)))
        (local.set $slen (call $encode_all))

        ;; Confirm genuine compression (< 8192 raw bytes)
        (if (i32.ge_u (local.get $slen) (i32.const 8192))
          (then (return (i32.const 0xDEAD0001)))
        )

        ;; Decode across uneven streaming chunks using tail-call continuations
        (local.set $ok (call $decode_chunked (local.get $slen) (local.get $round)))
        (if (i32.eqz (local.get $ok))
          (then (return (i32.const 0xDEAD0002)))
        )
        (if (i32.eqz (call $verify_roundtrip))
          (then (return (i32.const 0xDEAD0003)))
        )

        (local.set $acc (i32.mul (i32.xor (local.get $acc) (global.get $dec_hash)) (i32.const 16777619)))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $slen)) (i32.const 16777619)))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $lp)
      )
    )

    ;; Fold chunk-boundary suspension count into final checksum
    (i32.mul (i32.xor (local.get $acc) (global.get $suspends)) (i32.const 16777619))
  )
)
