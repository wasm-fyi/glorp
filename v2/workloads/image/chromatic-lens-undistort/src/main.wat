(module
  ;; ===========================================================================
  ;; chromatic-lens-undistort (Wasm 2.0 handwritten WAT)
  ;;
  ;; Brown-Conrady radial (k1, k2) + tangential (p1, p2) camera lens
  ;; undistortion and lateral chromatic aberration correction with per-channel
  ;; R/G/B radial scaling and SIMD128 Catmull-Rom 4x4 bicubic resampling.
  ;;
  ;; Wasm 2.0 features actively exercised:
  ;;   - simd128: f32x4 Catmull-Rom cubic basis, 4x4 bicubic convolution,
  ;;              f32x4 clamp + i32x4.trunc_sat_f32x4_u + RGBA8 narrowing pack
  ;;   - saturating-float-to-int: i32.trunc_sat_f32_s, i32x4.trunc_sat_f32x4_u
  ;;   - multi-value: Brown-Conrady (xd, yd), coord split (i32, f32), lens profiles
  ;;   - bulk-memory: memory.fill, memory.copy
  ;;   - sign-extension: i32.extend8_s in chart synthesis and diff checksum
  ;;   - reference-types: funcref table + call_indirect lens profile dispatch
  ;; ===========================================================================

  ;; 2 pages = 128 KiB linear memory:
  ;;   0x1000..0x4FFF : 64x64 RGBA8 synthetic optical test chart (16384 B)
  ;;   0x5000..0x8FFF : 64x64 RGBA8 undistorted output buffer    (16384 B)
  ;;   0x9000..0xCFFF : 64x64 RGBA8 saved Profile-0 frame        (16384 B)
  (memory (export "memory") 2)

  ;; Lens profile signature: returns (k1, k2, p1, p2, scale_r, scale_g, scale_b)
  (type $lens_profile_sig (func (result f32 f32 f32 f32 f32 f32 f32)))

  (table $profiles 2 funcref)
  (elem (i32.const 0) $profile_wide_barrel $profile_tele_pincushion)

  ;; Profile 0: Wide-angle barrel distortion + positive lateral CA (R outward, B inward)
  (func $profile_wide_barrel (type $lens_profile_sig)
    (f32.const -0.28)   ;; k1
    (f32.const  0.085)  ;; k2
    (f32.const  0.004)  ;; p1
    (f32.const -0.003)  ;; p2
    (f32.const  1.022)  ;; scale_r
    (f32.const  1.000)  ;; scale_g
    (f32.const  0.980)  ;; scale_b
  )

  ;; Profile 1: Telephoto pincushion distortion + inverse lateral CA
  (func $profile_tele_pincushion (type $lens_profile_sig)
    (f32.const  0.16)   ;; k1
    (f32.const -0.042)  ;; k2
    (f32.const -0.006)  ;; p1
    (f32.const  0.005)  ;; p2
    (f32.const  0.985)  ;; scale_r
    (f32.const  1.000)  ;; scale_g
    (f32.const  1.019)  ;; scale_b
  )

  ;; Clamp integer x to [0, 63]
  (func $clamp63 (param $v i32) (result i32)
    (if (result i32) (i32.lt_s (local.get $v) (i32.const 0))
      (then (i32.const 0))
      (else
        (if (result i32) (i32.gt_s (local.get $v) (i32.const 63))
          (then (i32.const 63))
          (else (local.get $v))
        )
      )
    )
  )

  ;; Synthesize a 64x64 RGBA8 optical calibration chart at 0x1000:
  ;;   - Precision 8px grid lines
  ;;   - Concentric radial target rings
  ;;   - Diagonal checkerboard wedges & RGB color bars
  ;;   Uses i32.extend8_s for signed centered coordinates.
  (func $synthesize_chart
    (local $y i32)
    (local $x i32)
    (local $dx i32)
    (local $dy i32)
    (local $r2 i32)
    (local $r i32)
    (local $g i32)
    (local $b i32)
    (local $ptr i32)
    (local $checker i32)
    (local $ring i32)

    (local.set $ptr (i32.const 0x1000))
    (local.set $y (i32.const 0))
    (loop $y_loop
      (local.set $dy (i32.extend8_s (i32.sub (local.get $y) (i32.const 32))))
      (local.set $x (i32.const 0))
      (loop $x_loop
        (local.set $dx (i32.extend8_s (i32.sub (local.get $x) (i32.const 32))))
        (local.set $r2
          (i32.add
            (i32.mul (local.get $dx) (local.get $dx))
            (i32.mul (local.get $dy) (local.get $dy))
          )
        )

        ;; Smooth chromatic gradient base
        (local.set $r (i32.add (i32.const 40) (i32.mul (local.get $x) (i32.const 3))))
        (local.set $g (i32.add (i32.const 32) (i32.mul (local.get $y) (i32.const 3))))
        (local.set $b
          (i32.sub
            (i32.const 220)
            (i32.shr_u (i32.add (local.get $x) (local.get $y)) (i32.const 0))
          )
        )

        ;; Checkerboard modulation in outer region (r2 > 220)
        (local.set $checker
          (i32.and
            (i32.xor
              (i32.shr_u (local.get $x) (i32.const 2))
              (i32.shr_u (local.get $y) (i32.const 2))
            )
            (i32.const 1)
          )
        )
        (if (i32.gt_s (local.get $r2) (i32.const 220))
          (then
            (if (local.get $checker)
              (then
                (local.set $r (i32.add (local.get $r) (i32.const 55)))
                (local.set $g (i32.sub (local.get $g) (i32.const 20)))
              )
              (else
                (local.set $b (i32.add (local.get $b) (i32.const 45)))
              )
            )
          )
        )

        ;; Concentric optical target rings
        (local.set $ring (i32.and (i32.shr_u (local.get $r2) (i32.const 5)) (i32.const 3)))
        (if (i32.eqz (local.get $ring))
          (then
            (local.set $r (i32.const 245))
            (local.set $g (i32.const 238))
            (local.set $b (i32.const 210))
          )
        )

        ;; Precision 8-pixel calibration grid lines
        (if
          (i32.or
            (i32.eqz (i32.and (local.get $x) (i32.const 7)))
            (i32.eqz (i32.and (local.get $y) (i32.const 7)))
          )
          (then
            (local.set $r (i32.const 18))
            (local.set $g (i32.const 24))
            (local.set $b (i32.const 32))
          )
        )

        ;; High-contrast diagonal chromatic edge through center
        (if (i32.le_s (call $abs_diff (local.get $dx) (local.get $dy)) (i32.const 1))
          (then
            (local.set $r (i32.const 250))
            (local.set $g (i32.const 64))
            (local.set $b (i32.const 220))
          )
        )

        ;; Clamp R,G,B to [0, 255] via byte-safe masking after saturation
        (if (i32.lt_s (local.get $r) (i32.const 0)) (then (local.set $r (i32.const 0))))
        (if (i32.gt_s (local.get $r) (i32.const 255)) (then (local.set $r (i32.const 255))))
        (if (i32.lt_s (local.get $g) (i32.const 0)) (then (local.set $g (i32.const 0))))
        (if (i32.gt_s (local.get $g) (i32.const 255)) (then (local.set $g (i32.const 255))))
        (if (i32.lt_s (local.get $b) (i32.const 0)) (then (local.set $b (i32.const 0))))
        (if (i32.gt_s (local.get $b) (i32.const 255)) (then (local.set $b (i32.const 255))))

        ;; Store RGBA8 pixel
        (i32.store8 offset=0 (local.get $ptr) (local.get $r))
        (i32.store8 offset=1 (local.get $ptr) (local.get $g))
        (i32.store8 offset=2 (local.get $ptr) (local.get $b))
        (i32.store8 offset=3 (local.get $ptr) (i32.const 255))

        (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (br_if $x_loop (i32.lt_u (local.get $x) (i32.const 64)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (br_if $y_loop (i32.lt_u (local.get $y) (i32.const 64)))
    )
  )

  ;; Helper: |a - b|
  (func $abs_diff (param $a i32) (param $b i32) (result i32)
    (local $d i32)
    (local.set $d (i32.sub (local.get $a) (local.get $b)))
    (if (result i32) (i32.lt_s (local.get $d) (i32.const 0))
      (then (i32.sub (i32.const 0) (local.get $d)))
      (else (local.get $d))
    )
  )

  ;; Brown-Conrady radial + tangential distortion with per-channel lateral CA scale.
  ;; Multi-value return: (xd, yd) in normalized [-1, 1] image coordinates.
  (func $brown_conrady
    (param $xn f32) (param $yn f32)
    (param $k1 f32) (param $k2 f32)
    (param $p1 f32) (param $p2 f32)
    (param $scale f32)
    (result f32 f32)
    (local $x f32)
    (local $y f32)
    (local $x2 f32)
    (local $y2 f32)
    (local $xy f32)
    (local $r2 f32)
    (local $rad f32)
    (local $xd f32)
    (local $yd f32)

    (local.set $x (f32.mul (local.get $xn) (local.get $scale)))
    (local.set $y (f32.mul (local.get $yn) (local.get $scale)))
    (local.set $x2 (f32.mul (local.get $x) (local.get $x)))
    (local.set $y2 (f32.mul (local.get $y) (local.get $y)))
    (local.set $xy (f32.mul (local.get $x) (local.get $y)))
    (local.set $r2 (f32.add (local.get $x2) (local.get $y2)))

    ;; rad = 1 + k1*r^2 + k2*r^4 = 1 + r^2 * (k1 + k2*r^2)
    (local.set $rad
      (f32.add
        (f32.const 1.0)
        (f32.mul
          (local.get $r2)
          (f32.add (local.get $k1) (f32.mul (local.get $k2) (local.get $r2)))
        )
      )
    )

    ;; xd = x*rad + 2*p1*x*y + p2*(r^2 + 2*x^2)
    (local.set $xd
      (f32.add
        (f32.mul (local.get $x) (local.get $rad))
        (f32.add
          (f32.mul (f32.const 2.0) (f32.mul (local.get $p1) (local.get $xy)))
          (f32.mul
            (local.get $p2)
            (f32.add (local.get $r2) (f32.mul (f32.const 2.0) (local.get $x2)))
          )
        )
      )
    )

    ;; yd = y*rad + p1*(r^2 + 2*y^2) + 2*p2*x*y
    (local.set $yd
      (f32.add
        (f32.mul (local.get $y) (local.get $rad))
        (f32.add
          (f32.mul
            (local.get $p1)
            (f32.add (local.get $r2) (f32.mul (f32.const 2.0) (local.get $y2)))
          )
          (f32.mul (f32.const 2.0) (f32.mul (local.get $p2) (local.get $xy)))
        )
      )
    )

    (local.get $xd)
    (local.get $yd)
  )

  ;; Split float coordinate into (floor_int, frac_t) using multi-value + trunc_sat_f32_s
  (func $split_coord (param $c f32) (result i32 f32)
    (local $fl f32)
    (local.set $fl (f32.floor (local.get $c)))
    (i32.trunc_sat_f32_s (local.get $fl))
    (f32.sub (local.get $c) (local.get $fl))
  )

  ;; Compute 4 Catmull-Rom cubic weights [w0, w1, w2, w3] in a single v128 (f32x4)
  ;; via SIMD Horner evaluation: ((c3*t + c2)*t + c1)*t + c0
  (func $catmull_rom_weights (param $t f32) (result v128)
    (local $tv v128)
    (local $acc v128)
    (local.set $tv (f32x4.splat (local.get $t)))
    ;; c3 = [-0.5, 1.5, -1.5, 0.5]
    (local.set $acc (v128.const f32x4 -0.5 1.5 -1.5 0.5))
    ;; acc = acc * t + c2, where c2 = [1.0, -2.5, 2.0, -0.5]
    (local.set $acc
      (f32x4.add
        (f32x4.mul (local.get $acc) (local.get $tv))
        (v128.const f32x4 1.0 -2.5 2.0 -0.5)
      )
    )
    ;; acc = acc * t + c1, where c1 = [-0.5, 0.0, 0.5, 0.0]
    (local.set $acc
      (f32x4.add
        (f32x4.mul (local.get $acc) (local.get $tv))
        (v128.const f32x4 -0.5 0.0 0.5 0.0)
      )
    )
    ;; acc = acc * t + c0, where c0 = [0.0, 1.0, 0.0, 0.0]
    (f32x4.add
      (f32x4.mul (local.get $acc) (local.get $tv))
      (v128.const f32x4 0.0 1.0 0.0 0.0)
    )
  )

  ;; Horizontal sum of 4 f32 lanes in a v128 using i8x16.shuffle + f32x4.add
  (func $hsum_f32x4 (param $v v128) (result f32)
    (local $s v128)
    ;; Swap pairs: [2, 3, 0, 1]
    (local.set $s
      (f32x4.add
        (local.get $v)
        (i8x16.shuffle 8 9 10 11 12 13 14 15 0 1 2 3 4 5 6 7 (local.get $v) (local.get $v))
      )
    )
    ;; Swap adjacent: [1, 0, 3, 2]
    (local.set $s
      (f32x4.add
        (local.get $s)
        (i8x16.shuffle 4 5 6 7 0 1 2 3 12 13 14 15 8 9 10 11 (local.get $s) (local.get $s))
      )
    )
    (f32x4.extract_lane 0 (local.get $s))
  )

  ;; Load 4 horizontal samples for row `row_y` at clamped columns (x0, x1, x2, x3)
  ;; for byte channel `ch` (0=R, 1=G, 2=B) into an f32x4 vector.
  (func $load_row_f32x4
    (param $src_base i32) (param $row_y i32)
    (param $x0 i32) (param $x1 i32) (param $x2 i32) (param $x3 i32)
    (param $ch i32)
    (result v128)
    (local $row_ptr i32)
    (local $iv v128)
    ;; row_ptr = src_base + row_y * 256 + ch
    (local.set $row_ptr
      (i32.add
        (i32.add (local.get $src_base) (i32.shl (local.get $row_y) (i32.const 8)))
        (local.get $ch)
      )
    )
    (local.set $iv (v128.const i32x4 0 0 0 0))
    (local.set $iv
      (i32x4.replace_lane 0 (local.get $iv)
        (i32.load8_u (i32.add (local.get $row_ptr) (i32.shl (local.get $x0) (i32.const 2))))
      )
    )
    (local.set $iv
      (i32x4.replace_lane 1 (local.get $iv)
        (i32.load8_u (i32.add (local.get $row_ptr) (i32.shl (local.get $x1) (i32.const 2))))
      )
    )
    (local.set $iv
      (i32x4.replace_lane 2 (local.get $iv)
        (i32.load8_u (i32.add (local.get $row_ptr) (i32.shl (local.get $x2) (i32.const 2))))
      )
    )
    (local.set $iv
      (i32x4.replace_lane 3 (local.get $iv)
        (i32.load8_u (i32.add (local.get $row_ptr) (i32.shl (local.get $x3) (i32.const 2))))
      )
    )
    (f32x4.convert_i32x4_u (local.get $iv))
  )

  ;; 4x4 Catmull-Rom bicubic sampler for a single color channel using SIMD128.
  (func $sample_bicubic_channel
    (param $src_base i32) (param $sx f32) (param $sy f32) (param $ch i32)
    (result f32)
    (local $ix i32) (local $fx f32)
    (local $iy i32) (local $fy f32)
    (local $wx v128) (local $wy v128)
    (local $x0 i32) (local $x1 i32) (local $x2 i32) (local $x3 i32)
    (local $y0 i32) (local $y1 i32) (local $y2 i32) (local $y3 i32)
    (local $rows v128)
    (local $rv v128)

    (call $split_coord (local.get $sx))
    (local.set $fx)
    (local.set $ix)

    (call $split_coord (local.get $sy))
    (local.set $fy)
    (local.set $iy)

    (local.set $wx (call $catmull_rom_weights (local.get $fx)))
    (local.set $wy (call $catmull_rom_weights (local.get $fy)))

    (local.set $x0 (call $clamp63 (i32.sub (local.get $ix) (i32.const 1))))
    (local.set $x1 (call $clamp63 (local.get $ix)))
    (local.set $x2 (call $clamp63 (i32.add (local.get $ix) (i32.const 1))))
    (local.set $x3 (call $clamp63 (i32.add (local.get $ix) (i32.const 2))))

    (local.set $y0 (call $clamp63 (i32.sub (local.get $iy) (i32.const 1))))
    (local.set $y1 (call $clamp63 (local.get $iy)))
    (local.set $y2 (call $clamp63 (i32.add (local.get $iy) (i32.const 1))))
    (local.set $y3 (call $clamp63 (i32.add (local.get $iy) (i32.const 2))))

    (local.set $rows (v128.const f32x4 0.0 0.0 0.0 0.0))

    ;; Row 0
    (local.set $rv (call $load_row_f32x4 (local.get $src_base) (local.get $y0) (local.get $x0) (local.get $x1) (local.get $x2) (local.get $x3) (local.get $ch)))
    (local.set $rows (f32x4.replace_lane 0 (local.get $rows) (call $hsum_f32x4 (f32x4.mul (local.get $rv) (local.get $wx)))))

    ;; Row 1
    (local.set $rv (call $load_row_f32x4 (local.get $src_base) (local.get $y1) (local.get $x0) (local.get $x1) (local.get $x2) (local.get $x3) (local.get $ch)))
    (local.set $rows (f32x4.replace_lane 1 (local.get $rows) (call $hsum_f32x4 (f32x4.mul (local.get $rv) (local.get $wx)))))

    ;; Row 2
    (local.set $rv (call $load_row_f32x4 (local.get $src_base) (local.get $y2) (local.get $x0) (local.get $x1) (local.get $x2) (local.get $x3) (local.get $ch)))
    (local.set $rows (f32x4.replace_lane 2 (local.get $rows) (call $hsum_f32x4 (f32x4.mul (local.get $rv) (local.get $wx)))))

    ;; Row 3
    (local.set $rv (call $load_row_f32x4 (local.get $src_base) (local.get $y3) (local.get $x0) (local.get $x1) (local.get $x2) (local.get $x3) (local.get $ch)))
    (local.set $rows (f32x4.replace_lane 3 (local.get $rows) (call $hsum_f32x4 (f32x4.mul (local.get $rv) (local.get $wx)))))

    ;; Vertical dot product with wy
    (call $hsum_f32x4 (f32x4.mul (local.get $rows) (local.get $wy)))
  )

  ;; Run full 64x64 Brown-Conrady undistortion + lateral CA correction for profile_idx
  ;; Source at 0x1000, Destination at 0x5000.
  (func $undistort_frame (param $profile_idx i32)
    (local $k1 f32) (local $k2 f32) (local $p1 f32) (local $p2 f32)
    (local $sr f32) (local $sg f32) (local $sb f32)
    (local $y i32) (local $x i32)
    (local $xn f32) (local $yn f32)
    (local $xd f32) (local $yd f32)
    (local $sx f32) (local $sy f32)
    (local $rf f32) (local $gf f32) (local $bf f32)
    (local $rgba_f v128)
    (local $rgba_u32 v128)
    (local $rgba_u16 v128)
    (local $rgba_u8 v128)
    (local $dst_ptr i32)

    ;; Bulk-memory clear destination buffer (16384 bytes at 0x5000)
    (memory.fill (i32.const 0x5000) (i32.const 0) (i32.const 16384))

    ;; Reference-types table dispatch to fetch 7 lens calibration parameters
    (call_indirect (type $lens_profile_sig) (local.get $profile_idx))
    (local.set $sb)
    (local.set $sg)
    (local.set $sr)
    (local.set $p2)
    (local.set $p1)
    (local.set $k2)
    (local.set $k1)

    (local.set $dst_ptr (i32.const 0x5000))
    (local.set $y (i32.const 0))
    (loop $y_loop
      ;; yn = (y - 31.5) / 31.5
      (local.set $yn
        (f32.mul
          (f32.sub (f32.convert_i32_u (local.get $y)) (f32.const 31.5))
          (f32.const 0.0317460317)
        )
      )
      (local.set $x (i32.const 0))
      (loop $x_loop
        ;; xn = (x - 31.5) / 31.5
        (local.set $xn
          (f32.mul
            (f32.sub (f32.convert_i32_u (local.get $x)) (f32.const 31.5))
            (f32.const 0.0317460317)
          )
        )

        ;; Red channel with lateral chromatic aberration scale sr
        (call $brown_conrady (local.get $xn) (local.get $yn) (local.get $k1) (local.get $k2) (local.get $p1) (local.get $p2) (local.get $sr))
        (local.set $yd)
        (local.set $xd)
        (local.set $sx (f32.add (f32.mul (local.get $xd) (f32.const 31.5)) (f32.const 31.5)))
        (local.set $sy (f32.add (f32.mul (local.get $yd) (f32.const 31.5)) (f32.const 31.5)))
        (local.set $rf (call $sample_bicubic_channel (i32.const 0x1000) (local.get $sx) (local.get $sy) (i32.const 0)))

        ;; Green channel with scale sg
        (call $brown_conrady (local.get $xn) (local.get $yn) (local.get $k1) (local.get $k2) (local.get $p1) (local.get $p2) (local.get $sg))
        (local.set $yd)
        (local.set $xd)
        (local.set $sx (f32.add (f32.mul (local.get $xd) (f32.const 31.5)) (f32.const 31.5)))
        (local.set $sy (f32.add (f32.mul (local.get $yd) (f32.const 31.5)) (f32.const 31.5)))
        (local.set $gf (call $sample_bicubic_channel (i32.const 0x1000) (local.get $sx) (local.get $sy) (i32.const 1)))

        ;; Blue channel with scale sb
        (call $brown_conrady (local.get $xn) (local.get $yn) (local.get $k1) (local.get $k2) (local.get $p1) (local.get $p2) (local.get $sb))
        (local.set $yd)
        (local.set $xd)
        (local.set $sx (f32.add (f32.mul (local.get $xd) (f32.const 31.5)) (f32.const 31.5)))
        (local.set $sy (f32.add (f32.mul (local.get $yd) (f32.const 31.5)) (f32.const 31.5)))
        (local.set $bf (call $sample_bicubic_channel (i32.const 0x1000) (local.get $sx) (local.get $sy) (i32.const 2)))

        ;; Pack [rf, gf, bf, 255.0], clamp to [0, 255], round (+0.5), saturating trunc to u32x4, narrow to RGBA8
        (local.set $rgba_f (v128.const f32x4 0.0 0.0 0.0 255.0))
        (local.set $rgba_f (f32x4.replace_lane 0 (local.get $rgba_f) (local.get $rf)))
        (local.set $rgba_f (f32x4.replace_lane 1 (local.get $rgba_f) (local.get $gf)))
        (local.set $rgba_f (f32x4.replace_lane 2 (local.get $rgba_f) (local.get $bf)))
        (local.set $rgba_f
          (f32x4.min
            (f32x4.max
              (f32x4.add (local.get $rgba_f) (v128.const f32x4 0.5 0.5 0.5 0.0))
              (v128.const f32x4 0.0 0.0 0.0 0.0)
            )
            (v128.const f32x4 255.0 255.0 255.0 255.0)
          )
        )
        (local.set $rgba_u32 (i32x4.trunc_sat_f32x4_u (local.get $rgba_f)))
        (local.set $rgba_u16 (i16x8.narrow_i32x4_u (local.get $rgba_u32) (local.get $rgba_u32)))
        (local.set $rgba_u8 (i8x16.narrow_i16x8_u (local.get $rgba_u16) (local.get $rgba_u16)))

        (i32.store (local.get $dst_ptr) (i32x4.extract_lane 0 (local.get $rgba_u8)))

        (local.set $dst_ptr (i32.add (local.get $dst_ptr) (i32.const 4)))
        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (br_if $x_loop (i32.lt_u (local.get $x) (i32.const 64)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (br_if $y_loop (i32.lt_u (local.get $y) (i32.const 64)))
    )
  )

  ;; FNV-1a 64-bit hash over a memory region
  (func $fnv1a64_region (param $h i64) (param $ptr i32) (param $len i32) (result i64)
    (local $end i32)
    (local.set $end (i32.add (local.get $ptr) (local.get $len)))
    (loop $loop
      (if (i32.lt_u (local.get $ptr) (local.get $end))
        (then
          (local.set $h
            (i64.mul
              (i64.xor (local.get $h) (i64.load8_u (local.get $ptr)))
              (i64.const 1099511628211)
            )
          )
          (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
          (br $loop)
        )
      )
    )
    (local.get $h)
  )

  ;; Benchmark entry point: pure, idempotent, zero imports.
  (func (export "benchmark") (result i64)
    (local $h i64)
    (local $i i32)
    (local $diff_acc i64)
    (local $d i32)

    ;; 1. Synthesize deterministic 64x64 RGBA8 optical calibration chart
    (call $synthesize_chart)

    ;; 2. Undistort with Profile 0 (wide-angle barrel + lateral CA)
    (call $undistort_frame (i32.const 0))

    ;; Snapshot Profile 0 output to 0x9000 via bulk-memory copy
    (memory.copy (i32.const 0x9000) (i32.const 0x5000) (i32.const 16384))

    ;; Hash Profile 0 output
    (local.set $h (i64.const 0xcbf29ce484222325))
    (local.set $h (call $fnv1a64_region (local.get $h) (i32.const 0x9000) (i32.const 16384)))

    ;; 3. Undistort with Profile 1 (telephoto pincushion + inverse lateral CA)
    (call $undistort_frame (i32.const 1))

    ;; Hash Profile 1 output
    (local.set $h (call $fnv1a64_region (local.get $h) (i32.const 0x5000) (i32.const 16384)))

    ;; 4. Accumulate signed per-byte chromatic difference metric using sign-extension
    (local.set $diff_acc (i64.const 0))
    (local.set $i (i32.const 0))
    (loop $diff_loop
      (local.set $d
        (i32.extend8_s
          (i32.sub
            (i32.load8_u (i32.add (i32.const 0x5000) (local.get $i)))
            (i32.load8_u (i32.add (i32.const 0x9000) (local.get $i)))
          )
        )
      )
      (local.set $diff_acc (i64.add (local.get $diff_acc) (i64.extend_i32_s (local.get $d))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $diff_loop (i32.lt_u (local.get $i) (i32.const 16384)))
    )

    ;; Fold signed difference accumulator into final FNV-1a64 digest
    (i64.mul
      (i64.xor (local.get $h) (local.get $diff_acc))
      (i64.const 1099511628211)
    )
  )
)
