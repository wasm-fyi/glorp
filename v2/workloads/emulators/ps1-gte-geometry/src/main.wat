;; PlayStation 1 Geometry Transformation Engine (COP2 GTE) Emulator
;; Handwritten Wasm 2.0 WAT using SIMD128, bulk-memory, sign-extension, and multi-value.
;;
;; Memory Layout (1 x 64KB page):
;;   0x0000..0x007F : 32 GTE Data Registers (DR0..DR31)
;;     0x00 VXY0, 0x04 VZ0, 0x08 VXY1, 0x0C VZ1, 0x10 VXY2, 0x14 VZ2
;;     0x18 RGBC, 0x1C OTZ, 0x20 IR0, 0x24 IR1, 0x28 IR2, 0x2C IR3
;;     0x30 SXY0, 0x34 SXY1, 0x38 SXY2, 0x3C SXYP
;;     0x40 SZ0,  0x44 SZ1,  0x48 SZ2,  0x4C SZ3
;;     0x50 RGB0, 0x54 RGB1, 0x58 RGB2, 0x5C RES1
;;     0x60 MAC0, 0x64 MAC1, 0x68 MAC2, 0x6C MAC3
;;     0x70 IRGB, 0x74 ORGB, 0x78 LZCS, 0x7C LZCR
;;   0x0080..0x00FF : 32 GTE Control Registers (CR0..CR31)
;;     0x80..0x90 RT11..RT33 (3x3 Rotation Matrix, 1.3.12 fixed-point)
;;     0x94..0x9C TRX, TRY, TRZ (32-bit signed translation)
;;     0xA0..0xB0 L11..L33 (3x3 Light Direction Matrix, 1.3.12)
;;     0xB4..0xBC RBK, GBK, BBK (Ambient Background Color, 20.12)
;;     0xC0..0xD0 LR1..LB3 (3x3 Light Color Matrix, 1.3.12)
;;     0xD4..0xDC RFC, GFC, BFC (Far Fog Color, 20.12)
;;     0xE0..0xE4 OFX, OFY (16.16 Screen Offset)
;;     0xE8 H (Projection Distance u16), 0xEC DQA, 0xF0 DQB
;;     0xF4 ZSF3, 0xF8 ZSF4, 0xFC FLAG
;;   0x0100..0x018F : SIMD128-packed 3x3 Matrix Rows for fast i32x4.dot_i16x8_s
;;     0x0100..0x011F : RT rows (2x v128: [r0_x,r0_y,r0_z,0, r1_x,r1_y,r1_z,0] & [r2_x,r2_y,r2_z,0, 0,0,0,0])
;;     0x0120..0x013F : L  rows (2x v128)
;;     0x0140..0x015F : LC rows (2x v128)
;;   0x0200..0x02FF : 64-entry fixed-point 1.3.12 sin/cos table (64 x i16 = 128B)
;;   0x1000..0x2FFF : Procedural 3D Triangle Mesh Buffer (64 triangles x 48B = 3072B)
;;                    Each triangle: 3 vertices (vx,vy,vz,pad = 8B each) + 3 normals (8B each)

