(module
  ;; ==========================================================================
  ;; glorp v3: affine-6param-warp-motion
  ;; VVC (H.266) / AV1 6-Parameter & 4-Parameter Subblock Affine Motion
  ;; Compensation Warper with Prediction Refinement with Optical Flow (PROF).
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - exceptions (tag, try_table, throw) for codec warper constraint guards:
  ;;       $shear_overflow, $degenerate_jacobian, $mv_oob
  ;;   - tail-call (return_call, return_call_indirect) for CPS CU-mode dispatch
  ;;       and zero-stack-growth subblock & CU chain traversal
  ;;   - typed-function-references ((ref null $cu_worker_fn) dispatch table)
  ;;   - multi-value (i64, i64) hash + SAD accumulators across tail-call chains
  ;;   - extended-const (memory geometry and fixed-point limit expressions)
  ;; ==========================================================================

  ;; Typed function signatures for tail-call CPS pipelines
  (type $cu_worker_fn (func
    (param $cu_idx i32)
    (param $pass i32)
    (param $acc_hash i64)
    (param $acc_sad i64)
    (result i64 i64)
  ))

  ;; Typed Wasm 3.0 exception tags for affine codec constraint enforcement
  (tag $shear_overflow (param i32 i32))      ;; (cu_idx, max_shear_abs)
  (tag $degenerate_jacobian (param i32))     ;; (det_q16)
  (tag $mv_oob (param i32 i32))              ;; (ref_x_pel, ref_y_pel)

  ;; Linear memory: 4 pages (256 KiB)
  ;;   0x0000 .. 0x007F : 16-phase x 8-tap VVC DCT-IF luma filter table (i8)
  ;;   0x0400 .. 0x04FF : 13x6 i16 intermediate horizontal filter scratch
  ;;   0x0500 .. 0x057F : 6x6  i16 extended subblock scratch (for VVC PROF)
  ;;   0x1000 .. 0x73FF : 160x160 padded reference luma frame (16px border)
  ;;   0x8000 .. 0xBFFF : 128x128 reconstructed warped luma frame
  ;;   0xC000 .. 0xFFFF : 128x128 target luma frame (for residual SAD/SSE)
  ;;   0x10000..0x107FF : 64-CU CPMV field (32 B per 16x16 CU)
  (memory 4)

  ;; Extended-const memory geometry & codec constants (Wasm 3.0)
  (global $FILT_BASE   i32 (i32.const 0x0000))
  (global $TMP_H_BASE  i32 (i32.mul (i32.const 4) (i32.const 256)))
  (global $TMP_EXT_BASE i32 (i32.add (i32.mul (i32.const 4) (i32.const 256)) (i32.const 256)))
  (global $REF_BASE    i32 (i32.mul (i32.const 16) (i32.const 256)))
  (global $REC_BASE    i32 (i32.mul (i32.const 128) (i32.const 256)))
  (global $TGT_BASE    i32 (i32.add (i32.mul (i32.const 128) (i32.const 256)) (i32.mul (i32.const 128) (i32.const 128))))
  (global $CPMV_BASE   i32 (i32.mul (i32.const 256) (i32.const 256)))

  (global $IMG_W       i32 (i32.const 128))
  (global $IMG_H       i32 (i32.const 128))
  (global $PAD         i32 (i32.const 16))
  (global $REF_STRIDE  i32 (i32.add (i32.const 128) (i32.mul (i32.const 2) (i32.const 16))))
  (global $CU_COUNT    i32 (i32.mul (i32.const 8) (i32.const 8)))
  (global $NUM_PASSES  i32 (i32.const 16))
  (global $SHEAR_LIMIT i32 (i32.mul (i32.const 6) (i32.const 64)))    ;; 384 (in 1/256-pel/pel -> 1.5x max gradient)
  (global $MIN_JACOBIAN i32 (i32.mul (i32.const 128) (i32.const 128))) ;; 16384 (0.25x area lower bound)

  (global $FNV_OFFSET  i64 (i64.add (i64.mul (i64.const 6348085134832494918) (i64.const 2)) (i64.const 1)))
  (global $FNV_PRIME   i64 (i64.add (i64.mul (i64.const 1099511628) (i64.const 1000)) (i64.const 211)))

  ;; Mutable counters reset at every benchmark() call for strict idempotence
  (global $shear_fallbacks (mut i32) (i32.const 0))
  (global $degen_fallbacks (mut i32) (i32.const 0))
  (global $oob_clamps      (mut i32) (i32.const 0))
  (global $prof_energy     (mut i64) (i64.const 0))

  ;; Typed function reference table for CU warper mode dispatch
  (table $cu_dispatch 4 (ref null $cu_worker_fn))
  (elem (table $cu_dispatch) (i32.const 0) (ref null $cu_worker_fn)
    (ref.func $cu_affine_6param)
    (ref.func $cu_affine_4param)
    (ref.func $cu_translational_8tap)
    (ref.func $cu_affine_6param_prof)
  )

  ;; VVC/H.266 16-phase x 8-tap DCT-IF luma interpolation filter table (signed i8, sum = 64)
  (data (i32.const 0)
    ;; Phase 0..3
    "\00\00\00\40\00\00\00\00"
    "\00\01\fd\3f\04\fe\01\00"
    "\ff\02\fb\3e\08\fd\01\00"
    "\ff\03\f8\3c\0d\fc\01\00"
    ;; Phase 4..7
    "\ff\04\f6\3a\11\fb\01\00"
    "\ff\04\f5\34\1a\f8\03\ff"
    "\ff\03\f7\2f\1f\f6\04\ff"
    "\ff\04\f5\2d\22\f6\04\ff"
    ;; Phase 8..11
    "\ff\04\f5\28\28\f5\04\ff"
    "\ff\04\f6\22\2d\f5\04\ff"
    "\ff\04\f6\1f\2f\f7\03\ff"
    "\ff\03\f8\1a\34\f5\04\ff"
    ;; Phase 12..15
    "\00\01\fb\11\3a\f6\04\ff"
    "\00\01\fc\0d\3c\f8\03\ff"
    "\00\01\fd\08\3e\fb\02\ff"
    "\00\01\fe\04\3f\fd\01\00"
  )

  ;; ==========================================================================
  ;; Utility: clamp i32 to [lo, hi], abs i32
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

  (func $iabs (param $v i32) (result i32)
    (if (result i32) (i32.lt_s (local.get $v) (i32.const 0))
      (then (i32.sub (i32.const 0) (local.get $v)))
      (else (local.get $v))
    )
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (global.get $FNV_PRIME))
  )

  ;; ==========================================================================
  ;; Synthesize realistic 128x128 video luma reference & target frames
  ;; Contains diagonal ridges, circular bokeh rings, sharp block edges,
  ;; and fine high-frequency textile texture for realistic interpolation stress.
  ;; ==========================================================================
  (func $init_reference_frame
    (local $y i32)
    (local $x i32)
    (local $dx i32)
    (local $dy i32)
    (local $r2 i32)
    (local $val i32)
    (local $diag i32)
    (local $chk i32)
    (local $p_off i32)
    (local $py i32)
    (local $px i32)
    (local $cx i32)
    (local $cy i32)

    ;; 1. Fill active 128x128 core inside padded 160x160 reference buffer
    (local.set $y (i32.const 0))
    (block $ry_done
      (loop $ry_lp
        (br_if $ry_done (i32.ge_u (local.get $y) (i32.const 128)))
        (local.set $x (i32.const 0))
        (block $rx_done
          (loop $rx_lp
            (br_if $rx_done (i32.ge_u (local.get $x) (i32.const 128)))

            ;; Radial distance squared from center (64, 64)
            (local.set $dx (i32.sub (local.get $x) (i32.const 64)))
            (local.set $dy (i32.sub (local.get $y) (i32.const 64)))
            (local.set $r2 (i32.add
              (i32.mul (local.get $dx) (local.get $dx))
              (i32.mul (local.get $dy) (local.get $dy))
            ))

            ;; Smooth background illumination gradient
            (local.set $val (i32.add
              (i32.const 64)
              (i32.shr_u (i32.add (local.get $x) (local.get $y)) (i32.const 1))
            ))

            ;; High-frequency diagonal edge pattern
            (local.set $diag (i32.and
              (i32.add (i32.mul (local.get $x) (i32.const 3)) (i32.mul (local.get $y) (i32.const 5)))
              (i32.const 31)
            ))
            (if (i32.lt_u (local.get $diag) (i32.const 12))
              (then (local.set $val (i32.add (local.get $val) (i32.const 42))))
              (else (local.set $val (i32.sub (local.get $val) (i32.const 18))))
            )

            ;; Concentric rings (tests zoom & rotation interpolation sharpness)
            (if (i32.and (i32.shr_u (local.get $r2) (i32.const 6)) (i32.const 1))
              (then (local.set $val (i32.add (local.get $val) (i32.const 30))))
              (else (local.set $val (i32.sub (local.get $val) (i32.const 24))))
            )

            ;; Fine textile checkerboard in lower-right quadrant
            (if (i32.and (i32.gt_u (local.get $x) (i32.const 56)) (i32.gt_u (local.get $y) (i32.const 48)))
              (then
                (local.set $chk (i32.and
                  (i32.xor (i32.shr_u (local.get $x) (i32.const 2)) (i32.shr_u (local.get $y) (i32.const 2)))
                  (i32.const 1)
                ))
                (if (local.get $chk)
                  (then (local.set $val (i32.add (local.get $val) (i32.const 36))))
                  (else (local.set $val (i32.sub (local.get $val) (i32.const 36))))
                )
              )
            )

            ;; Deterministic micro-grain hash
            (local.set $val (i32.add (local.get $val)
              (i32.sub
                (i32.and
                  (i32.mul (i32.xor (i32.mul (local.get $x) (i32.const 73)) (i32.mul (local.get $y) (i32.const 151))) (i32.const 29))
                  (i32.const 15)
                )
                (i32.const 7)
              )
            ))
            (local.set $val (call $clamp (local.get $val) (i32.const 8) (i32.const 247)))

            ;; Store into padded reference at (x+16, y+16)
            (local.set $p_off (i32.add
              (global.get $REF_BASE)
              (i32.add
                (i32.mul (i32.add (local.get $y) (i32.const 16)) (i32.const 160))
                (i32.add (local.get $x) (i32.const 16))
              )
            ))
            (i32.store8 (local.get $p_off) (local.get $val))

            ;; Also synthesize a shifted/rotated target frame at TGT_BASE for SAD evaluation
            (local.set $p_off (i32.add
              (global.get $TGT_BASE)
              (i32.add (i32.shl (local.get $y) (i32.const 7)) (local.get $x))
            ))
            (i32.store8 (local.get $p_off)
              (call $clamp
                (i32.add (local.get $val)
                  (i32.sub (i32.and (i32.add (local.get $x) (i32.mul (local.get $y) (i32.const 3))) (i32.const 15)) (i32.const 7)))
                (i32.const 0) (i32.const 255)
              )
            )

            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (br $rx_lp)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $ry_lp)
      )
    )

    ;; 2. Edge-replicate 16-pixel border around 128x128 active core in REF_BASE
    (call $pad_reference_borders)
  )

  (func $pad_reference_borders
    (local $py i32)
    (local $px i32)
    (local $cy i32)
    (local $cx i32)
    (local $src i32)
    (local $dst i32)

    (local.set $py (i32.const 0))
    (block $py_done
      (loop $py_lp
        (br_if $py_done (i32.ge_u (local.get $py) (i32.const 160)))
        (local.set $cy (call $clamp (local.get $py) (i32.const 16) (i32.const 143)))
        (local.set $px (i32.const 0))
        (block $px_done
          (loop $px_lp
            (br_if $px_done (i32.ge_u (local.get $px) (i32.const 160)))
            (if (i32.or
                  (i32.or (i32.lt_u (local.get $py) (i32.const 16)) (i32.ge_u (local.get $py) (i32.const 144)))
                  (i32.or (i32.lt_u (local.get $px) (i32.const 16)) (i32.ge_u (local.get $px) (i32.const 144)))
                )
              (then
                (local.set $cx (call $clamp (local.get $px) (i32.const 16) (i32.const 143)))
                (local.set $src (i32.add (global.get $REF_BASE)
                  (i32.add (i32.mul (local.get $cy) (i32.const 160)) (local.get $cx))))
                (local.set $dst (i32.add (global.get $REF_BASE)
                  (i32.add (i32.mul (local.get $py) (i32.const 160)) (local.get $px))))
                (i32.store8 (local.get $dst) (i32.load8_u (local.get $src)))
              )
            )
            (local.set $px (i32.add (local.get $px) (i32.const 1)))
            (br $px_lp)
          )
        )
        (local.set $py (i32.add (local.get $py) (i32.const 1)))
        (br $py_lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Populate 64-CU Control Point Motion Vector (CPMV) field for a camera pass
  ;; Each CU is 16x16; CPMVs are stored in 1/16-pel signed fixed point.
  ;; Pass designs cover zoom, rotation, perspective shear, PROF refinement,
  ;; extreme shear overflow, singular Jacobian collapse, and border OOB.
  ;; ==========================================================================
  (func $generate_cpmv_field (param $pass i32)
    (local $cu_idx i32)
    (local $cu_x i32)
    (local $cu_y i32)
    (local $base i32)
    (local $mode i32)
    (local $mv0x i32)
    (local $mv0y i32)
    (local $mv1x i32)
    (local $mv1y i32)
    (local $mv2x i32)
    (local $mv2y i32)
    (local $prof i32)
    (local $cx i32)
    (local $cy i32)
    (local $a i32)   ;; dMVx/dx in 1/16-pel per 16px CU
    (local $b i32)   ;; dMVy/dx
    (local $c i32)   ;; dMVx/dy
    (local $d i32)   ;; dMVy/dy

    (local $p_mod i32)
    (local.set $p_mod (i32.and (local.get $pass) (i32.const 7)))

    (local.set $cu_idx (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $cu_idx) (global.get $CU_COUNT)))

        (local.set $cu_x (i32.shl (i32.and (local.get $cu_idx) (i32.const 7)) (i32.const 4)))
        (local.set $cu_y (i32.shl (i32.shr_u (local.get $cu_idx) (i32.const 3)) (i32.const 4)))
        (local.set $cx (i32.sub (local.get $cu_x) (i32.const 56)))
        (local.set $cy (i32.sub (local.get $cu_y) (i32.const 56)))

        ;; Default pass-specific global affine camera transform
        (if (i32.eq (local.get $p_mod) (i32.const 0))
          (then
            ;; Pass 0: Zoom-in (+6%) + clockwise rotation + PROF
            (local.set $mode (i32.const 3))
            (local.set $a (i32.const 16))
            (local.set $b (i32.const 11))
            (local.set $c (i32.const -10))
            (local.set $d (i32.const 15))
            (local.set $prof (i32.const 1))
          )
          (else (if (i32.eq (local.get $p_mod) (i32.const 1))
            (then
              ;; Pass 1: Perspective keystone + horizontal shear (6-param)
              (local.set $mode (i32.const 0))
              (local.set $a (i32.const 12))
              (local.set $b (i32.const 5))
              (local.set $c (i32.const 22))
              (local.set $d (i32.const -9))
              (local.set $prof (i32.const 0))
            )
            (else (if (i32.eq (local.get $p_mod) (i32.const 2))
              (then
                ;; Pass 2: 4-param similarity (zoom-out + CCW rotation)
                (local.set $mode (i32.const 1))
                (local.set $a (i32.const -14))
                (local.set $b (i32.const -18))
                (local.set $c (i32.const 18))
                (local.set $d (i32.const -14))
                (local.set $prof (i32.const 1))
              )
              (else (if (i32.eq (local.get $p_mod) (i32.const 3))
                (then
                  ;; Pass 3: Mixed foreground/background + intentional shear/Jacobian faults
                  (local.set $mode (i32.const 0))
                  (local.set $a (i32.add (i32.const 9) (i32.and (local.get $cu_idx) (i32.const 7))))
                  (local.set $b (i32.sub (i32.const 7) (i32.and (i32.shr_u (local.get $cu_idx) (i32.const 3)) (i32.const 7))))
                  (local.set $c (i32.const -13))
                  (local.set $d (i32.const 11))
                  (local.set $prof (i32.const 0))
                )
                (else (if (i32.eq (local.get $p_mod) (i32.const 4))
                  (then
                    ;; Pass 4: Fast pan near frame border (triggers $mv_oob clamping)
                    (local.set $mode (i32.const 3))
                    (local.set $a (i32.const 20))
                    (local.set $b (i32.const 8))
                    (local.set $c (i32.const -6))
                    (local.set $d (i32.const 18))
                    (local.set $prof (i32.const 1))
                  )
                  (else (if (i32.eq (local.get $p_mod) (i32.const 5))
                    (then
                      ;; Pass 5: Anisotropic vertical stretch + PROF
                      (local.set $mode (i32.const 3))
                      (local.set $a (i32.const -8))
                      (local.set $b (i32.const 14))
                      (local.set $c (i32.const 19))
                      (local.set $d (i32.const 24))
                      (local.set $prof (i32.const 1))
                    )
                    (else (if (i32.eq (local.get $p_mod) (i32.const 6))
                      (then
                        ;; Pass 6: Interleaved 4-param / 6-param / translational CUs
                        (local.set $mode (i32.and (local.get $cu_idx) (i32.const 3)))
                        (local.set $a (i32.const 13))
                        (local.set $b (i32.const -9))
                        (local.set $c (i32.const 11))
                        (local.set $d (i32.const 7))
                        (local.set $prof (i32.and (local.get $cu_idx) (i32.const 1)))
                      )
                      (else
                        ;; Pass 7: Compound roll + shear + PROF
                        (local.set $mode (i32.const 3))
                        (local.set $a (i32.const -11))
                        (local.set $b (i32.const 17))
                        (local.set $c (i32.const -16))
                        (local.set $d (i32.const -10))
                        (local.set $prof (i32.const 1))
                      )
                    ))
                  ))
                ))
              ))
            ))
          ))
        )

        ;; Base MV at top-left control point MV0 (in 1/16-pel)
        (local.set $mv0x (i32.add
          (i32.shr_s (i32.add (i32.mul (local.get $a) (local.get $cx)) (i32.mul (local.get $c) (local.get $cy))) (i32.const 4))
          (i32.mul (i32.sub (local.get $p_mod) (i32.const 3)) (i32.const 11))
        ))
        (local.set $mv0y (i32.add
          (i32.shr_s (i32.add (i32.mul (local.get $b) (local.get $cx)) (i32.mul (local.get $d) (local.get $cy))) (i32.const 4))
          (i32.mul (i32.sub (i32.const 4) (local.get $p_mod)) (i32.const 9))
        ))

        ;; On Pass 4/12, add strong pan to top/left/bottom/right border CUs to exercise $mv_oob
        (if (i32.eq (local.get $p_mod) (i32.const 4))
          (then
            (if (i32.eq (local.get $cu_x) (i32.const 0))
              (then (local.set $mv0x (i32.sub (local.get $mv0x) (i32.const 240))))
            )
            (if (i32.eq (local.get $cu_y) (i32.const 112))
              (then (local.set $mv0y (i32.add (local.get $mv0y) (i32.const 260))))
            )
          )
        )

        ;; Compute MV1 (top-right, dx=16) and MV2 (bottom-left, dy=16)
        (local.set $mv1x (i32.add (local.get $mv0x) (local.get $a)))
        (local.set $mv1y (i32.add (local.get $mv0y) (local.get $b)))
        (local.set $mv2x (i32.add (local.get $mv0x) (local.get $c)))
        (local.set $mv2y (i32.add (local.get $mv0y) (local.get $d)))

        ;; On Pass 3/11, inject codec-illegal shear & degenerate-Jacobian CUs
        (if (i32.eq (local.get $p_mod) (i32.const 3))
          (then
            ;; Every 11th CU: excessive shear -> triggers $shear_overflow
            (if (i32.eq (i32.rem_u (local.get $cu_idx) (i32.const 11)) (i32.const 3))
              (then
                (local.set $mv1x (i32.add (local.get $mv0x) (i32.const 420)))
                (local.set $mv2y (i32.add (local.get $mv0y) (i32.const -390)))
              )
            )
            ;; Every 13th CU: collapsed/inverted Jacobian -> triggers $degenerate_jacobian
            (if (i32.eq (i32.rem_u (local.get $cu_idx) (i32.const 13)) (i32.const 5))
              (then
                (local.set $mv1x (i32.add (local.get $mv0x) (i32.const -230)))
                (local.set $mv1y (i32.add (local.get $mv0y) (i32.const 80)))
                (local.set $mv2x (i32.add (local.get $mv0x) (i32.const 90)))
                (local.set $mv2y (i32.add (local.get $mv0y) (i32.const -210)))
              )
            )
          )
        )

        ;; Store 32-byte CU descriptor at CPMV_BASE + cu_idx * 32
        (local.set $base (i32.add (global.get $CPMV_BASE) (i32.shl (local.get $cu_idx) (i32.const 5))))
        (i32.store (local.get $base) (local.get $mode))
        (i32.store (i32.add (local.get $base) (i32.const 4)) (local.get $mv0x))
        (i32.store (i32.add (local.get $base) (i32.const 8)) (local.get $mv0y))
        (i32.store (i32.add (local.get $base) (i32.const 12)) (local.get $mv1x))
        (i32.store (i32.add (local.get $base) (i32.const 16)) (local.get $mv1y))
        (i32.store (i32.add (local.get $base) (i32.const 20)) (local.get $mv2x))
        (i32.store (i32.add (local.get $base) (i32.const 24)) (local.get $mv2y))
        (i32.store (i32.add (local.get $base) (i32.const 28)) (local.get $prof))

        (local.set $cu_idx (i32.add (local.get $cu_idx) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Validate affine shear & Jacobian determinant (throws Wasm 3.0 exceptions!)
  ;; Parameters dxdx, dydx, dxdy, dydy are in 1/256-pel per pel (= dMV in 1/16
  ;; across a 16-pel CU).
  ;; ==========================================================================
  (func $validate_affine_model
    (param $cu_idx i32)
    (param $dxdx i32) (param $dydx i32)
    (param $dxdy i32) (param $dydy i32)
    (local $max_s i32)
    (local $t i32)
    (local $det i32)

    ;; Max absolute shear component
    (local.set $max_s (call $iabs (local.get $dxdx)))
    (local.set $t (call $iabs (local.get $dydx)))
    (if (i32.gt_s (local.get $t) (local.get $max_s)) (then (local.set $max_s (local.get $t))))
    (local.set $t (call $iabs (local.get $dxdy)))
    (if (i32.gt_s (local.get $t) (local.get $max_s)) (then (local.set $max_s (local.get $t))))
    (local.set $t (call $iabs (local.get $dydy)))
    (if (i32.gt_s (local.get $t) (local.get $max_s)) (then (local.set $max_s (local.get $t))))

    ;; Enforce AV1/VVC hardware warper shear bound
    (if (i32.gt_s (local.get $max_s) (global.get $SHEAR_LIMIT))
      (then (throw $shear_overflow (local.get $cu_idx) (local.get $max_s)))
    )

    ;; Enforce non-degenerate Jacobian: det = (256 + dxdx)*(256 + dydy) - dydx*dxdy
    (local.set $det (i32.sub
      (i32.mul (i32.add (i32.const 256) (local.get $dxdx)) (i32.add (i32.const 256) (local.get $dydy)))
      (i32.mul (local.get $dydx) (local.get $dxdy))
    ))
    (if (i32.le_s (local.get $det) (global.get $MIN_JACOBIAN))
      (then (throw $degenerate_jacobian (local.get $det)))
    )
  )

  ;; ==========================================================================
  ;; 8-tap horizontal FIR filter at padded reference (ix, iy) with phase (0..15)
  ;; Fast path assumes ix in [4..154] and iy in [0..159] (bounds checked by caller).
  ;; Returns unrounded 6-bit-scaled sum (filter sum = 64).
  ;; ==========================================================================
  (func $fir8_horiz_fast (param $ix i32) (param $iy i32) (param $phase i32) (result i32)
    (local $ref_row i32)
    (local $f_off i32)
    (local $sum i32)

    (local.set $ref_row (i32.add
      (global.get $REF_BASE)
      (i32.add (i32.mul (local.get $iy) (i32.const 160)) (i32.sub (local.get $ix) (i32.const 3)))
    ))
    (local.set $f_off (i32.shl (local.get $phase) (i32.const 3)))

    ;; Unrolled 8-tap VVC DCT-IF dot product
    (local.set $sum (i32.mul (i32.load8_u (local.get $ref_row)) (i32.load8_s (local.get $f_off))))
    (local.set $sum (i32.add (local.get $sum) (i32.mul (i32.load8_u (i32.add (local.get $ref_row) (i32.const 1))) (i32.load8_s (i32.add (local.get $f_off) (i32.const 1))))))
    (local.set $sum (i32.add (local.get $sum) (i32.mul (i32.load8_u (i32.add (local.get $ref_row) (i32.const 2))) (i32.load8_s (i32.add (local.get $f_off) (i32.const 2))))))
    (local.set $sum (i32.add (local.get $sum) (i32.mul (i32.load8_u (i32.add (local.get $ref_row) (i32.const 3))) (i32.load8_s (i32.add (local.get $f_off) (i32.const 3))))))
    (local.set $sum (i32.add (local.get $sum) (i32.mul (i32.load8_u (i32.add (local.get $ref_row) (i32.const 4))) (i32.load8_s (i32.add (local.get $f_off) (i32.const 4))))))
    (local.set $sum (i32.add (local.get $sum) (i32.mul (i32.load8_u (i32.add (local.get $ref_row) (i32.const 5))) (i32.load8_s (i32.add (local.get $f_off) (i32.const 5))))))
    (local.set $sum (i32.add (local.get $sum) (i32.mul (i32.load8_u (i32.add (local.get $ref_row) (i32.const 6))) (i32.load8_s (i32.add (local.get $f_off) (i32.const 6))))))
    (i32.add (local.get $sum) (i32.mul (i32.load8_u (i32.add (local.get $ref_row) (i32.const 7))) (i32.load8_s (i32.add (local.get $f_off) (i32.const 7)))))
  )

  ;; Clamped-border 8-tap horizontal FIR (invoked from $mv_oob exception handler)
  (func $fir8_horiz_clamped (param $ix i32) (param $iy i32) (param $phase i32) (result i32)
    (local $cy i32)
    (local $cx i32)
    (local $row_base i32)
    (local $f_off i32)
    (local $k i32)
    (local $sum i32)

    (local.set $cy (call $clamp (local.get $iy) (i32.const 0) (i32.const 159)))
    (local.set $row_base (i32.add (global.get $REF_BASE) (i32.mul (local.get $cy) (i32.const 160))))
    (local.set $f_off (i32.shl (local.get $phase) (i32.const 3)))
    (local.set $sum (i32.const 0))
    (local.set $k (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $k) (i32.const 8)))
        (local.set $cx (call $clamp (i32.add (i32.sub (local.get $ix) (i32.const 3)) (local.get $k)) (i32.const 0) (i32.const 159)))
        (local.set $sum (i32.add (local.get $sum)
          (i32.mul
            (i32.load8_u (i32.add (local.get $row_base) (local.get $cx)))
            (i32.load8_s (i32.add (local.get $f_off) (local.get $k)))
          )
        ))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $sum)
  )

  ;; ==========================================================================
  ;; Warp a single 4x4 subblock with 8-tap separable DCT-IF + per-row/col shear
  ;; When $prof != 0, computes a 6x6 extended subblock (13x6 intermediate)
  ;; and applies VVC PROF optical-flow gradient refinement.
  ;; Fast version checks bounds and throws $mv_oob if outside padded frame.
  ;; ==========================================================================
  (func $warp_subblock_core
    (param $sb_x i32) (param $sb_y i32)
    (param $mvx_q4 i32) (param $mvy_q4 i32)
    (param $dxdx i32) (param $dydx i32)
    (param $dxdy i32) (param $dydy i32)
    (param $prof i32) (param $allow_clamped i32)
    (result i64)

    (local $dim i32)         ;; 6 if PROF, 4 otherwise
    (local $start i32)       ;; -1 if PROF, 0 otherwise
    (local $h_rows i32)      ;; dim + 7 (13 or 11)
    (local $base_x i32)      ;; padded reference integer x
    (local $base_y i32)      ;; padded reference integer y
    (local $fx0 i32)         ;; initial horizontal phase (0..15)
    (local $fy0 i32)         ;; initial vertical phase (0..15)
    (local $r i32)
    (local $c i32)
    (local $rx i32)
    (local $ry i32)
    (local $ph_x i32)
    (local $ph_y i32)
    (local $hval i32)
    (local $vsum i32)
    (local $k i32)
    (local $f_off i32)
    (local $tmp_idx i32)
    (local $val i32)
    (local $gx i32)
    (local $gy i32)
    (local $dvx i32)
    (local $dvy i32)
    (local $dx2 i32)
    (local $dy2 i32)
    (local $delta i32)
    (local $dst_off i32)
    (local $tgt_off i32)
    (local $sad i64)
    (local $ex i32)
    (local $ey i32)
    (local $ext_off i32)

    (local.set $dim (select (i32.const 6) (i32.const 4) (local.get $prof)))
    (local.set $start (select (i32.const -1) (i32.const 0) (local.get $prof)))
    (local.set $h_rows (i32.add (local.get $dim) (i32.const 7)))

    ;; Convert 1/16-pel MV to integer pel + fractional phase (0..15)
    ;; Using floor arithmetic shift right by 4
    (local.set $base_x (i32.add (i32.add (local.get $sb_x) (i32.const 16)) (i32.shr_s (local.get $mvx_q4) (i32.const 4))))
    (local.set $base_y (i32.add (i32.add (local.get $sb_y) (i32.const 16)) (i32.shr_s (local.get $mvy_q4) (i32.const 4))))
    (local.set $fx0 (i32.and (local.get $mvx_q4) (i32.const 15)))
    (local.set $fy0 (i32.and (local.get $mvy_q4) (i32.const 15)))

    ;; Fast-path OOB guard: need [base_x - 4 .. base_x + 9] and [base_y - 4 .. base_y + 9] within [0..159]
    (if (i32.eqz (local.get $allow_clamped))
      (then
        (if (i32.or
              (i32.or (i32.lt_s (local.get $base_x) (i32.const 5)) (i32.gt_s (local.get $base_x) (i32.const 149)))
              (i32.or (i32.lt_s (local.get $base_y) (i32.const 5)) (i32.gt_s (local.get $base_y) (i32.const 149)))
            )
          (then (throw $mv_oob (local.get $base_x) (local.get $base_y)))
        )
      )
    )

    ;; ------------------------------------------------------------------------
    ;; Stage 1: Horizontal 8-tap FIR pass (h_rows x dim -> TMP_H_BASE i16)
    ;; Incorporates local horizontal shear (dxdx * dx + dxdy * dy) into phase!
    ;; ------------------------------------------------------------------------
    (local.set $r (i32.const 0))
    (block $hr_done
      (loop $hr_lp
        (br_if $hr_done (i32.ge_u (local.get $r) (local.get $h_rows)))
        (local.set $ry (i32.add (i32.add (local.get $base_y) (local.get $start)) (i32.sub (local.get $r) (i32.const 3))))
        (local.set $c (i32.const 0))
        (block $hc_done
          (loop $hc_lp
            (br_if $hc_done (i32.ge_u (local.get $c) (local.get $dim)))
            (local.set $rx (i32.add (i32.add (local.get $base_x) (local.get $start)) (local.get $c)))

            ;; Per-pixel warped horizontal sub-pel phase (AV1/VVC shear term)
            (local.set $ph_x (i32.add
              (local.get $fx0)
              (i32.shr_s
                (i32.add
                  (i32.mul (local.get $dxdx) (i32.sub (local.get $c) (i32.const 2)))
                  (i32.mul (local.get $dxdy) (i32.sub (local.get $r) (i32.const 5)))
                )
                (i32.const 4)
              )
            ))
            ;; Carry integer pel shift from shear phase
            (local.set $rx (i32.add (local.get $rx) (i32.shr_s (local.get $ph_x) (i32.const 4))))
            (local.set $ph_x (i32.and (local.get $ph_x) (i32.const 15)))

            ;; Apply 8-tap horizontal filter (fast or clamped)
            (if (i32.or (local.get $allow_clamped)
                  (i32.or (i32.lt_s (local.get $rx) (i32.const 3)) (i32.gt_s (local.get $rx) (i32.const 155))))
              (then (local.set $hval (call $fir8_horiz_clamped (local.get $rx) (local.get $ry) (local.get $ph_x))))
              (else
                (if (i32.or (i32.lt_s (local.get $ry) (i32.const 0)) (i32.gt_s (local.get $ry) (i32.const 159)))
                  (then (local.set $hval (call $fir8_horiz_clamped (local.get $rx) (local.get $ry) (local.get $ph_x))))
                  (else (local.set $hval (call $fir8_horiz_fast (local.get $rx) (local.get $ry) (local.get $ph_x))))
                )
              )
            )

            ;; Store intermediate i16 at TMP_H_BASE + (r * 6 + c) * 2
            (local.set $tmp_idx (i32.shl (i32.add (i32.mul (local.get $r) (i32.const 6)) (local.get $c)) (i32.const 1)))
            (i32.store16 (i32.add (global.get $TMP_H_BASE) (local.get $tmp_idx)) (local.get $hval))

            (local.set $c (i32.add (local.get $c) (i32.const 1)))
            (br $hc_lp)
          )
        )
        (local.set $r (i32.add (local.get $r) (i32.const 1)))
        (br $hr_lp)
      )
    )

    ;; ------------------------------------------------------------------------
    ;; Stage 2: Vertical 8-tap FIR pass (dim x dim -> TMP_EXT_BASE i16)
    ;; Incorporates local vertical shear (dydx * dx + dydy * dy) into phase!
    ;; ------------------------------------------------------------------------
    (local.set $r (i32.const 0))
    (block $vr_done
      (loop $vr_lp
        (br_if $vr_done (i32.ge_u (local.get $r) (local.get $dim)))
        (local.set $c (i32.const 0))
        (block $vc_done
          (loop $vc_lp
            (br_if $vc_done (i32.ge_u (local.get $c) (local.get $dim)))

            (local.set $ph_y (i32.and
              (i32.add
                (local.get $fy0)
                (i32.shr_s
                  (i32.add
                    (i32.mul (local.get $dydx) (i32.sub (local.get $c) (i32.const 2)))
                    (i32.mul (local.get $dydy) (i32.sub (local.get $r) (i32.const 2)))
                  )
                  (i32.const 4)
                )
              )
              (i32.const 15)
            ))
            (local.set $f_off (i32.shl (local.get $ph_y) (i32.const 3)))

            (local.set $vsum (i32.const 0))
            (local.set $k (i32.const 0))
            (block $vk_done
              (loop $vk_lp
                (br_if $vk_done (i32.ge_u (local.get $k) (i32.const 8)))
                (local.set $tmp_idx (i32.shl
                  (i32.add (i32.mul (i32.add (local.get $r) (local.get $k)) (i32.const 6)) (local.get $c))
                  (i32.const 1)
                ))
                (local.set $vsum (i32.add (local.get $vsum)
                  (i32.mul
                    (i32.load16_s (i32.add (global.get $TMP_H_BASE) (local.get $tmp_idx)))
                    (i32.load8_s (i32.add (local.get $f_off) (local.get $k)))
                  )
                ))
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $vk_lp)
              )
            )

            ;; Round by 12 bits (6 + 6 from two 64-sum 8-tap filters) and clamp
            (local.set $val (call $clamp
              (i32.shr_s (i32.add (local.get $vsum) (i32.const 2048)) (i32.const 12))
              (i32.const 0) (i32.const 255)
            ))
            (local.set $ext_off (i32.add (global.get $TMP_EXT_BASE)
              (i32.shl (i32.add (i32.mul (local.get $r) (i32.const 6)) (local.get $c)) (i32.const 1))))
            (i32.store16 (local.get $ext_off) (local.get $val))

            (local.set $c (i32.add (local.get $c) (i32.const 1)))
            (br $vc_lp)
          )
        )
        (local.set $r (i32.add (local.get $r) (i32.const 1)))
        (br $vr_lp)
      )
    )

    ;; ------------------------------------------------------------------------
    ;; Stage 3: Write final 4x4 subblock to REC_BASE (+ VVC PROF if enabled)
    ;; and accumulate prediction residual SAD against TGT_BASE.
    ;; ------------------------------------------------------------------------
    (local.set $sad (i64.const 0))
    (local.set $r (i32.const 0))
    (block $wr_done
      (loop $wr_lp
        (br_if $wr_done (i32.ge_u (local.get $r) (i32.const 4)))
        (local.set $ey (select (i32.add (local.get $r) (i32.const 1)) (local.get $r) (local.get $prof)))
        (local.set $dy2 (i32.sub (i32.shl (local.get $r) (i32.const 1)) (i32.const 3)))

        (local.set $c (i32.const 0))
        (block $wc_done
          (loop $wc_lp
            (br_if $wc_done (i32.ge_u (local.get $c) (i32.const 4)))
            (local.set $ex (select (i32.add (local.get $c) (i32.const 1)) (local.get $c) (local.get $prof)))
            (local.set $ext_off (i32.add (global.get $TMP_EXT_BASE)
              (i32.shl (i32.add (i32.mul (local.get $ey) (i32.const 6)) (local.get $ex)) (i32.const 1))))
            (local.set $val (i32.load16_s (local.get $ext_off)))

            ;; Apply VVC PROF optical-flow refinement on 6x6 extended neighborhood
            (if (local.get $prof)
              (then
                (local.set $gx (i32.shr_s
                  (i32.sub
                    (i32.load16_s (i32.add (local.get $ext_off) (i32.const 2)))
                    (i32.load16_s (i32.sub (local.get $ext_off) (i32.const 2)))
                  )
                  (i32.const 1)
                ))
                (local.set $gy (i32.shr_s
                  (i32.sub
                    (i32.load16_s (i32.add (local.get $ext_off) (i32.const 12)))
                    (i32.load16_s (i32.sub (local.get $ext_off) (i32.const 12)))
                  )
                  (i32.const 1)
                ))
                (local.set $dx2 (i32.sub (i32.shl (local.get $c) (i32.const 1)) (i32.const 3)))
                (local.set $dvx (i32.shr_s
                  (i32.add (i32.mul (local.get $dxdx) (local.get $dx2)) (i32.mul (local.get $dxdy) (local.get $dy2)))
                  (i32.const 5)
                ))
                (local.set $dvy (i32.shr_s
                  (i32.add (i32.mul (local.get $dydx) (local.get $dx2)) (i32.mul (local.get $dydy) (local.get $dy2)))
                  (i32.const 5)
                ))
                (local.set $delta (call $clamp
                  (i32.shr_s
                    (i32.add (i32.add (i32.mul (local.get $gx) (local.get $dvx)) (i32.mul (local.get $gy) (local.get $dvy))) (i32.const 32))
                    (i32.const 6)
                  )
                  (i32.const -32) (i32.const 32)
                ))
                (global.set $prof_energy (i64.add (global.get $prof_energy) (i64.extend_i32_u (call $iabs (local.get $delta)))))
                (local.set $val (call $clamp (i32.add (local.get $val) (local.get $delta)) (i32.const 0) (i32.const 255)))
              )
            )

            ;; Store reconstructed pixel and accumulate SAD against target frame
            (local.set $dst_off (i32.add
              (i32.shl (i32.add (local.get $sb_y) (local.get $r)) (i32.const 7))
              (i32.add (local.get $sb_x) (local.get $c))
            ))
            (i32.store8 (i32.add (global.get $REC_BASE) (local.get $dst_off)) (local.get $val))
            (local.set $tgt_off (i32.add (global.get $TGT_BASE) (local.get $dst_off)))
            (local.set $sad (i64.add (local.get $sad)
              (i64.extend_i32_u (call $iabs (i32.sub (local.get $val) (i32.load8_u (local.get $tgt_off)))))))

            (local.set $c (i32.add (local.get $c) (i32.const 1)))
            (br $wc_lp)
          )
        )
        (local.set $r (i32.add (local.get $r) (i32.const 1)))
        (br $wr_lp)
      )
    )
    (local.get $sad)
  )

  ;; ==========================================================================
  ;; Tail-recursive 4x4 subblock chain across all 16 subblocks of a 16x16 CU
  ;; Uses try_table to catch $mv_oob and seamlessly recover with clamped FIR,
  ;; then tail-calls itself via return_call!
  ;; ==========================================================================
  (func $warp_subblock_chain
    (param $cu_x i32) (param $cu_y i32) (param $sb_idx i32)
    (param $mv0x i32) (param $mv0y i32)
    (param $dxdx i32) (param $dydx i32)
    (param $dxdy i32) (param $dydy i32)
    (param $prof i32) (param $acc_sad i64)
    (result i64)

    (local $sx i32)
    (local $sy i32)
    (local $cx i32)
    (local $cy i32)
    (local $mvx i32)
    (local $mvy i32)
    (local $sb_sad i64)

    (if (i32.ge_u (local.get $sb_idx) (i32.const 16))
      (then (return (local.get $acc_sad)))
    )

    ;; Subblock local offsets (0, 4, 8, 12) and center (+2, +2)
    (local.set $sx (i32.shl (i32.and (local.get $sb_idx) (i32.const 3)) (i32.const 2)))
    (local.set $sy (i32.shl (i32.shr_u (local.get $sb_idx) (i32.const 2)) (i32.const 2)))
    (local.set $cx (i32.add (local.get $sx) (i32.const 2)))
    (local.set $cy (i32.add (local.get $sy) (i32.const 2)))

    ;; Derive 4x4 subblock center MV from affine derivatives (1/16-pel)
    (local.set $mvx (i32.add (local.get $mv0x)
      (i32.shr_s
        (i32.add (i32.mul (local.get $dxdx) (local.get $cx)) (i32.mul (local.get $dxdy) (local.get $cy)))
        (i32.const 4)
      )
    ))
    (local.set $mvy (i32.add (local.get $mv0y)
      (i32.shr_s
        (i32.add (i32.mul (local.get $dydx) (local.get $cx)) (i32.mul (local.get $dydy) (local.get $cy)))
        (i32.const 4)
      )
    ))

    ;; Execute fast 8-tap subblock warp; catch $mv_oob and fall back to clamped border FIR
    (block $after_sb
      (block $on_oob (result i32 i32)
        (try_table (catch $mv_oob $on_oob)
          (local.set $sb_sad (call $warp_subblock_core
            (i32.add (local.get $cu_x) (local.get $sx))
            (i32.add (local.get $cu_y) (local.get $sy))
            (local.get $mvx) (local.get $mvy)
            (local.get $dxdx) (local.get $dydx)
            (local.get $dxdy) (local.get $dydy)
            (local.get $prof) (i32.const 0)
          ))
          (br $after_sb)
        )
        (unreachable)
      )
      ;; Caught ($mv_oob rx ry) -> drop coords, increment counter, run clamped warp
      (drop)
      (drop)
      (global.set $oob_clamps (i32.add (global.get $oob_clamps) (i32.const 1)))
      (local.set $sb_sad (call $warp_subblock_core
        (i32.add (local.get $cu_x) (local.get $sx))
        (i32.add (local.get $cu_y) (local.get $sy))
        (local.get $mvx) (local.get $mvy)
        (local.get $dxdx) (local.get $dydx)
        (local.get $dxdy) (local.get $dydy)
        (local.get $prof) (i32.const 1)
      ))
    )

    ;; Tail-call next 4x4 subblock in this 16x16 CU!
    (return_call $warp_subblock_chain
      (local.get $cu_x) (local.get $cu_y)
      (i32.add (local.get $sb_idx) (i32.const 1))
      (local.get $mv0x) (local.get $mv0y)
      (local.get $dxdx) (local.get $dydx)
      (local.get $dxdy) (local.get $dydy)
      (local.get $prof)
      (i64.add (local.get $acc_sad) (local.get $sb_sad))
    )
  )

  ;; ==========================================================================
  ;; CU Workers (dispatched via return_call_indirect on $cu_dispatch table)
  ;; Each worker validates affine parameters (throwing on illegal shear or
  ;; singular Jacobian), warps all 16 4x4 subblocks, and tail-calls back to
  ;; $process_cu_chain for the next CU!
  ;; ==========================================================================

  ;; Mode 0: 6-parameter 3-CPMV affine warper
  (func $cu_affine_6param (type $cu_worker_fn)
    (param $cu_idx i32) (param $pass i32) (param $acc_hash i64) (param $acc_sad i64)
    (result i64 i64)
    (local $base i32)
    (local $cu_x i32) (local $cu_y i32)
    (local $mv0x i32) (local $mv0y i32)
    (local $dxdx i32) (local $dydx i32)
    (local $dxdy i32) (local $dydy i32)
    (local $cu_sad i64)

    (local.set $base (i32.add (global.get $CPMV_BASE) (i32.shl (local.get $cu_idx) (i32.const 5))))
    (local.set $cu_x (i32.shl (i32.and (local.get $cu_idx) (i32.const 7)) (i32.const 4)))
    (local.set $cu_y (i32.shl (i32.shr_u (local.get $cu_idx) (i32.const 3)) (i32.const 4)))

    (local.set $mv0x (i32.load (i32.add (local.get $base) (i32.const 4))))
    (local.set $mv0y (i32.load (i32.add (local.get $base) (i32.const 8))))
    (local.set $dxdx (i32.sub (i32.load (i32.add (local.get $base) (i32.const 12))) (local.get $mv0x)))
    (local.set $dydx (i32.sub (i32.load (i32.add (local.get $base) (i32.const 16))) (local.get $mv0y)))
    (local.set $dxdy (i32.sub (i32.load (i32.add (local.get $base) (i32.const 20))) (local.get $mv0x)))
    (local.set $dydy (i32.sub (i32.load (i32.add (local.get $base) (i32.const 24))) (local.get $mv0y)))

    ;; Enforce shear & Jacobian invariants (may throw $shear_overflow or $degenerate_jacobian)
    (call $validate_affine_model (local.get $cu_idx) (local.get $dxdx) (local.get $dydx) (local.get $dxdy) (local.get $dydy))

    (local.set $cu_sad (call $warp_subblock_chain
      (local.get $cu_x) (local.get $cu_y) (i32.const 0)
      (local.get $mv0x) (local.get $mv0y)
      (local.get $dxdx) (local.get $dydx) (local.get $dxdy) (local.get $dydy)
      (i32.const 0) (i64.const 0)
    ))

    (return_call $process_cu_chain
      (i32.add (local.get $cu_idx) (i32.const 1))
      (local.get $pass)
      (call $fnv_mix (local.get $acc_hash) (i64.xor (local.get $cu_sad) (i64.extend_i32_u (local.get $cu_idx))))
      (i64.add (local.get $acc_sad) (local.get $cu_sad))
    )
  )

  ;; Mode 1: 4-parameter 2-CPMV similarity warper (dxdy = -dydx, dydy = dxdx)
  (func $cu_affine_4param (type $cu_worker_fn)
    (param $cu_idx i32) (param $pass i32) (param $acc_hash i64) (param $acc_sad i64)
    (result i64 i64)
    (local $base i32)
    (local $cu_x i32) (local $cu_y i32)
    (local $mv0x i32) (local $mv0y i32)
    (local $dxdx i32) (local $dydx i32)
    (local $dxdy i32) (local $dydy i32)
    (local $prof i32)
    (local $cu_sad i64)

    (local.set $base (i32.add (global.get $CPMV_BASE) (i32.shl (local.get $cu_idx) (i32.const 5))))
    (local.set $cu_x (i32.shl (i32.and (local.get $cu_idx) (i32.const 7)) (i32.const 4)))
    (local.set $cu_y (i32.shl (i32.shr_u (local.get $cu_idx) (i32.const 3)) (i32.const 4)))

    (local.set $mv0x (i32.load (i32.add (local.get $base) (i32.const 4))))
    (local.set $mv0y (i32.load (i32.add (local.get $base) (i32.const 8))))
    (local.set $dxdx (i32.sub (i32.load (i32.add (local.get $base) (i32.const 12))) (local.get $mv0x)))
    (local.set $dydx (i32.sub (i32.load (i32.add (local.get $base) (i32.const 16))) (local.get $mv0y)))
    ;; Similarity constraint: 2 control points define full isotropic zoom + rotation
    (local.set $dxdy (i32.sub (i32.const 0) (local.get $dydx)))
    (local.set $dydy (local.get $dxdx))
    (local.set $prof (i32.load (i32.add (local.get $base) (i32.const 28))))

    (call $validate_affine_model (local.get $cu_idx) (local.get $dxdx) (local.get $dydx) (local.get $dxdy) (local.get $dydy))

    (local.set $cu_sad (call $warp_subblock_chain
      (local.get $cu_x) (local.get $cu_y) (i32.const 0)
      (local.get $mv0x) (local.get $mv0y)
      (local.get $dxdx) (local.get $dydx) (local.get $dxdy) (local.get $dydy)
      (local.get $prof) (i64.const 0)
    ))

    (return_call $process_cu_chain
      (i32.add (local.get $cu_idx) (i32.const 1))
      (local.get $pass)
      (call $fnv_mix (local.get $acc_hash) (i64.add (local.get $cu_sad) (i64.const 0x4146)))
      (i64.add (local.get $acc_sad) (local.get $cu_sad))
    )
  )

  ;; Mode 2: Standard 8-tap fractional translational MC (also exception fallback!)
  (func $cu_translational_8tap (type $cu_worker_fn)
    (param $cu_idx i32) (param $pass i32) (param $acc_hash i64) (param $acc_sad i64)
    (result i64 i64)
    (local $base i32)
    (local $cu_x i32) (local $cu_y i32)
    (local $mv0x i32) (local $mv0y i32)
    (local $cu_sad i64)

    (local.set $base (i32.add (global.get $CPMV_BASE) (i32.shl (local.get $cu_idx) (i32.const 5))))
    (local.set $cu_x (i32.shl (i32.and (local.get $cu_idx) (i32.const 7)) (i32.const 4)))
    (local.set $cu_y (i32.shl (i32.shr_u (local.get $cu_idx) (i32.const 3)) (i32.const 4)))
    (local.set $mv0x (i32.load (i32.add (local.get $base) (i32.const 4))))
    (local.set $mv0y (i32.load (i32.add (local.get $base) (i32.const 8))))

    (local.set $cu_sad (call $warp_subblock_chain
      (local.get $cu_x) (local.get $cu_y) (i32.const 0)
      (local.get $mv0x) (local.get $mv0y)
      (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0)
      (i32.const 0) (i64.const 0)
    ))

    (return_call $process_cu_chain
      (i32.add (local.get $cu_idx) (i32.const 1))
      (local.get $pass)
      (call $fnv_mix (local.get $acc_hash) (i64.xor (local.get $cu_sad) (i64.const 0x5452)))
      (i64.add (local.get $acc_sad) (local.get $cu_sad))
    )
  )

  ;; Mode 3: Full 6-parameter 3-CPMV affine warper + VVC PROF refinement
  (func $cu_affine_6param_prof (type $cu_worker_fn)
    (param $cu_idx i32) (param $pass i32) (param $acc_hash i64) (param $acc_sad i64)
    (result i64 i64)
    (local $base i32)
    (local $cu_x i32) (local $cu_y i32)
    (local $mv0x i32) (local $mv0y i32)
    (local $dxdx i32) (local $dydx i32)
    (local $dxdy i32) (local $dydy i32)
    (local $cu_sad i64)

    (local.set $base (i32.add (global.get $CPMV_BASE) (i32.shl (local.get $cu_idx) (i32.const 5))))
    (local.set $cu_x (i32.shl (i32.and (local.get $cu_idx) (i32.const 7)) (i32.const 4)))
    (local.set $cu_y (i32.shl (i32.shr_u (local.get $cu_idx) (i32.const 3)) (i32.const 4)))

    (local.set $mv0x (i32.load (i32.add (local.get $base) (i32.const 4))))
    (local.set $mv0y (i32.load (i32.add (local.get $base) (i32.const 8))))
    (local.set $dxdx (i32.sub (i32.load (i32.add (local.get $base) (i32.const 12))) (local.get $mv0x)))
    (local.set $dydx (i32.sub (i32.load (i32.add (local.get $base) (i32.const 16))) (local.get $mv0y)))
    (local.set $dxdy (i32.sub (i32.load (i32.add (local.get $base) (i32.const 20))) (local.get $mv0x)))
    (local.set $dydy (i32.sub (i32.load (i32.add (local.get $base) (i32.const 24))) (local.get $mv0y)))

    (call $validate_affine_model (local.get $cu_idx) (local.get $dxdx) (local.get $dydx) (local.get $dxdy) (local.get $dydy))

    (local.set $cu_sad (call $warp_subblock_chain
      (local.get $cu_x) (local.get $cu_y) (i32.const 0)
      (local.get $mv0x) (local.get $mv0y)
      (local.get $dxdx) (local.get $dydx) (local.get $dxdy) (local.get $dydy)
      (i32.const 1) (i64.const 0)
    ))

    (return_call $process_cu_chain
      (i32.add (local.get $cu_idx) (i32.const 1))
      (local.get $pass)
      (call $fnv_mix (local.get $acc_hash) (i64.xor (local.get $cu_sad) (i64.const 0x5052)))
      (i64.add (local.get $acc_sad) (local.get $cu_sad))
    )
  )

  ;; ==========================================================================
  ;; CU Dispatcher Chain (Wasm 3.0 try_table + return_call_indirect)
  ;; Wraps each CU dispatch in exception handlers for $shear_overflow and
  ;; $degenerate_jacobian; on fault, re-dispatches cleanly via translational MC!
  ;; ==========================================================================
  (func $process_cu_chain
    (param $cu_idx i32) (param $pass i32)
    (param $acc_hash i64) (param $acc_sad i64)
    (result i64 i64)

    (local $base i32)
    (local $mode i32)
    (local $fault_cu i32)
    (local $fault_val i32)

    (if (i32.ge_u (local.get $cu_idx) (global.get $CU_COUNT))
      (then (return (local.get $acc_hash) (local.get $acc_sad)))
    )

    (local.set $base (i32.add (global.get $CPMV_BASE) (i32.shl (local.get $cu_idx) (i32.const 5))))
    (local.set $mode (i32.and (i32.load (local.get $base)) (i32.const 3)))

    ;; Dispatch mode with Wasm 3.0 try_table around affine validation
    (block $on_degen (result i32)
      (block $on_shear (result i32 i32)
        (try_table
          (catch $shear_overflow $on_shear)
          (catch $degenerate_jacobian $on_degen)
          ;; Tail-call-indirect into CU worker if mode == 2 (cannot throw),
          ;; or normal call_indirect when exception guard is active
          (if (i32.eq (local.get $mode) (i32.const 2))
            (then
              (return_call_indirect $cu_dispatch (type $cu_worker_fn)
                (local.get $cu_idx) (local.get $pass)
                (local.get $acc_hash) (local.get $acc_sad)
                (local.get $mode)
              )
            )
            (else
              (return (call_indirect $cu_dispatch (type $cu_worker_fn)
                (local.get $cu_idx) (local.get $pass)
                (local.get $acc_hash) (local.get $acc_sad)
                (local.get $mode)
              ))
            )
          )
        )
        (unreachable)
      )
      ;; Caught $shear_overflow(cu_idx, max_shear) -> record & tail-call fallback!
      (local.set $fault_val)
      (local.set $fault_cu)
      (global.set $shear_fallbacks (i32.add (global.get $shear_fallbacks) (i32.const 1)))
      (return_call_indirect $cu_dispatch (type $cu_worker_fn)
        (local.get $cu_idx) (local.get $pass)
        (call $fnv_mix (local.get $acc_hash) (i64.extend_i32_u (i32.xor (local.get $fault_cu) (local.get $fault_val))))
        (local.get $acc_sad)
        (i32.const 2)
      )
    )
    ;; Caught $degenerate_jacobian(det) -> record & tail-call translational fallback!
    (local.set $fault_val)
    (global.set $degen_fallbacks (i32.add (global.get $degen_fallbacks) (i32.const 1)))
    (return_call_indirect $cu_dispatch (type $cu_worker_fn)
      (local.get $cu_idx) (local.get $pass)
      (call $fnv_mix (local.get $acc_hash) (i64.extend_i32_s (local.get $fault_val)))
      (local.get $acc_sad)
      (i32.const 2)
    )
  )

  ;; ==========================================================================
  ;; Hash the reconstructed 128x128 frame and blend into reference for next pass
  ;; ==========================================================================
  (func $hash_and_update_ref (param $h i64) (result i64)
    (local $y i32)
    (local $x i32)
    (local $rec_off i32)
    (local $ref_off i32)
    (local $p_rec i32)
    (local $p_ref i32)
    (local $word i64)

    (local.set $y (i32.const 0))
    (block $yd
      (loop $yl
        (br_if $yd (i32.ge_u (local.get $y) (i32.const 128)))
        (local.set $x (i32.const 0))
        (block $xd
          (loop $xl
            (br_if $xd (i32.ge_u (local.get $x) (i32.const 128)))
            (local.set $rec_off (i32.add (global.get $REC_BASE)
              (i32.add (i32.shl (local.get $y) (i32.const 7)) (local.get $x))))
            ;; Fold 8 pixels at a time into FNV-1a hash
            (if (i32.eqz (i32.and (local.get $x) (i32.const 7)))
              (then
                (local.set $word (i64.load (local.get $rec_off)))
                (local.set $h (call $fnv_mix (local.get $h) (local.get $word)))
              )
            )
            ;; Blend 75% original reference + 25% warped output into reference core
            (local.set $ref_off (i32.add (global.get $REF_BASE)
              (i32.add (i32.mul (i32.add (local.get $y) (i32.const 16)) (i32.const 160)) (i32.add (local.get $x) (i32.const 16)))))
            (local.set $p_rec (i32.load8_u (local.get $rec_off)))
            (local.set $p_ref (i32.load8_u (local.get $ref_off)))
            (i32.store8 (local.get $ref_off)
              (i32.shr_u (i32.add (i32.mul (local.get $p_ref) (i32.const 3)) (local.get $p_rec)) (i32.const 2)))
            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (br $xl)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $yl)
      )
    )
    (call $pad_reference_borders)
    (local.get $h)
  )

  ;; ==========================================================================
  ;; Exported pure, idempotent benchmark entry point
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $pass i32)
    (local $hash i64)
    (local $total_sad i64)
    (local $pass_hash i64)
    (local $pass_sad i64)

    ;; Reset all mutable globals for strict double-invocation idempotence
    (global.set $shear_fallbacks (i32.const 0))
    (global.set $degen_fallbacks (i32.const 0))
    (global.set $oob_clamps (i32.const 0))
    (global.set $prof_energy (i64.const 0))

    (call $init_reference_frame)

    (local.set $hash (global.get $FNV_OFFSET))
    (local.set $total_sad (i64.const 0))
    (local.set $pass (i32.const 0))

    (block $passes_done
      (loop $passes_lp
        (br_if $passes_done (i32.ge_u (local.get $pass) (global.get $NUM_PASSES)))

        (call $generate_cpmv_field (local.get $pass))

        ;; Run full 64-CU affine warper chain (returns multi-value hash, sad)
        (call $process_cu_chain (i32.const 0) (local.get $pass) (local.get $hash) (i64.const 0))
        (local.set $pass_sad)
        (local.set $pass_hash)

        (local.set $hash (call $hash_and_update_ref (local.get $pass_hash)))
        (local.set $total_sad (i64.add (local.get $total_sad) (local.get $pass_sad)))

        (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
        (br $passes_lp)
      )
    )

    ;; Fold aggregate SAD, PROF energy, and exception recovery counters into final checksum
    (local.set $hash (call $fnv_mix (local.get $hash) (local.get $total_sad)))
    (local.set $hash (call $fnv_mix (local.get $hash) (global.get $prof_energy)))
    (local.set $hash (call $fnv_mix (local.get $hash) (i64.extend_i32_u (global.get $shear_fallbacks))))
    (local.set $hash (call $fnv_mix (local.get $hash) (i64.extend_i32_u (global.get $degen_fallbacks))))
    (local.set $hash (call $fnv_mix (local.get $hash) (i64.extend_i32_u (global.get $oob_clamps))))
    (local.get $hash)
  )
)
