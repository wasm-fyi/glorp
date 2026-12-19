(module
  ;; ==========================================================================
  ;; Paris-Durand 3D Bilateral Grid Edge-Aware Image Processor (Wasm 3.0 WAT)
  ;;
  ;; Implements the full Splat -> Separable 3D Gaussian Blur -> Trilinear Slice
  ;; + Edge-Aware Detail Enhancement pipeline on a 64x64 luma image using an
  ;; 18x18x18 homogeneous (w*I, w) 3D voxel grid.
  ;;
  ;; Wasm 3.0 features exercised:
  ;;   - GC: rec type hierarchy, sub/sub final structs, mutable arrays, i31ref,
  ;;         ref.test, ref.cast, br_on_cast, array.new_fixed, array.fill
  ;;   - Typed function references: call_ref, return_call_ref, typed tables
  ;;   - Tail calls: return_call, return_call_ref, return_call_indirect
  ;;   - Exceptions: tag, try_table, catch, catch_ref, throw, throw_ref
  ;;   - Relaxed SIMD: f32x4.relaxed_min/max, i32x4.relaxed_trunc_f32x4_s,
  ;;                   i32x4.relaxed_laneselect, i8x16.relaxed_swizzle
  ;;   - Branch hinting: @metadata.code.branch_hint
  ;;   - Extended const expressions: computed layout offsets & FNV constants
  ;; ==========================================================================

  (rec
    ;; Open base descriptor for a pipeline stage
    (type $stage (sub (struct
      (field $kind i32)        ;; 0=splat, 1=blur, 2=slice
      (field $enabled i32)
    )))

    ;; Splat stage: mode in i31ref (0=nearest voxel, 1=trilinear splat)
    (type $splat_stage (sub final $stage (struct
      (field $kind i32)
      (field $enabled i32)
      (field $mode (ref i31))
      (field $inv_sigma_s f32)
      (field $inv_sigma_r f32)
    )))

    ;; Separable 3D blur stage along a single axis (0=X, 1=Y, 2=Z)
    (type $blur_stage (sub final $stage (struct
      (field $kind i32)
      (field $enabled i32)
      (field $axis i32)
      (field $passes i32)
      (field $kernel (ref $f32_arr))
    )))

    ;; Trilinear slice & edge-aware detail boost stage
    (type $slice_stage (sub final $stage (struct
      (field $kind i32)
      (field $enabled i32)
      (field $detail_boost f32)
      (field $out_base i32)
    )))

    ;; Mutable GC arrays
    (type $f32_arr (array (mut f32)))
    (type $i32_arr (array (mut i32)))
    (type $stage_arr (array (mut (ref null $stage))))

    ;; Grid & image runtime context held as GC struct
    (type $grid_ctx (struct
      (field $img_w i32)
      (field $img_h i32)
      (field $gx i32)
      (field $gy i32)
      (field $gz i32)
      (field $stats (ref $i32_arr))  ;; [splats, blurs, slices, recoveries, lut_sum]
    ))

    ;; Typed function references
    (type $stage_fn (func (param (ref $stage)) (param (ref $grid_ctx)) (result i32)))
    (type $fold_fn (func (param i32) (param i32) (param i32) (result i32)))
  )

  ;; ==========================================================================
  ;; Exception Tags (Wasm 3.0 exnref / try_table)
  ;; ==========================================================================
  (tag $grid_bounds_err (param i32 i32))  ;; (voxel_idx, limit)
  (tag $zero_weight_err (param i32))      ;; (pixel_idx)

  ;; ==========================================================================
  ;; Linear Memory (6 pages = 384 KiB, fixed & reset every invocation)
  ;; ==========================================================================
  (memory $mem 6)

  ;; ==========================================================================
  ;; Extended Constant Expressions (Wasm 3.0)
  ;; ==========================================================================
  (global $IMG_W i32 (i32.const 64))
  (global $IMG_H i32 (i32.const 64))
  (global $IMG_PIXELS i32 (i32.mul (i32.const 64) (i32.const 64)))           ;; 4096
  (global $IMG_BYTES i32 (i32.mul (i32.const 4096) (i32.const 4)))          ;; 16384

  (global $GX i32 (i32.add (i32.const 16) (i32.const 2)))                   ;; 18
  (global $GY i32 (i32.add (i32.const 16) (i32.const 2)))                   ;; 18
  (global $GZ i32 (i32.add (i32.const 16) (i32.const 2)))                   ;; 18
  (global $G_SLICE i32 (i32.mul (i32.const 18) (i32.const 18)))             ;; 324
  (global $G_CELLS i32 (i32.mul (i32.mul (i32.const 18) (i32.const 18)) (i32.const 18))) ;; 5832
  (global $G_BYTES i32 (i32.mul (i32.const 5832) (i32.const 4)))            ;; 23328

  ;; Memory layout offsets computed via extended-const
  (global $SRC_OFF i32 (i32.const 0))
  (global $OUT_OFF i32 (i32.mul (i32.const 4096) (i32.const 4)))            ;; 16384
  (global $DET_OFF i32 (i32.mul (i32.const 4096) (i32.const 8)))            ;; 32768
  (global $GVAL_OFF i32 (i32.mul (i32.const 64) (i32.const 1024)))          ;; 65536
  (global $GW_OFF i32 (i32.add (i32.mul (i32.const 64) (i32.const 1024)) (i32.const 32768))) ;; 98304
  (global $TVAL_OFF i32 (i32.mul (i32.const 128) (i32.const 1024)))         ;; 131072
  (global $TW_OFF i32 (i32.add (i32.mul (i32.const 128) (i32.const 1024)) (i32.const 32768))) ;; 163840
  (global $LUT_OFF i32 (i32.mul (i32.const 192) (i32.const 1024)))          ;; 196608

  ;; FNV-1a 32-bit constants via extended-const
  (global $FNV_OFFSET i32 (i32.add (i32.mul (i32.const 1083068130) (i32.const 2)) (i32.const 1)))
  (global $FNV_PRIME i32 (i32.add (i32.mul (i32.const 4096) (i32.const 4096)) (i32.const 403)))

  ;; ==========================================================================
  ;; Typed Function Reference Dispatch Table & Tail-Fold Table
  ;; ==========================================================================
  (table $stage_tbl 3 (ref null $stage_fn))
  (elem (table $stage_tbl) (i32.const 0) (ref null $stage_fn)
    (ref.func $exec_splat)
    (ref.func $exec_blur)
    (ref.func $exec_slice)
  )

  (table $fold_tbl 1 funcref)
  (elem (table $fold_tbl) (i32.const 0) func $fold_u8_tail)

  ;; ==========================================================================
  ;; Procedural Image Synthesis (64x64 edge-rich + noisy test image)
  ;; ==========================================================================
  (func $synth_image (param $seed i32)
    (local $y i32)
    (local $x i32)
    (local $rng i32)
    (local $base f32)
    (local $dx i32)
    (local $dy i32)
    (local $n0 i32)
    (local $n1 i32)
    (local $n2 i32)
    (local $noise f32)
    (local $v f32)
    (local $ptr i32)
    (local $v4 v128)
    (local $z4 v128)
    (local $m4 v128)

    (local.set $rng (local.get $seed))
    (local.set $z4 (f32x4.splat (f32.const 0.0)))
    (local.set $m4 (f32x4.splat (f32.const 255.0)))

    (local.set $y (i32.const 0))
    (block $y_done
      (loop $y_lp
        (br_if $y_done (i32.ge_u (local.get $y) (global.get $IMG_H)))
        (local.set $x (i32.const 0))
        (block $x_done
          (loop $x_lp
            (br_if $x_done (i32.ge_u (local.get $x) (global.get $IMG_W)))

            ;; Smooth background gradient: 35 + 1.5*x + 0.75*y
            (local.set $base
              (f32.add
                (f32.const 35.0)
                (f32.add
                  (f32.mul (f32.convert_i32_u (local.get $x)) (f32.const 1.5))
                  (f32.mul (f32.convert_i32_u (local.get $y)) (f32.const 0.75))
                )
              )
            )

            ;; High-contrast rectangular step edge (x in [10, 30], y in [14, 48])
            (if (i32.and
                  (i32.and (i32.ge_u (local.get $x) (i32.const 10)) (i32.le_u (local.get $x) (i32.const 30)))
                  (i32.and (i32.ge_u (local.get $y) (i32.const 14)) (i32.le_u (local.get $y) (i32.const 48))))
              (then
                (local.set $base
                  (f32.add (f32.const 205.0)
                    (f32.mul (f32.convert_i32_u (i32.sub (local.get $y) (i32.const 14))) (f32.const 0.5))))
              )
            )

            ;; Dark inner cutout rectangle (x in [16, 24], y in [24, 38])
            (if (i32.and
                  (i32.and (i32.ge_u (local.get $x) (i32.const 16)) (i32.le_u (local.get $x) (i32.const 24)))
                  (i32.and (i32.ge_u (local.get $y) (i32.const 24)) (i32.le_u (local.get $y) (i32.const 38))))
              (then (local.set $base (f32.const 28.0)))
            )

            ;; Bright circular disc centered at (46, 26), radius 11
            (local.set $dx (i32.sub (local.get $x) (i32.const 46)))
            (local.set $dy (i32.sub (local.get $y) (i32.const 26)))
            (if (i32.le_s
                  (i32.add (i32.mul (local.get $dx) (local.get $dx)) (i32.mul (local.get $dy) (local.get $dy)))
                  (i32.const 121))
              (then (local.set $base (f32.const 232.0)))
            )

            ;; Diagonal stripe pattern in lower-right quadrant (x >= 36, y >= 42)
            (if (i32.and (i32.ge_u (local.get $x) (i32.const 36)) (i32.ge_u (local.get $y) (i32.const 42)))
              (then
                (if (i32.eqz (i32.and (i32.add (local.get $x) (local.get $y)) (i32.const 4)))
                  (then (local.set $base (f32.const 190.0)))
                  (else (local.set $base (f32.const 55.0)))
                )
              )
            )

            ;; Pseudo-Gaussian additive noise via 3-tap LCG sum in [-24, +24]
            (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
            (local.set $n0 (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 15)))
            (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
            (local.set $n1 (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 15)))
            (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
            (local.set $n2 (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 15)))
            (local.set $noise
              (f32.convert_i32_s
                (i32.sub (i32.add (i32.add (local.get $n0) (local.get $n1)) (local.get $n2)) (i32.const 22))))

            (local.set $v (f32.add (local.get $base) (local.get $noise)))
            (local.set $ptr
              (i32.add (global.get $SRC_OFF)
                (i32.shl (i32.add (i32.mul (local.get $y) (global.get $IMG_W)) (local.get $x)) (i32.const 2))))
            (f32.store (local.get $ptr) (local.get $v))

            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (br $x_lp)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $y_lp)
      )
    )

    ;; Vectorized clamp of entire 64x64 source image to [0.0, 255.0] via relaxed-simd!
    (local.set $ptr (i32.const 0))
    (block $clamp_done
      (loop $clamp_lp
        (br_if $clamp_done (i32.ge_u (local.get $ptr) (global.get $IMG_BYTES)))
        (local.set $v4 (v128.load (i32.add (global.get $SRC_OFF) (local.get $ptr))))
        (local.set $v4 (f32x4.relaxed_max (local.get $v4) (local.get $z4)))
        (local.set $v4 (f32x4.relaxed_min (local.get $v4) (local.get $m4)))
        (v128.store (i32.add (global.get $SRC_OFF) (local.get $ptr)) (local.get $v4))
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 16)))
        (br $clamp_lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Helper: Voxel offset in bytes = ((z * GY + y) * GX + x) * 4
  ;; Validates bounds with branch hinting and throws $grid_bounds_err on fault
  ;; ==========================================================================
  (func $voxel_byte_off (param $x i32) (param $y i32) (param $z i32) (result i32)
    (local $idx i32)
    (local.set $idx
      (i32.add
        (i32.mul (i32.add (i32.mul (local.get $z) (global.get $GY)) (local.get $y)) (global.get $GX))
        (local.get $x)
      )
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $idx) (global.get $G_CELLS))
      (then (throw $grid_bounds_err (local.get $idx) (global.get $G_CELLS)))
    )
    (i32.shl (local.get $idx) (i32.const 2))
  )

  ;; Accumulate (val * wt, wt) into voxel (x, y, z)
  (func $splat_voxel (param $x i32) (param $y i32) (param $z i32) (param $val f32) (param $wt f32)
    (local $off i32)
    (local.set $off (call $voxel_byte_off (local.get $x) (local.get $y) (local.get $z)))
    (f32.store (i32.add (global.get $GVAL_OFF) (local.get $off))
      (f32.add (f32.load (i32.add (global.get $GVAL_OFF) (local.get $off))) (f32.mul (local.get $val) (local.get $wt))))
    (f32.store (i32.add (global.get $GW_OFF) (local.get $off))
      (f32.add (f32.load (i32.add (global.get $GW_OFF) (local.get $off))) (local.get $wt)))
  )

  ;; ==========================================================================
  ;; Stage 1: Splat (Nearest-Voxel or Trilinear-Weighted 3D Homogeneous Splat)
  ;; ==========================================================================
  (func $exec_splat (type $stage_fn) (param $st (ref $stage)) (param $ctx (ref $grid_ctx)) (result i32)
    (local $sp (ref $splat_stage))
    (local $mode i32)
    (local $inv_ss f32)
    (local $inv_sr f32)
    (local $y i32)
    (local $x i32)
    (local $luma f32)
    (local $fx f32)
    (local $fy f32)
    (local $fz f32)
    (local $ix i32)
    (local $iy i32)
    (local $iz i32)
    (local $tx f32)
    (local $ty f32)
    (local $tz f32)
    (local $ox f32)
    (local $oy f32)
    (local $oz f32)
    (local $off i32)
    (local $cnt i32)
    (local $stats (ref $i32_arr))
    (local $l4 v128)
    (local $gz4 v128)
    (local $iz4 v128)
    (local $one4 v128)
    (local $maxz4 v128)

    (local.set $sp (ref.cast (ref $splat_stage) (local.get $st)))
    (local.set $mode (i31.get_s (struct.get $splat_stage $mode (local.get $sp))))
    (local.set $inv_ss (struct.get $splat_stage $inv_sigma_s (local.get $sp)))
    (local.set $inv_sr (struct.get $splat_stage $inv_sigma_r (local.get $sp)))
    (local.set $stats (struct.get $grid_ctx $stats (local.get $ctx)))

    ;; Zero the 3D homogeneous grid using bulk-memory memory.fill
    (memory.fill (global.get $GVAL_OFF) (i32.const 0) (global.get $G_BYTES))
    (memory.fill (global.get $GW_OFF) (i32.const 0) (global.get $G_BYTES))

    (local.set $one4 (f32x4.splat (f32.const 1.0)))
    (local.set $maxz4 (f32x4.splat (f32.const 16.0)))
    (local.set $cnt (i32.const 0))

    (if (i32.eqz (local.get $mode))
      (then
        ;; Mode 0: Nearest-voxel splatting (vectorized 4 pixels at a time for z-index)
        (local.set $y (i32.const 0))
        (block $y_done0
          (loop $y_lp0
            (br_if $y_done0 (i32.ge_u (local.get $y) (global.get $IMG_H)))
            (local.set $iy (i32.add (i32.shr_u (i32.add (local.get $y) (i32.const 2)) (i32.const 2)) (i32.const 1)))
            (local.set $x (i32.const 0))
            (block $x_done0
              (loop $x_lp0
                (br_if $x_done0 (i32.ge_u (local.get $x) (global.get $IMG_W)))
                (local.set $off
                  (i32.shl (i32.add (i32.mul (local.get $y) (global.get $IMG_W)) (local.get $x)) (i32.const 2)))
                (local.set $l4 (v128.load (i32.add (global.get $SRC_OFF) (local.get $off))))
                ;; Compute clamped z voxel indices for 4 pixels simultaneously via relaxed-simd
                (local.set $gz4
                  (f32x4.add
                    (f32x4.mul (local.get $l4) (f32x4.splat (local.get $inv_sr)))
                    (f32x4.splat (f32.const 1.5))))
                (local.set $gz4 (f32x4.relaxed_max (local.get $gz4) (local.get $one4)))
                (local.set $gz4 (f32x4.relaxed_min (local.get $gz4) (local.get $maxz4)))
                (local.set $iz4 (i32x4.relaxed_trunc_f32x4_s (local.get $gz4)))

                ;; Splat 4 pixels
                (local.set $ix (i32.add (i32.shr_u (i32.add (local.get $x) (i32.const 2)) (i32.const 2)) (i32.const 1)))
                (call $splat_voxel (local.get $ix) (local.get $iy) (i32x4.extract_lane 0 (local.get $iz4)) (f32x4.extract_lane 0 (local.get $l4)) (f32.const 1.0))

                (local.set $ix (i32.add (i32.shr_u (i32.add (local.get $x) (i32.const 3)) (i32.const 2)) (i32.const 1)))
                (call $splat_voxel (local.get $ix) (local.get $iy) (i32x4.extract_lane 1 (local.get $iz4)) (f32x4.extract_lane 1 (local.get $l4)) (f32.const 1.0))

                (local.set $ix (i32.add (i32.shr_u (i32.add (local.get $x) (i32.const 4)) (i32.const 2)) (i32.const 1)))
                (call $splat_voxel (local.get $ix) (local.get $iy) (i32x4.extract_lane 2 (local.get $iz4)) (f32x4.extract_lane 2 (local.get $l4)) (f32.const 1.0))

                (local.set $ix (i32.add (i32.shr_u (i32.add (local.get $x) (i32.const 5)) (i32.const 2)) (i32.const 1)))
                (call $splat_voxel (local.get $ix) (local.get $iy) (i32x4.extract_lane 3 (local.get $iz4)) (f32x4.extract_lane 3 (local.get $l4)) (f32.const 1.0))

                (local.set $cnt (i32.add (local.get $cnt) (i32.const 4)))
                (local.set $x (i32.add (local.get $x) (i32.const 4)))
                (br $x_lp0)
              )
            )
            (local.set $y (i32.add (local.get $y) (i32.const 1)))
            (br $y_lp0)
          )
        )
      )
      (else
        ;; Mode 1: Full trilinear-weighted splatting into 2x2x2 voxel neighborhood
        (local.set $y (i32.const 0))
        (block $y_done1
          (loop $y_lp1
            (br_if $y_done1 (i32.ge_u (local.get $y) (global.get $IMG_H)))
            (local.set $fy (f32.add (f32.mul (f32.convert_i32_u (local.get $y)) (local.get $inv_ss)) (f32.const 1.0)))
            (local.set $iy (i32.trunc_sat_f32_s (local.get $fy)))
            (local.set $ty (f32.sub (local.get $fy) (f32.convert_i32_s (local.get $iy))))
            (local.set $oy (f32.sub (f32.const 1.0) (local.get $ty)))

            (local.set $x (i32.const 0))
            (block $x_done1
              (loop $x_lp1
                (br_if $x_done1 (i32.ge_u (local.get $x) (global.get $IMG_W)))
                (local.set $off
                  (i32.shl (i32.add (i32.mul (local.get $y) (global.get $IMG_W)) (local.get $x)) (i32.const 2)))
                (local.set $luma (f32.load (i32.add (global.get $SRC_OFF) (local.get $off))))
                (local.set $fx (f32.add (f32.mul (f32.convert_i32_u (local.get $x)) (local.get $inv_ss)) (f32.const 1.0)))
                (local.set $fz (f32.add (f32.mul (local.get $luma) (local.get $inv_sr)) (f32.const 1.0)))

                (local.set $ix (i32.trunc_sat_f32_s (local.get $fx)))
                (local.set $iz (i32.trunc_sat_f32_s (local.get $fz)))
                (if (i32.gt_s (local.get $ix) (i32.const 16)) (then (local.set $ix (i32.const 16))))
                (if (i32.gt_s (local.get $iz) (i32.const 16)) (then (local.set $iz (i32.const 16))))

                (local.set $tx (f32.sub (local.get $fx) (f32.convert_i32_s (local.get $ix))))
                (local.set $tz (f32.sub (local.get $fz) (f32.convert_i32_s (local.get $iz))))
                (local.set $ox (f32.sub (f32.const 1.0) (local.get $tx)))
                (local.set $oz (f32.sub (f32.const 1.0) (local.get $tz)))

                (call $splat_voxel (local.get $ix) (local.get $iy) (local.get $iz) (local.get $luma) (f32.mul (f32.mul (local.get $ox) (local.get $oy)) (local.get $oz)))
                (call $splat_voxel (i32.add (local.get $ix) (i32.const 1)) (local.get $iy) (local.get $iz) (local.get $luma) (f32.mul (f32.mul (local.get $tx) (local.get $oy)) (local.get $oz)))
                (call $splat_voxel (local.get $ix) (i32.add (local.get $iy) (i32.const 1)) (local.get $iz) (local.get $luma) (f32.mul (f32.mul (local.get $ox) (local.get $ty)) (local.get $oz)))
                (call $splat_voxel (i32.add (local.get $ix) (i32.const 1)) (i32.add (local.get $iy) (i32.const 1)) (local.get $iz) (local.get $luma) (f32.mul (f32.mul (local.get $tx) (local.get $ty)) (local.get $oz)))
                (call $splat_voxel (local.get $ix) (local.get $iy) (i32.add (local.get $iz) (i32.const 1)) (local.get $luma) (f32.mul (f32.mul (local.get $ox) (local.get $oy)) (local.get $tz)))
                (call $splat_voxel (i32.add (local.get $ix) (i32.const 1)) (local.get $iy) (i32.add (local.get $iz) (i32.const 1)) (local.get $luma) (f32.mul (f32.mul (local.get $tx) (local.get $oy)) (local.get $tz)))
                (call $splat_voxel (local.get $ix) (i32.add (local.get $iy) (i32.const 1)) (i32.add (local.get $iz) (i32.const 1)) (local.get $luma) (f32.mul (f32.mul (local.get $ox) (local.get $ty)) (local.get $tz)))
                (call $splat_voxel (i32.add (local.get $ix) (i32.const 1)) (i32.add (local.get $iy) (i32.const 1)) (i32.add (local.get $iz) (i32.const 1)) (local.get $luma) (f32.mul (f32.mul (local.get $tx) (local.get $ty)) (local.get $tz)))

                (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
                (local.set $x (i32.add (local.get $x) (i32.const 1)))
                (br $x_lp1)
              )
            )
            (local.set $y (i32.add (local.get $y) (i32.const 1)))
            (br $y_lp1)
          )
        )
      )
    )

    (array.set $i32_arr (local.get $stats) (i32.const 0)
      (i32.add (array.get $i32_arr (local.get $stats) (i32.const 0)) (local.get $cnt)))
    (local.get $cnt)
  )

  ;; ==========================================================================
  ;; Stage 2: Separable 3D Gaussian Blur (5-tap [1,4,6,4,1]/16, tail-recursive)
  ;; ==========================================================================
  (func $clamp_coord (param $c i32) (param $hi i32) (result i32)
    (if (i32.lt_s (local.get $c) (i32.const 0)) (then (return (i32.const 0))))
    (if (i32.gt_s (local.get $c) (local.get $hi)) (then (return (local.get $hi))))
    (local.get $c)
  )

  ;; Tail-recursive multi-pass 3D axis blur over both homogeneous channels (val, w)
  (func $blur_axis_pass
    (param $axis i32) (param $rem_passes i32) (param $kern (ref $f32_arr)) (param $done_count i32)
    (result i32)
    (local $k0 f32) (local $k1 f32) (local $k2 f32)
    (local $z i32) (local $y i32) (local $x i32)
    (local $base i32) (local $stride i32)
    (local $p_m2 i32) (local $p_m1 i32) (local $p_0 i32) (local $p_p1 i32) (local $p_p2 i32)
    (local $c i32) (local $lim i32)
    (local $sv f32) (local $sw f32)
    (local $kv0 v128) (local $kv1 v128) (local $kv2 v128)
    (local $acc_v v128) (local $acc_w v128)
    (local $z4 v128)

    (@metadata.code.branch_hint "\00")
    (if (i32.le_s (local.get $rem_passes) (i32.const 0))
      (then (return (local.get $done_count)))
    )

    ;; Symmetric 5-tap kernel weights from GC f32 array: [k0, k1, k2, k1, k0]
    (local.set $k0 (array.get $f32_arr (local.get $kern) (i32.const 0)))
    (local.set $k1 (array.get $f32_arr (local.get $kern) (i32.const 1)))
    (local.set $k2 (array.get $f32_arr (local.get $kern) (i32.const 2)))
    (local.set $kv0 (f32x4.splat (local.get $k0)))
    (local.set $kv1 (f32x4.splat (local.get $k1)))
    (local.set $kv2 (f32x4.splat (local.get $k2)))
    (local.set $z4 (f32x4.splat (f32.const 0.0)))

    (if (i32.eq (local.get $axis) (i32.const 0))
      (then
        ;; Axis X: contiguous inner dimension -> vectorized f32x4 SIMD across x=2..14 + scalar borders
        (local.set $z (i32.const 0))
        (block $zx_done
          (loop $zx_lp
            (br_if $zx_done (i32.ge_u (local.get $z) (global.get $GZ)))
            (local.set $y (i32.const 0))
            (block $yx_done
              (loop $yx_lp
                (br_if $yx_done (i32.ge_u (local.get $y) (global.get $GY)))
                (local.set $base
                  (i32.shl
                    (i32.mul (i32.add (i32.mul (local.get $z) (global.get $GY)) (local.get $y)) (global.get $GX))
                    (i32.const 2)))

                ;; Interior x = 2, 6, 10, 14 (16 voxels in 4 SIMD iterations -> covers x=2..17? Wait: x=2..13 = 12 voxels!)
                (local.set $x (i32.const 2))
                (block $xv_done
                  (loop $xv_lp
                    (br_if $xv_done (i32.gt_u (local.get $x) (i32.const 12)))
                    (local.set $p_0 (i32.add (local.get $base) (i32.shl (local.get $x) (i32.const 2))))
                    ;; Val channel 5-tap SIMD
                    (local.set $acc_v
                      (f32x4.add
                        (f32x4.mul (local.get $kv2) (v128.load (i32.add (global.get $GVAL_OFF) (local.get $p_0))))
                        (f32x4.add
                          (f32x4.mul (local.get $kv1)
                            (f32x4.add
                              (v128.load (i32.add (global.get $GVAL_OFF) (i32.sub (local.get $p_0) (i32.const 4))))
                              (v128.load (i32.add (global.get $GVAL_OFF) (i32.add (local.get $p_0) (i32.const 4))))))
                          (f32x4.mul (local.get $kv0)
                            (f32x4.add
                              (v128.load (i32.add (global.get $GVAL_OFF) (i32.sub (local.get $p_0) (i32.const 8))))
                              (v128.load (i32.add (global.get $GVAL_OFF) (i32.add (local.get $p_0) (i32.const 8)))))))))
                    (local.set $acc_v (f32x4.relaxed_max (local.get $acc_v) (local.get $z4)))
                    (v128.store (i32.add (global.get $TVAL_OFF) (local.get $p_0)) (local.get $acc_v))

                    ;; Weight channel 5-tap SIMD
                    (local.set $acc_w
                      (f32x4.add
                        (f32x4.mul (local.get $kv2) (v128.load (i32.add (global.get $GW_OFF) (local.get $p_0))))
                        (f32x4.add
                          (f32x4.mul (local.get $kv1)
                            (f32x4.add
                              (v128.load (i32.add (global.get $GW_OFF) (i32.sub (local.get $p_0) (i32.const 4))))
                              (v128.load (i32.add (global.get $GW_OFF) (i32.add (local.get $p_0) (i32.const 4))))))
                          (f32x4.mul (local.get $kv0)
                            (f32x4.add
                              (v128.load (i32.add (global.get $GW_OFF) (i32.sub (local.get $p_0) (i32.const 8))))
                              (v128.load (i32.add (global.get $GW_OFF) (i32.add (local.get $p_0) (i32.const 8)))))))))
                    (local.set $acc_w (f32x4.relaxed_max (local.get $acc_w) (local.get $z4)))
                    (v128.store (i32.add (global.get $TW_OFF) (local.get $p_0)) (local.get $acc_w))

                    (local.set $x (i32.add (local.get $x) (i32.const 4)))
                    (br $xv_lp)
                  )
                )

                ;; Border voxels x in {0, 1, 14, 15, 16, 17}
                (local.set $x (i32.const 0))
                (block $xb_done
                  (loop $xb_lp
                    (br_if $xb_done (i32.ge_u (local.get $x) (global.get $GX)))
                    (if (i32.or (i32.lt_u (local.get $x) (i32.const 2)) (i32.ge_u (local.get $x) (i32.const 14)))
                      (then
                        (local.set $p_m2 (i32.add (local.get $base) (i32.shl (call $clamp_coord (i32.sub (local.get $x) (i32.const 2)) (i32.const 17)) (i32.const 2))))
                        (local.set $p_m1 (i32.add (local.get $base) (i32.shl (call $clamp_coord (i32.sub (local.get $x) (i32.const 1)) (i32.const 17)) (i32.const 2))))
                        (local.set $p_0  (i32.add (local.get $base) (i32.shl (local.get $x) (i32.const 2))))
                        (local.set $p_p1 (i32.add (local.get $base) (i32.shl (call $clamp_coord (i32.add (local.get $x) (i32.const 1)) (i32.const 17)) (i32.const 2))))
                        (local.set $p_p2 (i32.add (local.get $base) (i32.shl (call $clamp_coord (i32.add (local.get $x) (i32.const 2)) (i32.const 17)) (i32.const 2))))
                        (local.set $sv
                          (f32.add
                            (f32.mul (local.get $k2) (f32.load (i32.add (global.get $GVAL_OFF) (local.get $p_0))))
                            (f32.add
                              (f32.mul (local.get $k1) (f32.add (f32.load (i32.add (global.get $GVAL_OFF) (local.get $p_m1))) (f32.load (i32.add (global.get $GVAL_OFF) (local.get $p_p1)))))
                              (f32.mul (local.get $k0) (f32.add (f32.load (i32.add (global.get $GVAL_OFF) (local.get $p_m2))) (f32.load (i32.add (global.get $GVAL_OFF) (local.get $p_p2))))))))
                        (local.set $sw
                          (f32.add
                            (f32.mul (local.get $k2) (f32.load (i32.add (global.get $GW_OFF) (local.get $p_0))))
                            (f32.add
                              (f32.mul (local.get $k1) (f32.add (f32.load (i32.add (global.get $GW_OFF) (local.get $p_m1))) (f32.load (i32.add (global.get $GW_OFF) (local.get $p_p1)))))
                              (f32.mul (local.get $k0) (f32.add (f32.load (i32.add (global.get $GW_OFF) (local.get $p_m2))) (f32.load (i32.add (global.get $GW_OFF) (local.get $p_p2))))))))
                        (f32.store (i32.add (global.get $TVAL_OFF) (local.get $p_0)) (local.get $sv))
                        (f32.store (i32.add (global.get $TW_OFF) (local.get $p_0)) (local.get $sw))
                      )
                    )
                    (local.set $x (i32.add (local.get $x) (i32.const 1)))
                    (br $xb_lp)
                  )
                )

                (local.set $y (i32.add (local.get $y) (i32.const 1)))
                (br $yx_lp)
              )
            )
            (local.set $z (i32.add (local.get $z) (i32.const 1)))
            (br $zx_lp)
          )
        )
      )
      (else
        ;; Axis Y (axis=1, stride=18*4=72) or Axis Z (axis=2, stride=324*4=1296)
        ;; Vectorize across contiguous X (4 lanes at a time for x=0..15, scalar for x=16..17)
        (local.set $stride
          (select (i32.mul (global.get $GX) (i32.const 4))
                  (i32.mul (global.get $G_SLICE) (i32.const 4))
                  (i32.eq (local.get $axis) (i32.const 1))))
        (local.set $lim (i32.const 17))

        (local.set $z (i32.const 0))
        (block $zyz_done
          (loop $zyz_lp
            (br_if $zyz_done (i32.ge_u (local.get $z) (global.get $GZ)))
            (local.set $y (i32.const 0))
            (block $yyz_done
              (loop $yyz_lp
                (br_if $yyz_done (i32.ge_u (local.get $y) (global.get $GY)))
                (local.set $c (select (local.get $y) (local.get $z) (i32.eq (local.get $axis) (i32.const 1))))
                ;; Compute row base offsets for c-2, c-1, c, c+1, c+2 along chosen axis
                (local.set $base
                  (i32.shl
                    (i32.mul (i32.add (i32.mul (local.get $z) (global.get $GY)) (local.get $y)) (global.get $GX))
                    (i32.const 2)))
                (local.set $p_m2 (i32.add (local.get $base) (i32.mul (i32.sub (call $clamp_coord (i32.sub (local.get $c) (i32.const 2)) (local.get $lim)) (local.get $c)) (local.get $stride))))
                (local.set $p_m1 (i32.add (local.get $base) (i32.mul (i32.sub (call $clamp_coord (i32.sub (local.get $c) (i32.const 1)) (local.get $lim)) (local.get $c)) (local.get $stride))))
                (local.set $p_0  (local.get $base))
                (local.set $p_p1 (i32.add (local.get $base) (i32.mul (i32.sub (call $clamp_coord (i32.add (local.get $c) (i32.const 1)) (local.get $lim)) (local.get $c)) (local.get $stride))))
                (local.set $p_p2 (i32.add (local.get $base) (i32.mul (i32.sub (call $clamp_coord (i32.add (local.get $c) (i32.const 2)) (local.get $lim)) (local.get $c)) (local.get $stride))))

                ;; Vectorized x = 0, 4, 8, 12 (16 voxels)
                (local.set $x (i32.const 0))
                (block $xyz_vdone
                  (loop $xyz_vlp
                    (br_if $xyz_vdone (i32.ge_u (local.get $x) (i32.const 64))) ;; 16 * 4 bytes
                    (local.set $acc_v
                      (f32x4.add
                        (f32x4.mul (local.get $kv2) (v128.load (i32.add (global.get $GVAL_OFF) (i32.add (local.get $p_0) (local.get $x)))))
                        (f32x4.add
                          (f32x4.mul (local.get $kv1)
                            (f32x4.add
                              (v128.load (i32.add (global.get $GVAL_OFF) (i32.add (local.get $p_m1) (local.get $x))))
                              (v128.load (i32.add (global.get $GVAL_OFF) (i32.add (local.get $p_p1) (local.get $x))))))
                          (f32x4.mul (local.get $kv0)
                            (f32x4.add
                              (v128.load (i32.add (global.get $GVAL_OFF) (i32.add (local.get $p_m2) (local.get $x))))
                              (v128.load (i32.add (global.get $GVAL_OFF) (i32.add (local.get $p_p2) (local.get $x)))))))))
                    (local.set $acc_v (f32x4.relaxed_max (local.get $acc_v) (local.get $z4)))
                    (v128.store (i32.add (global.get $TVAL_OFF) (i32.add (local.get $p_0) (local.get $x))) (local.get $acc_v))

                    (local.set $acc_w
                      (f32x4.add
                        (f32x4.mul (local.get $kv2) (v128.load (i32.add (global.get $GW_OFF) (i32.add (local.get $p_0) (local.get $x)))))
                        (f32x4.add
                          (f32x4.mul (local.get $kv1)
                            (f32x4.add
                              (v128.load (i32.add (global.get $GW_OFF) (i32.add (local.get $p_m1) (local.get $x))))
                              (v128.load (i32.add (global.get $GW_OFF) (i32.add (local.get $p_p1) (local.get $x))))))
                          (f32x4.mul (local.get $kv0)
                            (f32x4.add
                              (v128.load (i32.add (global.get $GW_OFF) (i32.add (local.get $p_m2) (local.get $x))))
                              (v128.load (i32.add (global.get $GW_OFF) (i32.add (local.get $p_p2) (local.get $x)))))))))
                    (local.set $acc_w (f32x4.relaxed_max (local.get $acc_w) (local.get $z4)))
                    (v128.store (i32.add (global.get $TW_OFF) (i32.add (local.get $p_0) (local.get $x))) (local.get $acc_w))

                    (local.set $x (i32.add (local.get $x) (i32.const 16)))
                    (br $xyz_vlp)
                  )
                )

                ;; Remaining x = 16, 17 (byte offsets 64, 68)
                (block $xyz_sdone
                  (loop $xyz_slp
                    (br_if $xyz_sdone (i32.ge_u (local.get $x) (i32.const 72)))
                    (local.set $sv
                      (f32.add
                        (f32.mul (local.get $k2) (f32.load (i32.add (global.get $GVAL_OFF) (i32.add (local.get $p_0) (local.get $x)))))
                        (f32.add
                          (f32.mul (local.get $k1) (f32.add (f32.load (i32.add (global.get $GVAL_OFF) (i32.add (local.get $p_m1) (local.get $x)))) (f32.load (i32.add (global.get $GVAL_OFF) (i32.add (local.get $p_p1) (local.get $x))))))
                          (f32.mul (local.get $k0) (f32.add (f32.load (i32.add (global.get $GVAL_OFF) (i32.add (local.get $p_m2) (local.get $x)))) (f32.load (i32.add (global.get $GVAL_OFF) (i32.add (local.get $p_p2) (local.get $x)))))))))
                    (local.set $sw
                      (f32.add
                        (f32.mul (local.get $k2) (f32.load (i32.add (global.get $GW_OFF) (i32.add (local.get $p_0) (local.get $x)))))
                        (f32.add
                          (f32.mul (local.get $k1) (f32.add (f32.load (i32.add (global.get $GW_OFF) (i32.add (local.get $p_m1) (local.get $x)))) (f32.load (i32.add (global.get $GW_OFF) (i32.add (local.get $p_p1) (local.get $x))))))
                          (f32.mul (local.get $k0) (f32.add (f32.load (i32.add (global.get $GW_OFF) (i32.add (local.get $p_m2) (local.get $x)))) (f32.load (i32.add (global.get $GW_OFF) (i32.add (local.get $p_p2) (local.get $x)))))))))
                    (f32.store (i32.add (global.get $TVAL_OFF) (i32.add (local.get $p_0) (local.get $x))) (local.get $sv))
                    (f32.store (i32.add (global.get $TW_OFF) (i32.add (local.get $p_0) (local.get $x))) (local.get $sw))
                    (local.set $x (i32.add (local.get $x) (i32.const 4)))
                    (br $xyz_slp)
                  )
                )

                (local.set $y (i32.add (local.get $y) (i32.const 1)))
                (br $yyz_lp)
              )
            )
            (local.set $z (i32.add (local.get $z) (i32.const 1)))
            (br $zyz_lp)
          )
        )
      )
    )

    ;; Copy blurred ping-pong buffers back into active 3D grid via bulk-memory
    (memory.copy (global.get $GVAL_OFF) (global.get $TVAL_OFF) (global.get $G_BYTES))
    (memory.copy (global.get $GW_OFF) (global.get $TW_OFF) (global.get $G_BYTES))

    ;; Tail-recurse for remaining blur passes!
    (return_call $blur_axis_pass
      (local.get $axis)
      (i32.sub (local.get $rem_passes) (i32.const 1))
      (local.get $kern)
      (i32.add (local.get $done_count) (global.get $G_CELLS))
    )
  )

  (func $exec_blur (type $stage_fn) (param $st (ref $stage)) (param $ctx (ref $grid_ctx)) (result i32)
    (local $bl (ref $blur_stage))
    (local $n i32)
    (local $stats (ref $i32_arr))
    (local.set $bl (ref.cast (ref $blur_stage) (local.get $st)))
    (local.set $n
      (call $blur_axis_pass
        (struct.get $blur_stage $axis (local.get $bl))
        (struct.get $blur_stage $passes (local.get $bl))
        (struct.get $blur_stage $kernel (local.get $bl))
        (i32.const 0)))
    (local.set $stats (struct.get $grid_ctx $stats (local.get $ctx)))
    (array.set $i32_arr (local.get $stats) (i32.const 1)
      (i32.add (array.get $i32_arr (local.get $stats) (i32.const 1)) (local.get $n)))
    (local.get $n)
  )

  ;; ==========================================================================
  ;; Stage 3: Trilinear Slice + Homogeneous Division + Detail Enhancement
  ;; ==========================================================================
  (func $sample_trilinear_channel
    (param $base_off i32)
    (param $ix i32) (param $iy i32) (param $iz i32)
    (param $tx f32) (param $ty f32) (param $tz f32)
    (result f32)
    (local $ox f32) (local $oy f32) (local $oz f32)
    (local $o000 i32) (local $o010 i32) (local $o001 i32) (local $o011 i32)
    (local $c00 f32) (local $c10 f32) (local $c01 f32) (local $c11 f32)
    (local $c0 f32) (local $c1 f32)

    (local.set $ox (f32.sub (f32.const 1.0) (local.get $tx)))
    (local.set $oy (f32.sub (f32.const 1.0) (local.get $ty)))
    (local.set $oz (f32.sub (f32.const 1.0) (local.get $tz)))

    (local.set $o000 (i32.add (local.get $base_off) (call $voxel_byte_off (local.get $ix) (local.get $iy) (local.get $iz))))
    (local.set $o010 (i32.add (local.get $o000) (i32.const 72)))    ;; +18*4 bytes (+1 in Y)
    (local.set $o001 (i32.add (local.get $o000) (i32.const 1296)))  ;; +324*4 bytes (+1 in Z)
    (local.set $o011 (i32.add (local.get $o001) (i32.const 72)))

    ;; Interpolate along X (4 pairs)
    (local.set $c00 (f32.add (f32.mul (local.get $ox) (f32.load (local.get $o000))) (f32.mul (local.get $tx) (f32.load (i32.add (local.get $o000) (i32.const 4))))))
    (local.set $c10 (f32.add (f32.mul (local.get $ox) (f32.load (local.get $o010))) (f32.mul (local.get $tx) (f32.load (i32.add (local.get $o010) (i32.const 4))))))
    (local.set $c01 (f32.add (f32.mul (local.get $ox) (f32.load (local.get $o001))) (f32.mul (local.get $tx) (f32.load (i32.add (local.get $o001) (i32.const 4))))))
    (local.set $c11 (f32.add (f32.mul (local.get $ox) (f32.load (local.get $o011))) (f32.mul (local.get $tx) (f32.load (i32.add (local.get $o011) (i32.const 4))))))

    ;; Interpolate along Y (2 pairs)
    (local.set $c0 (f32.add (f32.mul (local.get $oy) (local.get $c00)) (f32.mul (local.get $ty) (local.get $c10))))
    (local.set $c1 (f32.add (f32.mul (local.get $oy) (local.get $c01)) (f32.mul (local.get $ty) (local.get $c11))))

    ;; Interpolate along Z
    (f32.add (f32.mul (local.get $oz) (local.get $c0)) (f32.mul (local.get $tz) (local.get $c1)))
  )

  ;; Helper that validates homogeneous weight and throws $zero_weight_err if degenerate
  (func $homogeneous_divide (param $v f32) (param $w f32) (param $px_idx i32) (result f32)
    (@metadata.code.branch_hint "\00")
    (if (f32.lt (local.get $w) (f32.const 0.0001))
      (then (throw $zero_weight_err (local.get $px_idx)))
    )
    (f32.div (local.get $v) (local.get $w))
  )

  ;; Wrapper demonstrating catch_ref + throw_ref rethrowing of $zero_weight_err
  (func $checked_divide (param $v f32) (param $w f32) (param $px_idx i32) (result f32)
    (local $ex exnref)
    (local $bad_idx i32)
    (block $on_zero (result i32 exnref)
      (try_table (result f32) (catch_ref $zero_weight_err $on_zero)
        (call $homogeneous_divide (local.get $v) (local.get $w) (local.get $px_idx))
      )
      (return)
    )
    (local.set $ex)
    (local.set $bad_idx)
    (throw_ref (local.get $ex))
  )

  (func $exec_slice (type $stage_fn) (param $st (ref $stage)) (param $ctx (ref $grid_ctx)) (result i32)
    (local $sl (ref $slice_stage))
    (local $boost f32)
    (local $out_base i32)
    (local $y i32) (local $x i32) (local $idx i32) (local $off i32)
    (local $luma f32)
    (local $fx f32) (local $fy f32) (local $fz f32)
    (local $ix i32) (local $iy i32) (local $iz i32)
    (local $tx f32) (local $ty f32) (local $tz f32)
    (local $sv f32) (local $sw f32) (local $base f32)
    (local $stats (ref $i32_arr))
    (local $p i32)
    (local $src4 v128) (local $base4 v128) (local $det4 v128) (local $enh4 v128)
    (local $boost4 v128) (local $z4 v128) (local $m4 v128)

    (local.set $sl (ref.cast (ref $slice_stage) (local.get $st)))
    (local.set $boost (struct.get $slice_stage $detail_boost (local.get $sl)))
    (local.set $out_base (struct.get $slice_stage $out_base (local.get $sl)))
    (local.set $stats (struct.get $grid_ctx $stats (local.get $ctx)))

    (local.set $y (i32.const 0))
    (block $y_done
      (loop $y_lp
        (br_if $y_done (i32.ge_u (local.get $y) (global.get $IMG_H)))
        (local.set $fy (f32.add (f32.mul (f32.convert_i32_u (local.get $y)) (f32.const 0.25)) (f32.const 1.0)))
        (local.set $iy (i32.trunc_sat_f32_s (local.get $fy)))
        (local.set $ty (f32.sub (local.get $fy) (f32.convert_i32_s (local.get $iy))))

        (local.set $x (i32.const 0))
        (block $x_done
          (loop $x_lp
            (br_if $x_done (i32.ge_u (local.get $x) (global.get $IMG_W)))
            (local.set $idx (i32.add (i32.mul (local.get $y) (global.get $IMG_W)) (local.get $x)))
            (local.set $off (i32.shl (local.get $idx) (i32.const 2)))
            (local.set $luma (f32.load (i32.add (global.get $SRC_OFF) (local.get $off))))

            (local.set $fx (f32.add (f32.mul (f32.convert_i32_u (local.get $x)) (f32.const 0.25)) (f32.const 1.0)))
            (local.set $fz (f32.add (f32.mul (local.get $luma) (f32.const 0.0625)) (f32.const 1.0)))

            (local.set $ix (i32.trunc_sat_f32_s (local.get $fx)))
            (local.set $iz (i32.trunc_sat_f32_s (local.get $fz)))
            (if (i32.gt_s (local.get $ix) (i32.const 16)) (then (local.set $ix (i32.const 16))))
            (if (i32.gt_s (local.get $iz) (i32.const 16)) (then (local.set $iz (i32.const 16))))

            (local.set $tx (f32.sub (local.get $fx) (f32.convert_i32_s (local.get $ix))))
            (local.set $tz (f32.sub (local.get $fz) (f32.convert_i32_s (local.get $iz))))

            (local.set $sv (call $sample_trilinear_channel (global.get $GVAL_OFF) (local.get $ix) (local.get $iy) (local.get $iz) (local.get $tx) (local.get $ty) (local.get $tz)))
            (local.set $sw (call $sample_trilinear_channel (global.get $GW_OFF) (local.get $ix) (local.get $iy) (local.get $iz) (local.get $tx) (local.get $ty) (local.get $tz)))

            (block $after_div
              (block $on_zerr (result i32)
                (try_table (catch $zero_weight_err $on_zerr)
                  (local.set $base (call $checked_divide (local.get $sv) (local.get $sw) (local.get $idx)))
                  (br $after_div)
                )
                (unreachable)
              )
              (drop)
              (local.set $base (local.get $luma))
              (array.set $i32_arr (local.get $stats) (i32.const 3)
                (i32.add (array.get $i32_arr (local.get $stats) (i32.const 3)) (i32.const 1)))
            )

            (f32.store (i32.add (local.get $out_base) (local.get $off)) (local.get $base))

            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (br $x_lp)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $y_lp)
      )
    )

    ;; Vectorized edge-aware detail enhancement: enhanced = clamp(base + boost*(src - base), 0, 255)
    (local.set $boost4 (f32x4.splat (local.get $boost)))
    (local.set $z4 (f32x4.splat (f32.const 0.0)))
    (local.set $m4 (f32x4.splat (f32.const 255.0)))
    (local.set $p (i32.const 0))
    (block $enh_done
      (loop $enh_lp
        (br_if $enh_done (i32.ge_u (local.get $p) (global.get $IMG_BYTES)))
        (local.set $src4 (v128.load (i32.add (global.get $SRC_OFF) (local.get $p))))
        (local.set $base4 (v128.load (i32.add (local.get $out_base) (local.get $p))))
        (local.set $base4 (f32x4.relaxed_min (f32x4.relaxed_max (local.get $base4) (local.get $z4)) (local.get $m4)))
        (v128.store (i32.add (local.get $out_base) (local.get $p)) (local.get $base4))

        (local.set $det4 (f32x4.sub (local.get $src4) (local.get $base4)))
        (local.set $enh4 (f32x4.add (local.get $base4) (f32x4.mul (local.get $boost4) (local.get $det4))))
        (local.set $enh4 (f32x4.relaxed_min (f32x4.relaxed_max (local.get $enh4) (local.get $z4)) (local.get $m4)))
        (v128.store (i32.add (global.get $DET_OFF) (local.get $p)) (local.get $enh4))

        (local.set $p (i32.add (local.get $p) (i32.const 16)))
        (br $enh_lp)
      )
    )

    (array.set $i32_arr (local.get $stats) (i32.const 2)
      (i32.add (array.get $i32_arr (local.get $stats) (i32.const 2)) (global.get $IMG_PIXELS)))
    (global.get $IMG_PIXELS)
  )

  ;; ==========================================================================
  ;; Tail-Recursive Pipeline Dispatcher (uses typed call_ref / return_call_ref
  ;; + GC br_on_cast + exception guard)
  ;; ==========================================================================
  (func $dispatch_stage (type $stage_fn) (param $st (ref $stage)) (param $ctx (ref $grid_ctx)) (result i32)
    (local $kind i32)
    (local $fn_ref (ref null $stage_fn))

    ;; Exercise GC br_on_cast / ref.test before typed table dispatch
    (block $is_splat (result (ref $splat_stage))
      (drop (br_on_cast $is_splat (ref $stage) (ref $splat_stage) (local.get $st)))
      (local.set $kind (struct.get $stage $kind (local.get $st)))
      (local.set $fn_ref (table.get $stage_tbl (local.get $kind)))
      (return_call_ref $stage_fn (local.get $st) (local.get $ctx) (ref.as_non_null (local.get $fn_ref)))
    )
    (drop)
    (return_call_ref $stage_fn (local.get $st) (local.get $ctx) (ref.as_non_null (table.get $stage_tbl (i32.const 0))))
  )

  (func $run_pipeline
    (param $stages (ref $stage_arr)) (param $idx i32) (param $len i32) (param $ctx (ref $grid_ctx)) (param $acc i32)
    (result i32)
    (local $st_opt (ref null $stage))
    (local $st (ref $stage))
    (local $res i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $idx) (local.get $len))
      (then (return (local.get $acc)))
    )

    (local.set $st_opt (array.get $stage_arr (local.get $stages) (local.get $idx)))
    (block $skip
      (local.set $st (br_on_null $skip (local.get $st_opt)))
      (@metadata.code.branch_hint "\01")
      (if (struct.get $stage $enabled (local.get $st))
        (then
          (local.set $res (call $dispatch_stage (local.get $st) (local.get $ctx)))
          (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $res)) (global.get $FNV_PRIME)))
        )
      )
    )

    (return_call $run_pipeline
      (local.get $stages)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $len)
      (local.get $ctx)
      (local.get $acc)
    )
  )

  ;; ==========================================================================
  ;; Quantized Tone-Curve LUT Post-Process (Relaxed SIMD swizzle + laneselect)
  ;; ==========================================================================
  (func $quantize_tone_curve (param $ctx (ref $grid_ctx)) (result i32)
    (local $i i32)
    (local $out_i i32)
    (local $b0 v128) (local $b1 v128) (local $b2 v128) (local $b3 v128)
    (local $d0 v128) (local $d1 v128) (local $d2 v128) (local $d3 v128)
    (local $q0 v128) (local $q1 v128) (local $q2 v128) (local $q3 v128)
    (local $diff v128) (local $mask v128) (local $sel v128)
    (local $u16_0 v128) (local $u16_1 v128) (local $u8_vec v128)
    (local $nib v128) (local $mapped v128) (local $blend v128)
    (local $scurve v128)
    (local $mask0f v128)
    (local $thresh v128)
    (local $sum i32)

    ;; 16-entry S-curve perceptual tone mapping LUT (deterministic swizzle domain 0..15)
    (local.set $scurve (v128.const i8x16 0 4 10 18 29 44 63 86 112 138 162 184 204 222 239 255))
    (local.set $mask0f (i8x16.splat (i32.const 15)))
    (local.set $thresh (i32x4.splat (i32.const 20)))
    (local.set $sum (i32.const 0))

    (local.set $i (i32.const 0))
    (local.set $out_i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (global.get $IMG_BYTES)))

        ;; Load 16 base + 16 detail-enhanced floats, convert via i32x4.relaxed_trunc_f32x4_s
        ;; and branchlessly choose enhanced vs base using i32x4.relaxed_laneselect when |det-base| > 20
        (local.set $b0 (i32x4.relaxed_trunc_f32x4_s (v128.load (i32.add (global.get $OUT_OFF) (local.get $i)))))
        (local.set $d0 (i32x4.relaxed_trunc_f32x4_s (v128.load (i32.add (global.get $DET_OFF) (local.get $i)))))
        (local.set $diff (i32x4.abs (i32x4.sub (local.get $d0) (local.get $b0))))
        (local.set $mask (i32x4.gt_s (local.get $diff) (local.get $thresh)))
        (local.set $q0 (i32x4.relaxed_laneselect (local.get $b0) (local.get $d0) (local.get $mask)))

        (local.set $b1 (i32x4.relaxed_trunc_f32x4_s (v128.load (i32.add (global.get $OUT_OFF) (i32.add (local.get $i) (i32.const 16))))))
        (local.set $d1 (i32x4.relaxed_trunc_f32x4_s (v128.load (i32.add (global.get $DET_OFF) (i32.add (local.get $i) (i32.const 16))))))
        (local.set $diff (i32x4.abs (i32x4.sub (local.get $d1) (local.get $b1))))
        (local.set $mask (i32x4.gt_s (local.get $diff) (local.get $thresh)))
        (local.set $q1 (i32x4.relaxed_laneselect (local.get $b1) (local.get $d1) (local.get $mask)))

        (local.set $b2 (i32x4.relaxed_trunc_f32x4_s (v128.load (i32.add (global.get $OUT_OFF) (i32.add (local.get $i) (i32.const 32))))))
        (local.set $d2 (i32x4.relaxed_trunc_f32x4_s (v128.load (i32.add (global.get $DET_OFF) (i32.add (local.get $i) (i32.const 32))))))
        (local.set $diff (i32x4.abs (i32x4.sub (local.get $d2) (local.get $b2))))
        (local.set $mask (i32x4.gt_s (local.get $diff) (local.get $thresh)))
        (local.set $q2 (i32x4.relaxed_laneselect (local.get $b2) (local.get $d2) (local.get $mask)))

        (local.set $b3 (i32x4.relaxed_trunc_f32x4_s (v128.load (i32.add (global.get $OUT_OFF) (i32.add (local.get $i) (i32.const 48))))))
        (local.set $d3 (i32x4.relaxed_trunc_f32x4_s (v128.load (i32.add (global.get $DET_OFF) (i32.add (local.get $i) (i32.const 48))))))
        (local.set $diff (i32x4.abs (i32x4.sub (local.get $d3) (local.get $b3))))
        (local.set $mask (i32x4.gt_s (local.get $diff) (local.get $thresh)))
        (local.set $q3 (i32x4.relaxed_laneselect (local.get $b3) (local.get $d3) (local.get $mask)))

        ;; Pack 16 i32 lanes -> 16 u8 bytes
        (local.set $u16_0 (i16x8.narrow_i32x4_u (local.get $q0) (local.get $q1)))
        (local.set $u16_1 (i16x8.narrow_i32x4_u (local.get $q2) (local.get $q3)))
        (local.set $u8_vec (i8x16.narrow_i16x8_u (local.get $u16_0) (local.get $u16_1)))

        ;; Apply 16-entry S-curve LUT using i8x16.relaxed_swizzle on upper nibble [0..15]
        (local.set $nib (v128.and (i8x16.shr_u (local.get $u8_vec) (i32.const 4)) (local.get $mask0f)))
        (local.set $mapped (i8x16.relaxed_swizzle (local.get $scurve) (local.get $nib)))
        ;; Average raw quantized byte and tone-mapped byte
        (local.set $blend (i8x16.avgr_u (local.get $u8_vec) (local.get $mapped)))
        (v128.store (i32.add (global.get $LUT_OFF) (local.get $out_i)) (local.get $blend))

        (local.set $sum (i32.add (local.get $sum) (i8x16.extract_lane_u 0 (local.get $blend))))
        (local.set $i (i32.add (local.get $i) (i32.const 64)))
        (local.set $out_i (i32.add (local.get $out_i) (i32.const 16)))
        (br $lp)
      )
    )
    (array.set $i32_arr (struct.get $grid_ctx $stats (local.get $ctx)) (i32.const 4) (local.get $sum))
    (local.get $sum)
  )

  ;; Tail-recursive FNV-1a folder via return_call_indirect
  (func $fold_u8_tail (type $fold_fn) (param $idx i32) (param $len i32) (param $acc i32) (result i32)
    (local $next i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $idx) (local.get $len))
      (then (return (local.get $acc)))
    )
    (local.set $next
      (i32.mul
        (i32.xor (local.get $acc) (i32.load8_u (i32.add (global.get $LUT_OFF) (local.get $idx))))
        (global.get $FNV_PRIME)))
    (return_call_indirect $fold_tbl (type $fold_fn)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $len)
      (local.get $next)
      (i32.const 0)
    )
  )

  ;; Verify exception recovery paths on deliberate out-of-bounds & zero-weight probes
  (func $verify_exception_guards (param $ctx (ref $grid_ctx)) (result i32)
    (local $caught i32)
    (local $e0 i32)
    (local $e1 i32)
    (local.set $caught (i32.const 0))

    ;; Probe 1: out-of-bounds voxel throws $grid_bounds_err
    (block $after_p1
      (block $on_oob (result i32 i32)
        (try_table (catch $grid_bounds_err $on_oob)
          (drop (call $voxel_byte_off (i32.const 25) (i32.const 20) (i32.const 20)))
          (br $after_p1)
        )
        (unreachable)
      )
      (local.set $e1)
      (local.set $e0)
      (local.set $caught (i32.add (local.get $caught) (i32.xor (local.get $e0) (local.get $e1))))
    )

    ;; Probe 2: zero-weight homogeneous sample throws $zero_weight_err (rethrown via catch_ref+throw_ref!)
    (block $after_p2
      (block $on_zw (result i32)
        (try_table (catch $zero_weight_err $on_zw)
          (drop (call $checked_divide (f32.const 42.0) (f32.const 0.0) (i32.const 1337)))
          (br $after_p2)
        )
        (unreachable)
      )
      (local.set $e0)
      (local.set $caught (i32.add (local.get $caught) (local.get $e0)))
    )

    (array.set $i32_arr (struct.get $grid_ctx $stats (local.get $ctx)) (i32.const 3)
      (i32.add (array.get $i32_arr (struct.get $grid_ctx $stats (local.get $ctx)) (i32.const 3)) (i32.const 2)))
    (local.get $caught)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Zero-Import, Idempotent)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $ctx (ref $grid_ctx))
    (local $stats (ref $i32_arr))
    (local $kern5 (ref $f32_arr))
    (local $stages (ref $stage_arr))
    (local $acc i32)
    (local $round i32)
    (local $k i32)

    ;; Construct 5-tap binomial kernel [1/16, 4/16, 6/16] in GC f32 array
    (local.set $kern5
      (array.new_fixed $f32_arr 3
        (f32.const 0.0625)
        (f32.const 0.25)
        (f32.const 0.375)))
    (local.set $stats (array.new $i32_arr (i32.const 0) (i32.const 5)))
    (local.set $ctx
      (struct.new $grid_ctx
        (global.get $IMG_W) (global.get $IMG_H)
        (global.get $GX) (global.get $GY) (global.get $GZ)
        (local.get $stats)))

    (local.set $acc (global.get $FNV_OFFSET))

    ;; Run 4 rounds alternating nearest-voxel splat (mode=0) and full trilinear splat (mode=1)
    (local.set $round (i32.const 0))
    (block $r_done
      (loop $r_lp
        (br_if $r_done (i32.ge_u (local.get $round) (i32.const 4)))

        (call $synth_image (i32.add (i32.const 0x13579BDF) (i32.mul (local.get $round) (i32.const 7919))))

        ;; Build 5-stage GC bilateral pipeline: Splat -> BlurX -> BlurY -> BlurZ -> Slice
        (local.set $stages
          (array.new_fixed $stage_arr 5
            (struct.new $splat_stage
              (i32.const 0) (i32.const 1)
              (ref.i31 (i32.and (local.get $round) (i32.const 1)))
              (f32.const 0.25) (f32.const 0.0625))
            (struct.new $blur_stage
              (i32.const 1) (i32.const 1) (i32.const 0) (i32.const 2) (local.get $kern5))
            (struct.new $blur_stage
              (i32.const 1) (i32.const 1) (i32.const 1) (i32.const 2) (local.get $kern5))
            (struct.new $blur_stage
              (i32.const 1) (i32.const 1) (i32.const 2) (i32.const 2) (local.get $kern5))
            (struct.new $slice_stage
              (i32.const 2) (i32.const 1) (f32.const 1.5) (global.get $OUT_OFF))
          )
        )

        (local.set $acc (call $run_pipeline (local.get $stages) (i32.const 0) (i32.const 5) (local.get $ctx) (local.get $acc)))
        (local.set $acc (i32.xor (local.get $acc) (call $quantize_tone_curve (local.get $ctx))))
        (local.set $acc (call $fold_u8_tail (i32.const 0) (global.get $IMG_PIXELS) (local.get $acc)))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $r_lp)
      )
    )

    ;; Exercise exception guards and fold GC stats array
    (local.set $acc (i32.xor (local.get $acc) (call $verify_exception_guards (local.get $ctx))))
    (local.set $k (i32.const 0))
    (block $s_done
      (loop $s_lp
        (br_if $s_done (i32.ge_u (local.get $k) (i32.const 5)))
        (local.set $acc
          (i32.mul
            (i32.xor (local.get $acc) (array.get $i32_arr (local.get $stats) (local.get $k)))
            (global.get $FNV_PRIME)))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br $s_lp)
      )
    )

    (local.get $acc)
  )
)
