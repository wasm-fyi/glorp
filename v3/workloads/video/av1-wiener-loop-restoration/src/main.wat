(module
  ;; ==========================================================================
  ;; glorp v3: av1-wiener-loop-restoration
  ;; AV1 7x7 Separable Symmetric Wiener Loop Restoration Engine (Section 7.17)
  ;; with 3x3 Symmetric Autocorrelation Tap Solver, Spec Tap-Range Guards,
  ;; and Rate-Distortion SSE Verification — 100% on the Wasm 3.0 GC Heap!
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - gc (recursive struct/array type hierarchy, subtyping $ru_base ->
  ;;       $wiener_ru, ref.cast, GC-heap 70x70/64x64 pixel & i16 FIR buffers)
  ;;   - exceptions (tag, try_table, throw with GC-heap fault payloads):
  ;;       $tap_range_violation, $singular_autocorr, $sse_regression
  ;;   - typed-function-references ((ref $restore_fn) + call_ref dispatch)
  ;;   - multi-value (i32, i32, i32) solved symmetric filter tap returns
  ;;   - extended-const (AV1 restoration geometry & rounding constants)
  ;; ==========================================================================

  (rec
    ;; GC heap pixel & filter arrays (zero linear memory needed!)
    (type $u8_buf  (array (mut i8)))    ;; 70x70 padded RU (4900 B) or 64x64 dst (4096 B)
    (type $i16_buf (array (mut i16)))   ;; 70x64 intermediate horizontal FIR buffer (4480 i16s)
    (type $i64_mat (array (mut i64)))   ;; 3x3 symmetric H + 3-vec M scratch

    ;; 4-tap symmetric Wiener filter [t0, t1, t2, t3, t2, t1, t0], sum = 128
    (type $wiener_taps (struct
      (field $t0 (mut i32))
      (field $t1 (mut i32))
      (field $t2 (mut i32))
      (field $t3 (mut i32))
    ))

    ;; Polymorphic Restoration Unit hierarchy (GC subtyping)
    (type $ru_base (sub (struct
      (field $id i32)
      (field $mode (mut i32))           ;; 0 = RESTORE_NONE, 1 = RESTORE_WIENER
      (field $src (ref $u8_buf))        ;; clean 70x70 reference texture
      (field $dgd (ref $u8_buf))        ;; quantized/degraded 70x70 block
      (field $dst (ref $u8_buf))        ;; restored 64x64 output block
      (field $sse_before (mut i64))
      (field $sse_after (mut i64))
    )))

    (type $wiener_ru (sub final $ru_base (struct
      (field $id i32)
      (field $mode (mut i32))
      (field $src (ref $u8_buf))
      (field $dgd (ref $u8_buf))
      (field $dst (ref $u8_buf))
      (field $sse_before (mut i64))
      (field $sse_after (mut i64))
      (field $h_filt (ref $wiener_taps))
      (field $v_filt (ref $wiener_taps))
    )))

    ;; Structured GC-heap exception payloads
    (type $tap_fault (struct
      (field $ru_id i32)
      (field $axis i32)                 ;; 0 = horizontal, 1 = vertical
      (field $tap_idx i32)              ;; 0, 1, 2, or 3 (center)
      (field $bad_val i32)
    ))

    (type $rd_fault (struct
      (field $ru_id i32)
      (field $sse_before i64)
      (field $sse_after i64)
    ))

    ;; Typed function reference for restoration filter dispatch (call_ref)
    (type $restore_fn (func (param (ref $ru_base)) (param (ref $i16_buf))))
  )

  ;; Typed Wasm 3.0 exception tags
  (tag $tap_range_violation (param (ref $tap_fault)))
  (tag $singular_autocorr   (param i32 i64))
  (tag $sse_regression      (param (ref $rd_fault)))

  ;; Declare function references for call_ref
  (elem declare func $apply_wiener_7x7 $apply_identity_copy)

  ;; Extended-const AV1 loop restoration geometry & precision constants
  (global $RU_DIM         i32 (i32.const 64))
  (global $RU_PAD         i32 (i32.const 3))
  (global $PAD_DIM        i32 (i32.add (i32.const 64) (i32.mul (i32.const 2) (i32.const 3)))) ;; 70
  (global $PAD_PIXELS     i32 (i32.mul (i32.const 70) (i32.const 70)))                        ;; 4900
  (global $RU_PIXELS      i32 (i32.mul (i32.const 64) (i32.const 64)))                        ;; 4096
  (global $INTER_ELEMS    i32 (i32.mul (i32.const 70) (i32.const 64)))                        ;; 4480
  (global $NUM_RUS        i32 (i32.mul (i32.const 4) (i32.const 4)))                          ;; 16 RUs (256x256 frame)
  (global $NUM_FRAMES     i32 (i32.const 4))

  (global $WIENER_FILT_SUM i32 (i32.const 128))   ;; 2^7
  (global $ROUND0_OFFSET   i32 (i32.const 4))     ;; 1 << (3 - 1)
  (global $ROUND1_OFFSET   i32 (i32.const 1024))  ;; 1 << (11 - 1)

  (global $FNV_OFFSET     i64 (i64.add (i64.mul (i64.const 6348085134832494918) (i64.const 2)) (i64.const 1)))
  (global $FNV_PRIME      i64 (i64.add (i64.mul (i64.const 1099511628) (i64.const 1000)) (i64.const 211)))

  ;; Telemetry counters (reset at start of benchmark() for strict idempotence)
  (global $tap_faults     (mut i32) (i32.const 0))
  (global $singular_cnt   (mut i32) (i32.const 0))
  (global $rd_rejects     (mut i32) (i32.const 0))
  (global $total_sse_gain (mut i64) (i64.const 0))

  ;; ==========================================================================
  ;; Utilities: clamp, abs64, FNV-1a mix
  ;; ==========================================================================
  (func $clamp (param $v i32) (param $lo i32) (param $hi i32) (result i32)
    (if (result i32) (i32.lt_s (local.get $v) (local.get $lo))
      (then (local.get $lo))
      (else
        (if (result i32) (i32.gt_s (local.get $v) (local.get $hi))
          (then (local.get $hi))
          (else (local.get $v))
        )
      )
    )
  )

  (func $i64_abs (param $v i64) (result i64)
    (if (result i64) (i64.lt_s (local.get $v) (i64.const 0))
      (then (i64.sub (i64.const 0) (local.get $v)))
      (else (local.get $v))
    )
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (global.get $FNV_PRIME))
  )

  ;; ==========================================================================
  ;; Synthesize Clean Source 70x70 Texture & Quantized/Blurred Degraded 70x70 RU
  ;; Covers sharp natural edges, high-frequency cloth/foliage texture, flat sky
  ;; (ru_id == 7 -> singular autocorr), and impulsive noise (ru_id == 14 -> RD reject).
  ;; ==========================================================================
  (func $synthesize_ru_pair (param $ru (ref $wiener_ru)) (param $frame i32)
    (local $id i32)
    (local $src (ref $u8_buf))
    (local $dgd (ref $u8_buf))
    (local $y i32) (local $x i32)
    (local $idx i32)
    (local $val i32)
    (local $gx i32) (local $gy i32)
    (local $blur i32)
    (local $noise i32)
    (local $is_flat i32)
    (local $is_noisy i32)
    (local $qstep i32)

    (local.set $id (struct.get $wiener_ru $id (local.get $ru)))
    (local.set $src (struct.get $wiener_ru $src (local.get $ru)))
    (local.set $dgd (struct.get $wiener_ru $dgd (local.get $ru)))
    (local.set $is_flat (i32.eq (local.get $id) (i32.const 7)))
    (local.set $is_noisy (i32.eq (local.get $id) (i32.const 14)))
    (local.set $qstep (i32.add (i32.const 8) (i32.mul (local.get $frame) (i32.const 4))))

    ;; Pass 1: Synthesize clean 70x70 high-frequency reference texture in $src
    (local.set $y (i32.const 0))
    (block $sy_done
      (loop $sy_lp
        (br_if $sy_done (i32.ge_u (local.get $y) (i32.const 70)))
        (local.set $x (i32.const 0))
        (block $sx_done
          (loop $sx_lp
            (br_if $sx_done (i32.ge_u (local.get $x) (i32.const 70)))
            (local.set $idx (i32.add (i32.mul (local.get $y) (i32.const 70)) (local.get $x)))

            (if (local.get $is_flat)
              (then
                ;; Perfectly uniform sky RU (triggers $singular_autocorr!)
                (local.set $val (i32.add (i32.const 148) (local.get $frame)))
              )
              (else
                (local.set $gx (i32.add (local.get $x) (i32.mul (i32.and (local.get $id) (i32.const 3)) (i32.const 17))))
                (local.set $gy (i32.add (local.get $y) (i32.mul (i32.shr_u (local.get $id) (i32.const 2)) (i32.const 19))))

                ;; Smooth base + sharp diagonal ridges + fine 2-pel fabric detail
                (local.set $val (i32.add (i32.const 96)
                  (i32.shr_u (i32.add (local.get $gx) (local.get $gy)) (i32.const 1))))

                ;; Sharp oriented ridges
                (if (i32.lt_u (i32.and (i32.add (i32.mul (local.get $gx) (i32.const 3)) (i32.mul (local.get $gy) (i32.const 2))) (i32.const 15)) (i32.const 7))
                  (then (local.set $val (i32.add (local.get $val) (i32.const 44))))
                  (else (local.set $val (i32.sub (local.get $val) (i32.const 30))))
                )

                ;; Fine high-frequency 4x4 micro-texture (lost under low-pass/quantization)
                (if (i32.and (i32.xor (i32.shr_u (local.get $gx) (i32.const 1)) (i32.shr_u (local.get $gy) (i32.const 1))) (i32.const 1))
                  (then (local.set $val (i32.add (local.get $val) (i32.const 22))))
                  (else (local.set $val (i32.sub (local.get $val) (i32.const 22))))
                )

                ;; Fine detail modulation per frame & RU
                (local.set $val (i32.add (local.get $val)
                  (i32.sub
                    (i32.and (i32.mul (i32.xor (local.get $gx) (i32.add (local.get $gy) (local.get $frame))) (i32.const 37)) (i32.const 15))
                    (i32.const 7)
                  )
                ))
                (local.set $val (call $clamp (local.get $val) (i32.const 16) (i32.const 240)))
              )
            )
            (array.set $u8_buf (local.get $src) (local.get $idx) (local.get $val))
            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (br $sx_lp)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $sy_lp)
      )
    )

    ;; Pass 2: Simulate AV1 quantization + deblocking low-pass blur in $dgd
    (local.set $y (i32.const 0))
    (block $dy_done
      (loop $dy_lp
        (br_if $dy_done (i32.ge_u (local.get $y) (i32.const 70)))
        (local.set $x (i32.const 0))
        (block $dx_done
          (loop $dx_lp
            (br_if $dx_done (i32.ge_u (local.get $x) (i32.const 70)))
            (local.set $idx (i32.add (i32.mul (local.get $y) (i32.const 70)) (local.get $x)))

            (if (local.get $is_flat)
              (then
                (array.set $u8_buf (local.get $dgd) (local.get $idx)
                  (array.get_u $u8_buf (local.get $src) (local.get $idx)))
              )
              (else
                (if (i32.and
                      (i32.and (i32.ge_u (local.get $x) (i32.const 1)) (i32.le_u (local.get $x) (i32.const 68)))
                      (i32.and (i32.ge_u (local.get $y) (i32.const 1)) (i32.le_u (local.get $y) (i32.const 68)))
                    )
                  (then
                    ;; 3x3 cross low-pass blur [1, 1, 4, 1, 1] / 8 simulating transform quantization roll-off
                    (local.set $blur (i32.shr_u
                      (i32.add
                        (i32.add
                          (i32.shl (array.get_u $u8_buf (local.get $src) (local.get $idx)) (i32.const 2))
                          (i32.add
                            (array.get_u $u8_buf (local.get $src) (i32.sub (local.get $idx) (i32.const 1)))
                            (array.get_u $u8_buf (local.get $src) (i32.add (local.get $idx) (i32.const 1)))
                          )
                        )
                        (i32.add
                          (i32.add
                            (array.get_u $u8_buf (local.get $src) (i32.sub (local.get $idx) (i32.const 70)))
                            (array.get_u $u8_buf (local.get $src) (i32.add (local.get $idx) (i32.const 70)))
                          )
                          (i32.const 4)
                        )
                      )
                      (i32.const 3)
                    ))
                    ;; Quantize coarsely + small ringing
                    (local.set $blur (i32.mul (i32.div_u (i32.add (local.get $blur) (i32.shr_u (local.get $qstep) (i32.const 1))) (local.get $qstep)) (local.get $qstep)))
                    (if (local.get $is_noisy)
                      (then
                        ;; For RU 14, keep dgd very close to src with tiny orthogonal noise so aggressive filter triggers $sse_regression
                        (local.set $noise (i32.sub (i32.and (i32.mul (i32.xor (local.get $x) (i32.mul (local.get $y) (i32.const 13))) (i32.const 29)) (i32.const 3)) (i32.const 1)))
                        (local.set $blur (i32.add (array.get_u $u8_buf (local.get $src) (local.get $idx)) (local.get $noise)))
                      )
                    )
                    (array.set $u8_buf (local.get $dgd) (local.get $idx)
                      (call $clamp (local.get $blur) (i32.const 0) (i32.const 255)))
                  )
                  (else
                    (array.set $u8_buf (local.get $dgd) (local.get $idx)
                      (array.get_u $u8_buf (local.get $src) (local.get $idx)))
                  )
                )
              )
            )
            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (br $dx_lp)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $dy_lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Compute Sum of Squared Errors (SSE) over interior 64x64 RU
  ;; Compare $src (padded 70x70 at offset +3,+3) against either padded $dgd
  ;; (is_padded=1) or unpadded 64x64 $dst (is_padded=0).
  ;; ==========================================================================
  (func $compute_ru_sse (param $src (ref $u8_buf)) (param $cmp (ref $u8_buf)) (param $is_padded i32) (result i64)
    (local $y i32) (local $x i32)
    (local $s_idx i32) (local $c_idx i32)
    (local $diff i32)
    (local $sse i64)

    (local.set $sse (i64.const 0))
    (local.set $y (i32.const 0))
    (block $yd
      (loop $yl
        (br_if $yd (i32.ge_u (local.get $y) (i32.const 64)))
        (local.set $x (i32.const 0))
        (block $xd
          (loop $xl
            (br_if $xd (i32.ge_u (local.get $x) (i32.const 64)))
            (local.set $s_idx (i32.add (i32.mul (i32.add (local.get $y) (i32.const 3)) (i32.const 70)) (i32.add (local.get $x) (i32.const 3))))
            (if (local.get $is_padded)
              (then (local.set $c_idx (local.get $s_idx)))
              (else (local.set $c_idx (i32.add (i32.shl (local.get $y) (i32.const 6)) (local.get $x))))
            )
            (local.set $diff (i32.sub
              (array.get_u $u8_buf (local.get $src) (local.get $s_idx))
              (array.get_u $u8_buf (local.get $cmp) (local.get $c_idx))
            ))
            (local.set $sse (i64.add (local.get $sse) (i64.extend_i32_s (i32.mul (local.get $diff) (local.get $diff)))))
            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (br $xl)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $yl)
      )
    )
    (local.get $sse)
  )

  ;; ==========================================================================
  ;; 3x3 Symmetric Matrix Determinant (exact i64 arithmetic)
  ;; ==========================================================================
  (func $det3x3
    (param $a00 i64) (param $a01 i64) (param $a02 i64)
    (param $a10 i64) (param $a11 i64) (param $a12 i64)
    (param $a20 i64) (param $a21 i64) (param $a22 i64)
    (result i64)
    (i64.add
      (i64.sub
        (i64.mul (local.get $a00) (i64.sub (i64.mul (local.get $a11) (local.get $a22)) (i64.mul (local.get $a12) (local.get $a21))))
        (i64.mul (local.get $a01) (i64.sub (i64.mul (local.get $a10) (local.get $a22)) (i64.mul (local.get $a12) (local.get $a20))))
      )
      (i64.mul (local.get $a02) (i64.sub (i64.mul (local.get $a10) (local.get $a21)) (i64.mul (local.get $a11) (local.get $a20))))
    )
  )

  ;; ==========================================================================
  ;; AV1 Encoder 1D Symmetric 7-Tap Wiener Filter Autocorrelation Solver
  ;; Solves H * t = 128 * M for symmetric taps (t0, t1, t2) on axis (0=H, 1=V)
  ;; over all 64x64 interior pixels of the RU.
  ;; Throws $singular_autocorr if autocorrelation matrix is rank-deficient!
  ;; Returns multi-value (t0: i32, t1: i32, t2: i32).
  ;; ==========================================================================
  (func $solve_wiener_1d (param $ru (ref $wiener_ru)) (param $axis i32) (result i32 i32 i32)
    (local $src (ref $u8_buf))
    (local $dgd (ref $u8_buf))
    (local $stride i32)
    (local $y i32) (local $x i32)
    (local $idx i32)
    (local $p i32) (local $e i32)
    (local $d0 i32) (local $d1 i32) (local $d2 i32)
    (local $h00 i64) (local $h01 i64) (local $h02 i64)
    (local $h11 i64) (local $h12 i64) (local $h22 i64)
    (local $m0 i64) (local $m1 i64) (local $m2 i64)
    (local $det i64)
    (local $n0 i64) (local $n1 i64) (local $n2 i64)
    (local $t0 i32) (local $t1 i32) (local $t2 i32)

    (local.set $src (struct.get $wiener_ru $src (local.get $ru)))
    (local.set $dgd (struct.get $wiener_ru $dgd (local.get $ru)))
    ;; Stride 1 for horizontal 7-tap neighborhood, 70 for vertical 7-tap neighborhood
    (local.set $stride (select (i32.const 70) (i32.const 1) (local.get $axis)))

    (local.set $h00 (i64.const 0)) (local.set $h01 (i64.const 0)) (local.set $h02 (i64.const 0))
    (local.set $h11 (i64.const 0)) (local.set $h12 (i64.const 0)) (local.set $h22 (i64.const 0))
    (local.set $m0 (i64.const 0))  (local.set $m1 (i64.const 0))  (local.set $m2 (i64.const 0))

    (local.set $y (i32.const 3))
    (block $yd
      (loop $yl
        (br_if $yd (i32.ge_u (local.get $y) (i32.const 67)))
        (local.set $x (i32.const 3))
        (block $xd
          (loop $xl
            (br_if $xd (i32.ge_u (local.get $x) (i32.const 67)))
            (local.set $idx (i32.add (i32.mul (local.get $y) (i32.const 70)) (local.get $x)))

            (local.set $p (array.get_u $u8_buf (local.get $dgd) (local.get $idx)))
            (local.set $e (i32.sub (array.get_u $u8_buf (local.get $src) (local.get $idx)) (local.get $p)))

            ;; Zero-sum symmetric basis: d_k = (p[-r] + p[+r]) - 2*p[0] for r = 3, 2, 1
            (local.set $d0 (i32.sub
              (i32.add
                (array.get_u $u8_buf (local.get $dgd) (i32.sub (local.get $idx) (i32.mul (local.get $stride) (i32.const 3))))
                (array.get_u $u8_buf (local.get $dgd) (i32.add (local.get $idx) (i32.mul (local.get $stride) (i32.const 3))))
              )
              (i32.shl (local.get $p) (i32.const 1))
            ))
            (local.set $d1 (i32.sub
              (i32.add
                (array.get_u $u8_buf (local.get $dgd) (i32.sub (local.get $idx) (i32.shl (local.get $stride) (i32.const 1))))
                (array.get_u $u8_buf (local.get $dgd) (i32.add (local.get $idx) (i32.shl (local.get $stride) (i32.const 1))))
              )
              (i32.shl (local.get $p) (i32.const 1))
            ))
            (local.set $d2 (i32.sub
              (i32.add
                (array.get_u $u8_buf (local.get $dgd) (i32.sub (local.get $idx) (local.get $stride)))
                (array.get_u $u8_buf (local.get $dgd) (i32.add (local.get $idx) (local.get $stride)))
              )
              (i32.shl (local.get $p) (i32.const 1))
            ))

            ;; Accumulate symmetric normal equations H and cross-correlation M
            (local.set $h00 (i64.add (local.get $h00) (i64.extend_i32_s (i32.mul (local.get $d0) (local.get $d0)))))
            (local.set $h01 (i64.add (local.get $h01) (i64.extend_i32_s (i32.mul (local.get $d0) (local.get $d1)))))
            (local.set $h02 (i64.add (local.get $h02) (i64.extend_i32_s (i32.mul (local.get $d0) (local.get $d2)))))
            (local.set $h11 (i64.add (local.get $h11) (i64.extend_i32_s (i32.mul (local.get $d1) (local.get $d1)))))
            (local.set $h12 (i64.add (local.get $h12) (i64.extend_i32_s (i32.mul (local.get $d1) (local.get $d2)))))
            (local.set $h22 (i64.add (local.get $h22) (i64.extend_i32_s (i32.mul (local.get $d2) (local.get $d2)))))

            (local.set $m0 (i64.add (local.get $m0) (i64.extend_i32_s (i32.mul (local.get $e) (local.get $d0)))))
            (local.set $m1 (i64.add (local.get $m1) (i64.extend_i32_s (i32.mul (local.get $e) (local.get $d1)))))
            (local.set $m2 (i64.add (local.get $m2) (i64.extend_i32_s (i32.mul (local.get $e) (local.get $d2)))))

            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (br $xl)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $yl)
      )
    )

    ;; Scale down by >> 11 so 3x3 Cramer determinants never overflow i64
    (local.set $h00 (i64.shr_s (local.get $h00) (i64.const 11)))
    (local.set $h01 (i64.shr_s (local.get $h01) (i64.const 11)))
    (local.set $h02 (i64.shr_s (local.get $h02) (i64.const 11)))
    (local.set $h11 (i64.shr_s (local.get $h11) (i64.const 11)))
    (local.set $h12 (i64.shr_s (local.get $h12) (i64.const 11)))
    (local.set $h22 (i64.shr_s (local.get $h22) (i64.const 11)))

    ;; Scale RHS = 128 * M >> 11 = M >> 4
    (local.set $m0 (i64.shr_s (local.get $m0) (i64.const 4)))
    (local.set $m1 (i64.shr_s (local.get $m1) (i64.const 4)))
    (local.set $m2 (i64.shr_s (local.get $m2) (i64.const 4)))

    ;; Detect flat / singular texture block BEFORE adding ridge regularization
    (if (i64.lt_s (i64.add (i64.add (local.get $h00) (local.get $h11)) (local.get $h22)) (i64.const 32))
      (then (throw $singular_autocorr (struct.get $wiener_ru $id (local.get $ru)) (local.get $h00)))
    )

    ;; Mild ridge stabilization for real textured blocks
    (local.set $h00 (i64.add (local.get $h00) (i64.const 16)))
    (local.set $h11 (i64.add (local.get $h11) (i64.const 16)))
    (local.set $h22 (i64.add (local.get $h22) (i64.const 16)))

    (local.set $det (call $det3x3
      (local.get $h00) (local.get $h01) (local.get $h02)
      (local.get $h01) (local.get $h11) (local.get $h12)
      (local.get $h02) (local.get $h12) (local.get $h22)
    ))
    (if (i64.lt_s (call $i64_abs (local.get $det)) (i64.const 64))
      (then (throw $singular_autocorr (struct.get $wiener_ru $id (local.get $ru)) (local.get $det)))
    )

    ;; Cramer's rule for t0, t1, t2
    (local.set $n0 (call $det3x3
      (local.get $m0)  (local.get $h01) (local.get $h02)
      (local.get $m1)  (local.get $h11) (local.get $h12)
      (local.get $m2)  (local.get $h12) (local.get $h22)
    ))
    (local.set $n1 (call $det3x3
      (local.get $h00) (local.get $m0)  (local.get $h02)
      (local.get $h01) (local.get $m1)  (local.get $h12)
      (local.get $h02) (local.get $m2)  (local.get $h22)
    ))
    (local.set $n2 (call $det3x3
      (local.get $h00) (local.get $h01) (local.get $m0)
      (local.get $h01) (local.get $h11) (local.get $m1)
      (local.get $h02) (local.get $h12) (local.get $m2)
    ))

    (local.set $t0 (i32.wrap_i64 (i64.div_s (local.get $n0) (local.get $det))))
    (local.set $t1 (i32.wrap_i64 (i64.div_s (local.get $n1) (local.get $det))))
    (local.set $t2 (i32.wrap_i64 (i64.div_s (local.get $n2) (local.get $det))))
    (local.get $t0) (local.get $t1) (local.get $t2)
  )

  ;; ==========================================================================
  ;; Enforce AV1 Spec Wiener Filter Tap Bounds (Section 7.17)
  ;;   t0 in [-5, 10], t1 in [-23, 8], t2 in [-17, 46], t3 >= 32
  ;; Throws $tap_range_violation with GC-allocated $tap_fault struct on violation!
  ;; ==========================================================================
  (func $validate_wiener_taps (param $ru_id i32) (param $axis i32) (param $taps (ref $wiener_taps))
    (local $t0 i32) (local $t1 i32) (local $t2 i32) (local $t3 i32)
    (local.set $t0 (struct.get $wiener_taps $t0 (local.get $taps)))
    (local.set $t1 (struct.get $wiener_taps $t1 (local.get $taps)))
    (local.set $t2 (struct.get $wiener_taps $t2 (local.get $taps)))
    (local.set $t3 (struct.get $wiener_taps $t3 (local.get $taps)))

    (if (i32.or (i32.lt_s (local.get $t0) (i32.const -5)) (i32.gt_s (local.get $t0) (i32.const 10)))
      (then (throw $tap_range_violation (struct.new $tap_fault (local.get $ru_id) (local.get $axis) (i32.const 0) (local.get $t0))))
    )
    (if (i32.or (i32.lt_s (local.get $t1) (i32.const -23)) (i32.gt_s (local.get $t1) (i32.const 8)))
      (then (throw $tap_range_violation (struct.new $tap_fault (local.get $ru_id) (local.get $axis) (i32.const 1) (local.get $t1))))
    )
    (if (i32.or (i32.lt_s (local.get $t2) (i32.const -17)) (i32.gt_s (local.get $t2) (i32.const 46)))
      (then (throw $tap_range_violation (struct.new $tap_fault (local.get $ru_id) (local.get $axis) (i32.const 2) (local.get $t2))))
    )
    (if (i32.lt_s (local.get $t3) (i32.const 32))
      (then (throw $tap_range_violation (struct.new $tap_fault (local.get $ru_id) (local.get $axis) (i32.const 3) (local.get $t3))))
    )
  )

  ;; Re-project out-of-range Wiener taps onto valid AV1 spec simplex
  (func $clamp_wiener_taps (param $taps (ref $wiener_taps))
    (local $t0 i32) (local $t1 i32) (local $t2 i32) (local $t3 i32)
    (local.set $t0 (call $clamp (struct.get $wiener_taps $t0 (local.get $taps)) (i32.const -5) (i32.const 10)))
    (local.set $t1 (call $clamp (struct.get $wiener_taps $t1 (local.get $taps)) (i32.const -23) (i32.const 8)))
    (local.set $t2 (call $clamp (struct.get $wiener_taps $t2 (local.get $taps)) (i32.const -17) (i32.const 46)))
    (local.set $t3 (i32.sub (global.get $WIENER_FILT_SUM)
      (i32.shl (i32.add (i32.add (local.get $t0) (local.get $t1)) (local.get $t2)) (i32.const 1))))
    (if (i32.lt_s (local.get $t3) (i32.const 32))
      (then
        ;; Pull back t2 so center tap >= 32 while keeping unity sum = 128
        (local.set $t2 (i32.sub (local.get $t2) (i32.shr_s (i32.sub (i32.const 33) (local.get $t3)) (i32.const 1))))
        (local.set $t3 (i32.sub (global.get $WIENER_FILT_SUM)
          (i32.shl (i32.add (i32.add (local.get $t0) (local.get $t1)) (local.get $t2)) (i32.const 1))))
      )
    )
    (struct.set $wiener_taps $t0 (local.get $taps) (local.get $t0))
    (struct.set $wiener_taps $t1 (local.get $taps) (local.get $t1))
    (struct.set $wiener_taps $t2 (local.get $taps) (local.get $t2))
    (struct.set $wiener_taps $t3 (local.get $taps) (local.get $t3))
  )

  ;; ==========================================================================
  ;; AV1 7x7 Separable Symmetric Wiener Convolution (4-Tap Symmetric FIR!)
  ;; Invoked polymorphically via call_ref $restore_fn; uses GC ref.cast!
  ;;   Pass 1 (Horizontal): 70 rows x 64 cols -> $inter ($i16_buf), round >> 3
  ;;   Pass 2 (Vertical)  : 64 rows x 64 cols -> $dst   ($u8_buf),  round >> 11
  ;; ==========================================================================
  (func $apply_wiener_7x7 (type $restore_fn)
    (param $base (ref $ru_base))
    (param $inter (ref $i16_buf))

    (local $ru (ref $wiener_ru))
    (local $dgd (ref $u8_buf))
    (local $dst (ref $u8_buf))
    (local $hf (ref $wiener_taps))
    (local $vf (ref $wiener_taps))
    (local $h0 i32) (local $h1 i32) (local $h2 i32) (local $h3 i32)
    (local $v0 i32) (local $v1 i32) (local $v2 i32) (local $v3 i32)
    (local $y i32) (local $x i32)
    (local $row_base i32)
    (local $p_idx i32)
    (local $sum i32)

    ;; Wasm 3.0 GC downcast from $ru_base -> $wiener_ru
    (local.set $ru (ref.cast (ref $wiener_ru) (local.get $base)))
    (local.set $dgd (struct.get $wiener_ru $dgd (local.get $ru)))
    (local.set $dst (struct.get $wiener_ru $dst (local.get $ru)))
    (local.set $hf (struct.get $wiener_ru $h_filt (local.get $ru)))
    (local.set $vf (struct.get $wiener_ru $v_filt (local.get $ru)))

    (local.set $h0 (struct.get $wiener_taps $t0 (local.get $hf)))
    (local.set $h1 (struct.get $wiener_taps $t1 (local.get $hf)))
    (local.set $h2 (struct.get $wiener_taps $t2 (local.get $hf)))
    (local.set $h3 (struct.get $wiener_taps $t3 (local.get $hf)))

    (local.set $v0 (struct.get $wiener_taps $t0 (local.get $vf)))
    (local.set $v1 (struct.get $wiener_taps $t1 (local.get $vf)))
    (local.set $v2 (struct.get $wiener_taps $t2 (local.get $vf)))
    (local.set $v3 (struct.get $wiener_taps $t3 (local.get $vf)))

    ;; ---- Pass 1: Horizontal 4-tap symmetric FIR (70 rows x 64 cols) ----
    (local.set $y (i32.const 0))
    (block $hy_done
      (loop $hy_lp
        (br_if $hy_done (i32.ge_u (local.get $y) (i32.const 70)))
        (local.set $row_base (i32.mul (local.get $y) (i32.const 70)))
        (local.set $x (i32.const 0))
        (block $hx_done
          (loop $hx_lp
            (br_if $hx_done (i32.ge_u (local.get $x) (i32.const 64)))
            (local.set $p_idx (i32.add (local.get $row_base) (i32.add (local.get $x) (i32.const 3))))

            ;; Symmetric 7-tap dot product folded into 4 multiplies
            (local.set $sum (i32.add
              (i32.add
                (i32.mul (local.get $h0) (i32.add
                  (array.get_u $u8_buf (local.get $dgd) (i32.sub (local.get $p_idx) (i32.const 3)))
                  (array.get_u $u8_buf (local.get $dgd) (i32.add (local.get $p_idx) (i32.const 3)))
                ))
                (i32.mul (local.get $h1) (i32.add
                  (array.get_u $u8_buf (local.get $dgd) (i32.sub (local.get $p_idx) (i32.const 2)))
                  (array.get_u $u8_buf (local.get $dgd) (i32.add (local.get $p_idx) (i32.const 2)))
                ))
              )
              (i32.add
                (i32.mul (local.get $h2) (i32.add
                  (array.get_u $u8_buf (local.get $dgd) (i32.sub (local.get $p_idx) (i32.const 1)))
                  (array.get_u $u8_buf (local.get $dgd) (i32.add (local.get $p_idx) (i32.const 1)))
                ))
                (i32.mul (local.get $h3) (array.get_u $u8_buf (local.get $dgd) (local.get $p_idx)))
              )
            ))

            ;; Round by WIENER_ROUND0_BITS (3) and store i16 into $inter[y*64 + x]
            (array.set $i16_buf (local.get $inter)
              (i32.add (i32.shl (local.get $y) (i32.const 6)) (local.get $x))
              (i32.shr_s (i32.add (local.get $sum) (global.get $ROUND0_OFFSET)) (i32.const 3))
            )

            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (br $hx_lp)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $hy_lp)
      )
    )

    ;; ---- Pass 2: Vertical 4-tap symmetric FIR (64 rows x 64 cols) ----
    (local.set $y (i32.const 0))
    (block $vy_done
      (loop $vy_lp
        (br_if $vy_done (i32.ge_u (local.get $y) (i32.const 64)))
        (local.set $x (i32.const 0))
        (block $vx_done
          (loop $vx_lp
            (br_if $vx_done (i32.ge_u (local.get $x) (i32.const 64)))
            (local.set $p_idx (i32.add (i32.shl (i32.add (local.get $y) (i32.const 3)) (i32.const 6)) (local.get $x)))

            (local.set $sum (i32.add
              (i32.add
                (i32.mul (local.get $v0) (i32.add
                  (array.get_s $i16_buf (local.get $inter) (i32.sub (local.get $p_idx) (i32.const 192)))
                  (array.get_s $i16_buf (local.get $inter) (i32.add (local.get $p_idx) (i32.const 192)))
                ))
                (i32.mul (local.get $v1) (i32.add
                  (array.get_s $i16_buf (local.get $inter) (i32.sub (local.get $p_idx) (i32.const 128)))
                  (array.get_s $i16_buf (local.get $inter) (i32.add (local.get $p_idx) (i32.const 128)))
                ))
              )
              (i32.add
                (i32.mul (local.get $v2) (i32.add
                  (array.get_s $i16_buf (local.get $inter) (i32.sub (local.get $p_idx) (i32.const 64)))
                  (array.get_s $i16_buf (local.get $inter) (i32.add (local.get $p_idx) (i32.const 64)))
                ))
                (i32.mul (local.get $v3) (array.get_s $i16_buf (local.get $inter) (local.get $p_idx)))
              )
            ))

            ;; Round by WIENER_ROUND1_BITS (11), clamp to [0, 255], store to $dst
            (array.set $u8_buf (local.get $dst)
              (i32.add (i32.shl (local.get $y) (i32.const 6)) (local.get $x))
              (call $clamp (i32.shr_s (i32.add (local.get $sum) (global.get $ROUND1_OFFSET)) (i32.const 11)) (i32.const 0) (i32.const 255))
            )

            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (br $vx_lp)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $vy_lp)
      )
    )
  )

  ;; Identity bypass restoration (RESTORE_NONE): copy interior 64x64 from $dgd -> $dst
  (func $apply_identity_copy (type $restore_fn)
    (param $base (ref $ru_base))
    (param $inter (ref $i16_buf))
    (local $dgd (ref $u8_buf))
    (local $dst (ref $u8_buf))
    (local $y i32) (local $x i32)

    (local.set $dgd (struct.get $ru_base $dgd (local.get $base)))
    (local.set $dst (struct.get $ru_base $dst (local.get $base)))
    (local.set $y (i32.const 0))
    (block $yd
      (loop $yl
        (br_if $yd (i32.ge_u (local.get $y) (i32.const 64)))
        (local.set $x (i32.const 0))
        (block $xd
          (loop $xl
            (br_if $xd (i32.ge_u (local.get $x) (i32.const 64)))
            (array.set $u8_buf (local.get $dst)
              (i32.add (i32.shl (local.get $y) (i32.const 6)) (local.get $x))
              (array.get_u $u8_buf (local.get $dgd)
                (i32.add (i32.mul (i32.add (local.get $y) (i32.const 3)) (i32.const 70)) (i32.add (local.get $x) (i32.const 3))))
            )
            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (br $xl)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $yl)
      )
    )
  )

  ;; ==========================================================================
  ;; Process One 64x64 Restoration Unit under Full Wasm 3.0 Exception Guards
  ;;   1. Estimate optimal H & V symmetric Wiener taps (catch $singular_autocorr)
  ;;   2. Validate AV1 spec tap bounds (catch $tap_range_violation -> clamp simplex)
  ;;   3. Run 7x7 Wiener filter via call_ref $restore_fn
  ;;   4. Enforce RD SSE check (catch $sse_regression -> revert to identity)
  ;;   5. Fold restored GC pixel buffer + telemetry into running FNV-1a checksum
  ;; ==========================================================================
  (func $process_restoration_unit (param $ru (ref $wiener_ru)) (param $inter (ref $i16_buf)) (param $h i64) (result i64)
    (local $id i32)
    (local $hf (ref $wiener_taps))
    (local $vf (ref $wiener_taps))
    (local $t0 i32) (local $t1 i32) (local $t2 i32) (local $t3 i32)
    (local $sse_b i64) (local $sse_a i64)
    (local $tf (ref null $tap_fault))
    (local $rf (ref null $rd_fault))
    (local $sing_id i32) (local $sing_det i64)
    (local $fn_ref (ref $restore_fn))
    (local $dst (ref $u8_buf))
    (local $i i32)

    (local.set $id (struct.get $wiener_ru $id (local.get $ru)))
    (local.set $hf (struct.get $wiener_ru $h_filt (local.get $ru)))
    (local.set $vf (struct.get $wiener_ru $v_filt (local.get $ru)))

    ;; Measure baseline unrestored SSE
    (local.set $sse_b (call $compute_ru_sse
      (struct.get $wiener_ru $src (local.get $ru))
      (struct.get $wiener_ru $dgd (local.get $ru))
      (i32.const 1)
    ))
    (struct.set $wiener_ru $sse_before (local.get $ru) (local.get $sse_b))
    (struct.set $wiener_ru $mode (local.get $ru) (i32.const 1))

    ;; Step 1: Solve horizontal & vertical 3x3 normal equations under $singular_autocorr guard
    (block $solve_done
      (block $on_singular (result i32 i64)
        (try_table (catch $singular_autocorr $on_singular)
          ;; Horizontal taps
          (call $solve_wiener_1d (local.get $ru) (i32.const 0))
          (local.set $t2) (local.set $t1) (local.set $t0)
          ;; On RU 11, inject aggressive out-of-spec bitstream candidate to exercise $tap_range_violation!
          (if (i32.eq (local.get $id) (i32.const 11))
            (then (local.set $t2 (i32.const 58)))
          )
          ;; On RU 14, inject an uncalibrated sharpening filter to exercise $sse_regression RD guard!
          (if (i32.eq (local.get $id) (i32.const 14))
            (then
              (local.set $t0 (i32.const 4))
              (local.set $t1 (i32.const -16))
              (local.set $t2 (i32.const 36))
            )
          )
          (local.set $t3 (i32.sub (global.get $WIENER_FILT_SUM)
            (i32.shl (i32.add (i32.add (local.get $t0) (local.get $t1)) (local.get $t2)) (i32.const 1))))
          (struct.set $wiener_taps $t0 (local.get $hf) (local.get $t0))
          (struct.set $wiener_taps $t1 (local.get $hf) (local.get $t1))
          (struct.set $wiener_taps $t2 (local.get $hf) (local.get $t2))
          (struct.set $wiener_taps $t3 (local.get $hf) (local.get $t3))

          ;; Vertical taps
          (call $solve_wiener_1d (local.get $ru) (i32.const 1))
          (local.set $t2) (local.set $t1) (local.set $t0)
          (if (i32.eq (local.get $id) (i32.const 14))
            (then
              (local.set $t0 (i32.const 4))
              (local.set $t1 (i32.const -16))
              (local.set $t2 (i32.const 36))
            )
          )
          (local.set $t3 (i32.sub (global.get $WIENER_FILT_SUM)
            (i32.shl (i32.add (i32.add (local.get $t0) (local.get $t1)) (local.get $t2)) (i32.const 1))))
          (struct.set $wiener_taps $t0 (local.get $vf) (local.get $t0))
          (struct.set $wiener_taps $t1 (local.get $vf) (local.get $t1))
          (struct.set $wiener_taps $t2 (local.get $vf) (local.get $t2))
          (struct.set $wiener_taps $t3 (local.get $vf) (local.get $t3))
          (br $solve_done)
        )
        (unreachable)
      )
      ;; Caught $singular_autocorr -> bypass Wiener filter (RESTORE_NONE)
      (local.set $sing_det)
      (local.set $sing_id)
      (global.set $singular_cnt (i32.add (global.get $singular_cnt) (i32.const 1)))
      (struct.set $wiener_ru $mode (local.get $ru) (i32.const 0))
      (local.set $h (call $fnv_mix (local.get $h) (i64.xor (i64.extend_i32_u (local.get $sing_id)) (local.get $sing_det))))
    )

    ;; Step 2: Validate AV1 Wiener tap bounds (catch $tap_range_violation & re-project)
    (if (i32.eq (struct.get $wiener_ru $mode (local.get $ru)) (i32.const 1))
      (then
        (block $val_h_done
          (block $on_tap_h (result (ref $tap_fault))
            (try_table (catch $tap_range_violation $on_tap_h)
              (call $validate_wiener_taps (local.get $id) (i32.const 0) (local.get $hf))
              (br $val_h_done)
            )
            (unreachable)
          )
          (local.set $tf)
          (global.set $tap_faults (i32.add (global.get $tap_faults) (i32.const 1)))
          (local.set $h (call $fnv_mix (local.get $h)
            (i64.extend_i32_s (struct.get $tap_fault $bad_val (ref.as_non_null (local.get $tf))))))
          (call $clamp_wiener_taps (local.get $hf))
        )

        (block $val_v_done
          (block $on_tap_v (result (ref $tap_fault))
            (try_table (catch $tap_range_violation $on_tap_v)
              (call $validate_wiener_taps (local.get $id) (i32.const 1) (local.get $vf))
              (br $val_v_done)
            )
            (unreachable)
          )
          (local.set $tf)
          (global.set $tap_faults (i32.add (global.get $tap_faults) (i32.const 1)))
          (local.set $h (call $fnv_mix (local.get $h)
            (i64.extend_i32_s (struct.get $tap_fault $bad_val (ref.as_non_null (local.get $tf))))))
          (call $clamp_wiener_taps (local.get $vf))
        )
      )
    )

    ;; Step 3 & 4: Dispatch loop restoration via typed call_ref and enforce RD SSE check
    (local.set $fn_ref
      (if (result (ref $restore_fn)) (i32.eq (struct.get $wiener_ru $mode (local.get $ru)) (i32.const 1))
        (then (ref.func $apply_wiener_7x7))
        (else (ref.func $apply_identity_copy))
      )
    )

    (block $rd_done
      (block $on_rd_fail (result (ref $rd_fault))
        (try_table (catch $sse_regression $on_rd_fail)
          (call_ref $restore_fn (local.get $ru) (local.get $inter) (local.get $fn_ref))
          (local.set $sse_a (call $compute_ru_sse
            (struct.get $wiener_ru $src (local.get $ru))
            (struct.get $wiener_ru $dst (local.get $ru))
            (i32.const 0)
          ))
          (struct.set $wiener_ru $sse_after (local.get $ru) (local.get $sse_a))
          ;; If Wiener mode failed to reduce SSE strictly, throw $sse_regression!
          (if (i32.and
                (i32.eq (struct.get $wiener_ru $mode (local.get $ru)) (i32.const 1))
                (i64.ge_u (local.get $sse_a) (local.get $sse_b))
              )
            (then (throw $sse_regression (struct.new $rd_fault (local.get $id) (local.get $sse_b) (local.get $sse_a))))
          )
          (global.set $total_sse_gain (i64.add (global.get $total_sse_gain) (i64.sub (local.get $sse_b) (local.get $sse_a))))
          (br $rd_done)
        )
        (unreachable)
      )
      ;; Caught $sse_regression -> revert to identity bypass via call_ref!
      (local.set $rf)
      (global.set $rd_rejects (i32.add (global.get $rd_rejects) (i32.const 1)))
      (struct.set $wiener_ru $mode (local.get $ru) (i32.const 0))
      (call_ref $restore_fn (local.get $ru) (local.get $inter) (ref.func $apply_identity_copy))
      (struct.set $wiener_ru $sse_after (local.get $ru) (local.get $sse_b))
      (local.set $h (call $fnv_mix (local.get $h)
        (struct.get $rd_fault $sse_after (ref.as_non_null (local.get $rf)))))
    )

    ;; Step 5: Fold restored 64x64 GC pixel buffer & mode into checksum
    (local.set $dst (struct.get $wiener_ru $dst (local.get $ru)))
    (local.set $i (i32.const 0))
    (block $hash_done
      (loop $hash_lp
        (br_if $hash_done (i32.ge_u (local.get $i) (global.get $RU_PIXELS)))
        ;; Pack 4 pixels at a time into i64 mix
        (local.set $h (call $fnv_mix (local.get $h)
          (i64.extend_i32_u
            (i32.or
              (i32.or
                (array.get_u $u8_buf (local.get $dst) (local.get $i))
                (i32.shl (array.get_u $u8_buf (local.get $dst) (i32.add (local.get $i) (i32.const 1))) (i32.const 8))
              )
              (i32.or
                (i32.shl (array.get_u $u8_buf (local.get $dst) (i32.add (local.get $i) (i32.const 2))) (i32.const 16))
                (i32.shl (array.get_u $u8_buf (local.get $dst) (i32.add (local.get $i) (i32.const 3))) (i32.const 24))
              )
            )
          )
        ))
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br $hash_lp)
      )
    )
    (call $fnv_mix (local.get $h) (i64.extend_i32_u (struct.get $wiener_ru $mode (local.get $ru))))
  )

  ;; ==========================================================================
  ;; Exported pure, idempotent benchmark entry point
  ;; Allocates GC-heap restoration units and processes 2 full 256x256 luma
  ;; frames (32 x 64x64 Restoration Units = 131,072 restored luma pixels).
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $frame i32)
    (local $ru_id i32)
    (local $ru (ref $wiener_ru))
    (local $inter (ref $i16_buf))
    (local $hash i64)

    ;; Reset telemetry globals for strict double-invocation idempotence
    (global.set $tap_faults (i32.const 0))
    (global.set $singular_cnt (i32.const 0))
    (global.set $rd_rejects (i32.const 0))
    (global.set $total_sse_gain (i64.const 0))

    ;; Reusable 70x64 i16 intermediate horizontal FIR buffer on GC heap
    (local.set $inter (array.new $i16_buf (i32.const 0) (global.get $INTER_ELEMS)))
    (local.set $hash (global.get $FNV_OFFSET))

    (local.set $frame (i32.const 0))
    (block $f_done
      (loop $f_lp
        (br_if $f_done (i32.ge_u (local.get $frame) (global.get $NUM_FRAMES)))
        (local.set $ru_id (i32.const 0))
        (block $r_done
          (loop $r_lp
            (br_if $r_done (i32.ge_u (local.get $ru_id) (global.get $NUM_RUS)))

            ;; Allocate fresh GC $wiener_ru struct + pixel & tap buffers
            (local.set $ru (struct.new $wiener_ru
              (local.get $ru_id)
              (i32.const 1)
              (array.new $u8_buf (i32.const 0) (global.get $PAD_PIXELS))
              (array.new $u8_buf (i32.const 0) (global.get $PAD_PIXELS))
              (array.new $u8_buf (i32.const 0) (global.get $RU_PIXELS))
              (i64.const 0)
              (i64.const 0)
              (struct.new $wiener_taps (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 128))
              (struct.new $wiener_taps (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 128))
            ))

            (call $synthesize_ru_pair (local.get $ru) (local.get $frame))
            (local.set $hash (call $process_restoration_unit (local.get $ru) (local.get $inter) (local.get $hash)))

            (local.set $ru_id (i32.add (local.get $ru_id) (i32.const 1)))
            (br $r_lp)
          )
        )
        (local.set $frame (i32.add (local.get $frame) (i32.const 1)))
        (br $f_lp)
      )
    )

    ;; Fold aggregate SSE gain & exception recovery telemetry into final checksum
    (local.set $hash (call $fnv_mix (local.get $hash) (global.get $total_sse_gain)))
    (local.set $hash (call $fnv_mix (local.get $hash) (i64.extend_i32_u (global.get $tap_faults))))
    (local.set $hash (call $fnv_mix (local.get $hash) (i64.extend_i32_u (global.get $singular_cnt))))
    (local.set $hash (call $fnv_mix (local.get $hash) (i64.extend_i32_u (global.get $rd_rejects))))
    (local.get $hash)
  )
)
