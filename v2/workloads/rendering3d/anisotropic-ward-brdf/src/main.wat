(module
  ;; ============================================================================
  ;; Ward-Duer (2005) & Heidrich-Seidel (1998) Anisotropic Microfacet BRDF Shader
  ;; Handwritten WebAssembly 2.0 (WAT) with 4-pixel SIMD128 packets
  ;;
  ;; Active Wasm 2.0 features:
  ;;   - simd128                 : 4-pixel f32x4 BRDF evaluation & fast exp_4px
  ;;   - bulk-memory             : memory.fill (clear FB) & memory.copy (materials)
  ;;   - sign-extension          : i32.extend8_s / i32.extend16_s micro-grain unpack
  ;;   - saturating-float-to-int : i32x4.trunc_sat_f32x4_s/u & i32.trunc_sat_f32_u
  ;;   - reference-types         : funcref BRDF model dispatch table + table.set
  ;;   - multi-value             : (result v128 v128) & (result v128 v128 v128)
  ;; ============================================================================

  ;; BRDF evaluator signature:
  ;; params: (ndotl, ndotv, ndoth, tdoth, bdoth, ldotT, vdotT, ax, ay)
  ;; returns multi-value: (specular_weight_4px, fresnel_diffuse_4px)
  (type $brdf_sig (func
    (param v128 v128 v128 v128 v128 v128 v128 f32 f32)
    (result v128 v128)
  ))

  (memory $mem 4 4)

  ;; Reference-types dispatch table for anisotropic BRDF models
  (table $brdf_models 4 funcref)
  (elem declare func $eval_ward_duer_4px $eval_heidrich_seidel_4px)

  ;; Memory layout constants
  (global $MAT_SRC_BASE  i32 (i32.const 0x0000)) ;; 4 materials * 64 B = 256 B
  (global $MAT_WORK_BASE i32 (i32.const 0x0200)) ;; copied via memory.copy
  (global $LIGHT_BASE    i32 (i32.const 0x0400)) ;; 3 lights * 32 B = 96 B
  (global $GRAIN_BASE    i32 (i32.const 0x0800)) ;; 256 signed i8 micro-grain deltas
  (global $FB_BASE       i32 (i32.const 0x1000)) ;; 128*128*4 = 65536 B RGBA8
  (global $IMG_W         i32 (i32.const 128))
  (global $IMG_H         i32 (i32.const 128))

  ;; --------------------------------------------------------------------------
  ;; Multi-value helper: 4-lane vector dot product (x0,y0,z0) . (x1,y1,z1)
  ;; --------------------------------------------------------------------------
  (func $dot3_4px
    (param $ax v128) (param $ay v128) (param $az v128)
    (param $bx v128) (param $by v128) (param $bz v128)
    (result v128)
    (f32x4.add
      (f32x4.add
        (f32x4.mul (local.get $ax) (local.get $bx))
        (f32x4.mul (local.get $ay) (local.get $by)))
      (f32x4.mul (local.get $az) (local.get $bz)))
  )

  ;; --------------------------------------------------------------------------
  ;; Multi-value helper: Normalize 4-lane 3D vectors -> returns (nx, ny, nz)
  ;; --------------------------------------------------------------------------
  (func $norm3_4px
    (param $x v128) (param $y v128) (param $z v128)
    (result v128 v128 v128)
    (local $inv v128)
    (local.set $inv
      (f32x4.div
        (f32x4.splat (f32.const 1.0))
        (f32x4.sqrt
          (f32x4.add
            (call $dot3_4px
              (local.get $x) (local.get $y) (local.get $z)
              (local.get $x) (local.get $y) (local.get $z))
            (f32x4.splat (f32.const 1e-12))))))
    (f32x4.mul (local.get $x) (local.get $inv))
    (f32x4.mul (local.get $y) (local.get $inv))
    (f32x4.mul (local.get $z) (local.get $inv))
  )

  ;; --------------------------------------------------------------------------
  ;; Deterministic 4-lane SIMD128 exp(x) for x in [-20.0, 0.0]
  ;; Range reduction: x = k * ln(2) + r, |r| <= 0.347, degree-4 minimax poly
  ;; --------------------------------------------------------------------------
  (func $exp_neg_4px (param $x v128) (result v128)
    (local $xc v128)
    (local $kf v128)
    (local $ki v128)
    (local $r v128)
    (local $poly v128)
    (local $pow2 v128)

    ;; Clamp x to [-20.0, 0.0]
    (local.set $xc
      (f32x4.min
        (f32x4.max (local.get $x) (f32x4.splat (f32.const -20.0)))
        (f32x4.splat (f32.const 0.0))))

    ;; k = trunc_sat(x * log2(e) - 0.5)
    (local.set $ki
      (i32x4.trunc_sat_f32x4_s
        (f32x4.sub
          (f32x4.mul (local.get $xc) (f32x4.splat (f32.const 1.44269504)))
          (f32x4.splat (f32.const 0.5)))))
    (local.set $kf (f32x4.convert_i32x4_s (local.get $ki)))

    ;; r = xc - kf * ln(2)
    (local.set $r
      (f32x4.sub
        (local.get $xc)
        (f32x4.mul (local.get $kf) (f32x4.splat (f32.const 0.69314718)))))

    ;; Horner polynomial for exp(r): 1 + r*(1 + r*(0.5 + r*(0.16666667 + r*0.04166667)))
    (local.set $poly
      (f32x4.add
        (f32x4.splat (f32.const 0.16666667))
        (f32x4.mul (local.get $r) (f32x4.splat (f32.const 0.04166667)))))
    (local.set $poly
      (f32x4.add
        (f32x4.splat (f32.const 0.5))
        (f32x4.mul (local.get $r) (local.get $poly))))
    (local.set $poly
      (f32x4.add
        (f32x4.splat (f32.const 1.0))
        (f32x4.mul (local.get $r) (local.get $poly))))
    (local.set $poly
      (f32x4.add
        (f32x4.splat (f32.const 1.0))
        (f32x4.mul (local.get $r) (local.get $poly))))

    ;; 2^k via IEEE-754 float32 exponent bit assembly: (k + 127) << 23
    (local.set $pow2
      (i32x4.shl
        (i32x4.add (local.get $ki) (i32x4.splat (i32.const 127)))
        (i32.const 23)))

    (f32x4.mul (local.get $poly) (local.get $pow2))
  )

  ;; --------------------------------------------------------------------------
  ;; Model 0: Ward-Duer (2005) Anisotropic Microfacet BRDF (4-pixel SIMD128)
  ;;
  ;; f_spec(L,V) * (N.L) = [ exp( -((H.T/ax)^2 + (H.B/ay)^2) / (H.N)^2 )
  ;;                         / (4 * pi * ax * ay * (N.L) * (N.V)) ] * (N.L)
  ;;                     = exp(...) / (4 * pi * ax * ay * max(0.05, N.V))
  ;; Multi-value return: (spec_term_4px, diff_term_4px)
  ;; --------------------------------------------------------------------------
  (func $eval_ward_duer_4px (type $brdf_sig)
    (local $ht_ax v128)
    (local $hb_ay v128)
    (local $hn2 v128)
    (local $expo v128)
    (local $gauss v128)
    (local $denom v128)
    (local $spec v128)
    (local $fresnel v128)
    (local $omv v128)
    (local $lit_mask v128)

    ;; (H.T / ax)^2 + (H.B / ay)^2
    (local.set $ht_ax (f32x4.div (local.get 3) (f32x4.splat (local.get 7))))
    (local.set $hb_ay (f32x4.div (local.get 4) (f32x4.splat (local.get 8))))
    (local.set $hn2
      (f32x4.max
        (f32x4.mul (local.get 2) (local.get 2))
        (f32x4.splat (f32.const 0.0025))))

    ;; -((H.T/ax)^2 + (H.B/ay)^2) / (H.N)^2
    (local.set $expo
      (f32x4.neg
        (f32x4.div
          (f32x4.add
            (f32x4.mul (local.get $ht_ax) (local.get $ht_ax))
            (f32x4.mul (local.get $hb_ay) (local.get $hb_ay)))
          (local.get $hn2))))

    (local.set $gauss (call $exp_neg_4px (local.get $expo)))

    ;; Ward-Duer normalization: 1 / (4 * pi * ax * ay * max(0.06, N.V))
    (local.set $denom
      (f32x4.mul
        (f32x4.splat
          (f32.mul (f32.const 12.5663706) (f32.mul (local.get 7) (local.get 8))))
        (f32x4.max (local.get 1) (f32x4.splat (f32.const 0.06)))))

    ;; Grazing Schlick Fresnel modulation: F = 0.25 + 0.75 * (1 - N.V)^4
    (local.set $omv (f32x4.sub (f32x4.splat (f32.const 1.0)) (local.get 1)))
    (local.set $omv (f32x4.mul (local.get $omv) (local.get $omv)))
    (local.set $omv (f32x4.mul (local.get $omv) (local.get $omv)))
    (local.set $fresnel
      (f32x4.add
        (f32x4.splat (f32.const 0.25))
        (f32x4.mul (f32x4.splat (f32.const 0.75)) (local.get $omv))))

    ;; Mask out back-facing pixels where N.L <= 0
    (local.set $lit_mask (f32x4.gt (local.get 0) (f32x4.splat (f32.const 0.0))))

    (local.set $spec
      (v128.and
        (f32x4.mul
          (f32x4.div (local.get $gauss) (local.get $denom))
          (f32x4.mul (local.get $fresnel) (f32x4.sqrt (f32x4.max (local.get 0) (f32x4.splat (f32.const 0.0))))))
        (local.get $lit_mask)))

    ;; Return (spec_4px, diffuse_ndotl_over_pi_4px)
    (local.get $spec)
    (f32x4.mul (f32x4.max (local.get 0) (f32x4.splat (f32.const 0.0))) (f32x4.splat (f32.const 0.31830989)))
  )

  ;; --------------------------------------------------------------------------
  ;; Model 1: Heidrich-Seidel (1998) Anisotropic Brushed-Thread BRDF (SIMD128)
  ;;
  ;; Highlights follow brushed fiber tangent T:
  ;;   sinTL = sqrt(1 - (L.T)^2), sinTV = sqrt(1 - (V.T)^2)
  ;;   spec  ~ max(0, sinTL*sinTV - (L.T)*(V.T))^8 * elliptical_envelope(H.B/ay)
  ;; Multi-value return: (spec_term_4px, diff_term_4px)
  ;; --------------------------------------------------------------------------
  (func $eval_heidrich_seidel_4px (type $brdf_sig)
    (local $sin_lt v128)
    (local $sin_vt v128)
    (local $base v128)
    (local $p2 v128)
    (local $p4 v128)
    (local $p8 v128)
    (local $env v128)
    (local $hb_ay v128)
    (local $spec v128)
    (local $lit_mask v128)

    (local.set $sin_lt
      (f32x4.sqrt
        (f32x4.max
          (f32x4.sub (f32x4.splat (f32.const 1.0)) (f32x4.mul (local.get 5) (local.get 5)))
          (f32x4.splat (f32.const 0.0)))))
    (local.set $sin_vt
      (f32x4.sqrt
        (f32x4.max
          (f32x4.sub (f32x4.splat (f32.const 1.0)) (f32x4.mul (local.get 6) (local.get 6)))
          (f32x4.splat (f32.const 0.0)))))

    ;; Heidrich-Seidel cylindrical fiber dot: max(0, sin(L,T)*sin(V,T) - (L.T)*(V.T))
    (local.set $base
      (f32x4.max
        (f32x4.sub
          (f32x4.mul (local.get $sin_lt) (local.get $sin_vt))
          (f32x4.mul (local.get 5) (local.get 6)))
        (f32x4.splat (f32.const 0.0))))

    ;; Sharp lobe exponentiation via squaring chain: base^8
    (local.set $p2 (f32x4.mul (local.get $base) (local.get $base)))
    (local.set $p4 (f32x4.mul (local.get $p2) (local.get $p2)))
    (local.set $p8 (f32x4.mul (local.get $p4) (local.get $p4)))

    ;; Cross-fiber bitangent Gaussian modulation exp(-0.5 * (H.B / ay)^2)
    (local.set $hb_ay (f32x4.div (local.get 4) (f32x4.splat (local.get 8))))
    (local.set $env
      (call $exp_neg_4px
        (f32x4.mul (f32x4.splat (f32.const -0.5)) (f32x4.mul (local.get $hb_ay) (local.get $hb_ay)))))

    (local.set $lit_mask (f32x4.gt (local.get 0) (f32x4.splat (f32.const 0.0))))

    (local.set $spec
      (v128.and
        (f32x4.mul
          (f32x4.mul (local.get $p8) (local.get $env))
          (f32x4.mul
            (f32x4.splat (f32.div (f32.const 0.65) (f32.add (local.get 7) (f32.const 0.08))))
            (f32x4.max (local.get 0) (f32x4.splat (f32.const 0.0)))))
        (local.get $lit_mask)))

    ;; Diffuse Heidrich-Seidel fiber attenuation: sin(L,T) * (N.L) / pi
    (local.get $spec)
    (f32x4.mul
      (f32x4.mul (local.get $sin_lt) (f32x4.max (local.get 0) (f32x4.splat (f32.const 0.0))))
      (f32x4.splat (f32.const 0.31830989)))
  )

  ;; --------------------------------------------------------------------------
  ;; Initialize scene tables: 4 brushed-metal materials, 3 lights, grain LUT
  ;; Uses bulk-memory (memory.copy / memory.fill) and reference-types (table.set)
  ;; --------------------------------------------------------------------------
  (func $init_scene
    (local $i i32)
    (local $g i32)
    (local $base i32)

    ;; Register BRDF models in funcref table (reference-types)
    (table.set $brdf_models (i32.const 0) (ref.func $eval_ward_duer_4px))
    (table.set $brdf_models (i32.const 1) (ref.func $eval_heidrich_seidel_4px))

    ;; Clear 64 KB RGBA8 framebuffer via bulk-memory memory.fill
    (memory.fill (global.get $FB_BASE) (i32.const 0) (i32.const 65536))

    ;; Material struct layout (64 bytes):
    ;;   +0: ax (f32), +4: ay (f32), +8: model_idx (i32), +12: brush_mode (i32)
    ;;   +16: diff_r, +20: diff_g, +24: diff_b
    ;;   +32: spec_r, +36: spec_g, +40: spec_b

    ;; Material 0: Circular-lathed Stainless Steel (Ward-Duer)
    (local.set $base (global.get $MAT_SRC_BASE))
    (f32.store offset=0  (local.get $base) (f32.const 0.08))
    (f32.store offset=4  (local.get $base) (f32.const 0.42))
    (i32.store offset=8  (local.get $base) (i32.const 0))
    (i32.store offset=12 (local.get $base) (i32.const 0))
    (f32.store offset=16 (local.get $base) (f32.const 0.07))
    (f32.store offset=20 (local.get $base) (f32.const 0.07))
    (f32.store offset=24 (local.get $base) (f32.const 0.08))
    (f32.store offset=32 (local.get $base) (f32.const 0.88))
    (f32.store offset=36 (local.get $base) (f32.const 0.90))
    (f32.store offset=40 (local.get $base) (f32.const 0.94))

    ;; Material 1: Linearly-brushed Copper (Ward-Duer)
    (local.set $base (i32.add (global.get $MAT_SRC_BASE) (i32.const 64)))
    (f32.store offset=0  (local.get $base) (f32.const 0.11))
    (f32.store offset=4  (local.get $base) (f32.const 0.46))
    (i32.store offset=8  (local.get $base) (i32.const 0))
    (i32.store offset=12 (local.get $base) (i32.const 1))
    (f32.store offset=16 (local.get $base) (f32.const 0.16))
    (f32.store offset=20 (local.get $base) (f32.const 0.06))
    (f32.store offset=24 (local.get $base) (f32.const 0.04))
    (f32.store offset=32 (local.get $base) (f32.const 0.95))
    (f32.store offset=36 (local.get $base) (f32.const 0.54))
    (f32.store offset=40 (local.get $base) (f32.const 0.36))

    ;; Material 2: Cross-hatched Titanium (Ward-Duer, orthogonal roughness ax > ay)
    (local.set $base (i32.add (global.get $MAT_SRC_BASE) (i32.const 128)))
    (f32.store offset=0  (local.get $base) (f32.const 0.38))
    (f32.store offset=4  (local.get $base) (f32.const 0.10))
    (i32.store offset=8  (local.get $base) (i32.const 0))
    (i32.store offset=12 (local.get $base) (i32.const 2))
    (f32.store offset=16 (local.get $base) (f32.const 0.08))
    (f32.store offset=20 (local.get $base) (f32.const 0.09))
    (f32.store offset=24 (local.get $base) (f32.const 0.12))
    (f32.store offset=32 (local.get $base) (f32.const 0.76))
    (f32.store offset=36 (local.get $base) (f32.const 0.80))
    (f32.store offset=40 (local.get $base) (f32.const 0.88))

    ;; Material 3: Brushed Satin Gold Threads (Heidrich-Seidel)
    (local.set $base (i32.add (global.get $MAT_SRC_BASE) (i32.const 192)))
    (f32.store offset=0  (local.get $base) (f32.const 0.15))
    (f32.store offset=4  (local.get $base) (f32.const 0.50))
    (i32.store offset=8  (local.get $base) (i32.const 1))
    (i32.store offset=12 (local.get $base) (i32.const 3))
    (f32.store offset=16 (local.get $base) (f32.const 0.14))
    (f32.store offset=20 (local.get $base) (f32.const 0.10))
    (f32.store offset=24 (local.get $base) (f32.const 0.03))
    (f32.store offset=32 (local.get $base) (f32.const 1.00))
    (f32.store offset=36 (local.get $base) (f32.const 0.82))
    (f32.store offset=40 (local.get $base) (f32.const 0.34))

    ;; Copy material table to working region via bulk-memory memory.copy
    (memory.copy (global.get $MAT_WORK_BASE) (global.get $MAT_SRC_BASE) (i32.const 256))

    ;; 3 directional studio lights (normalized Lx, Ly, Lz + RGB radiance)
    ;; Light 0: Warm key light from upper-right-front
    (local.set $base (global.get $LIGHT_BASE))
    (f32.store offset=0  (local.get $base) (f32.const 0.57735027))
    (f32.store offset=4  (local.get $base) (f32.const 0.57735027))
    (f32.store offset=8  (local.get $base) (f32.const 0.57735027))
    (f32.store offset=12 (local.get $base) (f32.const 2.60))
    (f32.store offset=16 (local.get $base) (f32.const 2.40))
    (f32.store offset=20 (local.get $base) (f32.const 2.10))

    ;; Light 1: Cool cyan fill light from upper-left
    (local.set $base (i32.add (global.get $LIGHT_BASE) (i32.const 32)))
    (f32.store offset=0  (local.get $base) (f32.const -0.66666667))
    (f32.store offset=4  (local.get $base) (f32.const  0.33333333))
    (f32.store offset=8  (local.get $base) (f32.const  0.66666667))
    (f32.store offset=12 (local.get $base) (f32.const 0.90))
    (f32.store offset=16 (local.get $base) (f32.const 1.35))
    (f32.store offset=20 (local.get $base) (f32.const 1.80))

    ;; Light 2: Rim accent light from lower-right
    (local.set $base (i32.add (global.get $LIGHT_BASE) (i32.const 64)))
    (f32.store offset=0  (local.get $base) (f32.const  0.40824829))
    (f32.store offset=4  (local.get $base) (f32.const -0.40824829))
    (f32.store offset=8  (local.get $base) (f32.const  0.81649658))
    (f32.store offset=12 (local.get $base) (f32.const 1.25))
    (f32.store offset=16 (local.get $base) (f32.const 0.85))
    (f32.store offset=20 (local.get $base) (f32.const 0.70))

    ;; Procedural signed 8-bit brushed-metal micro-grain LUT (256 entries)
    (local.set $i (i32.const 0))
    (loop $grain_loop
      (local.set $g
        (i32.and
          (i32.mul (i32.xor (local.get $i) (i32.const 0x5A)) (i32.const 73))
          (i32.const 0xFF)))
      (i32.store8 (i32.add (global.get $GRAIN_BASE) (local.get $i)) (local.get $g))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $grain_loop (i32.lt_u (local.get $i) (i32.const 256)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Shade a 128x128 4-quadrant brushed-metal material ball showcase
  ;; Each quadrant (64x64) renders a curved spherical/toroidal metal cap with a
  ;; distinct anisotropic tangent field & BRDF model in 4-pixel SIMD128 packets.
  ;; --------------------------------------------------------------------------
  (func $render_pass (param $pass_angle f32)
    (local $y i32)
    (local $x i32)
    (local $mat_id i32)
    (local $mat_ptr i32)
    (local $model_idx i32)
    (local $brush_mode i32)
    (local $ax f32)
    (local $ay f32)
    (local $grain_s f32)

    ;; 4-pixel SIMD geometry & tangent-bitangent frame (N, T, B, V)
    (local $ux v128)
    (local $uy v128)
    (local $r2 v128)
    (local $nx v128) (local $ny v128) (local $nz v128)
    (local $tx v128) (local $ty v128) (local $tz v128)
    (local $bx v128) (local $by v128) (local $bz v128)
    (local $vx v128) (local $vy v128) (local $vz v128)

    ;; Per-light half vector & dot products
    (local $li i32)
    (local $lptr i32)
    (local $lx v128) (local $ly v128) (local $lz v128)
    (local $hx v128) (local $hy v128) (local $hz v128)
    (local $ndotl v128) (local $ndotv v128) (local $ndoth v128)
    (local $tdoth v128) (local $bdoth v128)
    (local $ldott v128) (local $vdott v128)
    (local $spec v128) (local $diff v128)

    ;; RGB HDR accumulators (4 pixels wide)
    (local $ar v128) (local $ag v128) (local $ab v128)
    (local $lr v128) (local $lg v128) (local $lb v128)
    (local $dr v128) (local $dg v128) (local $db v128)
    (local $sr v128) (local $sg v128) (local $sb v128)

    ;; Tone-mapped 8-bit integer lanes
    (local $ri v128) (local $gi v128) (local $bi v128)
    (local $px_ptr i32)
    (local $k i32)
    (local $packed i32)
    (local $alpha_u8 i32)

    (local.set $y (i32.const 0))
    (loop $y_loop
      (local.set $x (i32.const 0))
      (loop $x_loop
        ;; Quadrant material id: (y >= 64 ? 2 : 0) + (x >= 64 ? 1 : 0)
        (local.set $mat_id
          (i32.add
            (i32.shl (i32.ge_u (local.get $y) (i32.const 64)) (i32.const 1))
            (i32.ge_u (local.get $x) (i32.const 64))))
        (local.set $mat_ptr
          (i32.add (global.get $MAT_WORK_BASE) (i32.shl (local.get $mat_id) (i32.const 6))))

        (local.set $ax (f32.load offset=0 (local.get $mat_ptr)))
        (local.set $ay (f32.load offset=4 (local.get $mat_ptr)))
        (local.set $model_idx (i32.load offset=8 (local.get $mat_ptr)))
        (local.set $brush_mode (i32.load offset=12 (local.get $mat_ptr)))

        ;; Sign-extension: unpack signed i8 micro-grain delta in [-128, 127]
        (local.set $grain_s
          (f32.mul
            (f32.convert_i32_s
              (i32.extend8_s
                (i32.load8_u
                  (i32.add
                    (global.get $GRAIN_BASE)
                    (i32.and (i32.xor (i32.mul (local.get $y) (i32.const 13)) (local.get $x)) (i32.const 255))))))
            (f32.const 0.00055)))

        ;; Local quadrant UV coordinates in [-0.95, +0.95] for 4 consecutive horizontal pixels
        (local.set $ux
          (f32x4.sub
            (f32x4.mul
              (f32x4.add
                (f32x4.splat (f32.convert_i32_u (i32.and (local.get $x) (i32.const 63))))
                (v128.const f32x4 0.5 1.5 2.5 3.5))
              (f32x4.splat (f32.const 0.0296875)))
            (f32x4.splat (f32.const 0.95))))
        (local.set $uy
          (f32x4.splat
            (f32.sub
              (f32.const 0.95)
              (f32.mul
                (f32.add (f32.convert_i32_u (i32.and (local.get $y) (i32.const 63))) (f32.const 0.5))
                (f32.const 0.0296875)))))

        ;; Curved spherical dome normal N = normalize(ux, uy, sqrt(max(0.08, 1 - r^2)) + grain)
        (local.set $r2
          (f32x4.add
            (f32x4.mul (local.get $ux) (local.get $ux))
            (f32x4.mul (local.get $uy) (local.get $uy))))
        (call $norm3_4px
          (f32x4.add (local.get $ux) (f32x4.splat (local.get $grain_s)))
          (f32x4.sub (local.get $uy) (f32x4.splat (local.get $grain_s)))
          (f32x4.sqrt
            (f32x4.max
              (f32x4.sub (f32x4.splat (f32.const 1.05)) (local.get $r2))
              (f32x4.splat (f32.const 0.08)))))
        (local.set $nz)
        (local.set $ny)
        (local.set $nx)

        ;; Construct anisotropic brushed tangent field T based on material brush_mode:
        ;;   mode 0 (circular lathed): T ~ (-uy, ux, 0) projected orthogonal to N
        ;;   mode 1/2/3 (linear / tilted brushed): T ~ (cos(a), sin(a), 0) orthogonalized
        (if (i32.eqz (local.get $brush_mode))
          (then
            (local.set $tx (f32x4.neg (local.get $uy)))
            (local.set $ty (f32x4.add (local.get $ux) (f32x4.splat (f32.const 0.001))))
            (local.set $tz (f32x4.splat (f32.const 0.0)))
          )
          (else
            ;; Pass-dependent brushed grain tilt
            (local.set $tx (f32x4.splat (f32.add (f32.const 0.866) (local.get $pass_angle))))
            (local.set $ty (f32x4.splat (f32.sub (f32.const 0.500) (local.get $pass_angle))))
            (local.set $tz (f32x4.splat (f32.const 0.0)))
          )
        )

        ;; Gram-Schmidt orthogonalize T against N: T = normalize(T - (T.N) * N)
        (local.set $tdoth
          (call $dot3_4px
            (local.get $tx) (local.get $ty) (local.get $tz)
            (local.get $nx) (local.get $ny) (local.get $nz)))
        (call $norm3_4px
          (f32x4.sub (local.get $tx) (f32x4.mul (local.get $tdoth) (local.get $nx)))
          (f32x4.sub (local.get $ty) (f32x4.mul (local.get $tdoth) (local.get $ny)))
          (f32x4.sub (local.get $tz) (f32x4.mul (local.get $tdoth) (local.get $nz))))
        (local.set $tz)
        (local.set $ty)
        (local.set $tx)

        ;; Bitangent B = N x T
        (local.set $bx
          (f32x4.sub
            (f32x4.mul (local.get $ny) (local.get $tz))
            (f32x4.mul (local.get $nz) (local.get $ty))))
        (local.set $by
          (f32x4.sub
            (f32x4.mul (local.get $nz) (local.get $tx))
            (f32x4.mul (local.get $nx) (local.get $tz))))
        (local.set $bz
          (f32x4.sub
            (f32x4.mul (local.get $nx) (local.get $ty))
            (f32x4.mul (local.get $ny) (local.get $tx))))

        ;; View vector V pointing slightly toward camera at (0, 0, 2.4)
        (call $norm3_4px
          (f32x4.neg (local.get $ux))
          (f32x4.neg (local.get $uy))
          (f32x4.splat (f32.const 2.4)))
        (local.set $vz)
        (local.set $vy)
        (local.set $vx)

        (local.set $ndotv
          (f32x4.max
            (call $dot3_4px
              (local.get $nx) (local.get $ny) (local.get $nz)
              (local.get $vx) (local.get $vy) (local.get $vz))
            (f32x4.splat (f32.const 0.001))))
        (local.set $vdott
          (call $dot3_4px
            (local.get $vx) (local.get $vy) (local.get $vz)
            (local.get $tx) (local.get $ty) (local.get $tz)))

        ;; Load material diffuse & specular albedos
        (local.set $dr (f32x4.splat (f32.load offset=16 (local.get $mat_ptr))))
        (local.set $dg (f32x4.splat (f32.load offset=20 (local.get $mat_ptr))))
        (local.set $db (f32x4.splat (f32.load offset=24 (local.get $mat_ptr))))
        (local.set $sr (f32x4.splat (f32.load offset=32 (local.get $mat_ptr))))
        (local.set $sg (f32x4.splat (f32.load offset=36 (local.get $mat_ptr))))
        (local.set $sb (f32x4.splat (f32.load offset=40 (local.get $mat_ptr))))

        ;; Ambient base
        (local.set $ar (f32x4.mul (local.get $dr) (f32x4.splat (f32.const 0.15))))
        (local.set $ag (f32x4.mul (local.get $dg) (f32x4.splat (f32.const 0.15))))
        (local.set $ab (f32x4.mul (local.get $db) (f32x4.splat (f32.const 0.18))))

        ;; Accumulate shading across all 3 studio lights
        (local.set $li (i32.const 0))
        (loop $light_loop
          (local.set $lptr (i32.add (global.get $LIGHT_BASE) (i32.shl (local.get $li) (i32.const 5))))
          (local.set $lx (f32x4.splat (f32.load offset=0 (local.get $lptr))))
          (local.set $ly (f32x4.splat (f32.load offset=4 (local.get $lptr))))
          (local.set $lz (f32x4.splat (f32.load offset=8 (local.get $lptr))))
          (local.set $lr (f32x4.splat (f32.load offset=12 (local.get $lptr))))
          (local.set $lg (f32x4.splat (f32.load offset=16 (local.get $lptr))))
          (local.set $lb (f32x4.splat (f32.load offset=20 (local.get $lptr))))

          ;; Half vector H = normalize(L + V)
          (call $norm3_4px
            (f32x4.add (local.get $lx) (local.get $vx))
            (f32x4.add (local.get $ly) (local.get $vy))
            (f32x4.add (local.get $lz) (local.get $vz)))
          (local.set $hz)
          (local.set $hy)
          (local.set $hx)

          (local.set $ndotl
            (call $dot3_4px
              (local.get $nx) (local.get $ny) (local.get $nz)
              (local.get $lx) (local.get $ly) (local.get $lz)))
          (local.set $ndoth
            (call $dot3_4px
              (local.get $nx) (local.get $ny) (local.get $nz)
              (local.get $hx) (local.get $hy) (local.get $hz)))
          (local.set $tdoth
            (call $dot3_4px
              (local.get $tx) (local.get $ty) (local.get $tz)
              (local.get $hx) (local.get $hy) (local.get $hz)))
          (local.set $bdoth
            (call $dot3_4px
              (local.get $bx) (local.get $by) (local.get $bz)
              (local.get $hx) (local.get $hy) (local.get $hz)))
          (local.set $ldott
            (call $dot3_4px
              (local.get $lx) (local.get $ly) (local.get $lz)
              (local.get $tx) (local.get $ty) (local.get $tz)))

          ;; Indirect dispatch through funcref table with multi-value (spec, diff) return
          (call_indirect $brdf_models (type $brdf_sig)
            (local.get $ndotl) (local.get $ndotv) (local.get $ndoth)
            (local.get $tdoth) (local.get $bdoth)
            (local.get $ldott) (local.get $vdott)
            (local.get $ax) (local.get $ay)
            (local.get $model_idx))
          (local.set $diff)
          (local.set $spec)

          ;; Radiance += L_color * (diffuse * k_d + specular * k_s)
          (local.set $ar
            (f32x4.add (local.get $ar)
              (f32x4.mul (local.get $lr)
                (f32x4.add
                  (f32x4.mul (local.get $diff) (local.get $dr))
                  (f32x4.mul (local.get $spec) (local.get $sr))))))
          (local.set $ag
            (f32x4.add (local.get $ag)
              (f32x4.mul (local.get $lg)
                (f32x4.add
                  (f32x4.mul (local.get $diff) (local.get $dg))
                  (f32x4.mul (local.get $spec) (local.get $sg))))))
          (local.set $ab
            (f32x4.add (local.get $ab)
              (f32x4.mul (local.get $lb)
                (f32x4.add
                  (f32x4.mul (local.get $diff) (local.get $db))
                  (f32x4.mul (local.get $spec) (local.get $sb))))))

          (local.set $li (i32.add (local.get $li) (i32.const 1)))
          (br_if $light_loop (i32.lt_u (local.get $li) (i32.const 3)))
        )

        ;; Reinhard HDR tone-map + gamma 2.0 (sqrt) + saturating float-to-int [0..255]
        (local.set $ri
          (i32x4.trunc_sat_f32x4_u
            (f32x4.mul
              (f32x4.sqrt
                (f32x4.div (local.get $ar) (f32x4.add (local.get $ar) (f32x4.splat (f32.const 1.0)))))
              (f32x4.splat (f32.const 255.0)))))
        (local.set $gi
          (i32x4.trunc_sat_f32x4_u
            (f32x4.mul
              (f32x4.sqrt
                (f32x4.div (local.get $ag) (f32x4.add (local.get $ag) (f32x4.splat (f32.const 1.0)))))
              (f32x4.splat (f32.const 255.0)))))
        (local.set $bi
          (i32x4.trunc_sat_f32x4_u
            (f32x4.mul
              (f32x4.sqrt
                (f32x4.div (local.get $ab) (f32x4.add (local.get $ab) (f32x4.splat (f32.const 1.0)))))
              (f32x4.splat (f32.const 255.0)))))

        ;; Scalar saturating-float-to-int for alpha coverage byte
        (local.set $alpha_u8
          (i32.trunc_sat_f32_u
            (f32.mul
              (f32.add (f32.const 0.5) (f32.mul (local.get $ax) (f32.const 100.0)))
              (f32.const 2.0))))
        (if (i32.gt_u (local.get $alpha_u8) (i32.const 255))
          (then (local.set $alpha_u8 (i32.const 255))))

        ;; Pack and store 4 RGBA8 pixels to framebuffer
        (local.set $px_ptr
          (i32.add
            (global.get $FB_BASE)
            (i32.shl (i32.add (i32.mul (local.get $y) (global.get $IMG_W)) (local.get $x)) (i32.const 2))))

        ;; Pixel 0
        (i32.store offset=0 (local.get $px_ptr)
          (i32.or (i32.or (i32x4.extract_lane 0 (local.get $ri))
                          (i32.shl (i32x4.extract_lane 0 (local.get $gi)) (i32.const 8)))
                  (i32.or (i32.shl (i32x4.extract_lane 0 (local.get $bi)) (i32.const 16))
                          (i32.shl (local.get $alpha_u8) (i32.const 24)))))
        ;; Pixel 1
        (i32.store offset=4 (local.get $px_ptr)
          (i32.or (i32.or (i32x4.extract_lane 1 (local.get $ri))
                          (i32.shl (i32x4.extract_lane 1 (local.get $gi)) (i32.const 8)))
                  (i32.or (i32.shl (i32x4.extract_lane 1 (local.get $bi)) (i32.const 16))
                          (i32.shl (local.get $alpha_u8) (i32.const 24)))))
        ;; Pixel 2
        (i32.store offset=8 (local.get $px_ptr)
          (i32.or (i32.or (i32x4.extract_lane 2 (local.get $ri))
                          (i32.shl (i32x4.extract_lane 2 (local.get $gi)) (i32.const 8)))
                  (i32.or (i32.shl (i32x4.extract_lane 2 (local.get $bi)) (i32.const 16))
                          (i32.shl (local.get $alpha_u8) (i32.const 24)))))
        ;; Pixel 3
        (i32.store offset=12 (local.get $px_ptr)
          (i32.or (i32.or (i32x4.extract_lane 3 (local.get $ri))
                          (i32.shl (i32x4.extract_lane 3 (local.get $gi)) (i32.const 8)))
                  (i32.or (i32.shl (i32x4.extract_lane 3 (local.get $bi)) (i32.const 16))
                          (i32.shl (local.get $alpha_u8) (i32.const 24)))))

        (local.set $x (i32.add (local.get $x) (i32.const 4)))
        (br_if $x_loop (i32.lt_u (local.get $x) (global.get $IMG_W)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (br_if $y_loop (i32.lt_u (local.get $y) (global.get $IMG_H)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Fold 64 KB RGBA8 framebuffer into canonical 64-bit SplitMix64 checksum
  ;; --------------------------------------------------------------------------
  (func $hash_framebuffer (param $acc i64) (result i64)
    (local $ptr i32)
    (local $end i32)
    (local $word i64)
    (local $x i64)

    (local.set $ptr (global.get $FB_BASE))
    (local.set $end (i32.add (global.get $FB_BASE) (i32.const 65536)))
    (local.set $x (local.get $acc))

    (loop $hash_loop
      (local.set $word (i64.load (local.get $ptr)))
      (local.set $x (i64.add (i64.xor (local.get $x) (local.get $word)) (i64.const 0x9e3779b97f4a7c15)))
      (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
      (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
      (local.set $x (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31))))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
      (br_if $hash_loop (i32.lt_u (local.get $ptr) (local.get $end)))
    )
    (local.get $x)
  )

  ;; --------------------------------------------------------------------------
  ;; Exported benchmark entry point (pure, idempotent, zero imports)
  ;; Renders 6 animated brush-orientation passes over 128x128 brushed metals
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $pass i32)
    (local $h i64)
    (local $angle f32)

    (call $init_scene)
    (local.set $h (i64.const 0x5741524442524446)) ;; "WARDBRDF"
    (local.set $pass (i32.const 0))

    (loop $pass_loop
      (local.set $angle (f32.mul (f32.convert_i32_u (local.get $pass)) (f32.const 0.045)))
      (call $render_pass (local.get $angle))
      (local.set $h (call $hash_framebuffer (local.get $h)))
      (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
      (br_if $pass_loop (i32.lt_u (local.get $pass) (i32.const 6)))
    )

    (local.get $h)
  )
)
