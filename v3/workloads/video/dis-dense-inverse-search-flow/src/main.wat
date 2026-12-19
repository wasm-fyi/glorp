(module
  ;; ============================================================================
  ;; Kroeger Dense Inverse Search (DIS) Multi-Scale Optical Flow Engine (Wasm 3.0)
  ;;   - multi-memory: 3 isolated linear memories:
  ;;       $img_mem   : 3-level Gaussian image & spatial gradient pyramids + GT flow
  ;;       $flow_mem  : Dense flow (u, v), weighted patch accumulators, SOR buffers
  ;;       $patch_mem : 8x8 inverse-compositional patch buffers & level descriptors
  ;;   - relaxed-simd: f32x4.relaxed_madd, f32x4.relaxed_nmadd, f32x4.relaxed_min,
  ;;       f32x4.relaxed_max, i32x4.relaxed_trunc_f32x4_s, i32x4.relaxed_laneselect
  ;; ============================================================================

  ;; Memory 0: Multi-scale image & spatial gradient pyramids (1 MiB)
  ;;   L0 (96x96 = 36864 B): I0=0x00000, I1=0x09000, Ix=0x12000, Iy=0x1B000
  ;;   L1 (48x48 =  9216 B): I0=0x24000, I1=0x26400, Ix=0x28800, Iy=0x2AC00
  ;;   L2 (24x24 =  2304 B): I0=0x2D000, I1=0x2D900, Ix=0x2E200, Iy=0x2EB00
  ;;   Ground-truth L0 flow: GT_U=0x30000, GT_V=0x39000
  (memory $img_mem 16)

  ;; Memory 1: Dense optical flow, patch densification & variational SOR buffers (1 MiB)
  ;;   FLOW_U=0x00000, FLOW_V=0x09000, PREV_U=0x12000, PREV_V=0x1B000
  ;;   ACC_U =0x24000, ACC_V =0x2D000, ACC_W =0x36000
  ;;   DU_SOR=0x3F000, DV_SOR=0x48000
  ;;   WARP_I1=0x51000, WARP_IX=0x5A000, WARP_IY=0x63000
  (memory $flow_mem 16)

  ;; Memory 2: 8x8 Patch workspace for inverse compositional alignment (64 KiB)
  ;;   0x0000: T_patch[64]  (256 B)
  ;;   0x0100: Ix_patch[64] (256 B)
  ;;   0x0200: Iy_patch[64] (256 B)
  ;;   0x0300: W_patch[64]  (256 B) - warped I1
  ;;   0x0400: R_patch[64]  (256 B) - residual dI
  (memory $patch_mem 1)

  ;; ----------------------------------------------------------------------------
  ;; Fast deterministic polynomial cosine (zero transcendental imports)
  ;; ----------------------------------------------------------------------------
  (func $fast_cos (param $x f32) (result f32)
    (local $k f32)
    (local $t f32)
    (local $sign f32)
    (local $t2 f32)
    ;; Wrap x into [-pi, pi]
    (local.set $k (f32.nearest (f32.mul (local.get $x) (f32.const 0.15915494309189535))))
    (local.set $t (f32.sub (local.get $x) (f32.mul (local.get $k) (f32.const 6.283185307179586))))
    (local.set $sign (f32.const 1.0))
    (if (f32.gt (local.get $t) (f32.const 1.5707963267948966))
      (then
        (local.set $t (f32.sub (f32.const 3.141592653589793) (local.get $t)))
        (local.set $sign (f32.const -1.0))
      )
      (else
        (if (f32.lt (local.get $t) (f32.const -1.5707963267948966))
          (then
            (local.set $t (f32.sub (f32.const -3.141592653589793) (local.get $t)))
            (local.set $sign (f32.const -1.0))
          )
        )
      )
    )
    (local.set $t2 (f32.mul (local.get $t) (local.get $t)))
    ;; 1 - t^2/2 + t^4/24 - t^6/720
    (f32.mul
      (local.get $sign)
      (f32.add
        (f32.const 1.0)
        (f32.mul
          (local.get $t2)
          (f32.add
            (f32.const -0.5)
            (f32.mul
              (local.get $t2)
              (f32.add
                (f32.const 0.041666668)
                (f32.mul (local.get $t2) (f32.const -0.0013888889))
              )
            )
          )
        )
      )
    )
  )

  ;; Evaluates rich multi-frequency textured scene intensity at continuous (x, y)
  (func $scene_intensity (param $x f32) (param $y f32) (result f32)
    (local $v f32)
    (local $cx f32)
    (local $cy f32)
    (local $r f32)
    ;; Multi-orientation texture waves (strong non-collinear gradients for aperture problem)
    (local.set $v (f32.const 128.0))
    (local.set $v (f32.add (local.get $v) (f32.mul (f32.const 36.0) (call $fast_cos (f32.add (f32.mul (local.get $x) (f32.const 0.24)) (f32.mul (local.get $y) (f32.const 0.13)))))))
    (local.set $v (f32.add (local.get $v) (f32.mul (f32.const 30.0) (call $fast_cos (f32.sub (f32.mul (local.get $x) (f32.const 0.15)) (f32.mul (local.get $y) (f32.const 0.27)))))))
    (local.set $v (f32.add (local.get $v) (f32.mul (f32.const 22.0) (call $fast_cos (f32.add (f32.mul (local.get $x) (f32.const 0.43)) (f32.mul (local.get $y) (f32.const 0.39)))))))
    ;; Radial bullseye rings centered near (50, 46)
    (local.set $cx (f32.sub (local.get $x) (f32.const 50.0)))
    (local.set $cy (f32.sub (local.get $y) (f32.const 46.0)))
    (local.set $r (f32.sqrt (f32.add (f32.mul (local.get $cx) (local.get $cx)) (f32.mul (local.get $cy) (local.get $cy)))))
    (local.set $v (f32.add (local.get $v) (f32.mul (f32.const 26.0) (call $fast_cos (f32.mul (local.get $r) (f32.const 0.34))))))
    (local.get $v)
  )

  ;; ----------------------------------------------------------------------------
  ;; Synthesize 96x96 frame pair (I0, I1) with known piecewise-smooth ground-truth flow
  ;; ----------------------------------------------------------------------------
  (func $synthesize_frames
    (local $y i32)
    (local $x i32)
    (local $fx f32)
    (local $fy f32)
    (local $u f32)
    (local $v f32)
    (local $off i32)
    (local $blend f32)
    (local $dx f32)
    (local $dy f32)
    (local $r2 f32)

    (local.set $y (i32.const 0))
    (loop $ylp
      (local.set $fy (f32.convert_i32_s (local.get $y)))
      (local.set $x (i32.const 0))
      (loop $xlp
        (local.set $fx (f32.convert_i32_s (local.get $x)))
        (local.set $off (i32.shl (i32.add (i32.mul (local.get $y) (i32.const 96)) (local.get $x)) (i32.const 2)))

        ;; Smooth background motion (pan + subtle divergence)
        (local.set $u (f32.add (f32.const 1.75) (f32.mul (f32.const 0.014) (f32.sub (local.get $fx) (f32.const 48.0)))))
        (local.set $v (f32.add (f32.const -1.25) (f32.mul (f32.const 0.011) (f32.sub (local.get $fy) (f32.const 48.0)))))

        ;; Coherent moving foreground disc centered at (44, 44) with opposite motion
        (local.set $dx (f32.sub (local.get $fx) (f32.const 44.0)))
        (local.set $dy (f32.sub (local.get $fy) (f32.const 44.0)))
        (local.set $r2 (f32.add (f32.mul (local.get $dx) (local.get $dx)) (f32.mul (local.get $dy) (local.get $dy))))
        (if (f32.lt (local.get $r2) (f32.const 484.0))
          (then
            ;; Smooth radial transition inside radius 22
            (local.set $blend (f32.min (f32.const 1.0) (f32.mul (f32.sub (f32.const 22.0) (f32.sqrt (local.get $r2))) (f32.const 0.25))))
            (local.set $u (f32.add (f32.mul (f32.sub (f32.const 1.0) (local.get $blend)) (local.get $u)) (f32.mul (local.get $blend) (f32.const -2.35))))
            (local.set $v (f32.add (f32.mul (f32.sub (f32.const 1.0) (local.get $blend)) (local.get $v)) (f32.mul (local.get $blend) (f32.const 1.95))))
          )
        )

        ;; Store I0(x, y) and I1(x, y) = scene(x - u, y - v) so I1(x+u, y+v) == I0(x, y)
        (f32.store $img_mem (local.get $off) (call $scene_intensity (local.get $fx) (local.get $fy)))
        (f32.store $img_mem (i32.add (i32.const 0x09000) (local.get $off))
          (call $scene_intensity (f32.sub (local.get $fx) (local.get $u)) (f32.sub (local.get $fy) (local.get $v)))
        )
        ;; Store ground-truth flow
        (f32.store $img_mem (i32.add (i32.const 0x30000) (local.get $off)) (local.get $u))
        (f32.store $img_mem (i32.add (i32.const 0x39000) (local.get $off)) (local.get $v))

        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (br_if $xlp (i32.lt_s (local.get $x) (i32.const 96)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (br_if $ylp (i32.lt_s (local.get $y) (i32.const 96)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Gaussian 2x2 Box/Tent Downsample in $img_mem: (src_w x src_h) -> (dst_w x dst_h)
  ;; Uses 3x3 binomial kernel [1 2 1; 2 4 2; 1 2 1] / 16
  ;; ----------------------------------------------------------------------------
  (func $downsample_2x (param $src_base i32) (param $dst_base i32) (param $src_w i32) (param $src_h i32)
    (local $dst_w i32)
    (local $dst_h i32)
    (local $dy i32)
    (local $dx i32)
    (local $sy i32)
    (local $sx i32)
    (local $y0 i32)
    (local $y2 i32)
    (local $x0 i32)
    (local $x2 i32)
    (local $r0 i32)
    (local $r1 i32)
    (local $r2 i32)
    (local $sum f32)

    (local.set $dst_w (i32.shr_u (local.get $src_w) (i32.const 1)))
    (local.set $dst_h (i32.shr_u (local.get $src_h) (i32.const 1)))

    (local.set $dy (i32.const 0))
    (loop $ylp
      (local.set $sy (i32.shl (local.get $dy) (i32.const 1)))
      (local.set $y0 (select (i32.const 0) (i32.sub (local.get $sy) (i32.const 1)) (i32.le_s (local.get $sy) (i32.const 0))))
      (local.set $y2 (select (i32.sub (local.get $src_h) (i32.const 1)) (i32.add (local.get $sy) (i32.const 1)) (i32.ge_s (i32.add (local.get $sy) (i32.const 1)) (local.get $src_h))))
      (local.set $r0 (i32.add (local.get $src_base) (i32.shl (i32.mul (local.get $y0) (local.get $src_w)) (i32.const 2))))
      (local.set $r1 (i32.add (local.get $src_base) (i32.shl (i32.mul (local.get $sy) (local.get $src_w)) (i32.const 2))))
      (local.set $r2 (i32.add (local.get $src_base) (i32.shl (i32.mul (local.get $y2) (local.get $src_w)) (i32.const 2))))

      (local.set $dx (i32.const 0))
      (loop $xlp
        (local.set $sx (i32.shl (local.get $dx) (i32.const 1)))
        (local.set $x0 (i32.shl (select (i32.const 0) (i32.sub (local.get $sx) (i32.const 1)) (i32.le_s (local.get $sx) (i32.const 0))) (i32.const 2)))
        (local.set $x2 (i32.shl (select (i32.sub (local.get $src_w) (i32.const 1)) (i32.add (local.get $sx) (i32.const 1)) (i32.ge_s (i32.add (local.get $sx) (i32.const 1)) (local.get $src_w))) (i32.const 2)))
        (local.set $sx (i32.shl (local.get $sx) (i32.const 2)))

        (local.set $sum
          (f32.add
            (f32.add
              (f32.add (f32.load $img_mem (i32.add (local.get $r0) (local.get $x0))) (f32.load $img_mem (i32.add (local.get $r0) (local.get $x2))))
              (f32.mul (f32.const 2.0) (f32.load $img_mem (i32.add (local.get $r0) (local.get $sx))))
            )
            (f32.add
              (f32.add
                (f32.mul (f32.const 2.0) (f32.add (f32.load $img_mem (i32.add (local.get $r1) (local.get $x0))) (f32.load $img_mem (i32.add (local.get $r1) (local.get $x2)))))
                (f32.mul (f32.const 4.0) (f32.load $img_mem (i32.add (local.get $r1) (local.get $sx))))
              )
              (f32.add
                (f32.add (f32.load $img_mem (i32.add (local.get $r2) (local.get $x0))) (f32.load $img_mem (i32.add (local.get $r2) (local.get $x2))))
                (f32.mul (f32.const 2.0) (f32.load $img_mem (i32.add (local.get $r2) (local.get $sx))))
              )
            )
          )
        )
        (f32.store $img_mem
          (i32.add (local.get $dst_base) (i32.shl (i32.add (i32.mul (local.get $dy) (local.get $dst_w)) (local.get $dx)) (i32.const 2)))
          (f32.mul (local.get $sum) (f32.const 0.0625))
        )
        (local.set $dx (i32.add (local.get $dx) (i32.const 1)))
        (br_if $xlp (i32.lt_s (local.get $dx) (local.get $dst_w)))
      )
      (local.set $dy (i32.add (local.get $dy) (i32.const 1)))
      (br_if $ylp (i32.lt_s (local.get $dy) (local.get $dst_h)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Compute central-difference spatial gradients (Ix, Iy) in $img_mem
  ;; ----------------------------------------------------------------------------
  (func $compute_gradients (param $img_base i32) (param $ix_base i32) (param $iy_base i32) (param $w i32) (param $h i32)
    (local $y i32)
    (local $x i32)
    (local $xm i32)
    (local $xp i32)
    (local $ym i32)
    (local $yp i32)
    (local $row i32)
    (local $row_m i32)
    (local $row_p i32)
    (local $off i32)

    (local.set $y (i32.const 0))
    (loop $ylp
      (local.set $ym (select (i32.const 0) (i32.sub (local.get $y) (i32.const 1)) (i32.le_s (local.get $y) (i32.const 0))))
      (local.set $yp (select (i32.sub (local.get $h) (i32.const 1)) (i32.add (local.get $y) (i32.const 1)) (i32.ge_s (i32.add (local.get $y) (i32.const 1)) (local.get $h))))
      (local.set $row   (i32.mul (local.get $y) (local.get $w)))
      (local.set $row_m (i32.mul (local.get $ym) (local.get $w)))
      (local.set $row_p (i32.mul (local.get $yp) (local.get $w)))

      (local.set $x (i32.const 0))
      (loop $xlp
        (local.set $xm (select (i32.const 0) (i32.sub (local.get $x) (i32.const 1)) (i32.le_s (local.get $x) (i32.const 0))))
        (local.set $xp (select (i32.sub (local.get $w) (i32.const 1)) (i32.add (local.get $x) (i32.const 1)) (i32.ge_s (i32.add (local.get $x) (i32.const 1)) (local.get $w))))
        (local.set $off (i32.shl (i32.add (local.get $row) (local.get $x)) (i32.const 2)))

        (f32.store $img_mem (i32.add (local.get $ix_base) (local.get $off))
          (f32.mul (f32.const 0.5)
            (f32.sub
              (f32.load $img_mem (i32.add (local.get $img_base) (i32.shl (i32.add (local.get $row) (local.get $xp)) (i32.const 2))))
              (f32.load $img_mem (i32.add (local.get $img_base) (i32.shl (i32.add (local.get $row) (local.get $xm)) (i32.const 2))))
            )
          )
        )
        (f32.store $img_mem (i32.add (local.get $iy_base) (local.get $off))
          (f32.mul (f32.const 0.5)
            (f32.sub
              (f32.load $img_mem (i32.add (local.get $img_base) (i32.shl (i32.add (local.get $row_p) (local.get $x)) (i32.const 2))))
              (f32.load $img_mem (i32.add (local.get $img_base) (i32.shl (i32.add (local.get $row_m) (local.get $x)) (i32.const 2))))
            )
          )
        )
        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (br_if $xlp (i32.lt_s (local.get $x) (local.get $w)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (br_if $ylp (i32.lt_s (local.get $y) (local.get $h)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Bilinear sub-pixel sampler in $img_mem using relaxed-simd clamp + trunc
  ;; ----------------------------------------------------------------------------
  (func $bilinear_sample (param $base i32) (param $w i32) (param $h i32) (param $fx f32) (param $fy f32) (result f32)
    (local $v_coord v128)
    (local $v_max v128)
    (local $v_int v128)
    (local $ix i32)
    (local $iy i32)
    (local $wx f32)
    (local $wy f32)
    (local $cx f32)
    (local $cy f32)
    (local $r0 i32)
    (local $r1 i32)
    (local $v00 f32)
    (local $v10 f32)
    (local $v01 f32)
    (local $v11 f32)

    ;; Clamp (fx, fy) into [0, w - 1.001] x [0, h - 1.001] using relaxed-simd min/max
    (local.set $v_coord (f32x4.replace_lane 1 (f32x4.splat (local.get $fx)) (local.get $fy)))
    (local.set $v_max
      (f32x4.replace_lane 1
        (f32x4.splat (f32.sub (f32.convert_i32_s (local.get $w)) (f32.const 1.001)))
        (f32.sub (f32.convert_i32_s (local.get $h)) (f32.const 1.001))
      )
    )
    (local.set $v_coord
      (f32x4.relaxed_min
        (f32x4.relaxed_max (local.get $v_coord) (v128.const f32x4 0.0 0.0 0.0 0.0))
        (local.get $v_max)
      )
    )
    (local.set $v_int (i32x4.relaxed_trunc_f32x4_s (local.get $v_coord)))
    (local.set $ix (i32x4.extract_lane 0 (local.get $v_int)))
    (local.set $iy (i32x4.extract_lane 1 (local.get $v_int)))
    (local.set $cx (f32x4.extract_lane 0 (local.get $v_coord)))
    (local.set $cy (f32x4.extract_lane 1 (local.get $v_coord)))
    (local.set $wx (f32.sub (local.get $cx) (f32.convert_i32_s (local.get $ix))))
    (local.set $wy (f32.sub (local.get $cy) (f32.convert_i32_s (local.get $iy))))

    (local.set $r0 (i32.add (local.get $base) (i32.shl (i32.add (i32.mul (local.get $iy) (local.get $w)) (local.get $ix)) (i32.const 2))))
    (local.set $r1 (i32.add (local.get $r0) (i32.shl (local.get $w) (i32.const 2))))

    (local.set $v00 (f32.load $img_mem (local.get $r0)))
    (local.set $v10 (f32.load $img_mem (i32.add (local.get $r0) (i32.const 4))))
    (local.set $v01 (f32.load $img_mem (local.get $r1)))
    (local.set $v11 (f32.load $img_mem (i32.add (local.get $r1) (i32.const 4))))

    ;; Bilinear blend: lerp(lerp(v00, v10, wx), lerp(v01, v11, wx), wy)
    (local.set $v00 (f32.add (local.get $v00) (f32.mul (local.get $wx) (f32.sub (local.get $v10) (local.get $v00)))))
    (local.set $v01 (f32.add (local.get $v01) (f32.mul (local.get $wx) (f32.sub (local.get $v11) (local.get $v01)))))
    (f32.add (local.get $v00) (f32.mul (local.get $wy) (f32.sub (local.get $v01) (local.get $v00))))
  )

  ;; ----------------------------------------------------------------------------
  ;; Zero flow field (FLOW_U, FLOW_V) in $flow_mem for coarsest level initialization
  ;; ----------------------------------------------------------------------------
  (func $zero_flow (param $count i32)
    (local $bytes i32)
    (local.set $bytes (i32.shl (local.get $count) (i32.const 2)))
    (memory.fill $flow_mem (i32.const 0x00000) (i32.const 0) (local.get $bytes))
    (memory.fill $flow_mem (i32.const 0x09000) (i32.const 0) (local.get $bytes))
  )

  ;; ----------------------------------------------------------------------------
  ;; Upsample flow 2x from (src_w x src_h) in FLOW_U/V -> (2*src_w x 2*src_h)
  ;; Scales flow magnitudes by 2.0 via relaxed-simd
  ;; ----------------------------------------------------------------------------
  (func $upsample_flow_2x (param $src_w i32) (param $src_h i32)
    (local $src_bytes i32)
    (local $dst_w i32)
    (local $dst_h i32)
    (local $y i32)
    (local $x i32)
    (local $sy i32)
    (local $sx i32)
    (local $s_off i32)
    (local $d_off i32)

    ;; Save current coarse FLOW_U/V into PREV_U/V in $flow_mem
    (local.set $src_bytes (i32.shl (i32.mul (local.get $src_w) (local.get $src_h)) (i32.const 2)))
    (memory.copy $flow_mem $flow_mem (i32.const 0x12000) (i32.const 0x00000) (local.get $src_bytes))
    (memory.copy $flow_mem $flow_mem (i32.const 0x1B000) (i32.const 0x09000) (local.get $src_bytes))

    (local.set $dst_w (i32.shl (local.get $src_w) (i32.const 1)))
    (local.set $dst_h (i32.shl (local.get $src_h) (i32.const 1)))

    (local.set $y (i32.const 0))
    (loop $ylp
      (local.set $sy (i32.shr_u (local.get $y) (i32.const 1)))
      (local.set $x (i32.const 0))
      (loop $xlp
        (local.set $sx (i32.shr_u (local.get $x) (i32.const 1)))
        (local.set $s_off (i32.shl (i32.add (i32.mul (local.get $sy) (local.get $src_w)) (local.get $sx)) (i32.const 2)))
        (local.set $d_off (i32.shl (i32.add (i32.mul (local.get $y) (local.get $dst_w)) (local.get $x)) (i32.const 2)))
        (f32.store $flow_mem (local.get $d_off)
          (f32.mul (f32.const 2.0) (f32.load $flow_mem (i32.add (i32.const 0x12000) (local.get $s_off))))
        )
        (f32.store $flow_mem (i32.add (i32.const 0x09000) (local.get $d_off))
          (f32.mul (f32.const 2.0) (f32.load $flow_mem (i32.add (i32.const 0x1B000) (local.get $s_off))))
        )
        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (br_if $xlp (i32.lt_s (local.get $x) (local.get $dst_w)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (br_if $ylp (i32.lt_s (local.get $y) (local.get $dst_h)))
    )
  )

  ;; Horizontal sum of f32x4 vector
  (func $hsum_f32x4 (param $v v128) (result f32)
    (f32.add
      (f32.add (f32x4.extract_lane 0 (local.get $v)) (f32x4.extract_lane 1 (local.get $v)))
      (f32.add (f32x4.extract_lane 2 (local.get $v)) (f32x4.extract_lane 3 (local.get $v)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Phase A + B: Kroeger DIS Inverse Compositional 8x8 Patch Alignment &
  ;; Weighted Densification at a single pyramid level (stride 4, 8 GN iterations)
  ;; ----------------------------------------------------------------------------
  (func $dis_patch_level
    (param $w i32) (param $h i32)
    (param $i0_base i32) (param $i1_base i32) (param $ix_base i32) (param $iy_base i32)
    (local $n_bytes i32)
    (local $py i32)
    (local $px i32)
    (local $r i32)
    (local $c i32)
    (local $src_row i32)
    (local $p_off i32)
    (local $v_hxx v128)
    (local $v_hxy v128)
    (local $v_hyy v128)
    (local $v_ix v128)
    (local $v_iy v128)
    (local $v_t v128)
    (local $v_w v128)
    (local $v_r v128)
    (local $v_bx v128)
    (local $v_by v128)
    (local $hxx f32)
    (local $hxy f32)
    (local $hyy f32)
    (local $det f32)
    (local $inv_det f32)
    (local $ihxx f32)
    (local $ihxy f32)
    (local $ihyy f32)
    (local $u f32)
    (local $v f32)
    (local $bx f32)
    (local $by f32)
    (local $du f32)
    (local $dv f32)
    (local $iter i32)
    (local $center_off i32)
    (local $pix_off i32)
    (local $wt f32)
    (local $di f32)
    (local $v_step v128)
    (local $k i32)

    ;; Zero densification accumulators ACC_U, ACC_V, ACC_W in $flow_mem
    (local.set $n_bytes (i32.shl (i32.mul (local.get $w) (local.get $h)) (i32.const 2)))
    (memory.fill $flow_mem (i32.const 0x24000) (i32.const 0) (local.get $n_bytes))
    (memory.fill $flow_mem (i32.const 0x2D000) (i32.const 0) (local.get $n_bytes))
    (memory.fill $flow_mem (i32.const 0x36000) (i32.const 0) (local.get $n_bytes))

    ;; Loop over overlapping 8x8 patch grid (stride = 4)
    (local.set $py (i32.const 0))
    (loop $py_lp
      (local.set $px (i32.const 0))
      (loop $px_lp
        ;; 1. Copy 8x8 patch T, Ix, Iy from $img_mem into $patch_mem (using v128 copies)
        (local.set $r (i32.const 0))
        (loop $copy_r
          (local.set $src_row (i32.shl (i32.add (i32.mul (i32.add (local.get $py) (local.get $r)) (local.get $w)) (local.get $px)) (i32.const 2)))
          (local.set $p_off (i32.shl (local.get $r) (i32.const 5))) ;; r * 32 bytes (8 floats)
          ;; T (first 4 floats, next 4 floats)
          (v128.store $patch_mem (local.get $p_off) (v128.load $img_mem (i32.add (local.get $i0_base) (local.get $src_row))))
          (v128.store $patch_mem (i32.add (local.get $p_off) (i32.const 16)) (v128.load $img_mem (i32.add (local.get $i0_base) (i32.add (local.get $src_row) (i32.const 16)))))
          ;; Ix
          (v128.store $patch_mem (i32.add (i32.const 0x0100) (local.get $p_off)) (v128.load $img_mem (i32.add (local.get $ix_base) (local.get $src_row))))
          (v128.store $patch_mem (i32.add (i32.const 0x0110) (local.get $p_off)) (v128.load $img_mem (i32.add (local.get $ix_base) (i32.add (local.get $src_row) (i32.const 16)))))
          ;; Iy
          (v128.store $patch_mem (i32.add (i32.const 0x0200) (local.get $p_off)) (v128.load $img_mem (i32.add (local.get $iy_base) (local.get $src_row))))
          (v128.store $patch_mem (i32.add (i32.const 0x0210) (local.get $p_off)) (v128.load $img_mem (i32.add (local.get $iy_base) (i32.add (local.get $src_row) (i32.const 16)))))
          (local.set $r (i32.add (local.get $r) (i32.const 1)))
          (br_if $copy_r (i32.lt_s (local.get $r) (i32.const 8)))
        )

        ;; 2. Compute 2x2 Gauss-Newton Hessian H = sum [Ix^2, Ix*Iy; Ix*Iy, Iy^2] via relaxed_madd
        (local.set $v_hxx (v128.const f32x4 0.0 0.0 0.0 0.0))
        (local.set $v_hxy (v128.const f32x4 0.0 0.0 0.0 0.0))
        (local.set $v_hyy (v128.const f32x4 0.0 0.0 0.0 0.0))
        (local.set $p_off (i32.const 0))
        (loop $hess_lp
          (local.set $v_ix (v128.load $patch_mem (i32.add (i32.const 0x0100) (local.get $p_off))))
          (local.set $v_iy (v128.load $patch_mem (i32.add (i32.const 0x0200) (local.get $p_off))))
          (local.set $v_hxx (f32x4.relaxed_madd (local.get $v_ix) (local.get $v_ix) (local.get $v_hxx)))
          (local.set $v_hxy (f32x4.relaxed_madd (local.get $v_ix) (local.get $v_iy) (local.get $v_hxy)))
          (local.set $v_hyy (f32x4.relaxed_madd (local.get $v_iy) (local.get $v_iy) (local.get $v_hyy)))
          (local.set $p_off (i32.add (local.get $p_off) (i32.const 16)))
          (br_if $hess_lp (i32.lt_s (local.get $p_off) (i32.const 256)))
        )

        ;; Add Tikhonov regularization + analytic 2x2 inverse
        (local.set $hxx (f32.add (call $hsum_f32x4 (local.get $v_hxx)) (f32.const 2.0)))
        (local.set $hxy (call $hsum_f32x4 (local.get $v_hxy)))
        (local.set $hyy (f32.add (call $hsum_f32x4 (local.get $v_hyy)) (f32.const 2.0)))
        (local.set $det (f32.sub (f32.mul (local.get $hxx) (local.get $hyy)) (f32.mul (local.get $hxy) (local.get $hxy))))
        (local.set $inv_det (f32.div (f32.const 1.0) (f32.max (local.get $det) (f32.const 1.0))))
        (local.set $ihxx (f32.mul (local.get $hyy) (local.get $inv_det)))
        (local.set $ihxy (f32.mul (f32.neg (local.get $hxy)) (local.get $inv_det)))
        (local.set $ihyy (f32.mul (local.get $hxx) (local.get $inv_det)))

        ;; 3. Initialize (u, v) from coarse dense flow at patch center (px+4, py+4)
        (local.set $center_off
          (i32.shl (i32.add (i32.mul (i32.add (local.get $py) (i32.const 4)) (local.get $w)) (i32.add (local.get $px) (i32.const 4))) (i32.const 2))
        )
        (local.set $u (f32.load $flow_mem (local.get $center_off)))
        (local.set $v (f32.load $flow_mem (i32.add (i32.const 0x09000) (local.get $center_off))))

        ;; 4. Inverse Compositional Gauss-Newton iterations (up to 8 iters)
        (local.set $iter (i32.const 0))
        (block $gn_done
          (loop $gn_lp
            ;; Bilinearly warp I1(px + c + u, py + r + v) into $patch_mem[0x0300]
            (local.set $r (i32.const 0))
            (loop $wr_lp
              (local.set $c (i32.const 0))
              (loop $wc_lp
                (f32.store $patch_mem
                  (i32.add (i32.const 0x0300) (i32.shl (i32.add (i32.shl (local.get $r) (i32.const 3)) (local.get $c)) (i32.const 2)))
                  (call $bilinear_sample
                    (local.get $i1_base) (local.get $w) (local.get $h)
                    (f32.add (f32.convert_i32_s (i32.add (local.get $px) (local.get $c))) (local.get $u))
                    (f32.add (f32.convert_i32_s (i32.add (local.get $py) (local.get $r))) (local.get $v))
                  )
                )
                (local.set $c (i32.add (local.get $c) (i32.const 1)))
                (br_if $wc_lp (i32.lt_s (local.get $c) (i32.const 8)))
              )
              (local.set $r (i32.add (local.get $r) (i32.const 1)))
              (br_if $wr_lp (i32.lt_s (local.get $r) (i32.const 8)))
            )

            ;; Compute residual dI = I1_w - T and gradient-weighted residual [bx, by] via relaxed_madd
            (local.set $v_bx (v128.const f32x4 0.0 0.0 0.0 0.0))
            (local.set $v_by (v128.const f32x4 0.0 0.0 0.0 0.0))
            (local.set $p_off (i32.const 0))
            (loop $res_lp
              (local.set $v_t (v128.load $patch_mem (local.get $p_off)))
              (local.set $v_w (v128.load $patch_mem (i32.add (i32.const 0x0300) (local.get $p_off))))
              (local.set $v_r (f32x4.sub (local.get $v_w) (local.get $v_t)))
              (v128.store $patch_mem (i32.add (i32.const 0x0400) (local.get $p_off)) (local.get $v_r))
              (local.set $v_ix (v128.load $patch_mem (i32.add (i32.const 0x0100) (local.get $p_off))))
              (local.set $v_iy (v128.load $patch_mem (i32.add (i32.const 0x0200) (local.get $p_off))))
              (local.set $v_bx (f32x4.relaxed_madd (local.get $v_ix) (local.get $v_r) (local.get $v_bx)))
              (local.set $v_by (f32x4.relaxed_madd (local.get $v_iy) (local.get $v_r) (local.get $v_by)))
              (local.set $p_off (i32.add (local.get $p_off) (i32.const 16)))
              (br_if $res_lp (i32.lt_s (local.get $p_off) (i32.const 256)))
            )

            (local.set $bx (call $hsum_f32x4 (local.get $v_bx)))
            (local.set $by (call $hsum_f32x4 (local.get $v_by)))

            ;; (du, dv) = -H^-1 * (bx, by), clamped to [-3.0, +3.0] via relaxed min/max
            (local.set $du (f32.neg (f32.add (f32.mul (local.get $ihxx) (local.get $bx)) (f32.mul (local.get $ihxy) (local.get $by)))))
            (local.set $dv (f32.neg (f32.add (f32.mul (local.get $ihxy) (local.get $bx)) (f32.mul (local.get $ihyy) (local.get $by)))))
            (local.set $v_step (f32x4.replace_lane 1 (f32x4.splat (local.get $du)) (local.get $dv)))
            (local.set $v_step
              (f32x4.relaxed_min
                (f32x4.relaxed_max (local.get $v_step) (v128.const f32x4 -3.0 -3.0 -3.0 -3.0))
                (v128.const f32x4 3.0 3.0 3.0 3.0)
              )
            )
            (local.set $du (f32x4.extract_lane 0 (local.get $v_step)))
            (local.set $dv (f32x4.extract_lane 1 (local.get $v_step)))

            (local.set $u (f32.add (local.get $u) (local.get $du)))
            (local.set $v (f32.add (local.get $v) (local.get $dv)))

            ;; Clamp total patch displacement to [-12, +12]
            (local.set $v_step (f32x4.replace_lane 1 (f32x4.splat (local.get $u)) (local.get $v)))
            (local.set $v_step
              (f32x4.relaxed_min
                (f32x4.relaxed_max (local.get $v_step) (v128.const f32x4 -12.0 -12.0 -12.0 -12.0))
                (v128.const f32x4 12.0 12.0 12.0 12.0)
              )
            )
            (local.set $u (f32x4.extract_lane 0 (local.get $v_step)))
            (local.set $v (f32x4.extract_lane 1 (local.get $v_step)))

            ;; Early convergence exit
            (br_if $gn_done (f32.lt (f32.add (f32.mul (local.get $du) (local.get $du)) (f32.mul (local.get $dv) (local.get $dv))) (f32.const 0.0004)))
            (local.set $iter (i32.add (local.get $iter) (i32.const 1)))
            (br_if $gn_lp (i32.lt_s (local.get $iter) (i32.const 8)))
          )
        )

        ;; 5. Phase B: Kroeger DIS Weighted Densification into ACC_U, ACC_V, ACC_W
        ;;    w(x,y) = 1.0 / max(|I1(x+u, y+v) - I0(x,y)|, 1.0)
        (local.set $r (i32.const 0))
        (loop $dr_lp
          (local.set $c (i32.const 0))
          (loop $dc_lp
            (local.set $di
              (f32.abs
                (f32.load $patch_mem (i32.add (i32.const 0x0400) (i32.shl (i32.add (i32.shl (local.get $r) (i32.const 3)) (local.get $c)) (i32.const 2))))
              )
            )
            (local.set $wt (f32.div (f32.const 1.0) (f32.max (local.get $di) (f32.const 1.0))))
            (local.set $pix_off
              (i32.shl (i32.add (i32.mul (i32.add (local.get $py) (local.get $r)) (local.get $w)) (i32.add (local.get $px) (local.get $c))) (i32.const 2))
            )
            (f32.store $flow_mem (i32.add (i32.const 0x24000) (local.get $pix_off))
              (f32.add (f32.load $flow_mem (i32.add (i32.const 0x24000) (local.get $pix_off))) (f32.mul (local.get $wt) (local.get $u)))
            )
            (f32.store $flow_mem (i32.add (i32.const 0x2D000) (local.get $pix_off))
              (f32.add (f32.load $flow_mem (i32.add (i32.const 0x2D000) (local.get $pix_off))) (f32.mul (local.get $wt) (local.get $v)))
            )
            (f32.store $flow_mem (i32.add (i32.const 0x36000) (local.get $pix_off))
              (f32.add (f32.load $flow_mem (i32.add (i32.const 0x36000) (local.get $pix_off))) (local.get $wt))
            )
            (local.set $c (i32.add (local.get $c) (i32.const 1)))
            (br_if $dc_lp (i32.lt_s (local.get $c) (i32.const 8)))
          )
          (local.set $r (i32.add (local.get $r) (i32.const 1)))
          (br_if $dr_lp (i32.lt_s (local.get $r) (i32.const 8)))
        )

        (local.set $px (i32.add (local.get $px) (i32.const 4)))
        (br_if $px_lp (i32.le_s (local.get $px) (i32.sub (local.get $w) (i32.const 8))))
      )
      (local.set $py (i32.add (local.get $py) (i32.const 4)))
      (br_if $py_lp (i32.le_s (local.get $py) (i32.sub (local.get $h) (i32.const 8))))
    )

    ;; 6. Normalize dense flow field from weighted accumulators
    (local.set $k (i32.const 0))
    (loop $norm_lp
      (local.set $wt (f32.load $flow_mem (i32.add (i32.const 0x36000) (local.get $k))))
      (if (f32.gt (local.get $wt) (f32.const 1e-6))
        (then
          (local.set $inv_det (f32.div (f32.const 1.0) (local.get $wt)))
          (f32.store $flow_mem (local.get $k) (f32.mul (f32.load $flow_mem (i32.add (i32.const 0x24000) (local.get $k))) (local.get $inv_det)))
          (f32.store $flow_mem (i32.add (i32.const 0x09000) (local.get $k)) (f32.mul (f32.load $flow_mem (i32.add (i32.const 0x2D000) (local.get $k))) (local.get $inv_det)))
        )
      )
      (local.set $k (i32.add (local.get $k) (i32.const 4)))
      (br_if $norm_lp (i32.lt_s (local.get $k) (local.get $n_bytes)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Phase C: Variational Optical Flow Refiner (Charbonnier Data + Smoothness SOR)
  ;; Minimizes E(du, dv) = sum psi((I1_w - I0 + Ix*du + Iy*dv)^2) + alpha * |grad(u+du)|^2
  ;; ----------------------------------------------------------------------------
  (func $variational_refine
    (param $w i32) (param $h i32) (param $iters i32)
    (param $i0_base i32) (param $i1_base i32) (param $ix_base i32) (param $iy_base i32)
    (local $y i32)
    (local $x i32)
    (local $off i32)
    (local $u f32)
    (local $v f32)
    (local $wx f32)
    (local $wy f32)
    (local $n_bytes i32)
    (local $it i32)
    (local $iz f32)
    (local $ix f32)
    (local $iy f32)
    (local $du f32)
    (local $dv f32)
    (local $res f32)
    (local $psi_d f32)
    (local $u_avg f32)
    (local $v_avg f32)
    (local $alpha f32)
    (local $a11 f32)
    (local $a12 f32)
    (local $a22 f32)
    (local $b1 f32)
    (local $b2 f32)
    (local $det f32)
    (local $du_new f32)
    (local $dv_new f32)
    (local $row_bytes i32)
    (local $k i32)

    (local.set $n_bytes (i32.shl (i32.mul (local.get $w) (local.get $h)) (i32.const 2)))
    (local.set $row_bytes (i32.shl (local.get $w) (i32.const 2)))
    (local.set $alpha (f32.const 12.0))

    ;; 1. Warp I1 and gradients at current dense flow (u, v) into $flow_mem
    (local.set $y (i32.const 0))
    (loop $wylp
      (local.set $x (i32.const 0))
      (loop $wxlp
        (local.set $off (i32.shl (i32.add (i32.mul (local.get $y) (local.get $w)) (local.get $x)) (i32.const 2)))
        (local.set $u (f32.load $flow_mem (local.get $off)))
        (local.set $v (f32.load $flow_mem (i32.add (i32.const 0x09000) (local.get $off))))
        (local.set $wx (f32.add (f32.convert_i32_s (local.get $x)) (local.get $u)))
        (local.set $wy (f32.add (f32.convert_i32_s (local.get $y)) (local.get $v)))

        ;; Temporal difference Iz = I1(x+u, y+v) - I0(x,y)
        (f32.store $flow_mem (i32.add (i32.const 0x51000) (local.get $off))
          (f32.sub
            (call $bilinear_sample (local.get $i1_base) (local.get $w) (local.get $h) (local.get $wx) (local.get $wy))
            (f32.load $img_mem (i32.add (local.get $i0_base) (local.get $off)))
          )
        )
        ;; Store Ix0, Iy0 into $flow_mem for fast SOR sweeps
        (f32.store $flow_mem (i32.add (i32.const 0x5A000) (local.get $off))
          (f32.load $img_mem (i32.add (local.get $ix_base) (local.get $off)))
        )
        (f32.store $flow_mem (i32.add (i32.const 0x63000) (local.get $off))
          (f32.load $img_mem (i32.add (local.get $iy_base) (local.get $off)))
        )
        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (br_if $wxlp (i32.lt_s (local.get $x) (local.get $w)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (br_if $wylp (i32.lt_s (local.get $y) (local.get $h)))
    )

    ;; Zero increments DU_SOR, DV_SOR
    (memory.fill $flow_mem (i32.const 0x3F000) (i32.const 0) (local.get $n_bytes))
    (memory.fill $flow_mem (i32.const 0x48000) (i32.const 0) (local.get $n_bytes))

    ;; 2. SOR iterations on interior pixels [1..w-2] x [1..h-2]
    (local.set $it (i32.const 0))
    (loop $sor_lp
      (local.set $y (i32.const 1))
      (loop $sylp
        (local.set $x (i32.const 1))
        (loop $sxlp
          (local.set $off (i32.shl (i32.add (i32.mul (local.get $y) (local.get $w)) (local.get $x)) (i32.const 2)))
          (local.set $u  (f32.load $flow_mem (local.get $off)))
          (local.set $v  (f32.load $flow_mem (i32.add (i32.const 0x09000) (local.get $off))))
          (local.set $du (f32.load $flow_mem (i32.add (i32.const 0x3F000) (local.get $off))))
          (local.set $dv (f32.load $flow_mem (i32.add (i32.const 0x48000) (local.get $off))))
          (local.set $iz (f32.load $flow_mem (i32.add (i32.const 0x51000) (local.get $off))))
          (local.set $ix (f32.load $flow_mem (i32.add (i32.const 0x5A000) (local.get $off))))
          (local.set $iy (f32.load $flow_mem (i32.add (i32.const 0x63000) (local.get $off))))

          ;; Charbonnier robust data weight psi'(res^2) = 1 / sqrt(res^2 + 1.0)
          (local.set $res (f32.add (local.get $iz) (f32.add (f32.mul (local.get $ix) (local.get $du)) (f32.mul (local.get $iy) (local.get $dv)))))
          (local.set $psi_d (f32.div (f32.const 1.0) (f32.sqrt (f32.add (f32.mul (local.get $res) (local.get $res)) (f32.const 1.0)))))

          ;; 4-neighbor sum of (u + du) and (v + dv)
          (local.set $u_avg
            (f32.add
              (f32.add
                (f32.add (f32.load $flow_mem (i32.sub (local.get $off) (i32.const 4))) (f32.load $flow_mem (i32.add (i32.const 0x3F000) (i32.sub (local.get $off) (i32.const 4)))))
                (f32.add (f32.load $flow_mem (i32.add (local.get $off) (i32.const 4))) (f32.load $flow_mem (i32.add (i32.const 0x3F000) (i32.add (local.get $off) (i32.const 4)))))
              )
              (f32.add
                (f32.add (f32.load $flow_mem (i32.sub (local.get $off) (local.get $row_bytes))) (f32.load $flow_mem (i32.add (i32.const 0x3F000) (i32.sub (local.get $off) (local.get $row_bytes)))))
                (f32.add (f32.load $flow_mem (i32.add (local.get $off) (local.get $row_bytes))) (f32.load $flow_mem (i32.add (i32.const 0x3F000) (i32.add (local.get $off) (local.get $row_bytes)))))
              )
            )
          )
          (local.set $v_avg
            (f32.add
              (f32.add
                (f32.add (f32.load $flow_mem (i32.add (i32.const 0x09000) (i32.sub (local.get $off) (i32.const 4)))) (f32.load $flow_mem (i32.add (i32.const 0x48000) (i32.sub (local.get $off) (i32.const 4)))))
                (f32.add (f32.load $flow_mem (i32.add (i32.const 0x09000) (i32.add (local.get $off) (i32.const 4)))) (f32.load $flow_mem (i32.add (i32.const 0x48000) (i32.add (local.get $off) (i32.const 4)))))
              )
              (f32.add
                (f32.add (f32.load $flow_mem (i32.add (i32.const 0x09000) (i32.sub (local.get $off) (local.get $row_bytes)))) (f32.load $flow_mem (i32.add (i32.const 0x48000) (i32.sub (local.get $off) (local.get $row_bytes)))))
                (f32.add (f32.load $flow_mem (i32.add (i32.const 0x09000) (i32.add (local.get $off) (local.get $row_bytes)))) (f32.load $flow_mem (i32.add (i32.const 0x48000) (i32.add (local.get $off) (local.get $row_bytes)))))
              )
            )
          )

          ;; 2x2 Euler-Lagrange linear system for (du, dv):
          ;;   (psi_d * Ix^2 + 4*alpha)*du + (psi_d * Ix*Iy)*dv = alpha*(u_avg - 4*u) - psi_d*Ix*Iz
          ;;   (psi_d * Ix*Iy)*du + (psi_d * Iy^2 + 4*alpha)*dv = alpha*(v_avg - 4*v) - psi_d*Iy*Iz
          (local.set $a11 (f32.add (f32.mul (local.get $psi_d) (f32.mul (local.get $ix) (local.get $ix))) (f32.mul (f32.const 4.0) (local.get $alpha))))
          (local.set $a12 (f32.mul (local.get $psi_d) (f32.mul (local.get $ix) (local.get $iy))))
          (local.set $a22 (f32.add (f32.mul (local.get $psi_d) (f32.mul (local.get $iy) (local.get $iy))) (f32.mul (f32.const 4.0) (local.get $alpha))))
          (local.set $b1 (f32.sub (f32.mul (local.get $alpha) (f32.sub (local.get $u_avg) (f32.mul (f32.const 4.0) (local.get $u)))) (f32.mul (local.get $psi_d) (f32.mul (local.get $ix) (local.get $iz)))))
          (local.set $b2 (f32.sub (f32.mul (local.get $alpha) (f32.sub (local.get $v_avg) (f32.mul (f32.const 4.0) (local.get $v)))) (f32.mul (local.get $psi_d) (f32.mul (local.get $iy) (local.get $iz)))))

          (local.set $det (f32.div (f32.const 1.0) (f32.sub (f32.mul (local.get $a11) (local.get $a22)) (f32.mul (local.get $a12) (local.get $a12)))))
          (local.set $du_new (f32.mul (local.get $det) (f32.sub (f32.mul (local.get $a22) (local.get $b1)) (f32.mul (local.get $a12) (local.get $b2)))))
          (local.set $dv_new (f32.mul (local.get $det) (f32.sub (f32.mul (local.get $a11) (local.get $b2)) (f32.mul (local.get $a12) (local.get $b1)))))

          ;; SOR update with relaxation omega = 1.45
          (f32.store $flow_mem (i32.add (i32.const 0x3F000) (local.get $off))
            (f32.add (f32.mul (f32.const -0.45) (local.get $du)) (f32.mul (f32.const 1.45) (local.get $du_new)))
          )
          (f32.store $flow_mem (i32.add (i32.const 0x48000) (local.get $off))
            (f32.add (f32.mul (f32.const -0.45) (local.get $dv)) (f32.mul (f32.const 1.45) (local.get $dv_new)))
          )

          (local.set $x (i32.add (local.get $x) (i32.const 1)))
          (br_if $sxlp (i32.lt_s (local.get $x) (i32.sub (local.get $w) (i32.const 1))))
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br_if $sylp (i32.lt_s (local.get $y) (i32.sub (local.get $h) (i32.const 1))))
      )
      (local.set $it (i32.add (local.get $it) (i32.const 1)))
      (br_if $sor_lp (i32.lt_s (local.get $it) (local.get $iters)))
    )

    ;; 3. Apply variational increments (DU_SOR, DV_SOR) to (FLOW_U, FLOW_V) via f32x4 SIMD
    (local.set $k (i32.const 0))
    (loop $apply_lp
      (v128.store $flow_mem (local.get $k)
        (f32x4.add (v128.load $flow_mem (local.get $k)) (v128.load $flow_mem (i32.add (i32.const 0x3F000) (local.get $k))))
      )
      (v128.store $flow_mem (i32.add (i32.const 0x09000) (local.get $k))
        (f32x4.add (v128.load $flow_mem (i32.add (i32.const 0x09000) (local.get $k))) (v128.load $flow_mem (i32.add (i32.const 0x48000) (local.get $k))))
      )
      (local.set $k (i32.add (local.get $k) (i32.const 16)))
      (br_if $apply_lp (i32.lt_s (local.get $k) (local.get $n_bytes)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Evaluate End-Point Error vs Ground Truth & Hash Full Dense Flow Field
  ;; ----------------------------------------------------------------------------
  (func $evaluate_and_hash (result i64)
    (local $y i32)
    (local $x i32)
    (local $off i32)
    (local $u f32)
    (local $v f32)
    (local $gu f32)
    (local $gv f32)
    (local $du f32)
    (local $dv f32)
    (local $epe_sum f64)
    (local $h i64)
    (local $qu i32)
    (local $qv i32)
    (local $v_uv v128)
    (local $v_q v128)
    (local $mean_epe_q10 i64)

    (local.set $h (i64.const 0xcbf29ce484222325))
    (local.set $epe_sum (f64.const 0.0))

    (local.set $y (i32.const 0))
    (loop $ylp
      (local.set $x (i32.const 0))
      (loop $xlp
        (local.set $off (i32.shl (i32.add (i32.mul (local.get $y) (i32.const 96)) (local.get $x)) (i32.const 2)))
        (local.set $u  (f32.load $flow_mem (local.get $off)))
        (local.set $v  (f32.load $flow_mem (i32.add (i32.const 0x09000) (local.get $off))))
        (local.set $gu (f32.load $img_mem  (i32.add (i32.const 0x30000) (local.get $off))))
        (local.set $gv (f32.load $img_mem  (i32.add (i32.const 0x39000) (local.get $off))))

        ;; Accumulate interior End-Point Error (pixels [8..88] x [8..88])
        (if (i32.and
              (i32.and (i32.ge_s (local.get $x) (i32.const 8)) (i32.lt_s (local.get $x) (i32.const 88)))
              (i32.and (i32.ge_s (local.get $y) (i32.const 8)) (i32.lt_s (local.get $y) (i32.const 88)))
            )
          (then
            (local.set $du (f32.sub (local.get $u) (local.get $gu)))
            (local.set $dv (f32.sub (local.get $v) (local.get $gv)))
            (local.set $epe_sum
              (f64.add (local.get $epe_sum) (f64.promote_f32 (f32.sqrt (f32.add (f32.mul (local.get $du) (local.get $du)) (f32.mul (local.get $dv) (local.get $dv))))))
            )
          )
        )

        ;; Quantize (u, v) to Q6 fixed-point via relaxed_trunc_f32x4_s and fold into FNV-1a
        (local.set $v_uv
          (f32x4.mul
            (f32x4.replace_lane 1 (f32x4.splat (local.get $u)) (local.get $v))
            (v128.const f32x4 64.0 64.0 64.0 64.0)
          )
        )
        (local.set $v_q (i32x4.relaxed_trunc_f32x4_s (f32x4.nearest (local.get $v_uv))))
        (local.set $qu (i32.and (i32x4.extract_lane 0 (local.get $v_q)) (i32.const 0xFFFF)))
        (local.set $qv (i32.and (i32x4.extract_lane 1 (local.get $v_q)) (i32.const 0xFFFF)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.extend_i32_u (i32.or (i32.shl (local.get $qu) (i32.const 16)) (local.get $qv))))
            (i64.const 0x100000001b3)
          )
        )

        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (br_if $xlp (i32.lt_s (local.get $x) (i32.const 96)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (br_if $ylp (i32.lt_s (local.get $y) (i32.const 96)))
    )

    ;; Mean EPE across 80x80 = 6400 interior pixels in Q10 fixed point (verify sub-pixel accuracy!)
    (local.set $mean_epe_q10 (i64.trunc_f64_u (f64.nearest (f64.mul (local.get $epe_sum) (f64.const 0.16))))) ;; * 1024 / 6400
    ;; Sanity check: mean EPE < 0.75 px (768 in Q10)
    (if (i64.gt_u (local.get $mean_epe_q10) (i64.const 768))
      (then (unreachable))
    )
    (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $mean_epe_q10)) (i64.const 0x100000001b3)))
    (local.set $h (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 33))))
    (local.get $h)
  )

  ;; ----------------------------------------------------------------------------
  ;; Public Entrypoint: Full 3-Level Coarse-to-Fine DIS Optical Flow Pipeline
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    ;; 1. Synthesize 96x96 textured frame pair (I0, I1) + ground truth
    (call $synthesize_frames)

    ;; 2. Build 3-level Gaussian image pyramid (L0: 96x96 -> L1: 48x48 -> L2: 24x24)
    (call $downsample_2x (i32.const 0x00000) (i32.const 0x24000) (i32.const 96) (i32.const 96))
    (call $downsample_2x (i32.const 0x09000) (i32.const 0x26400) (i32.const 96) (i32.const 96))
    (call $downsample_2x (i32.const 0x24000) (i32.const 0x2D000) (i32.const 48) (i32.const 48))
    (call $downsample_2x (i32.const 0x26400) (i32.const 0x2D900) (i32.const 48) (i32.const 48))

    ;; 3. Compute spatial gradients (Ix, Iy) at all 3 levels
    (call $compute_gradients (i32.const 0x2D000) (i32.const 0x2E200) (i32.const 0x2EB00) (i32.const 24) (i32.const 24))
    (call $compute_gradients (i32.const 0x24000) (i32.const 0x28800) (i32.const 0x2AC00) (i32.const 48) (i32.const 48))
    (call $compute_gradients (i32.const 0x00000) (i32.const 0x12000) (i32.const 0x1B000) (i32.const 96) (i32.const 96))

    ;; 4. Coarse Level L2 (24x24): Zero init -> DIS inverse search -> Variational SOR (6 iters)
    (call $zero_flow (i32.const 576))
    (call $dis_patch_level (i32.const 24) (i32.const 24) (i32.const 0x2D000) (i32.const 0x2D900) (i32.const 0x2E200) (i32.const 0x2EB00))
    (call $variational_refine (i32.const 24) (i32.const 24) (i32.const 6) (i32.const 0x2D000) (i32.const 0x2D900) (i32.const 0x2E200) (i32.const 0x2EB00))

    ;; 5. Mid Level L1 (48x48): 2x Upsample -> DIS inverse search -> Variational SOR (6 iters)
    (call $upsample_flow_2x (i32.const 24) (i32.const 24))
    (call $dis_patch_level (i32.const 48) (i32.const 48) (i32.const 0x24000) (i32.const 0x26400) (i32.const 0x28800) (i32.const 0x2AC00))
    (call $variational_refine (i32.const 48) (i32.const 48) (i32.const 6) (i32.const 0x24000) (i32.const 0x26400) (i32.const 0x28800) (i32.const 0x2AC00))

    ;; 6. Fine Level L0 (96x96): 2x Upsample -> DIS inverse search -> Variational SOR (8 iters)
    (call $upsample_flow_2x (i32.const 48) (i32.const 48))
    (call $dis_patch_level (i32.const 96) (i32.const 96) (i32.const 0x00000) (i32.const 0x09000) (i32.const 0x12000) (i32.const 0x1B000))
    (call $variational_refine (i32.const 96) (i32.const 96) (i32.const 8) (i32.const 0x00000) (i32.const 0x09000) (i32.const 0x12000) (i32.const 0x1B000))

    ;; 7. Verify sub-pixel EPE accuracy and return deterministic i64 digest
    (call $evaluate_and_hash)
  )
)