(module
  (memory (export "memory") 1)

  ;; --------------------------------------------------------------------------
  ;; Helper: 64-bit FNV-1a mixer
  ;; --------------------------------------------------------------------------
  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 0x100000001b3)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Helper: Clamp i32 to [lo, hi] and record GTE FLAG bit on saturation
  ;; --------------------------------------------------------------------------
  (func $clamp_flag (param $val i32) (param $lo i32) (param $hi i32) (param $flag_bit i32) (result i32)
    (if (result i32) (i32.lt_s (local.get $val) (local.get $lo))
      (then
        (i32.store (i32.const 0xFC)
          (i32.or (i32.load (i32.const 0xFC)) (local.get $flag_bit)))
        (local.get $lo)
      )
      (else
        (if (result i32) (i32.gt_s (local.get $val) (local.get $hi))
          (then
            (i32.store (i32.const 0xFC)
              (i32.or (i32.load (i32.const 0xFC)) (local.get $flag_bit)))
            (local.get $hi)
          )
          (else
            (local.get $val)
          )
        )
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Helper: Pack a 3x3 GTE control-register matrix (starting at $src) into
  ;; 2 SIMD128 v128 slots at $dst so row 0 & row 1 sit in v128[0] (4x i16 each)
  ;; and row 2 sits in v128[1] (low 4x i16).
  ;; --------------------------------------------------------------------------
  (func $pack_mat3_simd (param $src i32) (param $dst i32)
    ;; Zero 32 bytes at $dst using bulk-memory memory.fill
    (memory.fill (local.get $dst) (i32.const 0) (i32.const 32))
    ;; Row 0: m11, m12, m13, 0
    (i32.store16 (local.get $dst)                 (i32.load16_s (local.get $src)))
    (i32.store16 (i32.add (local.get $dst) (i32.const 2))  (i32.load16_s (i32.add (local.get $src) (i32.const 2))))
    (i32.store16 (i32.add (local.get $dst) (i32.const 4))  (i32.load16_s (i32.add (local.get $src) (i32.const 4))))
    ;; Row 1: m21, m22, m23, 0
    (i32.store16 (i32.add (local.get $dst) (i32.const 8))  (i32.load16_s (i32.add (local.get $src) (i32.const 6))))
    (i32.store16 (i32.add (local.get $dst) (i32.const 10)) (i32.load16_s (i32.add (local.get $src) (i32.const 8))))
    (i32.store16 (i32.add (local.get $dst) (i32.const 12)) (i32.load16_s (i32.add (local.get $src) (i32.const 10))))
    ;; Row 2: m31, m32, m33, 0
    (i32.store16 (i32.add (local.get $dst) (i32.const 16)) (i32.load16_s (i32.add (local.get $src) (i32.const 12))))
    (i32.store16 (i32.add (local.get $dst) (i32.const 18)) (i32.load16_s (i32.add (local.get $src) (i32.const 14))))
    (i32.store16 (i32.add (local.get $dst) (i32.const 20)) (i32.load16_s (i32.add (local.get $src) (i32.const 16))))
  )

  ;; --------------------------------------------------------------------------
  ;; Core SIMD128 3x3 Fixed-Point (20.12) Matrix * Vector + Translation
  ;;   Inputs:
  ;;     $mat_simd : address of 2x v128 packed 3x3 i16 matrix
  ;;     $vx, $vy, $vz : 16-bit signed vector components
  ;;     $tx, $ty, $tz : 32-bit signed translation (already shifted << 12 or 20.12)
  ;;     $lm : 1 = clamp IR to [0, 32767], 0 = clamp IR to [-32768, 32767]
  ;;   Uses i32x4.dot_i16x8_s to compute pairs of products in parallel,
  ;;   adds translation in SIMD128, shifts >> 12, clamps IR1..3 in SIMD128,
  ;;   writes MAC1..3 & IR1..3, and returns multi-value (mac1, mac2, mac3)!
  ;; --------------------------------------------------------------------------
  (func $simd_mat3_vec3
    (param $mat_simd i32)
    (param $vx i32) (param $vy i32) (param $vz i32)
    (param $tx i32) (param $ty i32) (param $tz i32)
    (param $lm i32)
    (result i32 i32 i32)

    (local $vec v128)
    (local $dot01 v128)
    (local $dot2 v128)
    (local $sum0 i32)
    (local $sum1 i32)
    (local $sum2 i32)
    (local $mac_v v128)
    (local $ir_v v128)
    (local $min_v v128)
    (local $max_v v128)

    ;; Pack vector [vx, vy, vz, 0, vx, vy, vz, 0] into v128
    (local.set $vec (i16x8.splat (i32.const 0)))
    (local.set $vec (i16x8.replace_lane 0 (local.get $vec) (local.get $vx)))
    (local.set $vec (i16x8.replace_lane 1 (local.get $vec) (local.get $vy)))
    (local.set $vec (i16x8.replace_lane 2 (local.get $vec) (local.get $vz)))
    (local.set $vec (i16x8.replace_lane 4 (local.get $vec) (local.get $vx)))
    (local.set $vec (i16x8.replace_lane 5 (local.get $vec) (local.get $vy)))
    (local.set $vec (i16x8.replace_lane 6 (local.get $vec) (local.get $vz)))

    ;; SIMD128 pairwise 16x16->32 dot products for Row 0 & Row 1 simultaneously!
    ;; dot01 lanes = [r0x*vx + r0y*vy, r0z*vz + 0, r1x*vx + r1y*vy, r1z*vz + 0]
    (local.set $dot01
      (i32x4.dot_i16x8_s
        (v128.load (local.get $mat_simd))
        (local.get $vec)
      )
    )
    ;; Row 2 dot product: lanes [r2x*vx + r2y*vy, r2z*vz + 0, 0, 0]
    (local.set $dot2
      (i32x4.dot_i16x8_s
        (v128.load (i32.add (local.get $mat_simd) (i32.const 16)))
        (local.get $vec)
      )
    )

    ;; Horizontal pair sums for the 3 rows
    (local.set $sum0
      (i32.add (i32x4.extract_lane 0 (local.get $dot01))
               (i32x4.extract_lane 1 (local.get $dot01))))
    (local.set $sum1
      (i32.add (i32x4.extract_lane 2 (local.get $dot01))
               (i32x4.extract_lane 3 (local.get $dot01))))
    (local.set $sum2
      (i32.add (i32x4.extract_lane 0 (local.get $dot2))
               (i32x4.extract_lane 1 (local.get $dot2))))

    ;; Pack [sum0, sum1, sum2, 0] and add [tx, ty, tz, 0] in SIMD128, then arithmetic shift >> 12 (20.12 math!)
    (local.set $mac_v
      (i32x4.shr_s
        (i32x4.add
          (i32x4.replace_lane 2
            (i32x4.replace_lane 1
              (i32x4.replace_lane 0 (v128.const i32x4 0 0 0 0) (local.get $sum0))
              (local.get $sum1))
            (local.get $sum2))
          (i32x4.replace_lane 2
            (i32x4.replace_lane 1
              (i32x4.replace_lane 0 (v128.const i32x4 0 0 0 0) (local.get $tx))
              (local.get $ty))
            (local.get $tz))
        )
        (i32.const 12)
      )
    )

    ;; Store MAC1..MAC3 (0x64, 0x68, 0x6C)
    (local.set $sum0 (i32x4.extract_lane 0 (local.get $mac_v)))
    (local.set $sum1 (i32x4.extract_lane 1 (local.get $mac_v)))
    (local.set $sum2 (i32x4.extract_lane 2 (local.get $mac_v)))
    (i32.store (i32.const 0x64) (local.get $sum0))
    (i32.store (i32.const 0x68) (local.get $sum1))
    (i32.store (i32.const 0x6C) (local.get $sum2))

    ;; SIMD128 clamp IR1..IR3 to [0, 32767] if $lm else [-32768, 32767]
    (local.set $min_v
      (select
        (v128.const i32x4 0 0 0 0)
        (v128.const i32x4 -32768 -32768 -32768 -32768)
        (local.get $lm)
      )
    )
    (local.set $max_v (v128.const i32x4 32767 32767 32767 32767))
    (local.set $ir_v
      (i32x4.min_s
        (i32x4.max_s (local.get $mac_v) (local.get $min_v))
        (local.get $max_v)
      )
    )

    ;; Record saturation into FLAG if any lane changed
    (if (v128.any_true (i32x4.ne (local.get $ir_v) (local.get $mac_v)))
      (then
        (i32.store (i32.const 0xFC)
          (i32.or (i32.load (i32.const 0xFC)) (i32.const 0x01000000)))
      )
    )

    ;; Store IR1..IR3 (0x24, 0x28, 0x2C)
    (i32.store (i32.const 0x24) (i32x4.extract_lane 0 (local.get $ir_v)))
    (i32.store (i32.const 0x28) (i32x4.extract_lane 1 (local.get $ir_v)))
    (i32.store (i32.const 0x2C) (i32x4.extract_lane 2 (local.get $ir_v)))

    ;; Return multi-value (mac1, mac2, mac3)
    (local.get $sum0)
    (local.get $sum1)
    (local.get $sum2)
  )

  ;; --------------------------------------------------------------------------
  ;; GTE Command: RTPS (Perspective Transformation Single) on vertex index $vidx (0..2)
  ;;   1. Transform V[vidx] by RT + TR using SIMD128
  ;;   2. Push SZ FIFO (SZ0<-SZ1<-SZ2<-SZ3<-clamp(MAC3, 0, 0xFFFF))
  ;;   3. Perspective divide q = min(0x1FFFF, ((H << 17) / sz3 + 1) >> 1)
  ;;   4. Project SX/SY into SXY FIFO (SXY0<-SXY1<-SXY2<-packed(SX, SY))
  ;;   5. Depth cueing: MAC0 = DQB + DQA * q, IR0 = clamp(MAC0 >> 12, 0, 4096)
  ;; --------------------------------------------------------------------------
  (func $gte_rtps (param $vidx i32) (param $do_dq i32)
    (local $voff i32)
    (local $vxy i32)
    (local $vx i32)
    (local $vy i32)
    (local $vz i32)
    (local $m1 i32)
    (local $m2 i32)
    (local $m3 i32)
    (local $sz3 i32)
    (local $h i32)
    (local $q i32)
    (local $sx i32)
    (local $sy i32)
    (local $dq i32)

    ;; Clear FLAG
    (i32.store (i32.const 0xFC) (i32.const 0))

    ;; Load vertex V[vidx] (each 8 bytes at 0x00, 0x08, 0x10) using Wasm 2.0 i32.extend16_s!
    (local.set $voff (i32.shl (local.get $vidx) (i32.const 3)))
    (local.set $vxy (i32.load (local.get $voff)))
    (local.set $vx (i32.extend16_s (local.get $vxy)))
    (local.set $vy (i32.extend16_s (i32.shr_s (local.get $vxy) (i32.const 16))))
    (local.set $vz (i32.extend16_s (i32.load (i32.add (local.get $voff) (i32.const 4)))))

    ;; Rotate + Translate in SIMD128 (TRX/TRY/TRZ shifted << 12 for 20.12 math)
    (call $simd_mat3_vec3
      (i32.const 0x0100)
      (local.get $vx) (local.get $vy) (local.get $vz)
      (i32.shl (i32.load (i32.const 0x94)) (i32.const 12))
      (i32.shl (i32.load (i32.const 0x98)) (i32.const 12))
      (i32.shl (i32.load (i32.const 0x9C)) (i32.const 12))
      (i32.const 0)
    )
    (local.set $m3)
    (local.set $m2)
    (local.set $m1)

    ;; Shift SZ FIFO: SZ0 <- SZ1 <- SZ2 <- SZ3
    (i32.store (i32.const 0x40) (i32.load (i32.const 0x44)))
    (i32.store (i32.const 0x44) (i32.load (i32.const 0x48)))
    (i32.store (i32.const 0x48) (i32.load (i32.const 0x4C)))
    (local.set $sz3
      (call $clamp_flag (local.get $m3) (i32.const 0) (i32.const 65535) (i32.const 0x00040000)))
    (i32.store (i32.const 0x4C) (local.get $sz3))

    ;; Perspective division q = H / SZ3 (1.16 fixed-point, clamped to 0x1FFFF on overflow)
    (local.set $h (i32.load16_u (i32.const 0xE8)))
    (if (i32.gt_u (local.get $sz3) (i32.shr_u (local.get $h) (i32.const 1)))
      (then
        (local.set $q
          (i32.wrap_i64
            (i64.shr_u
              (i64.add
                (i64.div_u
                  (i64.shl (i64.extend_i32_u (local.get $h)) (i64.const 17))
                  (i64.extend_i32_u (local.get $sz3))
                )
                (i64.const 1)
              )
              (i64.const 1)
            )
          )
        )
        (if (i32.gt_u (local.get $q) (i32.const 0x1FFFF))
          (then (local.set $q (i32.const 0x1FFFF)))
        )
      )
      (else
        (local.set $q (i32.const 0x1FFFF))
        (i32.store (i32.const 0xFC)
          (i32.or (i32.load (i32.const 0xFC)) (i32.const 0x00020000)))
      )
    )

    ;; Project screen coordinates: SX = clamp((OFX + IR1 * q) >> 16, -1024, 1023)
    (local.set $sx
      (call $clamp_flag
        (i32.wrap_i64
          (i64.shr_s
            (i64.add
              (i64.extend_i32_s (i32.load (i32.const 0xE0)))
              (i64.mul
                (i64.extend_i32_s (i32.load (i32.const 0x24)))
                (i64.extend_i32_u (local.get $q))
              )
            )
            (i64.const 16)
          )
        )
        (i32.const -1024) (i32.const 1023) (i32.const 0x00004000)
      )
    )
    (local.set $sy
      (call $clamp_flag
        (i32.wrap_i64
          (i64.shr_s
            (i64.add
              (i64.extend_i32_s (i32.load (i32.const 0xE4)))
              (i64.mul
                (i64.extend_i32_s (i32.load (i32.const 0x28)))
                (i64.extend_i32_u (local.get $q))
              )
            )
            (i64.const 16)
          )
        )
        (i32.const -1024) (i32.const 1023) (i32.const 0x00002000)
      )
    )

    ;; Push SXY FIFO: SXY0 <- SXY1 <- SXY2 <- ((SY << 16) | (SX & 0xFFFF))
    (i32.store (i32.const 0x30) (i32.load (i32.const 0x34)))
    (i32.store (i32.const 0x34) (i32.load (i32.const 0x38)))
    (i32.store (i32.const 0x38)
      (i32.or
        (i32.and (local.get $sx) (i32.const 0xFFFF))
        (i32.shl (local.get $sy) (i32.const 16))
      )
    )

    ;; Depth cueing (when $do_dq != 0): MAC0 = DQB + DQA * q; IR0 = clamp(MAC0 >> 12, 0, 4096)
    (if (local.get $do_dq)
      (then
        (local.set $dq
          (i32.wrap_i64
            (i64.add
              (i64.extend_i32_s (i32.load (i32.const 0xF0)))
              (i64.mul
                (i64.extend_i32_s (i32.load (i32.const 0xEC)))
                (i64.extend_i32_u (local.get $q))
              )
            )
          )
        )
        (i32.store (i32.const 0x60) (local.get $dq))
        (i32.store (i32.const 0x20)
          (call $clamp_flag
            (i32.shr_s (local.get $dq) (i32.const 12))
            (i32.const 0) (i32.const 4096) (i32.const 0x00001000)
          )
        )
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; GTE Command: RTPT (Perspective Transformation Triple)
  ;; --------------------------------------------------------------------------
  (func $gte_rtpt
    (call $gte_rtps (i32.const 0) (i32.const 0))
    (call $gte_rtps (i32.const 1) (i32.const 0))
    (call $gte_rtps (i32.const 2) (i32.const 1))
  )

  ;; --------------------------------------------------------------------------
  ;; GTE Command: NCLIP (Normal Clipping / 2D Screen-Space Backface Culling)
  ;;   MAC0 = SX0*SY1 + SX1*SY2 + SX2*SY0 - SX0*SY2 - SX1*SY0 - SX2*SY1
  ;; --------------------------------------------------------------------------
  (func $gte_nclip (result i32)
    (local $p0 i32) (local $p1 i32) (local $p2 i32)
    (local $x0 i32) (local $y0 i32)
    (local $x1 i32) (local $y1 i32)
    (local $x2 i32) (local $y2 i32)
    (local $area i32)

    (local.set $p0 (i32.load (i32.const 0x30)))
    (local.set $p1 (i32.load (i32.const 0x34)))
    (local.set $p2 (i32.load (i32.const 0x38)))

    (local.set $x0 (i32.extend16_s (local.get $p0)))
    (local.set $y0 (i32.extend16_s (i32.shr_s (local.get $p0) (i32.const 16))))
    (local.set $x1 (i32.extend16_s (local.get $p1)))
    (local.set $y1 (i32.extend16_s (i32.shr_s (local.get $p1) (i32.const 16))))
    (local.set $x2 (i32.extend16_s (local.get $p2)))
    (local.set $y2 (i32.extend16_s (i32.shr_s (local.get $p2) (i32.const 16))))

    ;; (x1 - x0)*(y2 - y0) - (x2 - x0)*(y1 - y0) (algebraically identical to PS1 NCLIP!)
    (local.set $area
      (i32.sub
        (i32.mul (i32.sub (local.get $x1) (local.get $x0)) (i32.sub (local.get $y2) (local.get $y0)))
        (i32.mul (i32.sub (local.get $x2) (local.get $x0)) (i32.sub (local.get $y1) (local.get $y0)))
      )
    )
    (i32.store (i32.const 0x60) (local.get $area))
    (local.get $area)
  )

  ;; --------------------------------------------------------------------------
  ;; GTE Command: AVSZ3 (Average of 3 Z values for Ordering Table Z)
  ;; --------------------------------------------------------------------------
  (func $gte_avsz3
    (local $sum i32)
    (local $mac0 i32)
    (local.set $sum
      (i32.add
        (i32.add (i32.load (i32.const 0x44)) (i32.load (i32.const 0x48)))
        (i32.load (i32.const 0x4C))
      )
    )
    (local.set $mac0 (i32.mul (i32.load16_s (i32.const 0xF4)) (local.get $sum)))
    (i32.store (i32.const 0x60) (local.get $mac0))
    (i32.store (i32.const 0x1C)
      (call $clamp_flag
        (i32.shr_s (local.get $mac0) (i32.const 12))
        (i32.const 0) (i32.const 65535) (i32.const 0x00040000)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; GTE Command: NCDS (Normal Color Depth cue Single) via SIMD128 3-Light Matrices
  ;;   1. Light intensity:  [IR1..3] = clamp(L * Normal >> 12, 0, 32767)
  ;;   2. 3-Light color:    [IR1..3] = clamp((BK + LC * IR) >> 12, 0, 32767)
  ;;   3. Vertex RGBC * IR + Far Color depth cue interpolation via IR0 in SIMD128!
  ;;   4. Push 8-bit clamped (R, G, B, Code) into RGB0..RGB2 FIFO!
  ;; --------------------------------------------------------------------------
  (func $gte_ncds (param $vidx i32)
    (local $voff i32)
    (local $vxy i32)
    (local $nx i32) (local $ny i32) (local $nz i32)
    (local $rgbc i32)
    (local $rgb_v v128)
    (local $ir_v v128)
    (local $fc_v v128)
    (local $ir0_v v128)
    (local $mac_v v128)
    (local $final_v v128)
    (local $packed i32)

    (local.set $voff (i32.shl (local.get $vidx) (i32.const 3)))
    (local.set $vxy (i32.load (local.get $voff)))
    (local.set $nx (i32.extend16_s (local.get $vxy)))
    (local.set $ny (i32.extend16_s (i32.shr_s (local.get $vxy) (i32.const 16))))
    (local.set $nz (i32.extend16_s (i32.load (i32.add (local.get $voff) (i32.const 4)))))

    ;; Step 1: Light direction matrix L * N (lm=1 -> clamp to [0, 32767])
    (drop (drop (drop
      (call $simd_mat3_vec3
        (i32.const 0x0120)
        (local.get $nx) (local.get $ny) (local.get $nz)
        (i32.const 0) (i32.const 0) (i32.const 0)
        (i32.const 1)
      )
    )))

    ;; Step 2: 3-Light Color matrix BK + LC * [IR1, IR2, IR3] (lm=1)
    (drop (drop (drop
      (call $simd_mat3_vec3
        (i32.const 0x0140)
        (i32.load (i32.const 0x24)) (i32.load (i32.const 0x28)) (i32.load (i32.const 0x2C))
        (i32.shl (i32.load (i32.const 0xB4)) (i32.const 12))
        (i32.shl (i32.load (i32.const 0xB8)) (i32.const 12))
        (i32.shl (i32.load (i32.const 0xBC)) (i32.const 12))
        (i32.const 1)
      )
    )))

    ;; Step 3: Modulate by RGBC and Depth-Cue blend with Far Color (RFC, GFC, BFC) using SIMD128!
    (local.set $rgbc (i32.load (i32.const 0x18)))
    ;; rgb_v = [R<<4, G<<4, B<<4, 0]
    (local.set $rgb_v
      (i32x4.replace_lane 2
        (i32x4.replace_lane 1
          (i32x4.replace_lane 0 (v128.const i32x4 0 0 0 0)
            (i32.shl (i32.and (local.get $rgbc) (i32.const 0xFF)) (i32.const 4)))
          (i32.shl (i32.and (i32.shr_u (local.get $rgbc) (i32.const 8)) (i32.const 0xFF)) (i32.const 4)))
        (i32.shl (i32.and (i32.shr_u (local.get $rgbc) (i32.const 16)) (i32.const 0xFF)) (i32.const 4))
      )
    )
    ;; ir_v = [IR1, IR2, IR3, 0]
    (local.set $ir_v
      (i32x4.replace_lane 2
        (i32x4.replace_lane 1
          (i32x4.replace_lane 0 (v128.const i32x4 0 0 0 0) (i32.load (i32.const 0x24)))
          (i32.load (i32.const 0x28)))
        (i32.load (i32.const 0x2C))
      )
    )
    ;; mac_v = (rgb_v * ir_v) >> 12 (color in 4.4 / 8.4 scale)
    (local.set $mac_v (i32x4.shr_s (i32x4.mul (local.get $rgb_v) (local.get $ir_v)) (i32.const 12)))

    ;; Far color fog interpolation: final = mac + ((fc - mac) * IR0) >> 12
    (local.set $fc_v
      (i32x4.replace_lane 2
        (i32x4.replace_lane 1
          (i32x4.replace_lane 0 (v128.const i32x4 0 0 0 0) (i32.load (i32.const 0xD4)))
          (i32.load (i32.const 0xD8)))
        (i32.load (i32.const 0xDC))
      )
    )
    (local.set $ir0_v (i32x4.splat (i32.load (i32.const 0x20))))
    (local.set $mac_v
      (i32x4.add
        (local.get $mac_v)
        (i32x4.shr_s
          (i32x4.mul (i32x4.sub (local.get $fc_v) (local.get $mac_v)) (local.get $ir0_v))
          (i32.const 12)
        )
      )
    )

    ;; Store final MAC1..MAC3 & IR1..IR3
    (i32.store (i32.const 0x64) (i32x4.extract_lane 0 (local.get $mac_v)))
    (i32.store (i32.const 0x68) (i32x4.extract_lane 1 (local.get $mac_v)))
    (i32.store (i32.const 0x6C) (i32x4.extract_lane 2 (local.get $mac_v)))

    ;; Shift >> 4 and clamp RGB channels to [0, 255] in SIMD128!
    (local.set $final_v
      (i32x4.min_s
        (i32x4.max_s (i32x4.shr_s (local.get $mac_v) (i32.const 4)) (v128.const i32x4 0 0 0 0))
        (v128.const i32x4 255 255 255 255)
      )
    )
    (local.set $packed
      (i32.or
        (i32.or
          (i32x4.extract_lane 0 (local.get $final_v))
          (i32.shl (i32x4.extract_lane 1 (local.get $final_v)) (i32.const 8))
        )
        (i32.or
          (i32.shl (i32x4.extract_lane 2 (local.get $final_v)) (i32.const 16))
          (i32.and (local.get $rgbc) (i32.const 0xFF000000))
        )
      )
    )

    ;; Push RGB FIFO: RGB0 <- RGB1 <- RGB2 <- packed
    (i32.store (i32.const 0x50) (i32.load (i32.const 0x54)))
    (i32.store (i32.const 0x54) (i32.load (i32.const 0x58)))
    (i32.store (i32.const 0x58) (local.get $packed))
  )

  ;; --------------------------------------------------------------------------
  ;; GTE Command: NCDT (Normal Color Depth cue Triple)
  ;; --------------------------------------------------------------------------
  (func $gte_ncdt
    (call $gte_ncds (i32.const 0))
    (call $gte_ncds (i32.const 1))
    (call $gte_ncds (i32.const 2))
  )

  ;; --------------------------------------------------------------------------
  ;; GTE Hardware LZCS/LZCR: count leading matching sign bits
  ;; --------------------------------------------------------------------------
  (func $gte_lzcs (param $val i32) (result i32)
    (local $res i32)
    (i32.store (i32.const 0x78) (local.get $val))
    (if (i32.lt_s (local.get $val) (i32.const 0))
      (then (local.set $res (i32.clz (i32.xor (local.get $val) (i32.const -1)))))
      (else (local.set $res (i32.clz (local.get $val))))
    )
    (i32.store (i32.const 0x7C) (local.get $res))
    (local.get $res)
  )

  ;; --------------------------------------------------------------------------
  ;; Initialize 64-entry fixed-point sin table (1.3.12, amplitude 4096) via
  ;; Bhaskara/parabolic polynomial + generate deterministic 64-triangle 3D mesh
  ;; --------------------------------------------------------------------------
  (func $init_scene
    (local $i i32)
    (local $q i32)
    (local $x i32)
    (local $s i32)
    (local $rng i32)
    (local $ptr i32)
    (local $v i32)

    ;; Zero GTE register bank (0x0000..0x01FF) using bulk-memory
    (memory.fill (i32.const 0) (i32.const 0) (i32.const 512))

    ;; Build 64-entry 1.3.12 sine LUT at 0x0200 (piecewise quarter-wave parabola: sin(t) ~ 4096 * t*(2-t))
    (local.set $i (i32.const 0))
    (loop $sin_loop
      (local.set $q (i32.and (local.get $i) (i32.const 31)))
      (if (i32.gt_s (local.get $q) (i32.const 16))
        (then (local.set $q (i32.sub (i32.const 32) (local.get $q))))
      )
      ;; s = q * (32 - q) * 16 (at q=16: 16*16*16 = 4096!)
      (local.set $s (i32.shl (i32.mul (local.get $q) (i32.sub (i32.const 32) (local.get $q))) (i32.const 4)))
      (if (i32.ge_s (local.get $i) (i32.const 32))
        (then (local.set $s (i32.sub (i32.const 0) (local.get $s))))
      )
      (i32.store16 (i32.add (i32.const 0x0200) (i32.shl (local.get $i) (i32.const 1))) (local.get $s))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $sin_loop (i32.lt_s (local.get $i) (i32.const 64)))
    )

    ;; Configure static GTE Control Registers:
    ;; Translation TRX=0, TRY=-40, TRZ=1200
    (i32.store (i32.const 0x94) (i32.const 0))
    (i32.store (i32.const 0x98) (i32.const -40))
    (i32.store (i32.const 0x9C) (i32.const 1200))

    ;; 3-Light Direction Matrix L (3 directional lights in 1.3.12 fixed-point)
    ;; L1 = ( 2896,  2896,     0), L2 = (-2364,  2364,  2364), L3 = ( 1024, -3072,  2500)
    (i32.store16 (i32.const 0xA0) (i32.const 2896))
    (i32.store16 (i32.const 0xA2) (i32.const 2896))
    (i32.store16 (i32.const 0xA4) (i32.const 0))
    (i32.store16 (i32.const 0xA6) (i32.const -2364))
    (i32.store16 (i32.const 0xA8) (i32.const 2364))
    (i32.store16 (i32.const 0xAA) (i32.const 2364))
    (i32.store16 (i32.const 0xAC) (i32.const 1024))
    (i32.store16 (i32.const 0xAE) (i32.const -3072))
    (i32.store16 (i32.const 0xB0) (i32.const 2500))
    (call $pack_mat3_simd (i32.const 0xA0) (i32.const 0x0120))

    ;; Ambient Background Color BK (warm dark blue-gray in 20.12 -> 0x300, 0x380, 0x480)
    (i32.store (i32.const 0xB4) (i32.const 768))
    (i32.store (i32.const 0xB8) (i32.const 896))
    (i32.store (i32.const 0xBC) (i32.const 1152))

    ;; 3-Light Color Matrix LC (Warm Sun, Cool Rim, Emerald Bounce in 1.3.12)
    (i32.store16 (i32.const 0xC0) (i32.const 3800)) ;; LR1
    (i32.store16 (i32.const 0xC2) (i32.const 1200)) ;; LR2
    (i32.store16 (i32.const 0xC4) (i32.const 600))  ;; LR3
    (i32.store16 (i32.const 0xC6) (i32.const 3200)) ;; LG1
    (i32.store16 (i32.const 0xC8) (i32.const 2200)) ;; LG2
    (i32.store16 (i32.const 0xCA) (i32.const 3400)) ;; LG3
    (i32.store16 (i32.const 0xCC) (i32.const 2000)) ;; LB1
    (i32.store16 (i32.const 0xCE) (i32.const 3900)) ;; LB2
    (i32.store16 (i32.const 0xD0) (i32.const 1400)) ;; LB3
    (call $pack_mat3_simd (i32.const 0xC0) (i32.const 0x0140))

    ;; Far Fog Color (RFC, GFC, BFC in 12-bit scale)
    (i32.store (i32.const 0xD4) (i32.const 1024))
    (i32.store (i32.const 0xD8) (i32.const 1280))
    (i32.store (i32.const 0xDC) (i32.const 1792))

    ;; Screen Offset OFX=160<<16, OFY=120<<16 (320x240 PS1 framebuffer), H=320
    (i32.store (i32.const 0xE0) (i32.const 0x00A00000))
    (i32.store (i32.const 0xE4) (i32.const 0x00780000))
    (i32.store (i32.const 0xE8) (i32.const 320))
    ;; Depth cue DQA = -600, DQB = 18000000 (IR0 smoothly spans ~25%..65% fog across Z), ZSF3 = 0x0555, ZSF4 = 0x0400
    (i32.store (i32.const 0xEC) (i32.const -600))
    (i32.store (i32.const 0xF0) (i32.const 18000000))
    (i32.store (i32.const 0xF4) (i32.const 0x0555))
    (i32.store (i32.const 0xF8) (i32.const 0x0400))

    ;; Procedurally synthesize 64 3D triangles (vertices + normals) at 0x1000
    (local.set $rng (i32.const 0x51C0FFEE))
    (local.set $ptr (i32.const 0x1000))
    (local.set $i (i32.const 0))
    (loop $tri_gen
      ;; 3 vertices (8 bytes each: VXY, VZ) in [-256, 255]
      (local.set $v (i32.const 0))
      (loop $v_gen
        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))
        ;; vx in [-256, 255], vy in [-256, 255], vz in [-256, 255]
        (i32.store16 (local.get $ptr)
          (i32.sub (i32.and (local.get $rng) (i32.const 511)) (i32.const 256)))
        (i32.store16 (i32.add (local.get $ptr) (i32.const 2))
          (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 9)) (i32.const 511)) (i32.const 256)))
        (i32.store (i32.add (local.get $ptr) (i32.const 4))
          (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 18)) (i32.const 511)) (i32.const 256)))
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
        (local.set $v (i32.add (local.get $v) (i32.const 1)))
        (br_if $v_gen (i32.lt_s (local.get $v) (i32.const 3)))
      )
      ;; 3 vertex normals (8 bytes each: NXY, NZ) in 1.3.12 scale [-3072, 3071]
      (local.set $v (i32.const 0))
      (loop $n_gen
        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))
        (i32.store16 (local.get $ptr)
          (i32.shl (i32.sub (i32.and (local.get $rng) (i32.const 255)) (i32.const 128)) (i32.const 4)))
        (i32.store16 (i32.add (local.get $ptr) (i32.const 2))
          (i32.shl (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 255)) (i32.const 128)) (i32.const 4)))
        (i32.store (i32.add (local.get $ptr) (i32.const 4))
          (i32.shl (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 255)) (i32.const 128)) (i32.const 4)))
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
        (local.set $v (i32.add (local.get $v) (i32.const 1)))
        (br_if $n_gen (i32.lt_s (local.get $v) (i32.const 3)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $tri_gen (i32.lt_s (local.get $i) (i32.const 64)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Update Rotation Matrix RT from Euler angles (yaw=$a, pitch=$b) in 1.3.12
  ;; --------------------------------------------------------------------------
  (func $set_rotation (param $a i32) (param $b i32)
    (local $sa i32) (local $ca i32)
    (local $sb i32) (local $cb i32)
    (local.set $sa (i32.load16_s (i32.add (i32.const 0x0200) (i32.shl (i32.and (local.get $a) (i32.const 63)) (i32.const 1)))))
    (local.set $ca (i32.load16_s (i32.add (i32.const 0x0200) (i32.shl (i32.and (i32.add (local.get $a) (i32.const 16)) (i32.const 63)) (i32.const 1)))))
    (local.set $sb (i32.load16_s (i32.add (i32.const 0x0200) (i32.shl (i32.and (local.get $b) (i32.const 63)) (i32.const 1)))))
    (local.set $cb (i32.load16_s (i32.add (i32.const 0x0200) (i32.shl (i32.and (i32.add (local.get $b) (i32.const 16)) (i32.const 63)) (i32.const 1)))))

    ;; R = Ry(a) * Rx(b):
    ;;   [ ca,  sa*sb>>12, sa*cb>>12 ]
    ;;   [  0,  cb,        -sb       ]
    ;;   [-sa,  ca*sb>>12, ca*cb>>12 ]
    (i32.store16 (i32.const 0x80) (local.get $ca))
    (i32.store16 (i32.const 0x82) (i32.shr_s (i32.mul (local.get $sa) (local.get $sb)) (i32.const 12)))
    (i32.store16 (i32.const 0x84) (i32.shr_s (i32.mul (local.get $sa) (local.get $cb)) (i32.const 12)))
    (i32.store16 (i32.const 0x86) (i32.const 0))
    (i32.store16 (i32.const 0x88) (local.get $cb))
    (i32.store16 (i32.const 0x8A) (i32.sub (i32.const 0) (local.get $sb)))
    (i32.store16 (i32.const 0x8C) (i32.sub (i32.const 0) (local.get $sa)))
    (i32.store16 (i32.const 0x8E) (i32.shr_s (i32.mul (local.get $ca) (local.get $sb)) (i32.const 12)))
    (i32.store16 (i32.const 0x90) (i32.shr_s (i32.mul (local.get $ca) (local.get $cb)) (i32.const 12)))

    (call $pack_mat3_simd (i32.const 0x80) (i32.const 0x0100))
  )

  ;; --------------------------------------------------------------------------
  ;; Exported Benchmark:
  ;;   Runs 128 animated camera/object frames x 64 3D triangles (= 8,192 triangles,
  ;;   24,576 vertices) through PS1 GTE RTPT -> NCLIP -> AVSZ3 -> NCDT -> LZCS!
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $hash i64)
    (local $frame i32)
    (local $tri i32)
    (local $tptr i32)
    (local $area i32)
    (local $visible i32)

    (call $init_scene)
    (local.set $hash (i64.const 0xcbf29ce484222325))
    (local.set $visible (i32.const 0))
    (local.set $frame (i32.const 0))

    (loop $frame_loop
      ;; Update rotation matrix & subtle Z bob per frame
      (call $set_rotation (local.get $frame) (i32.shr_u (local.get $frame) (i32.const 1)))
      (i32.store (i32.const 0x9C)
        (i32.add (i32.const 1024) (i32.shl (i32.and (local.get $frame) (i32.const 31)) (i32.const 4))))

      (local.set $tri (i32.const 0))
      (local.set $tptr (i32.const 0x1000))
      (loop $tri_loop
        ;; Bulk-copy 3 vertices (24 bytes) into GTE V0..V2 data registers (0x00..0x17)
        (memory.copy (i32.const 0x00) (local.get $tptr) (i32.const 24))
        ;; Set base polygon RGBC (Gouraud shaded triangle code 0x30)
        (i32.store (i32.const 0x18)
          (i32.or
            (i32.const 0x30000000)
            (i32.or
              (i32.and (i32.add (i32.mul (local.get $tri) (i32.const 17)) (i32.const 64)) (i32.const 0xFF))
              (i32.or
                (i32.shl (i32.and (i32.add (i32.mul (local.get $tri) (i32.const 29)) (i32.const 80)) (i32.const 0xFF)) (i32.const 8))
                (i32.shl (i32.and (i32.add (i32.mul (local.get $tri) (i32.const 43)) (i32.const 96)) (i32.const 0xFF)) (i32.const 16))
              )
            )
          )
        )

        ;; 1. RTPT: Perspective transform 3 vertices
        (call $gte_rtpt)

        ;; 2. NCLIP: Backface culling cross-product
        (local.set $area (call $gte_nclip))
        (local.set $hash (call $mix64 (local.get $hash) (i64.extend_i32_u (local.get $area))))

        (if (i32.gt_s (local.get $area) (i32.const 0))
          (then
            (local.set $visible (i32.add (local.get $visible) (i32.const 1)))
            ;; 3. AVSZ3: Compute Ordering Table Z
            (call $gte_avsz3)

            ;; 4. Copy 3 normals (24 bytes at tptr+24) into V0..V2 and run NCDT (3-light color + fog)!
            (memory.copy (i32.const 0x00) (i32.add (local.get $tptr) (i32.const 24)) (i32.const 24))
            (call $gte_ncdt)

            ;; 5. Fold projected SXY0..2, OTZ, shaded RGB0..2, LZCS(MAC0), and FLAG into checksum
            (local.set $hash (call $mix64 (local.get $hash) (i64.load (i32.const 0x30))))
            (local.set $hash (call $mix64 (local.get $hash) (i64.load (i32.const 0x38))))
            (local.set $hash (call $mix64 (local.get $hash) (i64.extend_i32_u (i32.load (i32.const 0x1C)))))
            (local.set $hash (call $mix64 (local.get $hash) (i64.load (i32.const 0x50))))
            (local.set $hash (call $mix64 (local.get $hash) (i64.extend_i32_u (i32.load (i32.const 0x58)))))
            (local.set $hash (call $mix64 (local.get $hash) (i64.extend_i32_u (call $gte_lzcs (local.get $area)))))
            (local.set $hash (call $mix64 (local.get $hash) (i64.extend_i32_u (i32.load (i32.const 0xFC)))))
          )
        )

        (local.set $tptr (i32.add (local.get $tptr) (i32.const 48)))
        (local.set $tri (i32.add (local.get $tri) (i32.const 1)))
        (br_if $tri_loop (i32.lt_s (local.get $tri) (i32.const 64)))
      )

      (local.set $frame (i32.add (local.get $frame) (i32.const 1)))
      (br_if $frame_loop (i32.lt_s (local.get $frame) (i32.const 128)))
    )

    (call $mix64 (local.get $hash) (i64.extend_i32_u (local.get $visible)))
  )
)
