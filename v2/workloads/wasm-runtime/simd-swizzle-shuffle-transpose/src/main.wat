(module
  ;; ===========================================================================
  ;; simd-swizzle-shuffle-transpose (Wasm 2.0 SIMD128)
  ;;
  ;; Handcrafted Wasm 2.0 matrix transpose and byte-permutation pipeline:
  ;;   1. 256 x 4x4 i32 matrix batch transpose via 2-stage i8x16.shuffle,
  ;;      cross-checked against strided v128.load32_lane column gathers,
  ;;      upper/lower-triangle v128.bitselect symmetrization, and involution.
  ;;   2. 256 x 8x8 i8 byte-tile transpose via v128.load64_zero + load64_lane,
  ;;      3-stage i8x16.shuffle butterfly, v128.store64_lane, PRESENT 4-bit
  ;;      S-box + inverse S-box substitution via i8x16.swizzle & v128.bitselect,
  ;;      and out-of-range (>=16) swizzle zero-fill verification.
  ;;   3. 128 x 8x8 i16 halfword-tile transpose via 3-stage i8x16.shuffle,
  ;;      main-diagonal gather verification via v128.load16_lane, and nibble
  ;;      bit-reversal / popcount LUT transforms via i8x16.swizzle.
  ;;   4. 1024-block dynamic byte-permutation & gather-scatter pipeline
  ;;      stressing v128.load8/16/32/64_lane, dynamic data-dependent swizzles,
  ;;      channel shuffles, and multi-layer v128.bitselect compositing.
  ;;
  ;; Pure, idempotent, zero imports, strictly Wasm 2.0 (SIMD128).
  ;; ===========================================================================

  ;; 3 pages (192 KiB):
  ;;   0x00000..0x00100 : Static 16-byte LUT vectors & bitselect blend masks
  ;;   0x01000..0x05000 : 256 x 4x4 i32 source matrices (16 KiB)
  ;;   0x05000..0x09000 : 256 x 4x4 i32 transposed matrices (16 KiB)
  ;;   0x09000..0x0D000 : 256 x 8x8 i8 source tiles (16 KiB)
  ;;   0x0D000..0x11000 : 256 x 8x8 i8 transposed tiles (16 KiB)
  ;;   0x11000..0x15000 : 128 x 8x8 i16 source tiles (16 KiB)
  ;;   0x15000..0x19000 : 128 x 8x8 i16 transposed tiles (16 KiB)
  ;;   0x19000..0x1D000 : 1024 x 16-byte permutation staging arena (16 KiB)
  (memory 3)

  (data (i32.const 0)
    ;; 0x000: PRESENT 4-bit S-box LUT
    "\0e\04\0d\01\02\0f\0b\08\03\0a\06\0c\05\09\00\07"
    ;; 0x010: Inverse PRESENT 4-bit S-box LUT
    "\0e\03\04\08\01\0c\0a\0f\07\0d\09\06\0b\02\00\05"
    ;; 0x020: Nibble bit-reversal LUT
    "\00\08\04\0c\02\0a\06\0e\01\09\05\0d\03\0b\07\0f"
    ;; 0x030: Nibble popcount LUT
    "\00\01\01\02\01\02\02\03\01\02\02\03\02\03\03\04"
    ;; 0x040: Swizzle index LUT — 4x4 byte-grid transpose
    "\00\04\08\0c\01\05\09\0d\02\06\0a\0e\03\07\0b\0f"
    ;; 0x050: Swizzle index LUT — 32-bit lane endian byte-reversal
    "\03\02\01\00\07\06\05\04\0b\0a\09\08\0f\0e\0d\0c"
    ;; 0x060: Swizzle index LUT — even/odd deinterleave + out-of-range (>=16) zero mask
    "\00\02\04\06\08\0a\0c\0e\10\11\12\ff\01\03\05\07"
    ;; 0x070: Swizzle index LUT — 16-bit swap + high-lane out-of-range zero mask
    "\02\03\00\01\06\07\04\05\0a\0b\08\09\14\15\80\ff"
    ;; 0x080: Bitselect mask — low nibble (0x0f x 16)
    "\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f"
    ;; 0x090: Bitselect mask — byte checkerboard
    "\ff\00\ff\00\ff\00\ff\00\ff\00\ff\00\ff\00\ff\00"
    ;; 0x0A0..0x0DF: 4x4 upper-triangle row blend masks
    "\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff"
    "\00\00\00\00\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff"
    "\00\00\00\00\00\00\00\00\ff\ff\ff\ff\ff\ff\ff\ff"
    "\00\00\00\00\00\00\00\00\00\00\00\00\ff\ff\ff\ff"
    ;; 0x0E0: Bitselect mask — alternating 16-bit lanes
    "\ff\ff\00\00\ff\ff\00\00\ff\ff\00\00\ff\ff\00\00"
    ;; 0x0F0: Bitselect mask — alternating bit mask 0xaa/0x55
    "\aa\55\aa\55\aa\55\aa\55\aa\55\aa\55\aa\55\aa\55"
  )

  ;; ---------------------------------------------------------------------------
  ;; FNV-1a 64-bit mixing helpers
  ;; ---------------------------------------------------------------------------
  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 0x100000001b3)
    )
  )

  (func $mix_v128 (param $h i64) (param $v v128) (result i64)
    (local.set $h (call $mix64 (local.get $h) (i64x2.extract_lane 0 (local.get $v))))
    (call $mix64 (local.get $h) (i64x2.extract_lane 1 (local.get $v)))
  )

  ;; ---------------------------------------------------------------------------
  ;; Deterministic SIMD buffer initialization (called every benchmark() invoke)
  ;; Fills 0x01000..0x05000 (4x4 i32), 0x09000..0x0D000 (8x8 i8),
  ;; 0x11000..0x15000 (8x8 i16), and 0x19000..0x1D000 (permutation arena).
  ;; ---------------------------------------------------------------------------
  (func $init_buffers (param $seed i32)
    (local $ptr i32)
    (local $s v128)
    (local $inc v128)
    (local $mul v128)

    (local.set $s
      (i32x4.add
        (i32x4.splat (local.get $seed))
        (v128.const i32x4 0x9e3779b9 0x85ebca6b 0xc2b2ae35 0x27d4eb2f)))
    (local.set $inc (v128.const i32x4 0x10139042 0x20278084 0x303b70c6 0x404f6108))
    (local.set $mul (v128.const i32x4 1664525 1664525 1664525 1664525))

    ;; Fill 4x4 i32 source arena (0x01000..0x05000)
    (local.set $ptr (i32.const 0x01000))
    (loop $fill_4x4
      (local.set $s (i32x4.add (i32x4.mul (local.get $s) (local.get $mul)) (local.get $inc)))
      (local.set $s (v128.xor (local.get $s) (i32x4.shr_u (local.get $s) (i32.const 13))))
      (v128.store (local.get $ptr) (local.get $s))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 16)))
      (br_if $fill_4x4 (i32.lt_u (local.get $ptr) (i32.const 0x05000)))
    )

    ;; Fill 8x8 i8 source arena (0x09000..0x0D000)
    (local.set $ptr (i32.const 0x09000))
    (loop $fill_8x8_i8
      (local.set $s (i32x4.add (i32x4.mul (local.get $s) (local.get $mul)) (local.get $inc)))
      (local.set $s (v128.xor (local.get $s) (i32x4.shr_u (local.get $s) (i32.const 11))))
      (v128.store (local.get $ptr) (local.get $s))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 16)))
      (br_if $fill_8x8_i8 (i32.lt_u (local.get $ptr) (i32.const 0x0D000)))
    )

    ;; Fill 8x8 i16 source arena (0x11000..0x15000)
    (local.set $ptr (i32.const 0x11000))
    (loop $fill_8x8_i16
      (local.set $s (i32x4.add (i32x4.mul (local.get $s) (local.get $mul)) (local.get $inc)))
      (local.set $s (v128.xor (local.get $s) (i32x4.shr_u (local.get $s) (i32.const 15))))
      (v128.store (local.get $ptr) (local.get $s))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 16)))
      (br_if $fill_8x8_i16 (i32.lt_u (local.get $ptr) (i32.const 0x15000)))
    )

    ;; Fill byte-permutation staging arena (0x19000..0x1D000)
    (local.set $ptr (i32.const 0x19000))
    (loop $fill_perm
      (local.set $s (i32x4.add (i32x4.mul (local.get $s) (local.get $mul)) (local.get $inc)))
      (local.set $s (v128.xor (local.get $s) (i32x4.shr_u (local.get $s) (i32.const 7))))
      (v128.store (local.get $ptr) (local.get $s))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 16)))
      (br_if $fill_perm (i32.lt_u (local.get $ptr) (i32.const 0x1D000)))
    )
  )

  ;; ---------------------------------------------------------------------------
  ;; Stage 1: 256 x 4x4 i32 matrix transpose via i8x16.shuffle + load32_lane
  ;; cross-check + upper/lower triangle v128.bitselect symmetrization.
  ;; ---------------------------------------------------------------------------
  (func $stage_4x4_i32_transpose (param $h i64) (result i64)
    (local $idx i32)
    (local $src i32)
    (local $dst i32)
    (local $r0 v128) (local $r1 v128) (local $r2 v128) (local $r3 v128)
    (local $t0 v128) (local $t1 v128) (local $t2 v128) (local $t3 v128)
    (local $c0 v128) (local $c1 v128) (local $c2 v128) (local $c3 v128)
    (local $gather0 v128)
    (local $gather3 v128)
    (local $m0 v128) (local $m1 v128) (local $m2 v128) (local $m3 v128)
    (local $bswap v128)
    (local $ok i32)

    (local.set $m0 (v128.load (i32.const 0x0A0)))
    (local.set $m1 (v128.load (i32.const 0x0B0)))
    (local.set $m2 (v128.load (i32.const 0x0C0)))
    (local.set $m3 (v128.load (i32.const 0x0D0)))
    (local.set $bswap (v128.load (i32.const 0x050)))

    (local.set $idx (i32.const 0))
    (loop $mat_loop
      (local.set $src (i32.add (i32.const 0x01000) (i32.shl (local.get $idx) (i32.const 6))))
      (local.set $dst (i32.add (i32.const 0x05000) (i32.shl (local.get $idx) (i32.const 6))))

      (local.set $r0 (v128.load offset=0 (local.get $src)))
      (local.set $r1 (v128.load offset=16 (local.get $src)))
      (local.set $r2 (v128.load offset=32 (local.get $src)))
      (local.set $r3 (v128.load offset=48 (local.get $src)))

      ;; Pass 1: 32-bit lane interleave
      (local.set $t0 (i8x16.shuffle 0 1 2 3 16 17 18 19 4 5 6 7 20 21 22 23 (local.get $r0) (local.get $r1)))
      (local.set $t1 (i8x16.shuffle 8 9 10 11 24 25 26 27 12 13 14 15 28 29 30 31 (local.get $r0) (local.get $r1)))
      (local.set $t2 (i8x16.shuffle 0 1 2 3 16 17 18 19 4 5 6 7 20 21 22 23 (local.get $r2) (local.get $r3)))
      (local.set $t3 (i8x16.shuffle 8 9 10 11 24 25 26 27 12 13 14 15 28 29 30 31 (local.get $r2) (local.get $r3)))

      ;; Pass 2: 64-bit lane interleave -> transposed rows c0..c3
      (local.set $c0 (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23 (local.get $t0) (local.get $t2)))
      (local.set $c1 (i8x16.shuffle 8 9 10 11 12 13 14 15 24 25 26 27 28 29 30 31 (local.get $t0) (local.get $t2)))
      (local.set $c2 (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23 (local.get $t1) (local.get $t3)))
      (local.set $c3 (i8x16.shuffle 8 9 10 11 12 13 14 15 24 25 26 27 28 29 30 31 (local.get $t1) (local.get $t3)))

      ;; Store transposed 4x4 matrix
      (v128.store offset=0 (local.get $dst) (local.get $c0))
      (v128.store offset=16 (local.get $dst) (local.get $c1))
      (v128.store offset=32 (local.get $dst) (local.get $c2))
      (v128.store offset=48 (local.get $dst) (local.get $c3))

      ;; Gather column 0 and column 3 directly from source rows via v128.load32_lane
      (local.set $gather0 (v128.const i32x4 0 0 0 0))
      (local.set $gather0 (v128.load32_lane offset=0 0 (local.get $src) (local.get $gather0)))
      (local.set $gather0 (v128.load32_lane offset=16 1 (local.get $src) (local.get $gather0)))
      (local.set $gather0 (v128.load32_lane offset=32 2 (local.get $src) (local.get $gather0)))
      (local.set $gather0 (v128.load32_lane offset=48 3 (local.get $src) (local.get $gather0)))

      (local.set $gather3 (v128.const i32x4 0 0 0 0))
      (local.set $gather3 (v128.load32_lane offset=12 0 (local.get $src) (local.get $gather3)))
      (local.set $gather3 (v128.load32_lane offset=28 1 (local.get $src) (local.get $gather3)))
      (local.set $gather3 (v128.load32_lane offset=44 2 (local.get $src) (local.get $gather3)))
      (local.set $gather3 (v128.load32_lane offset=60 3 (local.get $src) (local.get $gather3)))

      ;; Verify gather matches shuffle transpose
      (local.set $ok
        (i32.and
          (i32x4.all_true (i32x4.eq (local.get $c0) (local.get $gather0)))
          (i32x4.all_true (i32x4.eq (local.get $c3) (local.get $gather3)))))

      ;; Symmetrize matrix via upper/lower triangle v128.bitselect blend
      (local.set $t0 (v128.bitselect (local.get $r0) (local.get $c0) (local.get $m0)))
      (local.set $t1 (v128.bitselect (local.get $r1) (local.get $c1) (local.get $m1)))
      (local.set $t2 (v128.bitselect (local.get $r2) (local.get $c2) (local.get $m2)))
      (local.set $t3 (v128.bitselect (local.get $r3) (local.get $c3) (local.get $m3)))

      ;; Endian-swap blended rows via i8x16.swizzle and fold into checksum
      (local.set $t0 (i8x16.swizzle (local.get $t0) (local.get $bswap)))
      (local.set $t1 (i8x16.swizzle (local.get $t1) (local.get $bswap)))
      (local.set $t2 (i8x16.swizzle (local.get $t2) (local.get $bswap)))
      (local.set $t3 (i8x16.swizzle (local.get $t3) (local.get $bswap)))

      (local.set $h (call $mix_v128 (local.get $h) (v128.xor (local.get $t0) (local.get $t2))))
      (local.set $h (call $mix_v128 (local.get $h) (v128.xor (local.get $t1) (local.get $t3))))
      (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $ok))))

      ;; Every 4th matrix, verify transpose involution T(T(M)) == M
      (if (i32.eqz (i32.and (local.get $idx) (i32.const 3)))
        (then
          (local.set $t0 (i8x16.shuffle 0 1 2 3 16 17 18 19 4 5 6 7 20 21 22 23 (local.get $c0) (local.get $c1)))
          (local.set $t1 (i8x16.shuffle 8 9 10 11 24 25 26 27 12 13 14 15 28 29 30 31 (local.get $c0) (local.get $c1)))
          (local.set $t2 (i8x16.shuffle 0 1 2 3 16 17 18 19 4 5 6 7 20 21 22 23 (local.get $c2) (local.get $c3)))
          (local.set $t3 (i8x16.shuffle 8 9 10 11 24 25 26 27 12 13 14 15 28 29 30 31 (local.get $c2) (local.get $c3)))

          (local.set $c0 (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23 (local.get $t0) (local.get $t2)))
          (local.set $c1 (i8x16.shuffle 8 9 10 11 12 13 14 15 24 25 26 27 28 29 30 31 (local.get $t0) (local.get $t2)))
          (local.set $c2 (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23 (local.get $t1) (local.get $t3)))
          (local.set $c3 (i8x16.shuffle 8 9 10 11 12 13 14 15 24 25 26 27 28 29 30 31 (local.get $t1) (local.get $t3)))

          (local.set $ok
            (i32x4.all_true
              (v128.and
                (v128.and (i32x4.eq (local.get $c0) (local.get $r0)) (i32x4.eq (local.get $c1) (local.get $r1)))
                (v128.and (i32x4.eq (local.get $c2) (local.get $r2)) (i32x4.eq (local.get $c3) (local.get $r3))))))
          (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $ok))))
        )
      )

      (local.set $idx (i32.add (local.get $idx) (i32.const 1)))
      (br_if $mat_loop (i32.lt_u (local.get $idx) (i32.const 256)))
    )

    (local.get $h)
  )

  ;; ---------------------------------------------------------------------------
  ;; Stage 2: 256 x 8x8 i8 byte-tile transpose + PRESENT S-box swizzle &
  ;; out-of-range index zero-fill verification.
  ;; ---------------------------------------------------------------------------
  (func $stage_8x8_i8_transpose (param $h i64) (result i64)
    (local $idx i32)
    (local $src i32)
    (local $dst i32)
    (local $p01 v128) (local $p23 v128) (local $p45 v128) (local $p67 v128)
    (local $a0 v128) (local $a1 v128) (local $a2 v128) (local $a3 v128)
    (local $b0 v128) (local $b1 v128) (local $b2 v128) (local $b3 v128)
    (local $q01 v128) (local $q23 v128) (local $q45 v128) (local $q67 v128)
    (local $sbox v128) (local $inv_sbox v128)
    (local $grid_lut v128) (local $oob_lut v128)
    (local $nib_mask v128) (local $chk_mask v128)
    (local $lo v128) (local $hi v128) (local $sub v128) (local $rec v128)
    (local $ok i32)

    (local.set $sbox (v128.load (i32.const 0x000)))
    (local.set $inv_sbox (v128.load (i32.const 0x010)))
    (local.set $grid_lut (v128.load (i32.const 0x040)))
    (local.set $oob_lut (v128.load (i32.const 0x060)))
    (local.set $nib_mask (v128.load (i32.const 0x080)))
    (local.set $chk_mask (v128.load (i32.const 0x090)))

    (local.set $idx (i32.const 0))
    (loop $tile_loop
      (local.set $src (i32.add (i32.const 0x09000) (i32.shl (local.get $idx) (i32.const 6))))
      (local.set $dst (i32.add (i32.const 0x0D000) (i32.shl (local.get $idx) (i32.const 6))))

      ;; Load 8 rows of 8 bytes into 4 v128 registers via load64_zero + load64_lane
      (local.set $p01 (v128.load64_lane offset=8 1 (local.get $src) (v128.load64_zero offset=0 (local.get $src))))
      (local.set $p23 (v128.load64_lane offset=24 1 (local.get $src) (v128.load64_zero offset=16 (local.get $src))))
      (local.set $p45 (v128.load64_lane offset=40 1 (local.get $src) (v128.load64_zero offset=32 (local.get $src))))
      (local.set $p67 (v128.load64_lane offset=56 1 (local.get $src) (v128.load64_zero offset=48 (local.get $src))))

      ;; Stage 1: interleave adjacent rows byte-by-byte
      (local.set $a0 (i8x16.shuffle 0 8 1 9 2 10 3 11 4 12 5 13 6 14 7 15 (local.get $p01) (local.get $p01)))
      (local.set $a1 (i8x16.shuffle 0 8 1 9 2 10 3 11 4 12 5 13 6 14 7 15 (local.get $p23) (local.get $p23)))
      (local.set $a2 (i8x16.shuffle 0 8 1 9 2 10 3 11 4 12 5 13 6 14 7 15 (local.get $p45) (local.get $p45)))
      (local.set $a3 (i8x16.shuffle 0 8 1 9 2 10 3 11 4 12 5 13 6 14 7 15 (local.get $p67) (local.get $p67)))

      ;; Stage 2: interleave 16-bit pairs
      (local.set $b0 (i8x16.shuffle 0 1 16 17 2 3 18 19 4 5 20 21 6 7 22 23 (local.get $a0) (local.get $a1)))
      (local.set $b1 (i8x16.shuffle 8 9 24 25 10 11 26 27 12 13 28 29 14 15 30 31 (local.get $a0) (local.get $a1)))
      (local.set $b2 (i8x16.shuffle 0 1 16 17 2 3 18 19 4 5 20 21 6 7 22 23 (local.get $a2) (local.get $a3)))
      (local.set $b3 (i8x16.shuffle 8 9 24 25 10 11 26 27 12 13 28 29 14 15 30 31 (local.get $a2) (local.get $a3)))

      ;; Stage 3: interleave 32-bit quads -> transposed columns (0,1), (2,3), (4,5), (6,7)
      (local.set $q01 (i8x16.shuffle 0 1 2 3 16 17 18 19 4 5 6 7 20 21 22 23 (local.get $b0) (local.get $b2)))
      (local.set $q23 (i8x16.shuffle 8 9 10 11 24 25 26 27 12 13 14 15 28 29 30 31 (local.get $b0) (local.get $b2)))
      (local.set $q45 (i8x16.shuffle 0 1 2 3 16 17 18 19 4 5 6 7 20 21 22 23 (local.get $b1) (local.get $b3)))
      (local.set $q67 (i8x16.shuffle 8 9 10 11 24 25 26 27 12 13 14 15 28 29 30 31 (local.get $b1) (local.get $b3)))

      ;; Store transposed 8x8 byte tile via store64_lane 0 / 1
      (v128.store64_lane offset=0 0 (local.get $dst) (local.get $q01))
      (v128.store64_lane offset=8 1 (local.get $dst) (local.get $q01))
      (v128.store64_lane offset=16 0 (local.get $dst) (local.get $q23))
      (v128.store64_lane offset=24 1 (local.get $dst) (local.get $q23))
      (v128.store64_lane offset=32 0 (local.get $dst) (local.get $q45))
      (v128.store64_lane offset=40 1 (local.get $dst) (local.get $q45))
      (v128.store64_lane offset=48 0 (local.get $dst) (local.get $q67))
      (v128.store64_lane offset=56 1 (local.get $dst) (local.get $q67))

      ;; PRESENT 4-bit S-box substitution on q01 via i8x16.swizzle + v128.bitselect
      (local.set $lo (i8x16.swizzle (local.get $sbox) (v128.and (local.get $q01) (local.get $nib_mask))))
      (local.set $hi
        (i16x8.shl
          (i8x16.swizzle (local.get $sbox) (v128.and (i16x8.shr_u (local.get $q01) (i32.const 4)) (local.get $nib_mask)))
          (i32.const 4)))
      (local.set $sub (v128.bitselect (local.get $lo) (local.get $hi) (local.get $nib_mask)))

      ;; Inverse S-box round-trip check
      (local.set $lo (i8x16.swizzle (local.get $inv_sbox) (v128.and (local.get $sub) (local.get $nib_mask))))
      (local.set $hi
        (i16x8.shl
          (i8x16.swizzle (local.get $inv_sbox) (v128.and (i16x8.shr_u (local.get $sub) (i32.const 4)) (local.get $nib_mask)))
          (i32.const 4)))
      (local.set $rec (v128.bitselect (local.get $lo) (local.get $hi) (local.get $nib_mask)))
      (local.set $ok (i8x16.all_true (i8x16.eq (local.get $rec) (local.get $q01))))

      ;; 4x4 byte-grid swizzle + out-of-range zero-fill swizzle blended with checkerboard mask
      (local.set $a0 (i8x16.swizzle (local.get $q23) (local.get $grid_lut)))
      (local.set $a1 (i8x16.swizzle (local.get $q45) (local.get $oob_lut)))
      (local.set $a2 (v128.bitselect (local.get $a0) (local.get $a1) (local.get $chk_mask)))

      (local.set $h (call $mix_v128 (local.get $h) (v128.xor (local.get $sub) (local.get $a2))))
      (local.set $h (call $mix_v128 (local.get $h) (local.get $q67)))
      (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $ok))))

      (local.set $idx (i32.add (local.get $idx) (i32.const 1)))
      (br_if $tile_loop (i32.lt_u (local.get $idx) (i32.const 256)))
    )

    (local.get $h)
  )

  ;; ---------------------------------------------------------------------------
  ;; Stage 3: 128 x 8x8 i16 halfword-tile transpose via 3-stage i8x16.shuffle,
  ;; main-diagonal gather check via v128.load16_lane, and nibble bit-reverse /
  ;; popcount LUT transforms via i8x16.swizzle + v128.bitselect.
  ;; ---------------------------------------------------------------------------
  (func $stage_8x8_i16_transpose (param $h i64) (result i64)
    (local $idx i32)
    (local $src i32)
    (local $dst i32)
    (local $r0 v128) (local $r1 v128) (local $r2 v128) (local $r3 v128)
    (local $r4 v128) (local $r5 v128) (local $r6 v128) (local $r7 v128)
    (local $s0 v128) (local $s1 v128) (local $s2 v128) (local $s3 v128)
    (local $s4 v128) (local $s5 v128) (local $s6 v128) (local $s7 v128)
    (local $u0 v128) (local $u1 v128) (local $u2 v128) (local $u3 v128)
    (local $u4 v128) (local $u5 v128) (local $u6 v128) (local $u7 v128)
    (local $c0 v128) (local $c1 v128) (local $c2 v128) (local $c3 v128)
    (local $c4 v128) (local $c5 v128) (local $c6 v128) (local $c7 v128)
    (local $d_src v128) (local $d_dst v128)
    (local $rev_lut v128) (local $pop_lut v128)
    (local $nib_mask v128) (local $alt16 v128) (local $altbit v128)
    (local $ok i32)

    (local.set $rev_lut (v128.load (i32.const 0x020)))
    (local.set $pop_lut (v128.load (i32.const 0x030)))
    (local.set $nib_mask (v128.load (i32.const 0x080)))
    (local.set $alt16 (v128.load (i32.const 0x0E0)))
    (local.set $altbit (v128.load (i32.const 0x0F0)))

    (local.set $idx (i32.const 0))
    (loop $tile16_loop
      (local.set $src (i32.add (i32.const 0x11000) (i32.shl (local.get $idx) (i32.const 7))))
      (local.set $dst (i32.add (i32.const 0x15000) (i32.shl (local.get $idx) (i32.const 7))))

      (local.set $r0 (v128.load offset=0 (local.get $src)))
      (local.set $r1 (v128.load offset=16 (local.get $src)))
      (local.set $r2 (v128.load offset=32 (local.get $src)))
      (local.set $r3 (v128.load offset=48 (local.get $src)))
      (local.set $r4 (v128.load offset=64 (local.get $src)))
      (local.set $r5 (v128.load offset=80 (local.get $src)))
      (local.set $r6 (v128.load offset=96 (local.get $src)))
      (local.set $r7 (v128.load offset=112 (local.get $src)))

      ;; Stage 1: 16-bit lane interleave
      (local.set $s0 (i8x16.shuffle 0 1 16 17 2 3 18 19 4 5 20 21 6 7 22 23 (local.get $r0) (local.get $r1)))
      (local.set $s1 (i8x16.shuffle 8 9 24 25 10 11 26 27 12 13 28 29 14 15 30 31 (local.get $r0) (local.get $r1)))
      (local.set $s2 (i8x16.shuffle 0 1 16 17 2 3 18 19 4 5 20 21 6 7 22 23 (local.get $r2) (local.get $r3)))
      (local.set $s3 (i8x16.shuffle 8 9 24 25 10 11 26 27 12 13 28 29 14 15 30 31 (local.get $r2) (local.get $r3)))
      (local.set $s4 (i8x16.shuffle 0 1 16 17 2 3 18 19 4 5 20 21 6 7 22 23 (local.get $r4) (local.get $r5)))
      (local.set $s5 (i8x16.shuffle 8 9 24 25 10 11 26 27 12 13 28 29 14 15 30 31 (local.get $r4) (local.get $r5)))
      (local.set $s6 (i8x16.shuffle 0 1 16 17 2 3 18 19 4 5 20 21 6 7 22 23 (local.get $r6) (local.get $r7)))
      (local.set $s7 (i8x16.shuffle 8 9 24 25 10 11 26 27 12 13 28 29 14 15 30 31 (local.get $r6) (local.get $r7)))

      ;; Stage 2: 32-bit lane interleave
      (local.set $u0 (i8x16.shuffle 0 1 2 3 16 17 18 19 4 5 6 7 20 21 22 23 (local.get $s0) (local.get $s2)))
      (local.set $u1 (i8x16.shuffle 8 9 10 11 24 25 26 27 12 13 14 15 28 29 30 31 (local.get $s0) (local.get $s2)))
      (local.set $u2 (i8x16.shuffle 0 1 2 3 16 17 18 19 4 5 6 7 20 21 22 23 (local.get $s1) (local.get $s3)))
      (local.set $u3 (i8x16.shuffle 8 9 10 11 24 25 26 27 12 13 14 15 28 29 30 31 (local.get $s1) (local.get $s3)))
      (local.set $u4 (i8x16.shuffle 0 1 2 3 16 17 18 19 4 5 6 7 20 21 22 23 (local.get $s4) (local.get $s6)))
      (local.set $u5 (i8x16.shuffle 8 9 10 11 24 25 26 27 12 13 14 15 28 29 30 31 (local.get $s4) (local.get $s6)))
      (local.set $u6 (i8x16.shuffle 0 1 2 3 16 17 18 19 4 5 6 7 20 21 22 23 (local.get $s5) (local.get $s7)))
      (local.set $u7 (i8x16.shuffle 8 9 10 11 24 25 26 27 12 13 14 15 28 29 30 31 (local.get $s5) (local.get $s7)))

      ;; Stage 3: 64-bit lane interleave -> transposed rows c0..c7
      (local.set $c0 (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23 (local.get $u0) (local.get $u4)))
      (local.set $c1 (i8x16.shuffle 8 9 10 11 12 13 14 15 24 25 26 27 28 29 30 31 (local.get $u0) (local.get $u4)))
      (local.set $c2 (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23 (local.get $u1) (local.get $u5)))
      (local.set $c3 (i8x16.shuffle 8 9 10 11 12 13 14 15 24 25 26 27 28 29 30 31 (local.get $u1) (local.get $u5)))
      (local.set $c4 (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23 (local.get $u2) (local.get $u6)))
      (local.set $c5 (i8x16.shuffle 8 9 10 11 12 13 14 15 24 25 26 27 28 29 30 31 (local.get $u2) (local.get $u6)))
      (local.set $c6 (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23 (local.get $u3) (local.get $u7)))
      (local.set $c7 (i8x16.shuffle 8 9 10 11 12 13 14 15 24 25 26 27 28 29 30 31 (local.get $u3) (local.get $u7)))

      (v128.store offset=0 (local.get $dst) (local.get $c0))
      (v128.store offset=16 (local.get $dst) (local.get $c1))
      (v128.store offset=32 (local.get $dst) (local.get $c2))
      (v128.store offset=48 (local.get $dst) (local.get $c3))
      (v128.store offset=64 (local.get $dst) (local.get $c4))
      (v128.store offset=80 (local.get $dst) (local.get $c5))
      (local.set $c6 (v128.bitselect (local.get $c6) (local.get $r6) (local.get $alt16)))
      (v128.store offset=96 (local.get $dst) (local.get $c6))
      (v128.store offset=112 (local.get $dst) (local.get $c7))

      ;; Gather main diagonal of source and transposed tiles via v128.load16_lane
      ;; Note: row 6 diagonal is element (6,6) -> lane 6 of alt16 is 0x0000? Wait:
      ;; alt16 = ffff,0000,ffff,0000,ffff,0000,ffff,0000 -> lane 6 is ffff (keeps c6[6]!)
      (local.set $d_src (v128.const i16x8 0 0 0 0 0 0 0 0))
      (local.set $d_src (v128.load16_lane offset=0 0 (local.get $src) (local.get $d_src)))
      (local.set $d_src (v128.load16_lane offset=18 1 (local.get $src) (local.get $d_src)))
      (local.set $d_src (v128.load16_lane offset=36 2 (local.get $src) (local.get $d_src)))
      (local.set $d_src (v128.load16_lane offset=54 3 (local.get $src) (local.get $d_src)))
      (local.set $d_src (v128.load16_lane offset=72 4 (local.get $src) (local.get $d_src)))
      (local.set $d_src (v128.load16_lane offset=90 5 (local.get $src) (local.get $d_src)))
      (local.set $d_src (v128.load16_lane offset=108 6 (local.get $src) (local.get $d_src)))
      (local.set $d_src (v128.load16_lane offset=126 7 (local.get $src) (local.get $d_src)))

      (local.set $d_dst (v128.const i16x8 0 0 0 0 0 0 0 0))
      (local.set $d_dst (v128.load16_lane offset=0 0 (local.get $dst) (local.get $d_dst)))
      (local.set $d_dst (v128.load16_lane offset=18 1 (local.get $dst) (local.get $d_dst)))
      (local.set $d_dst (v128.load16_lane offset=36 2 (local.get $dst) (local.get $d_dst)))
      (local.set $d_dst (v128.load16_lane offset=54 3 (local.get $dst) (local.get $d_dst)))
      (local.set $d_dst (v128.load16_lane offset=72 4 (local.get $dst) (local.get $d_dst)))
      (local.set $d_dst (v128.load16_lane offset=90 5 (local.get $dst) (local.get $d_dst)))
      (local.set $d_dst (v128.load16_lane offset=108 6 (local.get $dst) (local.get $d_dst)))
      (local.set $d_dst (v128.load16_lane offset=126 7 (local.get $dst) (local.get $d_dst)))

      (local.set $ok (i16x8.all_true (i16x8.eq (local.get $d_src) (local.get $d_dst))))

      ;; Bit-reverse and popcount diagonal nibbles via i8x16.swizzle + bitselect
      (local.set $s0
        (i8x16.swizzle (local.get $rev_lut) (v128.and (local.get $d_dst) (local.get $nib_mask))))
      (local.set $s1
        (i8x16.swizzle (local.get $pop_lut) (v128.and (i16x8.shr_u (local.get $d_dst) (i32.const 4)) (local.get $nib_mask))))
      (local.set $s2
        (v128.bitselect
          (v128.xor (local.get $c0) (local.get $c7))
          (v128.xor (local.get $s0) (local.get $s1))
          (local.get $altbit)))

      (local.set $h (call $mix_v128 (local.get $h) (local.get $s2)))
      (local.set $h (call $mix_v128 (local.get $h) (v128.xor (local.get $c3) (local.get $c4))))
      (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $ok))))

      (local.set $idx (i32.add (local.get $idx) (i32.const 1)))
      (br_if $tile16_loop (i32.lt_u (local.get $idx) (i32.const 128)))
    )

    (local.get $h)
  )

  ;; ---------------------------------------------------------------------------
  ;; Stage 4: Dynamic byte-permutation & gather-scatter pipeline
  ;; Exercises v128.load8/16/32/64_lane, dynamic data-dependent i8x16.swizzle
  ;; (indices in 0..31 triggering both valid lookup and >=16 zeroing),
  ;; RGBA->BGRA / endian / odd-even i8x16.shuffle, and chained v128.bitselect.
  ;; ---------------------------------------------------------------------------
  (func $stage_lut_byte_permutation (param $h i64) (result i64)
    (local $i i32)
    (local $p0 i32)
    (local $p1 i32)
    (local $v0 v128)
    (local $v1 v128)
    (local $idx_vec v128)
    (local $g v128)
    (local $sw0 v128)
    (local $sw1 v128)
    (local $sh0 v128)
    (local $oob16 v128)
    (local $mask31 v128)

    (local.set $oob16 (v128.load (i32.const 0x070)))
    (local.set $mask31 (i8x16.splat (i32.const 31)))

    (local.set $i (i32.const 0))
    (loop $perm_loop
      (local.set $p0 (i32.add (i32.const 0x19000) (i32.shl (local.get $i) (i32.const 4))))
      (local.set $p1
        (i32.add
          (i32.const 0x19000)
          (i32.shl (i32.and (i32.add (local.get $i) (i32.const 37)) (i32.const 1023)) (i32.const 4))))

      (local.set $v0 (v128.load (local.get $p0)))
      (local.set $v1 (v128.load (local.get $p1)))

      ;; Gather mixed-width lanes via load8_lane, load16_lane, load32_lane, load64_lane
      (local.set $g (local.get $v0))
      (local.set $g (v128.load8_lane offset=3 0 (local.get $p1) (local.get $g)))
      (local.set $g (v128.load8_lane offset=11 15 (local.get $p1) (local.get $g)))
      (local.set $g (v128.load16_lane offset=2 2 (local.get $p1) (local.get $g)))
      (local.set $g (v128.load16_lane offset=12 5 (local.get $p1) (local.get $g)))
      (local.set $g (v128.load32_lane offset=4 2 (local.get $p1) (local.get $g)))
      (local.set $g (v128.load64_lane offset=8 0 (local.get $p0) (local.get $g)))

      ;; Data-dependent swizzle with indices in 0..31 (exercises in-bounds + >=16 zero-fill)
      (local.set $idx_vec (v128.and (local.get $v1) (local.get $mask31)))
      (local.set $sw0 (i8x16.swizzle (local.get $g) (local.get $idx_vec)))
      (local.set $sw1 (i8x16.swizzle (local.get $v0) (local.get $oob16)))

      ;; RGBA -> BGRA channel shuffle across 4 pixels + interleave with $v1
      (local.set $sh0
        (i8x16.shuffle 2 1 0 3 6 5 4 7 26 25 24 27 30 29 28 31
          (local.get $v0) (local.get $v1)))

      ;; Chained v128.bitselect compositing using data-dependent lane mask
      (local.set $g
        (v128.bitselect
          (local.get $sw0)
          (v128.bitselect (local.get $sw1) (local.get $sh0) (i8x16.gt_u (local.get $v0) (local.get $v1)))
          (local.get $v0)))

      ;; Write back to staging arena so later iterations observe evolved state
      (v128.store (local.get $p0) (local.get $g))
      (local.set $h (call $mix_v128 (local.get $h) (local.get $g)))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $perm_loop (i32.lt_u (local.get $i) (i32.const 1024)))
    )

    (local.get $h)
  )

  ;; ---------------------------------------------------------------------------
  ;; Exported pure, idempotent entry point returning 64-bit FNV-1a checksum
  ;; ---------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $h i64)
    (local $round i32)

    (local.set $h (i64.const 0xcbf29ce484222325))
    (local.set $round (i32.const 0))
    (loop $rounds
      (call $init_buffers (i32.add (i32.const 0x13579bdf) (i32.mul (local.get $round) (i32.const 0x9e3779b9))))
      (local.set $h (call $stage_4x4_i32_transpose (local.get $h)))
      (local.set $h (call $stage_8x8_i8_transpose (local.get $h)))
      (local.set $h (call $stage_8x8_i16_transpose (local.get $h)))
      (local.set $h (call $stage_lut_byte_permutation (local.get $h)))

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $rounds (i32.lt_u (local.get $round) (i32.const 6)))
    )

    (local.get $h)
  )
)
