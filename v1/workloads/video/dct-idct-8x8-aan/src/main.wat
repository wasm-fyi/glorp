;; Arai-Agui-Nakajima (AAN) Scaled 8x8 Forward DCT-II & Inverse DCT (Wasm 1.0 MVP)
;; Separable row/column 13-multiply fixed-point butterfly with JPEG luminance
;; quantization, zigzag scan, dequantization, and reconstruction distortion check.
(module
  (memory (export "memory") 1)

  ;; 0x0000: FWD_Q (64 x i32 LE) = round(262144 / (8 * s[u] * s[v] * Q_eff[u,v]))
  (data (i32.const 0)
    "\00\10\00\00\61\0f\00\00\98\13\00\00\9b\0d\00\00\ab\0a\00\00\25\08\00\00\19\09\00\00\f7\0e\00\00"
    "\61\0f\00\00\17\0b\00\00\17\0a\00\00\d9\07\00\00\19\07\00\00\0d\04\00\00\af\05\00\00\f2\0b\00\00"
    "\ff\0d\00\00\17\0a\00\00\5f\09\00\00\f1\06\00\00\e6\04\00\00\4d\04\00\00\2c\05\00\00\ae\0c\00\00"
    "\8d\0f\00\00\b8\08\00\00\93\07\00\00\2c\06\00\00\30\04\00\00\26\03\00\00\07\05\00\00\ba\0c\00\00"
    "\39\0e\00\00\64\08\00\00\28\05\00\00\e3\03\00\00\c4\03\00\00\f6\02\00\00\8c\04\00\00\e5\0b\00\00"
    "\93\0d\00\00\86\06\00\00\74\04\00\00\54\04\00\00\f9\03\00\00\fd\03\00\00\48\05\00\00\d6\0c\00\00"
    "\76\09\00\00\54\05\00\00\a4\04\00\00\92\04\00\00\8c\04\00\00\ef\04\00\00\49\07\00\00\cf\10\00\00"
    "\e3\0c\00\00\45\07\00\00\66\07\00\00\0d\08\00\00\49\08\00\00\cf\0b\00\00\7c\10\00\00\a2\21\00\00"
  )

  ;; 0x0100: INV_Q (64 x i32 LE) = round(4 * Q_eff[u,v] * s[u] * s[v])
  (data (i32.const 256)
    "\20\00\00\00\21\00\00\00\1a\00\00\00\26\00\00\00\30\00\00\00\3f\00\00\00\38\00\00\00\22\00\00\00"
    "\21\00\00\00\2e\00\00\00\33\00\00\00\41\00\00\00\48\00\00\00\7e\00\00\00\5a\00\00\00\2b\00\00\00"
    "\25\00\00\00\33\00\00\00\37\00\00\00\4a\00\00\00\69\00\00\00\77\00\00\00\63\00\00\00\28\00\00\00"
    "\21\00\00\00\3b\00\00\00\44\00\00\00\53\00\00\00\7a\00\00\00\a3\00\00\00\66\00\00\00\28\00\00\00"
    "\24\00\00\00\3d\00\00\00\63\00\00\00\84\00\00\00\88\00\00\00\ad\00\00\00\71\00\00\00\2b\00\00\00"
    "\26\00\00\00\4e\00\00\00\73\00\00\00\76\00\00\00\81\00\00\00\80\00\00\00\61\00\00\00\28\00\00\00"
    "\36\00\00\00\60\00\00\00\6e\00\00\00\70\00\00\00\71\00\00\00\68\00\00\00\46\00\00\00\1e\00\00\00"
    "\28\00\00\00\46\00\00\00\45\00\00\00\40\00\00\00\3e\00\00\00\2b\00\00\00\1f\00\00\00\0f\00\00\00"
  )

  ;; 0x0200: ZIGZAG (64 x u8) JPEG natural-to-zigzag coefficient order
  (data (i32.const 512)
    "\00\01\08\10\09\02\03\0a\11\18\20\19\12\0b\04\05"
    "\0c\13\1a\21\28\30\29\22\1b\14\0d\06\07\0e\15\1c"
    "\23\2a\31\38\39\32\2b\24\1d\16\0f\17\1e\25\2c\33"
    "\3a\3b\34\2d\26\1f\27\2e\35\3c\3d\36\2f\37\3e\3f"
  )

  ;; Memory map for scratch block buffers:
  ;;   0x0400 (1024): ORIG_BLK  (64 x i32)
  ;;   0x0500 (1280): WORK_BLK  (64 x i32)
  ;;   0x0600 (1536): QUANT_BLK (64 x i32)

  ;; 64-bit FNV-1a mixer for one i32 word (4 bytes LE)
  (func $fnv_mix32 (param $h i64) (param $v i32) (result i64)
    (local $u i64)
    (local.set $u (i64.extend_i32_u (local.get $v)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.and (local.get $u) (i64.const 255))) (i64.const 1099511628211)))
    (local.set $u (i64.shr_u (local.get $u) (i64.const 8)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.and (local.get $u) (i64.const 255))) (i64.const 1099511628211)))
    (local.set $u (i64.shr_u (local.get $u) (i64.const 8)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.and (local.get $u) (i64.const 255))) (i64.const 1099511628211)))
    (local.set $u (i64.shr_u (local.get $u) (i64.const 8)))
    (i64.mul (i64.xor (local.get $h) (i64.and (local.get $u) (i64.const 255))) (i64.const 1099511628211))
  )

  ;; In-place 8-point 1D AAN Forward DCT-II (Q8 fixed-point constants)
  ;; Constants: c6=98, c2-c6=139, c4=181, c2+c6=334
  (func $fdct_1d (param $p0 i32) (param $stride i32)
    (local $p1 i32) (local $p2 i32) (local $p3 i32)
    (local $p4 i32) (local $p5 i32) (local $p6 i32) (local $p7 i32)
    (local $d0 i32) (local $d1 i32) (local $d2 i32) (local $d3 i32)
    (local $d4 i32) (local $d5 i32) (local $d6 i32) (local $d7 i32)
    (local $t0 i32) (local $t1 i32) (local $t2 i32) (local $t3 i32)
    (local $t4 i32) (local $t5 i32) (local $t6 i32) (local $t7 i32)
    (local $t10 i32) (local $t11 i32) (local $t12 i32) (local $t13 i32)
    (local $z1 i32) (local $z2 i32) (local $z3 i32) (local $z4 i32) (local $z5 i32)
    (local $z11 i32) (local $z13 i32)

    ;; Compute element addresses
    (local.set $p1 (i32.add (local.get $p0) (local.get $stride)))
    (local.set $p2 (i32.add (local.get $p1) (local.get $stride)))
    (local.set $p3 (i32.add (local.get $p2) (local.get $stride)))
    (local.set $p4 (i32.add (local.get $p3) (local.get $stride)))
    (local.set $p5 (i32.add (local.get $p4) (local.get $stride)))
    (local.set $p6 (i32.add (local.get $p5) (local.get $stride)))
    (local.set $p7 (i32.add (local.get $p6) (local.get $stride)))

    ;; Load 8 samples
    (local.set $d0 (i32.load (local.get $p0)))
    (local.set $d1 (i32.load (local.get $p1)))
    (local.set $d2 (i32.load (local.get $p2)))
    (local.set $d3 (i32.load (local.get $p3)))
    (local.set $d4 (i32.load (local.get $p4)))
    (local.set $d5 (i32.load (local.get $p5)))
    (local.set $d6 (i32.load (local.get $p6)))
    (local.set $d7 (i32.load (local.get $p7)))

    ;; Stage 1: symmetric/antisymmetric butterfly
    (local.set $t0 (i32.add (local.get $d0) (local.get $d7)))
    (local.set $t7 (i32.sub (local.get $d0) (local.get $d7)))
    (local.set $t1 (i32.add (local.get $d1) (local.get $d6)))
    (local.set $t6 (i32.sub (local.get $d1) (local.get $d6)))
    (local.set $t2 (i32.add (local.get $d2) (local.get $d5)))
    (local.set $t5 (i32.sub (local.get $d2) (local.get $d5)))
    (local.set $t3 (i32.add (local.get $d3) (local.get $d4)))
    (local.set $t4 (i32.sub (local.get $d3) (local.get $d4)))

    ;; Even part -> out0, out2, out4, out6
    (local.set $t10 (i32.add (local.get $t0) (local.get $t3)))
    (local.set $t13 (i32.sub (local.get $t0) (local.get $t3)))
    (local.set $t11 (i32.add (local.get $t1) (local.get $t2)))
    (local.set $t12 (i32.sub (local.get $t1) (local.get $t2)))

    (i32.store (local.get $p0) (i32.add (local.get $t10) (local.get $t11)))
    (i32.store (local.get $p4) (i32.sub (local.get $t10) (local.get $t11)))

    ;; z1 = ((t12 + t13) * 181 + 128) >> 8
    (local.set $z1
      (i32.shr_s
        (i32.add (i32.mul (i32.add (local.get $t12) (local.get $t13)) (i32.const 181)) (i32.const 128))
        (i32.const 8)))
    (i32.store (local.get $p2) (i32.add (local.get $t13) (local.get $z1)))
    (i32.store (local.get $p6) (i32.sub (local.get $t13) (local.get $z1)))

    ;; Odd part -> out1, out3, out5, out7
    (local.set $t10 (i32.add (local.get $t4) (local.get $t5)))
    (local.set $t11 (i32.add (local.get $t5) (local.get $t6)))
    (local.set $t12 (i32.add (local.get $t6) (local.get $t7)))

    ;; z5 = ((t10 - t12) * 98 + 128) >> 8
    (local.set $z5
      (i32.shr_s
        (i32.add (i32.mul (i32.sub (local.get $t10) (local.get $t12)) (i32.const 98)) (i32.const 128))
        (i32.const 8)))
    ;; z2 = ((t10 * 139 + 128) >> 8) + z5
    (local.set $z2
      (i32.add
        (i32.shr_s (i32.add (i32.mul (local.get $t10) (i32.const 139)) (i32.const 128)) (i32.const 8))
        (local.get $z5)))
    ;; z4 = ((t12 * 334 + 128) >> 8) + z5
    (local.set $z4
      (i32.add
        (i32.shr_s (i32.add (i32.mul (local.get $t12) (i32.const 334)) (i32.const 128)) (i32.const 8))
        (local.get $z5)))
    ;; z3 = (t11 * 181 + 128) >> 8
    (local.set $z3
      (i32.shr_s (i32.add (i32.mul (local.get $t11) (i32.const 181)) (i32.const 128)) (i32.const 8)))

    (local.set $z11 (i32.add (local.get $t7) (local.get $z3)))
    (local.set $z13 (i32.sub (local.get $t7) (local.get $z3)))

    (i32.store (local.get $p5) (i32.add (local.get $z13) (local.get $z2)))
    (i32.store (local.get $p3) (i32.sub (local.get $z13) (local.get $z2)))
    (i32.store (local.get $p1) (i32.add (local.get $z11) (local.get $z4)))
    (i32.store (local.get $p7) (i32.sub (local.get $z11) (local.get $z4)))
  )

  ;; In-place 8-point 1D AAN Inverse DCT (Q8 fixed-point constants)
  ;; Constants: 1.08239->277, 1.41421->362, 1.84776->473, -2.61313->-669
  (func $idct_1d (param $p0 i32) (param $stride i32)
    (local $p1 i32) (local $p2 i32) (local $p3 i32)
    (local $p4 i32) (local $p5 i32) (local $p6 i32) (local $p7 i32)
    (local $d0 i32) (local $d1 i32) (local $d2 i32) (local $d3 i32)
    (local $d4 i32) (local $d5 i32) (local $d6 i32) (local $d7 i32)
    (local $t0 i32) (local $t1 i32) (local $t2 i32) (local $t3 i32)
    (local $t4 i32) (local $t5 i32) (local $t6 i32) (local $t7 i32)
    (local $t10 i32) (local $t11 i32) (local $t12 i32) (local $t13 i32)
    (local $z5 i32) (local $z10 i32) (local $z11 i32) (local $z12 i32) (local $z13 i32)

    (local.set $p1 (i32.add (local.get $p0) (local.get $stride)))
    (local.set $p2 (i32.add (local.get $p1) (local.get $stride)))
    (local.set $p3 (i32.add (local.get $p2) (local.get $stride)))
    (local.set $p4 (i32.add (local.get $p3) (local.get $stride)))
    (local.set $p5 (i32.add (local.get $p4) (local.get $stride)))
    (local.set $p6 (i32.add (local.get $p5) (local.get $stride)))
    (local.set $p7 (i32.add (local.get $p6) (local.get $stride)))

    (local.set $d0 (i32.load (local.get $p0)))
    (local.set $d1 (i32.load (local.get $p1)))
    (local.set $d2 (i32.load (local.get $p2)))
    (local.set $d3 (i32.load (local.get $p3)))
    (local.set $d4 (i32.load (local.get $p4)))
    (local.set $d5 (i32.load (local.get $p5)))
    (local.set $d6 (i32.load (local.get $p6)))
    (local.set $d7 (i32.load (local.get $p7)))

    ;; Even part (d0, d2, d4, d6)
    (local.set $t10 (i32.add (local.get $d0) (local.get $d4)))
    (local.set $t11 (i32.sub (local.get $d0) (local.get $d4)))
    (local.set $t13 (i32.add (local.get $d2) (local.get $d6)))
    (local.set $t12
      (i32.sub
        (i32.shr_s (i32.add (i32.mul (i32.sub (local.get $d2) (local.get $d6)) (i32.const 362)) (i32.const 128)) (i32.const 8))
        (local.get $t13)))

    (local.set $t0 (i32.add (local.get $t10) (local.get $t13)))
    (local.set $t3 (i32.sub (local.get $t10) (local.get $t13)))
    (local.set $t1 (i32.add (local.get $t11) (local.get $t12)))
    (local.set $t2 (i32.sub (local.get $t11) (local.get $t12)))

    ;; Odd part (d1, d3, d5, d7)
    (local.set $z13 (i32.add (local.get $d5) (local.get $d3)))
    (local.set $z10 (i32.sub (local.get $d5) (local.get $d3)))
    (local.set $z11 (i32.add (local.get $d1) (local.get $d7)))
    (local.set $z12 (i32.sub (local.get $d1) (local.get $d7)))

    (local.set $t7 (i32.add (local.get $z11) (local.get $z13)))
    (local.set $t11
      (i32.shr_s (i32.add (i32.mul (i32.sub (local.get $z11) (local.get $z13)) (i32.const 362)) (i32.const 128)) (i32.const 8)))
    (local.set $z5
      (i32.shr_s (i32.add (i32.mul (i32.add (local.get $z10) (local.get $z12)) (i32.const 473)) (i32.const 128)) (i32.const 8)))
    (local.set $t10
      (i32.sub
        (i32.shr_s (i32.add (i32.mul (local.get $z12) (i32.const 277)) (i32.const 128)) (i32.const 8))
        (local.get $z5)))
    (local.set $t12
      (i32.add
        (i32.shr_s (i32.add (i32.mul (local.get $z10) (i32.const -669)) (i32.const 128)) (i32.const 8))
        (local.get $z5)))

    (local.set $t6 (i32.sub (local.get $t12) (local.get $t7)))
    (local.set $t5 (i32.sub (local.get $t11) (local.get $t6)))
    (local.set $t4 (i32.add (local.get $t10) (local.get $t5)))

    ;; Final output butterfly
    (i32.store (local.get $p0) (i32.add (local.get $t0) (local.get $t7)))
    (i32.store (local.get $p7) (i32.sub (local.get $t0) (local.get $t7)))
    (i32.store (local.get $p1) (i32.add (local.get $t1) (local.get $t6)))
    (i32.store (local.get $p6) (i32.sub (local.get $t1) (local.get $t6)))
    (i32.store (local.get $p2) (i32.add (local.get $t2) (local.get $t5)))
    (i32.store (local.get $p5) (i32.sub (local.get $t2) (local.get $t5)))
    (i32.store (local.get $p3) (i32.sub (local.get $t3) (local.get $t4)))
    (i32.store (local.get $p4) (i32.add (local.get $t3) (local.get $t4)))
  )

  ;; Separable 2D 8x8 Forward DCT (8 rows then 8 columns)
  (func $fdct_2d (param $base i32)
    (local $i i32)
    ;; Rows: base + i*32, stride = 4
    (local.set $i (i32.const 0))
    (loop $rows
      (call $fdct_1d
        (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 5)))
        (i32.const 4))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $rows (i32.lt_u (local.get $i) (i32.const 8)))
    )
    ;; Columns: base + i*4, stride = 32
    (local.set $i (i32.const 0))
    (loop $cols
      (call $fdct_1d
        (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 2)))
        (i32.const 32))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $cols (i32.lt_u (local.get $i) (i32.const 8)))
    )
  )

  ;; Separable 2D 8x8 Inverse DCT (8 columns then 8 rows)
  (func $idct_2d (param $base i32)
    (local $i i32)
    ;; Columns: base + i*4, stride = 32
    (local.set $i (i32.const 0))
    (loop $cols
      (call $idct_1d
        (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 2)))
        (i32.const 32))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $cols (i32.lt_u (local.get $i) (i32.const 8)))
    )
    ;; Rows: base + i*32, stride = 4
    (local.set $i (i32.const 0))
    (loop $rows
      (call $idct_1d
        (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 5)))
        (i32.const 4))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $rows (i32.lt_u (local.get $i) (i32.const 8)))
    )
  )

  ;; Generate realistic 8x8 video macroblock into ORIG_BLK (1024) and
  ;; level-shifted [-128, 127] into WORK_BLK (1280). Returns updated PRNG seed.
  (func $gen_macroblock (param $blk i32) (param $seed i32) (result i32)
    (local $r i32) (local $c i32) (local $idx i32) (local $mode i32)
    (local $pix i32) (local $off i32) (local $dc i32) (local $gx i32) (local $gy i32)
    (local.set $mode (i32.and (local.get $blk) (i32.const 3)))
    (local.set $dc (i32.add (i32.const 40) (i32.and (i32.mul (local.get $blk) (i32.const 19)) (i32.const 127))))
    (local.set $gx (i32.sub (i32.and (local.get $blk) (i32.const 15)) (i32.const 7)))
    (local.set $gy (i32.sub (i32.and (i32.shr_u (local.get $blk) (i32.const 2)) (i32.const 15)) (i32.const 7)))

    (local.set $r (i32.const 0))
    (loop $row_loop
      (local.set $c (i32.const 0))
      (loop $col_loop
        ;; Advance xorshift32
        (local.set $seed (i32.xor (local.get $seed) (i32.shl (local.get $seed) (i32.const 13))))
        (local.set $seed (i32.xor (local.get $seed) (i32.shr_u (local.get $seed) (i32.const 17))))
        (local.set $seed (i32.xor (local.get $seed) (i32.shl (local.get $seed) (i32.const 5))))

        (if (i32.eq (local.get $mode) (i32.const 0))
          (then
            ;; Smooth luma gradient + mild sensor noise
            (local.set $pix
              (i32.add
                (local.get $dc)
                (i32.add
                  (i32.mul (local.get $r) (local.get $gy))
                  (i32.add
                    (i32.mul (local.get $c) (local.get $gx))
                    (i32.sub (i32.and (local.get $seed) (i32.const 7)) (i32.const 3))))))
          )
          (else
            (if (i32.eq (local.get $mode) (i32.const 1))
              (then
                ;; Diagonal step edge macroblock
                (if (i32.lt_s (i32.add (local.get $r) (local.get $c)) (i32.const 7))
                  (then (local.set $pix (i32.add (i32.const 48) (i32.and (local.get $seed) (i32.const 15)))))
                  (else (local.set $pix (i32.add (i32.const 192) (i32.and (local.get $seed) (i32.const 15)))))
                )
              )
              (else
                (if (i32.eq (local.get $mode) (i32.const 2))
                  (then
                    ;; High-frequency stripe / checkerboard detail block
                    (local.set $pix
                      (i32.add
                        (local.get $dc)
                        (i32.sub
                          (i32.mul (i32.and (i32.xor (local.get $r) (local.get $c)) (i32.const 1)) (i32.const 64))
                          (i32.const 32))))
                  )
                  (else
                    ;; Motion-compensated textured block
                    (local.set $pix
                      (i32.add
                        (i32.const 96)
                        (i32.add
                          (i32.mul (i32.and (i32.add (local.get $r) (local.get $c)) (i32.const 3)) (i32.const 16))
                          (i32.and (local.get $seed) (i32.const 31)))))
                  )
                )
              )
            )
          )
        )

        ;; Clamp pixel to [0, 255]
        (if (i32.lt_s (local.get $pix) (i32.const 0))
          (then (local.set $pix (i32.const 0))))
        (if (i32.gt_s (local.get $pix) (i32.const 255))
          (then (local.set $pix (i32.const 255))))

        (local.set $idx (i32.add (i32.shl (local.get $r) (i32.const 3)) (local.get $c)))
        (local.set $off (i32.shl (local.get $idx) (i32.const 2)))
        (i32.store (i32.add (i32.const 1024) (local.get $off)) (local.get $pix))
        (i32.store (i32.add (i32.const 1280) (local.get $off)) (i32.sub (local.get $pix) (i32.const 128)))

        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (br_if $col_loop (i32.lt_u (local.get $c) (i32.const 8)))
      )
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (br_if $row_loop (i32.lt_u (local.get $r) (i32.const 8)))
    )
    (local.get $seed)
  )

  ;; Exported benchmark: processes 4096 8x8 macroblocks (512x512 frame equivalent)
  ;; through 2D AAN FDCT -> JPEG quantization -> zigzag scan -> dequantization -> 2D AAN IDCT.
  (func (export "benchmark") (result i64)
    (local $blk i32)
    (local $seed i32)
    (local $i i32)
    (local $off i32)
    (local $val i32)
    (local $abs_val i32)
    (local $q i32)
    (local $zz_idx i32)
    (local $rec i32)
    (local $diff i32)
    (local $nnz i32)
    (local $eob i32)
    (local $total_sad i64)
    (local $total_nnz i64)
    (local $hash i64)

    (local.set $seed (i32.const 0x9e3779b9))
    (local.set $hash (i64.const 14695981039346656037))
    (local.set $total_sad (i64.const 0))
    (local.set $total_nnz (i64.const 0))
    (local.set $blk (i32.const 0))

    (loop $blk_loop
      ;; 1. Generate 8x8 macroblock into ORIG_BLK (1024) & level-shifted WORK_BLK (1280)
      (local.set $seed (call $gen_macroblock (local.get $blk) (local.get $seed)))

      ;; 2. Forward 2D AAN DCT-II on WORK_BLK (1280)
      (call $fdct_2d (i32.const 1280))

      ;; 3. Forward JPEG quantization (Q18) -> QUANT_BLK (1536) & dequant+prescale -> WORK_BLK (1280)
      (local.set $i (i32.const 0))
      (loop $quant_loop
        (local.set $off (i32.shl (local.get $i) (i32.const 2)))
        (local.set $val (i32.load (i32.add (i32.const 1280) (local.get $off))))
        (if (i32.lt_s (local.get $val) (i32.const 0))
          (then
            (local.set $abs_val (i32.sub (i32.const 0) (local.get $val)))
            (local.set $q
              (i32.sub
                (i32.const 0)
                (i32.shr_s
                  (i32.add
                    (i32.mul (local.get $abs_val) (i32.load (local.get $off)))
                    (i32.const 131072))
                  (i32.const 18))))
          )
          (else
            (local.set $q
              (i32.shr_s
                (i32.add
                  (i32.mul (local.get $val) (i32.load (local.get $off)))
                  (i32.const 131072))
                (i32.const 18)))
          )
        )
        (i32.store (i32.add (i32.const 1536) (local.get $off)) (local.get $q))
        ;; Dequantize + AAN prescale into WORK_BLK using INV_Q at offset 256
        (i32.store
          (i32.add (i32.const 1280) (local.get $off))
          (i32.mul (local.get $q) (i32.load (i32.add (i32.const 256) (local.get $off)))))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $quant_loop (i32.lt_u (local.get $i) (i32.const 64)))
      )

      ;; 4. Zigzag scan of quantized coefficients: track nnz, EOB index, and hash
      (local.set $nnz (i32.const 0))
      (local.set $eob (i32.const 0))
      (local.set $i (i32.const 0))
      (loop $zz_loop
        (local.set $zz_idx (i32.load8_u (i32.add (i32.const 512) (local.get $i))))
        (local.set $q (i32.load (i32.add (i32.const 1536) (i32.shl (local.get $zz_idx) (i32.const 2)))))
        (if (i32.ne (local.get $q) (i32.const 0))
          (then
            (local.set $nnz (i32.add (local.get $nnz) (i32.const 1)))
            (local.set $eob (local.get $i))
            (local.set $hash (call $fnv_mix32 (local.get $hash) (i32.add (i32.shl (local.get $i) (i32.const 16)) (i32.and (local.get $q) (i32.const 65535)))))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $zz_loop (i32.lt_u (local.get $i) (i32.const 64)))
      )
      (local.set $total_nnz (i64.add (local.get $total_nnz) (i64.extend_i32_u (local.get $nnz))))
      (local.set $hash (call $fnv_mix32 (local.get $hash) (local.get $eob)))

      ;; 5. Inverse 2D AAN IDCT on WORK_BLK (1280)
      (call $idct_2d (i32.const 1280))

      ;; 6. Descale >> 5, level-shift +128, clamp [0, 255], accumulate SAD & hash pixels
      (local.set $i (i32.const 0))
      (loop $rec_loop
        (local.set $off (i32.shl (local.get $i) (i32.const 2)))
        (local.set $rec
          (i32.add
            (i32.shr_s
              (i32.add (i32.load (i32.add (i32.const 1280) (local.get $off))) (i32.const 16))
              (i32.const 5))
            (i32.const 128)))
        (if (i32.lt_s (local.get $rec) (i32.const 0))
          (then (local.set $rec (i32.const 0))))
        (if (i32.gt_s (local.get $rec) (i32.const 255))
          (then (local.set $rec (i32.const 255))))

        ;; Reconstruction error |orig - rec|
        (local.set $diff (i32.sub (i32.load (i32.add (i32.const 1024) (local.get $off))) (local.get $rec)))
        (if (i32.lt_s (local.get $diff) (i32.const 0))
          (then (local.set $diff (i32.sub (i32.const 0) (local.get $diff)))))
        (local.set $total_sad (i64.add (local.get $total_sad) (i64.extend_i32_u (local.get $diff))))

        ;; Mix every 4th reconstructed pixel into stream hash
        (if (i32.eqz (i32.and (local.get $i) (i32.const 3)))
          (then (local.set $hash (call $fnv_mix32 (local.get $hash) (local.get $rec)))))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $rec_loop (i32.lt_u (local.get $i) (i32.const 64)))
      )

      (local.set $blk (i32.add (local.get $blk) (i32.const 1)))
      (br_if $blk_loop (i32.lt_u (local.get $blk) (i32.const 4096)))
    )

    ;; Fold total SAD and total non-zero quantized coefficient count into final checksum
    (local.set $hash (call $fnv_mix32 (local.get $hash) (i32.wrap_i64 (local.get $total_sad))))
    (local.set $hash (call $fnv_mix32 (local.get $hash) (i32.wrap_i64 (local.get $total_nnz))))
    (local.get $hash)
  )
)
