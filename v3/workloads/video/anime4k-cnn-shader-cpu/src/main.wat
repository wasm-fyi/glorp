(module
  ;; ==========================================================================
  ;; glorp v3: anime4k-cnn-shader-cpu
  ;; Compact 4-Layer Residual CNN Line-Art Super-Resolution (2x Upscaler)
  ;; inspired by Anime4K-CNN-S / PReLU + Depth-to-Space PixelShuffle.
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - memory64 (64-bit addressed 2 MiB tensor slab for feature maps,
  ;;       8x8 tiled im2col buffers, weights, PReLU slopes, and 128x128 RGB HR)
  ;;   - branch-hinting (@metadata.code.branch_hint on boundary-clamp cold paths,
  ;;       hot GEMM K-reduction loops, and sparse line-art ink-edge sharpening)
  ;;   - relaxed-simd (f32x4.relaxed_madd for 3x3 conv GEMM & branchless PReLU,
  ;;       f32x4.relaxed_min/max, i32x4.relaxed_trunc_f32x4_s)
  ;;   - extended-const (64-bit constant expressions for tensor slab layout)
  ;; ==========================================================================

  ;; 64-bit linear memory slab: 20 pages = 1,310,720 bytes (1.25 MiB)
  (memory $slab i64 20)

  ;; 64-bit extended-const tensor slab layout (all 16-byte aligned for v128)
  ;;   IN_RGB_OFF : 64x64x4 f32 (RGB0)       =  65,536 B (0x00000 .. 0x0FFFF)
  ;;   FEAT_A_OFF : 64x64x8 f32              = 131,072 B (0x10000 .. 0x2FFFF)
  ;;   FEAT_B_OFF : 64x64x8 f32              = 131,072 B (0x30000 .. 0x4FFFF)
  ;;   FEAT_C_OFF : 64x64x8 f32              = 131,072 B (0x50000 .. 0x6FFFF)
  ;;   SUBPIX_OFF : 64x64x12 f32 (2x2xRGB)   = 196,608 B (0x70000 .. 0x9FFFF)
  ;;   OUT_HR_OFF : 128x128x4 f32 (RGB0 HR)  = 262,144 B (0xA0000 .. 0xDFFFF)
  ;;   OUT_U8_OFF : 128x128x4 u8 (quantized) =  65,536 B (0xE0000 .. 0xEFFFF)
  ;;   IM2COL_OFF : 64x72 f32 tile buffer    =  18,432 B (0xF0000 .. 0xF7FFF)
  ;;   W1..W4     : 3x3 conv weights, biases, PReLU slopes (0xF8000 .. 0xFFFFF)
  (global $IN_RGB_OFF  i64 (i64.const 0))
  (global $FEAT_A_OFF  i64 (i64.mul (i64.const 64) (i64.const 1024)))
  (global $FEAT_B_OFF  i64 (i64.mul (i64.const 192) (i64.const 1024)))
  (global $FEAT_C_OFF  i64 (i64.mul (i64.const 320) (i64.const 1024)))
  (global $SUBPIX_OFF  i64 (i64.mul (i64.const 448) (i64.const 1024)))
  (global $OUT_HR_OFF  i64 (i64.mul (i64.const 640) (i64.const 1024)))
  (global $OUT_U8_OFF  i64 (i64.mul (i64.const 896) (i64.const 1024)))
  (global $IM2COL_OFF  i64 (i64.mul (i64.const 960) (i64.const 1024)))

  (global $W1_OFF      i64 (i64.mul (i64.const 992) (i64.const 1024)))
  (global $B1_OFF      i64 (i64.add (i64.mul (i64.const 992) (i64.const 1024)) (i64.const 2048)))
  (global $A1_OFF      i64 (i64.add (i64.mul (i64.const 992) (i64.const 1024)) (i64.const 2080)))

  (global $W2_OFF      i64 (i64.mul (i64.const 996) (i64.const 1024)))
  (global $B2_OFF      i64 (i64.add (i64.mul (i64.const 996) (i64.const 1024)) (i64.const 2560)))
  (global $A2_OFF      i64 (i64.add (i64.mul (i64.const 996) (i64.const 1024)) (i64.const 2592)))

  (global $W3_OFF      i64 (i64.mul (i64.const 1000) (i64.const 1024)))
  (global $B3_OFF      i64 (i64.add (i64.mul (i64.const 1000) (i64.const 1024)) (i64.const 2560)))
  (global $A3_OFF      i64 (i64.add (i64.mul (i64.const 1000) (i64.const 1024)) (i64.const 2592)))

  (global $W4_OFF      i64 (i64.mul (i64.const 1004) (i64.const 1024)))
  (global $B4_OFF      i64 (i64.add (i64.mul (i64.const 1004) (i64.const 1024)) (i64.const 3584)))

  (global $LR_DIM      i32 (i32.const 64))
  (global $HR_DIM      i32 (i32.const 128))
  (global $TILE_DIM    i32 (i32.const 8))
  (global $NUM_FRAMES  i32 (i32.const 4))

  (global $FNV_OFFSET  i64 (i64.add (i64.mul (i64.const 6348085134832494918) (i64.const 2)) (i64.const 1)))
  (global $FNV_PRIME   i64 (i64.add (i64.mul (i64.const 1099511628) (i64.const 1000)) (i64.const 211)))

  ;; ==========================================================================
  ;; Deterministic SplitMix64 helper for CNN filter bank initialization
  ;; ==========================================================================
  (func $splitmix64 (param $x i64) (result i64)
    (local.set $x (i64.add (local.get $x) (i64.const -7046029254386353131)))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 30)))
                           (i64.const -4658895280553007687)))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27)))
                           (i64.const -7723592293110705685)))
    (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31)))
  )

  ;; Map 64-bit hash to bounded f32 weight in [-scale, +scale]
  (func $hash_weight (param $seed i64) (param $scale f32) (result f32)
    (local $u i32)
    (local.set $u (i32.and (i32.wrap_i64 (call $splitmix64 (local.get $seed))) (i32.const 65535)))
    (f32.mul
      (f32.sub (f32.mul (f32.convert_i32_u (local.get $u)) (f32.const 0.000030517578125)) (f32.const 1.0))
      (local.get $scale)
    )
  )

  ;; ==========================================================================
  ;; Initialize 4-Layer Anime4K Residual CNN Weights, Biases & PReLU Slopes
  ;;   Layer 1 (4->8): Edge-sensitive Sobel/Laplacian + RGB opponent filters
  ;;   Layer 2 (8->8): Line-art de-ringing & directional thinning conv
  ;;   Layer 3 (8->8): Deep residual high-frequency line enhancement conv
  ;;   Layer 4 (8->12): 2x2 sub-pixel RGB residual predictor (PixelShuffle)
  ;; ==========================================================================
  (func $init_cnn_weights
    (local $k i32)
    (local $c i32)
    (local $tap i32)
    (local $ci i32)
    (local $addr i64)
    (local $w f32)
    (local $seed i64)

    ;; ---- Layer 1: K = 36 (9 taps x 4 in channels), Cout = 8 ----
    (local.set $k (i32.const 0))
    (block $l1_done
      (loop $l1_lp
        (@metadata.code.branch_hint "\00")
        (br_if $l1_done (i32.ge_u (local.get $k) (i32.const 36)))
        (local.set $tap (i32.shr_u (local.get $k) (i32.const 2)))
        (local.set $ci (i32.and (local.get $k) (i32.const 3)))
        (local.set $c (i32.const 0))
        (block $l1c_done
          (loop $l1c_lp
            (@metadata.code.branch_hint "\00")
            (br_if $l1c_done (i32.ge_u (local.get $c) (i32.const 8)))
            (local.set $seed (i64.add (i64.mul (i64.extend_i32_u (local.get $k)) (i64.const 131))
                                      (i64.extend_i32_u (i32.add (local.get $c) (i32.const 1001)))))
            ;; Zero out 4th padded alpha channel (ci == 3)
            (if (i32.eq (local.get $ci) (i32.const 3))
              (then (local.set $w (f32.const 0.0)))
              (else
                ;; Structured Sobel/Laplacian prior on center & edge taps + learned perturbation
                (local.set $w (call $hash_weight (local.get $seed) (f32.const 0.18)))
                (if (i32.eq (local.get $tap) (i32.const 4))
                  (then
                    (if (i32.lt_u (local.get $c) (i32.const 4))
                      (then (local.set $w (f32.add (local.get $w) (f32.const 0.45))))
                      (else (local.set $w (f32.add (local.get $w) (f32.const 0.28))))
                    )
                  )
                  (else
                    (if (i32.lt_u (local.get $c) (i32.const 4))
                      (then (local.set $w (f32.sub (local.get $w) (f32.const 0.05625))))
                    )
                  )
                )
              )
            )
            (local.set $addr (i64.add (global.get $W1_OFF)
              (i64.shl (i64.extend_i32_u (i32.add (i32.shl (local.get $k) (i32.const 3)) (local.get $c))) (i64.const 2))))
            (f32.store (local.get $addr) (local.get $w))
            (local.set $c (i32.add (local.get $c) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $l1c_lp (i32.lt_u (local.get $c) (i32.const 8)))
          )
        )
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $l1_lp (i32.lt_u (local.get $k) (i32.const 36)))
      )
    )

    ;; Layer 1 biases & PReLU slopes
    (v128.store (global.get $B1_OFF) (v128.const f32x4 -0.04 0.02 -0.03 0.01))
    (v128.store (i64.add (global.get $B1_OFF) (i64.const 16)) (v128.const f32x4 0.03 -0.02 0.02 -0.01))
    (v128.store (global.get $A1_OFF) (v128.const f32x4 0.25 0.20 0.15 0.30))
    (v128.store (i64.add (global.get $A1_OFF) (i64.const 16)) (v128.const f32x4 0.22 0.18 0.26 0.14))

    ;; ---- Layer 2 & Layer 3: K = 72 (9 taps x 8 in channels), Cout = 8 ----
    (local.set $k (i32.const 0))
    (block $l23_done
      (loop $l23_lp
        (@metadata.code.branch_hint "\00")
        (br_if $l23_done (i32.ge_u (local.get $k) (i32.const 72)))
        (local.set $tap (i32.shr_u (local.get $k) (i32.const 3)))
        (local.set $ci (i32.and (local.get $k) (i32.const 7)))
        (local.set $c (i32.const 0))
        (block $l23c_done
          (loop $l23c_lp
            (@metadata.code.branch_hint "\00")
            (br_if $l23c_done (i32.ge_u (local.get $c) (i32.const 8)))

            ;; Layer 2 weight
            (local.set $seed (i64.add (i64.mul (i64.extend_i32_u (local.get $k)) (i64.const 257))
                                      (i64.extend_i32_u (i32.add (local.get $c) (i32.const 2003)))))
            (local.set $w (call $hash_weight (local.get $seed) (f32.const 0.11)))
            (if (i32.and (i32.eq (local.get $tap) (i32.const 4)) (i32.eq (local.get $ci) (local.get $c)))
              (then (local.set $w (f32.add (local.get $w) (f32.const 0.25))))
            )
            (local.set $addr (i64.add (global.get $W2_OFF)
              (i64.shl (i64.extend_i32_u (i32.add (i32.shl (local.get $k) (i32.const 3)) (local.get $c))) (i64.const 2))))
            (f32.store (local.get $addr) (local.get $w))

            ;; Layer 3 weight
            (local.set $seed (i64.add (i64.mul (i64.extend_i32_u (local.get $k)) (i64.const 521))
                                      (i64.extend_i32_u (i32.add (local.get $c) (i32.const 3007)))))
            (local.set $w (call $hash_weight (local.get $seed) (f32.const 0.10)))
            (if (i32.and (i32.eq (local.get $tap) (i32.const 4)) (i32.eq (local.get $ci) (local.get $c)))
              (then (local.set $w (f32.add (local.get $w) (f32.const 0.20))))
            )
            (local.set $addr (i64.add (global.get $W3_OFF)
              (i64.shl (i64.extend_i32_u (i32.add (i32.shl (local.get $k) (i32.const 3)) (local.get $c))) (i64.const 2))))
            (f32.store (local.get $addr) (local.get $w))

            (local.set $c (i32.add (local.get $c) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $l23c_lp (i32.lt_u (local.get $c) (i32.const 8)))
          )
        )
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $l23_lp (i32.lt_u (local.get $k) (i32.const 72)))
      )
    )

    ;; Layer 2 & 3 biases & PReLU slopes
    (v128.store (global.get $B2_OFF) (v128.const f32x4 0.01 -0.02 0.02 -0.01))
    (v128.store (i64.add (global.get $B2_OFF) (i64.const 16)) (v128.const f32x4 -0.01 0.015 -0.015 0.01))
    (v128.store (global.get $A2_OFF) (v128.const f32x4 0.20 0.24 0.18 0.22))
    (v128.store (i64.add (global.get $A2_OFF) (i64.const 16)) (v128.const f32x4 0.16 0.28 0.21 0.19))

    (v128.store (global.get $B3_OFF) (v128.const f32x4 -0.01 0.01 -0.015 0.02))
    (v128.store (i64.add (global.get $B3_OFF) (i64.const 16)) (v128.const f32x4 0.01 -0.01 0.005 -0.005))
    (v128.store (global.get $A3_OFF) (v128.const f32x4 0.18 0.22 0.25 0.15))
    (v128.store (i64.add (global.get $A3_OFF) (i64.const 16)) (v128.const f32x4 0.24 0.17 0.20 0.23))

    ;; ---- Layer 4: K = 72 (9 taps x 8 in channels), Cout = 12 (2x2 RGB sub-pixels) ----
    (local.set $k (i32.const 0))
    (block $l4_done
      (loop $l4_lp
        (@metadata.code.branch_hint "\00")
        (br_if $l4_done (i32.ge_u (local.get $k) (i32.const 72)))
        (local.set $c (i32.const 0))
        (block $l4c_done
          (loop $l4c_lp
            (@metadata.code.branch_hint "\00")
            (br_if $l4c_done (i32.ge_u (local.get $c) (i32.const 12)))
            (local.set $seed (i64.add (i64.mul (i64.extend_i32_u (local.get $k)) (i64.const 773))
                                      (i64.extend_i32_u (i32.add (local.get $c) (i32.const 4009)))))
            (local.set $w (call $hash_weight (local.get $seed) (f32.const 0.065)))
            (local.set $addr (i64.add (global.get $W4_OFF)
              (i64.shl (i64.extend_i32_u (i32.add (i32.mul (local.get $k) (i32.const 12)) (local.get $c))) (i64.const 2))))
            (f32.store (local.get $addr) (local.get $w))
            (local.set $c (i32.add (local.get $c) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $l4c_lp (i32.lt_u (local.get $c) (i32.const 12)))
          )
        )
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $l4_lp (i32.lt_u (local.get $k) (i32.const 72)))
      )
    )

    ;; Layer 4 biases (12 channels = 3 x f32x4)
    (v128.store (global.get $B4_OFF) (v128.const f32x4 0.004 -0.003 0.002 0.003))
    (v128.store (i64.add (global.get $B4_OFF) (i64.const 16)) (v128.const f32x4 -0.002 0.004 -0.003 0.002))
    (v128.store (i64.add (global.get $B4_OFF) (i64.const 32)) (v128.const f32x4 0.001 -0.002 0.003 -0.001))
  )

  ;; ==========================================================================
  ;; Synthesize 64x64 Stylized Cel-Shaded Anime Frame into IN_RGB_OFF (RGB0 f32)
  ;; Includes crisp dark ink outlines, flat cel-shaded regions, diagonal hair
  ;; strokes, bright eye/specular highlights, and slight compression ringing.
  ;; Normalized to [0.0, 1.0] for CNN inference.
  ;; ==========================================================================
  (func $init_anime_frame (param $frame_idx i32)
    (local $y i32)
    (local $x i32)
    (local $dx i32)
    (local $dy i32)
    (local $r2 i32)
    (local $shift i32)
    (local $r f32)
    (local $g f32)
    (local $b f32)
    (local $ring f32)
    (local $addr i64)

    (local.set $shift (i32.mul (local.get $frame_idx) (i32.const 5)))
    (local.set $y (i32.const 0))
    (block $yd
      (loop $yl
        (@metadata.code.branch_hint "\00")
        (br_if $yd (i32.ge_u (local.get $y) (i32.const 64)))
        (local.set $x (i32.const 0))
        (block $xd
          (loop $xl
            (@metadata.code.branch_hint "\00")
            (br_if $xd (i32.ge_u (local.get $x) (i32.const 64)))

            ;; Stepped sunset-sky cel background bands
            (if (i32.lt_u (local.get $y) (i32.const 20))
              (then
                (local.set $r (f32.const 0.26))
                (local.set $g (f32.const 0.44))
                (local.set $b (f32.const 0.86))
              )
              (else (if (i32.lt_u (local.get $y) (i32.const 40))
                (then
                  (local.set $r (f32.const 0.94))
                  (local.set $g (f32.const 0.56))
                  (local.set $b (f32.const 0.38))
                )
                (else
                  (local.set $r (f32.const 0.98))
                  (local.set $g (f32.const 0.84))
                  (local.set $b (f32.const 0.52))
                )
              ))
            )

            ;; Cel-shaded foreground head/emblem silhouette centered near (32+shift, 34)
            (local.set $dx (i32.sub (local.get $x) (i32.add (i32.const 30) (local.get $shift))))
            (local.set $dy (i32.sub (local.get $y) (i32.const 34)))
            (local.set $r2 (i32.add (i32.mul (local.get $dx) (local.get $dx)) (i32.mul (local.get $dy) (local.get $dy))))

            ;; Crisp anime ink outline around silhouette (r in [18..20] -> r2 in [324..400])
            (if (i32.and (i32.ge_s (local.get $r2) (i32.const 320)) (i32.le_s (local.get $r2) (i32.const 410)))
              (then
                (local.set $r (f32.const 0.07))
                (local.set $g (f32.const 0.06))
                (local.set $b (f32.const 0.10))
              )
              (else
                (if (i32.lt_s (local.get $r2) (i32.const 320))
                  (then
                    ;; Two-tone cel shading inside silhouette (lit side vs shadow side)
                    (if (i32.lt_s (i32.add (local.get $dx) (local.get $dy)) (i32.const 4))
                      (then
                        (local.set $r (f32.const 0.96))
                        (local.set $g (f32.const 0.86))
                        (local.set $b (f32.const 0.78))
                      )
                      (else
                        (local.set $r (f32.const 0.76))
                        (local.set $g (f32.const 0.62))
                        (local.set $b (f32.const 0.60))
                      )
                    )
                    ;; Specular anime highlight dot
                    (if (i32.and (i32.ge_s (local.get $dx) (i32.const -10)) (i32.le_s (local.get $dx) (i32.const -6)))
                      (then
                        (if (i32.and (i32.ge_s (local.get $dy) (i32.const -8)) (i32.le_s (local.get $dy) (i32.const -5)))
                          (then
                            (local.set $r (f32.const 1.0))
                            (local.set $g (f32.const 0.99))
                            (local.set $b (f32.const 0.97))
                          )
                        )
                      )
                    )
                  )
                )
              )
            )

            ;; Diagonal stylized anime speed-lines / hair-ink strokes
            (if (i32.eq (i32.and (i32.add (i32.mul (local.get $x) (i32.const 2)) (i32.add (local.get $y) (local.get $shift))) (i32.const 31)) (i32.const 7))
              (then
                (local.set $r (f32.mul (local.get $r) (f32.const 0.22)))
                (local.set $g (f32.mul (local.get $g) (f32.const 0.20)))
                (local.set $b (f32.mul (local.get $b) (f32.const 0.28)))
              )
            )

            ;; Mild deterministic ringing artifact (+/- 0.025) for CNN cleanup
            (local.set $ring (f32.mul
              (f32.convert_i32_s
                (i32.sub (i32.and (i32.xor (i32.mul (local.get $x) (i32.const 17)) (i32.mul (local.get $y) (i32.const 31))) (i32.const 7)) (i32.const 3)))
              (f32.const 0.008)
            ))
            (local.set $addr (i64.add (global.get $IN_RGB_OFF)
              (i64.shl (i64.extend_i32_u (i32.add (i32.shl (local.get $y) (i32.const 6)) (local.get $x))) (i64.const 4))))
            (f32.store (local.get $addr) (f32.add (local.get $r) (local.get $ring)))
            (f32.store (i64.add (local.get $addr) (i64.const 4)) (f32.add (local.get $g) (local.get $ring)))
            (f32.store (i64.add (local.get $addr) (i64.const 8)) (f32.add (local.get $b) (local.get $ring)))
            (f32.store (i64.add (local.get $addr) (i64.const 12)) (f32.const 0.0))

            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $xl (i32.lt_u (local.get $x) (i32.const 64)))
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $yl (i32.lt_u (local.get $y) (i32.const 64)))
      )
    )
  )

  ;; ==========================================================================
  ;; Im2Col 8x8 Tile Packer (Memory64 + Branch-Hinted Border Clamping)
  ;; Packs 3x3 receptive fields for all 64 pixels in tile (tx, ty) into
  ;; IM2COL_OFF. Supports c_in = 4 (16 B/pixel -> K=36) or c_in = 8 (32 B/pixel -> K=72).
  ;; ==========================================================================
  (func $im2col_pack_tile
    (param $src_base i64)
    (param $tx i32) (param $ty i32)
    (param $is_c8 i32) ;; 0 => c_in=4 (16B), 1 => c_in=8 (32B)

    (local $ly i32)
    (local $lx i32)
    (local $ky i32)
    (local $kx i32)
    (local $sy i32)
    (local $sx i32)
    (local $dst i64)
    (local $src i64)
    (local $pix_shift i64)

    (local.set $pix_shift (select (i64.const 5) (i64.const 4) (local.get $is_c8)))
    (local.set $dst (global.get $IM2COL_OFF))

    (local.set $ly (i32.const 0))
    (block $ly_done
      (loop $ly_lp
        (@metadata.code.branch_hint "\00")
        (br_if $ly_done (i32.ge_u (local.get $ly) (i32.const 8)))
        (local.set $lx (i32.const 0))
        (block $lx_done
          (loop $lx_lp
            (@metadata.code.branch_hint "\00")
            (br_if $lx_done (i32.ge_u (local.get $lx) (i32.const 8)))

            ;; 3x3 spatial taps (ky in -1..1, kx in -1..1)
            (local.set $ky (i32.const -1))
            (block $ky_done
              (loop $ky_lp
                (@metadata.code.branch_hint "\00")
                (br_if $ky_done (i32.gt_s (local.get $ky) (i32.const 1)))

                (local.set $sy (i32.add (i32.add (local.get $ty) (local.get $ly)) (local.get $ky)))
                ;; Cold branch: border clamping only triggers on outer 1-pixel frame edge
                (@metadata.code.branch_hint "\00")
                (if (i32.lt_s (local.get $sy) (i32.const 0))
                  (then (local.set $sy (i32.const 0)))
                  (else
                    (@metadata.code.branch_hint "\00")
                    (if (i32.ge_s (local.get $sy) (i32.const 64))
                      (then (local.set $sy (i32.const 63)))
                    )
                  )
                )

                (local.set $kx (i32.const -1))
                (block $kx_done
                  (loop $kx_lp
                    (@metadata.code.branch_hint "\00")
                    (br_if $kx_done (i32.gt_s (local.get $kx) (i32.const 1)))

                    (local.set $sx (i32.add (i32.add (local.get $tx) (local.get $lx)) (local.get $kx)))
                    (@metadata.code.branch_hint "\00")
                    (if (i32.lt_s (local.get $sx) (i32.const 0))
                      (then (local.set $sx (i32.const 0)))
                      (else
                        (@metadata.code.branch_hint "\00")
                        (if (i32.ge_s (local.get $sx) (i32.const 64))
                          (then (local.set $sx (i32.const 63)))
                        )
                      )
                    )

                    ;; Compute 64-bit source address and vector-copy 4 or 8 channels
                    (local.set $src (i64.add
                      (local.get $src_base)
                      (i64.shl (i64.extend_i32_u (i32.add (i32.shl (local.get $sy) (i32.const 6)) (local.get $sx))) (local.get $pix_shift))
                    ))
                    (v128.store (local.get $dst) (v128.load (local.get $src)))
                    (if (local.get $is_c8)
                      (then
                        (v128.store (i64.add (local.get $dst) (i64.const 16))
                                    (v128.load (i64.add (local.get $src) (i64.const 16))))
                        (local.set $dst (i64.add (local.get $dst) (i64.const 32)))
                      )
                      (else
                        (local.set $dst (i64.add (local.get $dst) (i64.const 16)))
                      )
                    )

                    (local.set $kx (i32.add (local.get $kx) (i32.const 1)))
                    (@metadata.code.branch_hint "\01")
                    (br_if $kx_lp (i32.le_s (local.get $kx) (i32.const 1)))
                  )
                )

                (local.set $ky (i32.add (local.get $ky) (i32.const 1)))
                (@metadata.code.branch_hint "\01")
                (br_if $ky_lp (i32.le_s (local.get $ky) (i32.const 1)))
              )
            )

            (local.set $lx (i32.add (local.get $lx) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $lx_lp (i32.lt_u (local.get $lx) (i32.const 8)))
          )
        )
        (local.set $ly (i32.add (local.get $ly) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $ly_lp (i32.lt_u (local.get $ly) (i32.const 8)))
      )
    )
  )

  ;; ==========================================================================
  ;; Relaxed-SIMD FMA 3x3 Conv + Branchless PReLU + Optional Residual Skip
  ;; Computes 8 output channels (2 x f32x4) for all 64 pixels in an 8x8 tile.
  ;; K = 36 (Layer 1) or K = 72 (Layers 2, 3), unrolled 4x in K!
  ;; ==========================================================================
  (func $conv3x3_tile_c8
    (param $dst_base i64)
    (param $skip_base i64)
    (param $w_base i64)
    (param $b_base i64)
    (param $a_base i64)
    (param $tx i32) (param $ty i32)
    (param $k_dim i32)     ;; 36 or 72 (multiple of 4)
    (param $has_skip i32)  ;; 0 or 1

    (local $b0 v128) (local $b1 v128)
    (local $a0 v128) (local $a1 v128)
    (local $zero v128)
    (local $acc0 v128) (local $acc1 v128)
    (local $pos0 v128) (local $neg0 v128)
    (local $pos1 v128) (local $neg1 v128)
    (local $x0 v128) (local $x1 v128) (local $x2 v128) (local $x3 v128)
    (local $p i32)
    (local $k i32)
    (local $im_ptr i64)
    (local $w_ptr i64)
    (local $out_ptr i64)
    (local $sk_ptr i64)
    (local $ly i32)
    (local $lx i32)
    (local $pix_off i64)

    (local.set $b0 (v128.load (local.get $b_base)))
    (local.set $b1 (v128.load (i64.add (local.get $b_base) (i64.const 16))))
    (local.set $a0 (v128.load (local.get $a_base)))
    (local.set $a1 (v128.load (i64.add (local.get $a_base) (i64.const 16))))
    (local.set $zero (v128.const f32x4 0.0 0.0 0.0 0.0))

    (local.set $im_ptr (global.get $IM2COL_OFF))
    (local.set $p (i32.const 0))

    (block $p_done
      (loop $p_lp
        (@metadata.code.branch_hint "\00")
        (br_if $p_done (i32.ge_u (local.get $p) (i32.const 64)))

        (local.set $acc0 (local.get $b0))
        (local.set $acc1 (local.get $b1))
        (local.set $w_ptr (local.get $w_base))
        (local.set $k (i32.const 0))

        ;; 4x unrolled Relaxed-SIMD FMA GEMM K-reduction over 64-bit tensor slab
        (block $k_done
          (loop $k_lp
            (@metadata.code.branch_hint "\00")
            (br_if $k_done (i32.ge_u (local.get $k) (local.get $k_dim)))

            (local.set $x0 (f32x4.splat (f32.load (local.get $im_ptr))))
            (local.set $x1 (f32x4.splat (f32.load (i64.add (local.get $im_ptr) (i64.const 4)))))
            (local.set $x2 (f32x4.splat (f32.load (i64.add (local.get $im_ptr) (i64.const 8)))))
            (local.set $x3 (f32x4.splat (f32.load (i64.add (local.get $im_ptr) (i64.const 12)))))

            ;; k + 0
            (local.set $acc0 (f32x4.relaxed_madd (local.get $x0) (v128.load (local.get $w_ptr)) (local.get $acc0)))
            (local.set $acc1 (f32x4.relaxed_madd (local.get $x0) (v128.load (i64.add (local.get $w_ptr) (i64.const 16))) (local.get $acc1)))
            ;; k + 1
            (local.set $acc0 (f32x4.relaxed_madd (local.get $x1) (v128.load (i64.add (local.get $w_ptr) (i64.const 32))) (local.get $acc0)))
            (local.set $acc1 (f32x4.relaxed_madd (local.get $x1) (v128.load (i64.add (local.get $w_ptr) (i64.const 48))) (local.get $acc1)))
            ;; k + 2
            (local.set $acc0 (f32x4.relaxed_madd (local.get $x2) (v128.load (i64.add (local.get $w_ptr) (i64.const 64))) (local.get $acc0)))
            (local.set $acc1 (f32x4.relaxed_madd (local.get $x2) (v128.load (i64.add (local.get $w_ptr) (i64.const 80))) (local.get $acc1)))
            ;; k + 3
            (local.set $acc0 (f32x4.relaxed_madd (local.get $x3) (v128.load (i64.add (local.get $w_ptr) (i64.const 96))) (local.get $acc0)))
            (local.set $acc1 (f32x4.relaxed_madd (local.get $x3) (v128.load (i64.add (local.get $w_ptr) (i64.const 112))) (local.get $acc1)))

            (local.set $im_ptr (i64.add (local.get $im_ptr) (i64.const 16)))
            (local.set $w_ptr (i64.add (local.get $w_ptr) (i64.const 128)))
            (local.set $k (i32.add (local.get $k) (i32.const 4)))
            (@metadata.code.branch_hint "\01")
            (br_if $k_lp (i32.lt_u (local.get $k) (local.get $k_dim)))
          )
        )

        ;; Branchless PReLU via Relaxed-SIMD: max(x, 0) + alpha * min(x, 0)
        (local.set $pos0 (f32x4.relaxed_max (local.get $acc0) (local.get $zero)))
        (local.set $neg0 (f32x4.relaxed_min (local.get $acc0) (local.get $zero)))
        (local.set $acc0 (f32x4.relaxed_madd (local.get $a0) (local.get $neg0) (local.get $pos0)))

        (local.set $pos1 (f32x4.relaxed_max (local.get $acc1) (local.get $zero)))
        (local.set $neg1 (f32x4.relaxed_min (local.get $acc1) (local.get $zero)))
        (local.set $acc1 (f32x4.relaxed_madd (local.get $a1) (local.get $neg1) (local.get $pos1)))

        ;; Compute destination pixel offset in 64x64x8 tensor
        (local.set $ly (i32.shr_u (local.get $p) (i32.const 3)))
        (local.set $lx (i32.and (local.get $p) (i32.const 7)))
        (local.set $pix_off (i64.shl
          (i64.extend_i32_u (i32.add
            (i32.shl (i32.add (local.get $ty) (local.get $ly)) (i32.const 6))
            (i32.add (local.get $tx) (local.get $lx))
          ))
          (i64.const 5)
        ))

        ;; Residual skip connection (Layers 2 & 3)
        (if (local.get $has_skip)
          (then
            (local.set $sk_ptr (i64.add (local.get $skip_base) (local.get $pix_off)))
            (local.set $acc0 (f32x4.add (local.get $acc0) (v128.load (local.get $sk_ptr))))
            (local.set $acc1 (f32x4.add (local.get $acc1) (v128.load (i64.add (local.get $sk_ptr) (i64.const 16)))))
          )
        )

        (local.set $out_ptr (i64.add (local.get $dst_base) (local.get $pix_off)))
        (v128.store (local.get $out_ptr) (local.get $acc0))
        (v128.store (i64.add (local.get $out_ptr) (i64.const 16)) (local.get $acc1))

        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $p_lp (i32.lt_u (local.get $p) (i32.const 64)))
      )
    )
  )

  ;; ==========================================================================
  ;; Layer 4: Relaxed-SIMD FMA 3x3 Conv (8 -> 12 channels = 3 x f32x4)
  ;; Predicts 2x2 sub-pixel RGB residuals for Depth-to-Space PixelShuffle!
  ;; ==========================================================================
  (func $conv3x3_tile_c12
    (param $dst_base i64)
    (param $w_base i64)
    (param $b_base i64)
    (param $tx i32) (param $ty i32)

    (local $b0 v128) (local $b1 v128) (local $b2 v128)
    (local $acc0 v128) (local $acc1 v128) (local $acc2 v128)
    (local $x0 v128) (local $x1 v128)
    (local $p i32)
    (local $k i32)
    (local $im_ptr i64)
    (local $w_ptr i64)
    (local $out_ptr i64)
    (local $ly i32)
    (local $lx i32)
    (local $pix_idx i64)

    (local.set $b0 (v128.load (local.get $b_base)))
    (local.set $b1 (v128.load (i64.add (local.get $b_base) (i64.const 16))))
    (local.set $b2 (v128.load (i64.add (local.get $b_base) (i64.const 32))))

    (local.set $im_ptr (global.get $IM2COL_OFF))
    (local.set $p (i32.const 0))

    (block $p_done
      (loop $p_lp
        (@metadata.code.branch_hint "\00")
        (br_if $p_done (i32.ge_u (local.get $p) (i32.const 64)))

        (local.set $acc0 (local.get $b0))
        (local.set $acc1 (local.get $b1))
        (local.set $acc2 (local.get $b2))
        (local.set $w_ptr (local.get $w_base))
        (local.set $k (i32.const 0))

        ;; 2x unrolled 12-channel FMA reduction (K = 72)
        (block $k_done
          (loop $k_lp
            (@metadata.code.branch_hint "\00")
            (br_if $k_done (i32.ge_u (local.get $k) (i32.const 72)))

            (local.set $x0 (f32x4.splat (f32.load (local.get $im_ptr))))
            (local.set $x1 (f32x4.splat (f32.load (i64.add (local.get $im_ptr) (i64.const 4)))))

            (local.set $acc0 (f32x4.relaxed_madd (local.get $x0) (v128.load (local.get $w_ptr)) (local.get $acc0)))
            (local.set $acc1 (f32x4.relaxed_madd (local.get $x0) (v128.load (i64.add (local.get $w_ptr) (i64.const 16))) (local.get $acc1)))
            (local.set $acc2 (f32x4.relaxed_madd (local.get $x0) (v128.load (i64.add (local.get $w_ptr) (i64.const 32))) (local.get $acc2)))

            (local.set $acc0 (f32x4.relaxed_madd (local.get $x1) (v128.load (i64.add (local.get $w_ptr) (i64.const 48))) (local.get $acc0)))
            (local.set $acc1 (f32x4.relaxed_madd (local.get $x1) (v128.load (i64.add (local.get $w_ptr) (i64.const 64))) (local.get $acc1)))
            (local.set $acc2 (f32x4.relaxed_madd (local.get $x1) (v128.load (i64.add (local.get $w_ptr) (i64.const 80))) (local.get $acc2)))

            (local.set $im_ptr (i64.add (local.get $im_ptr) (i64.const 8)))
            (local.set $w_ptr (i64.add (local.get $w_ptr) (i64.const 96)))
            (local.set $k (i32.add (local.get $k) (i32.const 2)))
            (@metadata.code.branch_hint "\01")
            (br_if $k_lp (i32.lt_u (local.get $k) (i32.const 72)))
          )
        )

        (local.set $ly (i32.shr_u (local.get $p) (i32.const 3)))
        (local.set $lx (i32.and (local.get $p) (i32.const 7)))
        (local.set $pix_idx (i64.extend_i32_u (i32.add
          (i32.shl (i32.add (local.get $ty) (local.get $ly)) (i32.const 6))
          (i32.add (local.get $tx) (local.get $lx))
        )))
        ;; 48 bytes per pixel (12 f32s)
        (local.set $out_ptr (i64.add (local.get $dst_base) (i64.mul (local.get $pix_idx) (i64.const 48))))
        (v128.store (local.get $out_ptr) (local.get $acc0))
        (v128.store (i64.add (local.get $out_ptr) (i64.const 16)) (local.get $acc1))
        (v128.store (i64.add (local.get $out_ptr) (i64.const 32)) (local.get $acc2))

        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $p_lp (i32.lt_u (local.get $p) (i32.const 64)))
      )
    )
  )

  ;; ==========================================================================
  ;; Run a Full-Frame 3x3 Conv Layer Across All 8x8 Spatial Tiles (64 tiles)
  ;; ==========================================================================
  (func $run_conv_layer_c8
    (param $src_base i64)
    (param $dst_base i64)
    (param $skip_base i64)
    (param $w_base i64)
    (param $b_base i64)
    (param $a_base i64)
    (param $is_c8 i32)
    (param $has_skip i32)

    (local $ty i32)
    (local $tx i32)
    (local $k_dim i32)

    (local.set $k_dim (select (i32.const 72) (i32.const 36) (local.get $is_c8)))
    (local.set $ty (i32.const 0))
    (block $ty_done
      (loop $ty_lp
        (@metadata.code.branch_hint "\00")
        (br_if $ty_done (i32.ge_u (local.get $ty) (i32.const 64)))
        (local.set $tx (i32.const 0))
        (block $tx_done
          (loop $tx_lp
            (@metadata.code.branch_hint "\00")
            (br_if $tx_done (i32.ge_u (local.get $tx) (i32.const 64)))

            (call $im2col_pack_tile (local.get $src_base) (local.get $tx) (local.get $ty) (local.get $is_c8))
            (call $conv3x3_tile_c8
              (local.get $dst_base) (local.get $skip_base)
              (local.get $w_base) (local.get $b_base) (local.get $a_base)
              (local.get $tx) (local.get $ty) (local.get $k_dim) (local.get $has_skip)
            )

            (local.set $tx (i32.add (local.get $tx) (i32.const 8)))
            (@metadata.code.branch_hint "\01")
            (br_if $tx_lp (i32.lt_u (local.get $tx) (i32.const 64)))
          )
        )
        (local.set $ty (i32.add (local.get $ty) (i32.const 8)))
        (@metadata.code.branch_hint "\01")
        (br_if $ty_lp (i32.lt_u (local.get $ty) (i32.const 64)))
      )
    )
  )

  (func $run_conv_layer_c12
    (param $src_base i64)
    (param $dst_base i64)
    (param $w_base i64)
    (param $b_base i64)

    (local $ty i32)
    (local $tx i32)

    (local.set $ty (i32.const 0))
    (block $ty_done
      (loop $ty_lp
        (@metadata.code.branch_hint "\00")
        (br_if $ty_done (i32.ge_u (local.get $ty) (i32.const 64)))
        (local.set $tx (i32.const 0))
        (block $tx_done
          (loop $tx_lp
            (@metadata.code.branch_hint "\00")
            (br_if $tx_done (i32.ge_u (local.get $tx) (i32.const 64)))

            (call $im2col_pack_tile (local.get $src_base) (local.get $tx) (local.get $ty) (i32.const 1))
            (call $conv3x3_tile_c12 (local.get $dst_base) (local.get $w_base) (local.get $b_base) (local.get $tx) (local.get $ty))

            (local.set $tx (i32.add (local.get $tx) (i32.const 8)))
            (@metadata.code.branch_hint "\01")
            (br_if $tx_lp (i32.lt_u (local.get $tx) (i32.const 64)))
          )
        )
        (local.set $ty (i32.add (local.get $ty) (i32.const 8)))
        (@metadata.code.branch_hint "\01")
        (br_if $ty_lp (i32.lt_u (local.get $ty) (i32.const 64)))
      )
    )
  )

  ;; ==========================================================================
  ;; Depth-to-Space PixelShuffle 2x + Bilinear Base Upscale + Line-Art Sharpen
  ;; Merges 64x64x12 residual sub-pixels with 2x bilinear-upscaled RGB input,
  ;; applies sparse ink-edge sharpening (branch-hinted), clamps to [0, 255]
  ;; via relaxed-simd, and quantizes to 128x128 RGB0 u8 in OUT_U8_OFF!
  ;; Returns FNV-1a checksum folded with Sobel line-art sharpness energy.
  ;; ==========================================================================
  (func $pixel_shuffle_and_hash (param $h i64) (result i64)
    (local $y i32) (local $x i32)
    (local $y1 i32) (local $x1 i32)
    (local $p00 v128) (local $p10 v128) (local $p01 v128) (local $p11 v128)
    (local $b00 v128) (local $b10 v128) (local $b01 v128) (local $b11 v128)
    (local $r00 v128) (local $r10 v128) (local $r01 v128) (local $r11 v128)
    (local $sp_ptr i64)
    (local $hr_ptr i64)
    (local $u8_ptr i64)
    (local $scale255 v128)
    (local $zero v128)
    (local $max255 v128)
    (local $half v128)
    (local $q75 v128) (local $q25 v128)
    (local $luma_c f32) (local $luma_r f32) (local $luma_d f32)
    (local $grad f32)
    (local $sharp_k v128)
    (local $q0 v128)
    (local $hr_y i32) (local $hr_x i32)
    (local $edge_count i64)
    (local $pix_idx i32)

    (local.set $scale255 (v128.const f32x4 255.0 255.0 255.0 0.0))
    (local.set $zero (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $max255 (v128.const f32x4 255.0 255.0 255.0 255.0))
    (local.set $half (v128.const f32x4 0.5 0.5 0.5 0.5))
    (local.set $q75 (v128.const f32x4 0.75 0.75 0.75 0.75))
    (local.set $q25 (v128.const f32x4 0.25 0.25 0.25 0.25))
    (local.set $edge_count (i64.const 0))

    ;; Step 1: 2x Bilinear + PixelShuffle residual merge -> OUT_HR_OFF (128x128x4 f32)
    (local.set $y (i32.const 0))
    (block $yd
      (loop $yl
        (@metadata.code.branch_hint "\00")
        (br_if $yd (i32.ge_u (local.get $y) (i32.const 64)))
        (local.set $y1 (select (i32.const 63) (i32.add (local.get $y) (i32.const 1)) (i32.eq (local.get $y) (i32.const 63))))

        (local.set $x (i32.const 0))
        (block $xd
          (loop $xl
            (@metadata.code.branch_hint "\00")
            (br_if $xd (i32.ge_u (local.get $x) (i32.const 64)))
            (local.set $x1 (select (i32.const 63) (i32.add (local.get $x) (i32.const 1)) (i32.eq (local.get $x) (i32.const 63))))

            ;; Load 2x2 low-res RGB neighborhood from IN_RGB_OFF
            (local.set $p00 (v128.load (i64.add (global.get $IN_RGB_OFF)
              (i64.shl (i64.extend_i32_u (i32.add (i32.shl (local.get $y) (i32.const 6)) (local.get $x))) (i64.const 4)))))
            (local.set $p10 (v128.load (i64.add (global.get $IN_RGB_OFF)
              (i64.shl (i64.extend_i32_u (i32.add (i32.shl (local.get $y) (i32.const 6)) (local.get $x1))) (i64.const 4)))))
            (local.set $p01 (v128.load (i64.add (global.get $IN_RGB_OFF)
              (i64.shl (i64.extend_i32_u (i32.add (i32.shl (local.get $y1) (i32.const 6)) (local.get $x))) (i64.const 4)))))
            (local.set $p11 (v128.load (i64.add (global.get $IN_RGB_OFF)
              (i64.shl (i64.extend_i32_u (i32.add (i32.shl (local.get $y1) (i32.const 6)) (local.get $x1))) (i64.const 4)))))

            ;; 2x bilinear sub-pixel bases using relaxed FMA
            (local.set $b00 (local.get $p00))
            (local.set $b10 (f32x4.relaxed_madd (local.get $q75) (local.get $p00) (f32x4.mul (local.get $q25) (local.get $p10))))
            (local.set $b01 (f32x4.relaxed_madd (local.get $q75) (local.get $p00) (f32x4.mul (local.get $q25) (local.get $p01))))
            (local.set $b11 (f32x4.mul (local.get $half)
              (f32x4.add (f32x4.mul (local.get $half) (f32x4.add (local.get $p00) (local.get $p10)))
                         (f32x4.mul (local.get $half) (f32x4.add (local.get $p01) (local.get $p11))))))

            ;; Unpack 12-channel Layer 4 sub-pixel residuals (4 RGB triplets)
            (local.set $sp_ptr (i64.add (global.get $SUBPIX_OFF)
              (i64.mul (i64.extend_i32_u (i32.add (i32.shl (local.get $y) (i32.const 6)) (local.get $x))) (i64.const 48))))
            (local.set $r00 (f32x4.replace_lane 3 (v128.load (local.get $sp_ptr)) (f32.const 0.0)))
            (local.set $r10 (f32x4.replace_lane 3 (v128.load (i64.add (local.get $sp_ptr) (i64.const 12))) (f32.const 0.0)))
            (local.set $r01 (f32x4.replace_lane 3 (v128.load (i64.add (local.get $sp_ptr) (i64.const 24))) (f32.const 0.0)))
            (local.set $r11 (f32x4.replace_lane 3
              (f32x4.replace_lane 2
                (f32x4.replace_lane 1
                  (f32x4.splat (f32.load (i64.add (local.get $sp_ptr) (i64.const 36))))
                  (f32.load (i64.add (local.get $sp_ptr) (i64.const 40))))
                (f32.load (i64.add (local.get $sp_ptr) (i64.const 44))))
              (f32.const 0.0)))

            ;; Add CNN residual to bilinear base and detect strong ink-line gradient
            (local.set $b00 (f32x4.add (local.get $b00) (local.get $r00)))
            (local.set $b10 (f32x4.add (local.get $b10) (local.get $r10)))
            (local.set $b01 (f32x4.add (local.get $b01) (local.get $r01)))
            (local.set $b11 (f32x4.add (local.get $b11) (local.get $r11)))

            ;; Sparse Anime4K ink-edge contrast boost (cold path: ~15% pixels are ink edges)
            (local.set $luma_c (f32x4.extract_lane 1 (local.get $p00)))
            (local.set $luma_r (f32x4.extract_lane 1 (local.get $p10)))
            (local.set $luma_d (f32x4.extract_lane 1 (local.get $p01)))
            (local.set $grad (f32.add
              (f32.abs (f32.sub (local.get $luma_c) (local.get $luma_r)))
              (f32.abs (f32.sub (local.get $luma_c) (local.get $luma_d)))
            ))
            (@metadata.code.branch_hint "\00")
            (if (f32.gt (local.get $grad) (f32.const 0.35))
              (then
                (local.set $edge_count (i64.add (local.get $edge_count) (i64.const 1)))
                (local.set $sharp_k (v128.const f32x4 0.14 0.14 0.14 0.0))
                (local.set $b00 (f32x4.relaxed_madd (local.get $sharp_k) (f32x4.sub (local.get $b00) (local.get $b11)) (local.get $b00)))
                (local.set $b10 (f32x4.relaxed_madd (local.get $sharp_k) (f32x4.sub (local.get $b10) (local.get $b01)) (local.get $b10)))
              )
            )

            ;; Store 2x2 HR RGB0 pixels into OUT_HR_OFF (128x128x16 B)
            (local.set $hr_y (i32.shl (local.get $y) (i32.const 1)))
            (local.set $hr_x (i32.shl (local.get $x) (i32.const 1)))
            (local.set $hr_ptr (i64.add (global.get $OUT_HR_OFF)
              (i64.shl (i64.extend_i32_u (i32.add (i32.shl (local.get $hr_y) (i32.const 7)) (local.get $hr_x))) (i64.const 4))))
            (v128.store (local.get $hr_ptr) (local.get $b00))
            (v128.store (i64.add (local.get $hr_ptr) (i64.const 16)) (local.get $b10))
            (v128.store (i64.add (local.get $hr_ptr) (i64.const 2048)) (local.get $b01))
            (v128.store (i64.add (local.get $hr_ptr) (i64.const 2064)) (local.get $b11))

            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $xl (i32.lt_u (local.get $x) (i32.const 64)))
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $yl (i32.lt_u (local.get $y) (i32.const 64)))
      )
    )

    ;; Step 2: Quantize all 16,384 HR pixels [0.0..1.0] -> [0..255] u8 via relaxed-simd & hash
    (local.set $pix_idx (i32.const 0))
    (local.set $hr_ptr (global.get $OUT_HR_OFF))
    (local.set $u8_ptr (global.get $OUT_U8_OFF))

    (block $q_done
      (loop $q_lp
        (@metadata.code.branch_hint "\00")
        (br_if $q_done (i32.ge_u (local.get $pix_idx) (i32.const 16384)))

        (local.set $q0 (i32x4.relaxed_trunc_f32x4_s
          (f32x4.relaxed_min
            (f32x4.relaxed_max
              (f32x4.relaxed_madd (v128.load (local.get $hr_ptr)) (local.get $scale255) (local.get $half))
              (local.get $zero)
            )
            (local.get $max255)
          )
        ))
        ;; Pack quantized R,G,B into u8 buffer & fold into FNV-1a checksum
        (i32.store8 (local.get $u8_ptr) (i32x4.extract_lane 0 (local.get $q0)))
        (i32.store8 (i64.add (local.get $u8_ptr) (i64.const 1)) (i32x4.extract_lane 1 (local.get $q0)))
        (i32.store8 (i64.add (local.get $u8_ptr) (i64.const 2)) (i32x4.extract_lane 2 (local.get $q0)))
        (i32.store8 (i64.add (local.get $u8_ptr) (i64.const 3)) (i32.const 255))

        (local.set $h (i64.mul
          (i64.xor (local.get $h) (i64.extend_i32_u (i32.load (local.get $u8_ptr))))
          (global.get $FNV_PRIME)
        ))

        (local.set $hr_ptr (i64.add (local.get $hr_ptr) (i64.const 16)))
        (local.set $u8_ptr (i64.add (local.get $u8_ptr) (i64.const 4)))
        (local.set $pix_idx (i32.add (local.get $pix_idx) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $q_lp (i32.lt_u (local.get $pix_idx) (i32.const 16384)))
      )
    )

    ;; Fold sparse ink-edge activation count into checksum
    (i64.mul (i64.xor (local.get $h) (local.get $edge_count)) (global.get $FNV_PRIME))
  )

  ;; ==========================================================================
  ;; Exported pure, idempotent benchmark entry point
  ;; Runs full 4-layer residual Anime4K CNN (2x super-resolution) on 2 stylized
  ;; animation frames (64x64 -> 128x128 RGB each = ~18M FLOPs via relaxed FMA).
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $frame i32)
    (local $hash i64)

    (call $init_cnn_weights)
    (local.set $hash (global.get $FNV_OFFSET))
    (local.set $frame (i32.const 0))

    (block $f_done
      (loop $f_lp
        (@metadata.code.branch_hint "\00")
        (br_if $f_done (i32.ge_u (local.get $frame) (global.get $NUM_FRAMES)))

        ;; Synthesize cel-shaded animation frame
        (call $init_anime_frame (local.get $frame))

        ;; Layer 1: 3x3 Conv (4 -> 8) + PReLU -> FEAT_A
        (call $run_conv_layer_c8
          (global.get $IN_RGB_OFF) (global.get $FEAT_A_OFF) (i64.const 0)
          (global.get $W1_OFF) (global.get $B1_OFF) (global.get $A1_OFF)
          (i32.const 0) (i32.const 0)
        )

        ;; Layer 2: 3x3 Conv (8 -> 8) + PReLU + Residual Skip from FEAT_A -> FEAT_B
        (call $run_conv_layer_c8
          (global.get $FEAT_A_OFF) (global.get $FEAT_B_OFF) (global.get $FEAT_A_OFF)
          (global.get $W2_OFF) (global.get $B2_OFF) (global.get $A2_OFF)
          (i32.const 1) (i32.const 1)
        )

        ;; Layer 3: 3x3 Conv (8 -> 8) + PReLU + Residual Skip from FEAT_B -> FEAT_C
        (call $run_conv_layer_c8
          (global.get $FEAT_B_OFF) (global.get $FEAT_C_OFF) (global.get $FEAT_B_OFF)
          (global.get $W3_OFF) (global.get $B3_OFF) (global.get $A3_OFF)
          (i32.const 1) (i32.const 1)
        )

        ;; Layer 4: 3x3 Conv (8 -> 12) Sub-pixel Predictor -> SUBPIX
        (call $run_conv_layer_c12
          (global.get $FEAT_C_OFF) (global.get $SUBPIX_OFF)
          (global.get $W4_OFF) (global.get $B4_OFF)
        )

        ;; Depth-to-Space PixelShuffle 2x + Bilinear Residual Merge + Hash
        (local.set $hash (call $pixel_shuffle_and_hash (local.get $hash)))

        (local.set $frame (i32.add (local.get $frame) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $f_lp (i32.lt_u (local.get $frame) (global.get $NUM_FRAMES)))
      )
    )

    (local.get $hash)
  )
)
