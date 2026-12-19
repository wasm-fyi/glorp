(module
  ;; ===========================================================================
  ;; simd-v128-loadstore-lane (Wasm 2.0 SIMD128 + Bulk Memory)
  ;;
  ;; Handcrafted Wasm 2.0 suite exercising EVERY v128 memory & bitwise opcode:
  ;;   - Full & extending loads (aligned + unaligned align=1):
  ;;       v128.load, v128.load8x8_s, v128.load8x8_u, v128.load16x4_s,
  ;;       v128.load16x4_u, v128.load32x2_s, v128.load32x2_u
  ;;   - Splat & zero-extending loads (aligned + unaligned):
  ;;       v128.load8_splat, v128.load16_splat, v128.load32_splat,
  ;;       v128.load64_splat, v128.load32_zero, v128.load64_zero
  ;;   - Complete lane loads & stores across EVERY valid lane index:
  ;;       v128.load8_lane (0..15), v128.load16_lane (0..7),
  ;;       v128.load32_lane (0..3), v128.load64_lane (0..1),
  ;;       v128.store, v128.store8_lane (0..15), v128.store16_lane (0..7),
  ;;       v128.store32_lane (0..3), v128.store64_lane (0..1)
  ;;   - Complete v128 bitwise family & algebraic identity checks:
  ;;       v128.not, v128.and, v128.andnot, v128.or, v128.xor,
  ;;       v128.bitselect, v128.any_true (incl. walking-1 across all 128 bits)
  ;;   - Bulk memory setup & sentinel verification:
  ;;       memory.init (passive segments), memory.copy, memory.fill
  ;;
  ;; Pure, idempotent, zero imports, strictly Wasm 2.0.
  ;; ===========================================================================

  ;; 1 page (64 KiB):
  ;;   0x0000..0x00FF : Aligned 256-byte source buffer (re-init via memory.init)
  ;;   0x0100..0x01FF : 16 x v128 lane mask bank (re-init via memory.init)
  ;;   0x0301..0x0400 : Unaligned +1 copy of source buffer (via memory.copy)
  ;;   0x0503..0x0602 : Unaligned +3 copy of source buffer (via memory.copy)
  ;;   0x0705..0x0804 : Unaligned +5 copy of source buffer (via memory.copy)
  ;;   0x0907..0x0A06 : Unaligned +7 copy of source buffer (via memory.copy)
  ;;   0x1000..0x13FF : Sentinel-filled store*_lane staging buffer (via memory.fill)
  (memory 1)

  ;; Passive data segment 0 ($seed_mem): 256 bytes rich in signed/unsigned
  ;; extension boundary patterns (0x00, 0x01, 0x7f, 0x80, 0xfe, 0xff, etc.)
  (data $seed_mem
    "\00\01\7f\80\81\fe\ff\55\aa\0f\f0\3c\c3\12\34\56"
    "\ff\7f\00\80\01\80\fe\ff\ff\ff\00\00\01\00\ef\be"
    "\ff\ff\ff\7f\00\00\00\80\01\00\00\80\fe\ff\ff\ff"
    "\78\56\34\12\f0\de\bc\9a\ad\de\ef\be\fe\ca\be\ba"
    "\80\7f\81\7e\82\7d\83\7c\84\7b\85\7a\86\79\87\78"
    "\00\ff\01\fe\02\fd\03\fc\04\fb\05\fa\06\f9\07\f8"
    "\11\22\33\44\55\66\77\88\99\aa\bb\cc\dd\ee\ff\00"
    "\f1\e2\d3\c4\b5\a6\97\88\79\6a\5b\4c\3d\2e\1f\0e"
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\80"
    "\01\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    "\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff"
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    "\a5\5a\a5\5a\5a\a5\5a\a5\0f\f0\0f\f0\f0\0f\f0\0f"
    "\de\c0\ad\ba\ef\be\fe\ca\13\37\42\69\96\24\73\31"
    "\80\00\80\00\7f\ff\7f\ff\00\80\00\80\ff\7f\ff\7f"
    "\c0\de\f0\0d\b1\6b\00\b5\ca\fe\d0\0d\fa\ce\b0\0c"
  )

  ;; Passive data segment 1 ($mask_bank): 16 x v128 lane & bit masks
  (data $mask_bank
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    "\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff\ff"
    "\ff\00\ff\00\ff\00\ff\00\ff\00\ff\00\ff\00\ff\00"
    "\00\ff\00\ff\00\ff\00\ff\00\ff\00\ff\00\ff\00\ff"
    "\ff\ff\00\00\ff\ff\00\00\ff\ff\00\00\ff\ff\00\00"
    "\00\00\ff\ff\00\00\ff\ff\00\00\ff\ff\00\00\ff\ff"
    "\ff\ff\ff\ff\00\00\00\00\ff\ff\ff\ff\00\00\00\00"
    "\00\00\00\00\ff\ff\ff\ff\00\00\00\00\ff\ff\ff\ff"
    "\ff\ff\ff\ff\ff\ff\ff\ff\00\00\00\00\00\00\00\00"
    "\00\00\00\00\00\00\00\00\ff\ff\ff\ff\ff\ff\ff\ff"
    "\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f\0f"
    "\f0\f0\f0\f0\f0\f0\f0\f0\f0\f0\f0\f0\f0\f0\f0\f0"
    "\55\aa\55\aa\55\aa\55\aa\55\aa\55\aa\55\aa\55\aa"
    "\aa\55\aa\55\aa\55\aa\55\aa\55\aa\55\aa\55\aa\55"
    "\01\02\04\08\10\20\40\80\80\40\20\10\08\04\02\01"
    "\fe\fd\fb\f7\ef\df\bf\7f\7f\bf\df\ef\f7\fb\fd\fe"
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
  ;; Bulk-memory deterministic buffer setup (re-run on every round/call)
  ;; ---------------------------------------------------------------------------
  (func $prepare_buffers (param $round i32)
    (local $i i32)
    (local $v v128)
    (local $rot v128)

    ;; Copy passive data segments into aligned primary buffers
    (memory.init $seed_mem (i32.const 0x0000) (i32.const 0) (i32.const 256))
    (memory.init $mask_bank (i32.const 0x0100) (i32.const 0) (i32.const 256))

    ;; Perturb source buffer deterministically per round (round 0 keeps exact seed)
    (if (local.get $round)
      (then
        (local.set $rot (i8x16.splat (i32.mul (local.get $round) (i32.const 37))))
        (local.set $i (i32.const 0))
        (loop $perturb
          (local.set $v (v128.load (local.get $i)))
          (v128.store (local.get $i) (v128.xor (local.get $v) (local.get $rot)))
          (local.set $i (i32.add (local.get $i) (i32.const 16)))
          (br_if $perturb (i32.lt_u (local.get $i) (i32.const 256)))
        )
      )
    )

    ;; Replicate source buffer to unaligned +1, +3, +5, +7 byte offsets via memory.copy
    (memory.copy (i32.const 0x0301) (i32.const 0x0000) (i32.const 256))
    (memory.copy (i32.const 0x0503) (i32.const 0x0000) (i32.const 256))
    (memory.copy (i32.const 0x0705) (i32.const 0x0000) (i32.const 256))
    (memory.copy (i32.const 0x0907) (i32.const 0x0000) (i32.const 256))
  )

  ;; ---------------------------------------------------------------------------
  ;; Probe 1: All v128.load, extending (8x8_s/u, 16x4_s/u, 32x2_s/u),
  ;; splat (8/16/32/64), and zero (32_zero/64_zero) loads across aligned &
  ;; unaligned addresses.
  ;; ---------------------------------------------------------------------------
  (func $probe_load_variants (param $h i64) (result i64)
    (local $base i32)
    (local $off i32)
    (local $p i32)
    (local $pass i32)
    (local $v v128)
    (local $z32 v128)
    (local $z64 v128)
    (local $hi96_mask v128)
    (local $hi64_mask v128)

    (local.set $hi96_mask (v128.const i32x4 0 0xffffffff 0xffffffff 0xffffffff))
    (local.set $hi64_mask (v128.const i64x2 0 0xffffffffffffffff))

    ;; Sweep 5 base alignments: 0x0000 (+0), 0x0301 (+1), 0x0503 (+3), 0x0705 (+5), 0x0907 (+7)
    (local.set $pass (i32.const 0))
    (loop $align_loop
      (if (i32.eqz (local.get $pass))
        (then (local.set $base (i32.const 0x0000)))
        (else
          (if (i32.eq (local.get $pass) (i32.const 1))
            (then (local.set $base (i32.const 0x0301)))
            (else
              (if (i32.eq (local.get $pass) (i32.const 2))
                (then (local.set $base (i32.const 0x0503)))
                (else
                  (if (i32.eq (local.get $pass) (i32.const 3))
                    (then (local.set $base (i32.const 0x0705)))
                    (else (local.set $base (i32.const 0x0907)))
                  )
                )
              )
            )
          )
        )
      )

      (local.set $off (i32.const 0))
      (loop $off_loop
        (local.set $p (i32.add (local.get $base) (local.get $off)))

        ;; Full 128-bit load (unaligned hint align=1 works across all 5 bases)
        (local.set $h (call $mix_v128 (local.get $h) (v128.load align=1 (local.get $p))))

        ;; All 6 widening loads: 8x8_s/u, 16x4_s/u, 32x2_s/u
        (local.set $h (call $mix_v128 (local.get $h) (v128.load8x8_s align=1 (local.get $p))))
        (local.set $h (call $mix_v128 (local.get $h) (v128.load8x8_u align=1 (local.get $p))))
        (local.set $h (call $mix_v128 (local.get $h) (v128.load16x4_s align=1 (local.get $p))))
        (local.set $h (call $mix_v128 (local.get $h) (v128.load16x4_u align=1 (local.get $p))))
        (local.set $h (call $mix_v128 (local.get $h) (v128.load32x2_s align=1 (local.get $p))))
        (local.set $h (call $mix_v128 (local.get $h) (v128.load32x2_u align=1 (local.get $p))))

        ;; All 4 splat loads: 8/16/32/64_splat
        (local.set $h (call $mix_v128 (local.get $h) (v128.load8_splat (local.get $p))))
        (local.set $h (call $mix_v128 (local.get $h) (v128.load16_splat align=1 (local.get $p))))
        (local.set $h (call $mix_v128 (local.get $h) (v128.load32_splat align=1 (local.get $p))))
        (local.set $h (call $mix_v128 (local.get $h) (v128.load64_splat align=1 (local.get $p))))

        ;; Both zero-extending loads + verify upper bits are strictly zero via v128.any_true
        (local.set $z32 (v128.load32_zero align=1 (local.get $p)))
        (local.set $z64 (v128.load64_zero align=1 (local.get $p)))
        (local.set $h (call $mix_v128 (local.get $h) (local.get $z32)))
        (local.set $h (call $mix_v128 (local.get $h) (local.get $z64)))
        (local.set $h
          (call $mix64
            (local.get $h)
            (i64.extend_i32_u
              (i32.or
                (v128.any_true (v128.and (local.get $z32) (local.get $hi96_mask)))
                (i32.shl (v128.any_true (v128.and (local.get $z64) (local.get $hi64_mask))) (i32.const 1))))))

        ;; Natural-alignment loads when pass == 0
        (if (i32.eqz (local.get $pass))
          (then
            (local.set $v (v128.load (local.get $p)))
            (local.set $h (call $mix_v128 (local.get $h) (local.get $v)))
          )
        )

        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br_if $off_loop (i32.lt_u (local.get $off) (i32.const 240)))
      )

      (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
      (br_if $align_loop (i32.lt_u (local.get $pass) (i32.const 5)))
    )

    (local.get $h)
  )

  ;; ---------------------------------------------------------------------------
  ;; Probe 2: Complete v128.load*_lane and v128.store*_lane coverage across
  ;; EVERY lane index (8x16: 0..15, 16x8: 0..7, 32x4: 0..3, 64x2: 0..1) plus
  ;; aligned & unaligned v128.store into sentinel-filled memory.
  ;; ---------------------------------------------------------------------------
  (func $probe_all_lane_load_store (param $h i64) (result i64)
    (local $i i32)
    (local $src i32)
    (local $dst i32)
    (local $v8 v128)
    (local $v16 v128)
    (local $v32 v128)
    (local $v64 v128)

    ;; Fill 1024-byte staging arena 0x1000..0x13FF with 0xA5 sentinel via memory.fill
    (memory.fill (i32.const 0x1000) (i32.const 0xa5) (i32.const 1024))

    ;; Sweep 8 windows across aligned/unaligned source offsets
    (local.set $i (i32.const 0))
    (loop $win
      (local.set $src (i32.add (i32.const 0x0301) (i32.mul (local.get $i) (i32.const 24))))
      (local.set $dst (i32.add (i32.const 0x1000) (i32.mul (local.get $i) (i32.const 96))))

      ;; --- All 16 lanes of v128.load8_lane (0..15) ---
      (local.set $v8 (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))
      (local.set $v8 (v128.load8_lane offset=15 0 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=14 1 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=13 2 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=12 3 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=11 4 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=10 5 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=9  6 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=8  7 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=7  8 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=6  9 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=5 10 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=4 11 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=3 12 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=2 13 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=1 14 (local.get $src) (local.get $v8)))
      (local.set $v8 (v128.load8_lane offset=0 15 (local.get $src) (local.get $v8)))

      ;; --- All 16 lanes of v128.store8_lane (0..15) into dst+0..15 ---
      (v128.store8_lane offset=0  15 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=1  14 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=2  13 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=3  12 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=4  11 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=5  10 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=6   9 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=7   8 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=8   7 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=9   6 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=10  5 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=11  4 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=12  3 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=13  2 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=14  1 (local.get $dst) (local.get $v8))
      (v128.store8_lane offset=15  0 (local.get $dst) (local.get $v8))

      ;; --- All 8 lanes of v128.load16_lane (0..7, align=1) ---
      (local.set $v16 (local.get $v8))
      (local.set $v16 (v128.load16_lane offset=14 align=1 0 (local.get $src) (local.get $v16)))
      (local.set $v16 (v128.load16_lane offset=12 align=1 1 (local.get $src) (local.get $v16)))
      (local.set $v16 (v128.load16_lane offset=10 align=1 2 (local.get $src) (local.get $v16)))
      (local.set $v16 (v128.load16_lane offset=8  align=1 3 (local.get $src) (local.get $v16)))
      (local.set $v16 (v128.load16_lane offset=6  align=1 4 (local.get $src) (local.get $v16)))
      (local.set $v16 (v128.load16_lane offset=4  align=1 5 (local.get $src) (local.get $v16)))
      (local.set $v16 (v128.load16_lane offset=2  align=1 6 (local.get $src) (local.get $v16)))
      (local.set $v16 (v128.load16_lane offset=0  align=1 7 (local.get $src) (local.get $v16)))

      ;; --- All 8 lanes of v128.store16_lane (0..7, unaligned offset +17..+31) ---
      (v128.store16_lane offset=17 align=1 7 (local.get $dst) (local.get $v16))
      (v128.store16_lane offset=19 align=1 6 (local.get $dst) (local.get $v16))
      (v128.store16_lane offset=21 align=1 5 (local.get $dst) (local.get $v16))
      (v128.store16_lane offset=23 align=1 4 (local.get $dst) (local.get $v16))
      (v128.store16_lane offset=25 align=1 3 (local.get $dst) (local.get $v16))
      (v128.store16_lane offset=27 align=1 2 (local.get $dst) (local.get $v16))
      (v128.store16_lane offset=29 align=1 1 (local.get $dst) (local.get $v16))
      (v128.store16_lane offset=31 align=1 0 (local.get $dst) (local.get $v16))

      ;; --- All 4 lanes of v128.load32_lane (0..3, align=1) ---
      (local.set $v32 (local.get $v16))
      (local.set $v32 (v128.load32_lane offset=12 align=1 0 (local.get $src) (local.get $v32)))
      (local.set $v32 (v128.load32_lane offset=8  align=1 1 (local.get $src) (local.get $v32)))
      (local.set $v32 (v128.load32_lane offset=4  align=1 2 (local.get $src) (local.get $v32)))
      (local.set $v32 (v128.load32_lane offset=0  align=1 3 (local.get $src) (local.get $v32)))

      ;; --- All 4 lanes of v128.store32_lane (0..3, unaligned offset +35..+47) ---
      (v128.store32_lane offset=35 align=1 3 (local.get $dst) (local.get $v32))
      (v128.store32_lane offset=39 align=1 2 (local.get $dst) (local.get $v32))
      (v128.store32_lane offset=43 align=1 1 (local.get $dst) (local.get $v32))
      (v128.store32_lane offset=47 align=1 0 (local.get $dst) (local.get $v32))

      ;; --- Both lanes of v128.load64_lane (0..1, align=1) ---
      (local.set $v64 (local.get $v32))
      (local.set $v64 (v128.load64_lane offset=8 align=1 0 (local.get $src) (local.get $v64)))
      (local.set $v64 (v128.load64_lane offset=0 align=1 1 (local.get $src) (local.get $v64)))

      ;; --- Both lanes of v128.store64_lane (0..1, unaligned offset +53..+61) ---
      (v128.store64_lane offset=53 align=1 1 (local.get $dst) (local.get $v64))
      (v128.store64_lane offset=61 align=1 0 (local.get $dst) (local.get $v64))

      ;; --- Unaligned full v128.store at offset +73 (leaving gap bytes at 0xA5!) ---
      (v128.store offset=73 align=1 (local.get $dst) (v128.xor (local.get $v8) (local.get $v64)))

      (local.set $h (call $mix_v128 (local.get $h) (local.get $v8)))
      (local.set $h (call $mix_v128 (local.get $h) (local.get $v16)))
      (local.set $h (call $mix_v128 (local.get $h) (local.get $v32)))
      (local.set $h (call $mix_v128 (local.get $h) (local.get $v64)))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $win (i32.lt_u (local.get $i) (i32.const 8)))
    )

    ;; Hash the entire 1024-byte staging buffer (including untouched 0xA5 sentinel gaps!)
    (local.set $i (i32.const 0x1000))
    (loop $hash_stage
      (local.set $h (call $mix_v128 (local.get $h) (v128.load (local.get $i))))
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $hash_stage (i32.lt_u (local.get $i) (i32.const 0x1400)))
    )

    (local.get $h)
  )

  ;; ---------------------------------------------------------------------------
  ;; Probe 3: Complete v128 bitwise ops (not, and, andnot, or, xor, bitselect,
  ;; any_true) + algebraic identity verification + 128-bit walking-1 sweep.
  ;; ---------------------------------------------------------------------------
  (func $probe_bitwise_v128 (param $h i64) (result i64)
    (local $i i32)
    (local $j i32)
    (local $a v128)
    (local $b v128)
    (local $m v128)
    (local $r_not v128)
    (local $r_and v128)
    (local $r_andnot v128)
    (local $r_or v128)
    (local $r_xor v128)
    (local $r_bsel v128)
    (local $err i32)
    (local $bit i32)
    (local $w v128)

    ;; All 16 x 16 pairs across source vectors (0x0000) and lane masks (0x0100)
    (local.set $i (i32.const 0))
    (loop $outer
      (local.set $a (v128.load (i32.shl (local.get $i) (i32.const 4))))
      (local.set $b (v128.load (i32.shl (i32.and (i32.add (local.get $i) (i32.const 5)) (i32.const 15)) (i32.const 4))))

      (local.set $j (i32.const 0))
      (loop $inner
        (local.set $m (v128.load offset=256 (i32.shl (local.get $j) (i32.const 4))))

        (local.set $r_not (v128.not (local.get $a)))
        (local.set $r_and (v128.and (local.get $a) (local.get $b)))
        (local.set $r_andnot (v128.andnot (local.get $a) (local.get $b)))
        (local.set $r_or (v128.or (local.get $a) (local.get $b)))
        (local.set $r_xor (v128.xor (local.get $a) (local.get $b)))
        (local.set $r_bsel (v128.bitselect (local.get $a) (local.get $b) (local.get $m)))

        ;; Verify 4 algebraic bitwise identities via v128.any_true(xor(lhs, rhs)) == 0:
        ;;   1. andnot(a, b) == and(a, not(b))
        ;;   2. bitselect(a, b, m) == or(and(a, m), andnot(b, m))
        ;;   3. not(or(a, b)) == and(not(a), not(b))
        ;;   4. xor(a, b) == or(andnot(a, b), andnot(b, a))
        (local.set $err
          (i32.or
            (i32.or
              (v128.any_true (v128.xor (local.get $r_andnot) (v128.and (local.get $a) (v128.not (local.get $b)))))
              (i32.shl
                (v128.any_true
                  (v128.xor
                    (local.get $r_bsel)
                    (v128.or (v128.and (local.get $a) (local.get $m)) (v128.andnot (local.get $b) (local.get $m)))))
                (i32.const 1)))
            (i32.or
              (i32.shl
                (v128.any_true
                  (v128.xor (v128.not (local.get $r_or)) (v128.and (local.get $r_not) (v128.not (local.get $b)))))
                (i32.const 2))
              (i32.shl
                (v128.any_true
                  (v128.xor (local.get $r_xor) (v128.or (local.get $r_andnot) (v128.andnot (local.get $b) (local.get $a)))))
                (i32.const 3)))))

        ;; Also record raw any_true truth table across ops
        (local.set $err
          (i32.or
            (local.get $err)
            (i32.shl
              (i32.or
                (v128.any_true (local.get $r_andnot))
                (i32.shl (v128.any_true (local.get $r_bsel)) (i32.const 1)))
              (i32.const 4))))

        (local.set $h (call $mix_v128 (local.get $h) (local.get $r_bsel)))
        (local.set $h (call $mix_v128 (local.get $h) (v128.xor (local.get $r_andnot) (local.get $r_and))))
        (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $err))))

        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br_if $inner (i32.lt_u (local.get $j) (i32.const 16)))
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $outer (i32.lt_u (local.get $i) (i32.const 16)))
    )

    ;; Walking-1 test across all 128 bit positions + exact-zero test for v128.any_true
    (local.set $h
      (call $mix64 (local.get $h) (i64.extend_i32_u (v128.any_true (v128.const i64x2 0 0)))))

    (local.set $bit (i32.const 0))
    (loop $walk128
      (if (i32.lt_u (local.get $bit) (i32.const 64))
        (then
          (local.set $w
            (i64x2.replace_lane 0
              (v128.const i64x2 0 0)
              (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $bit)))))
        )
        (else
          (local.set $w
            (i64x2.replace_lane 1
              (v128.const i64x2 0 0)
              (i64.shl (i64.const 1) (i64.extend_i32_u (i32.sub (local.get $bit) (i32.const 64))))))
        )
      )
      ;; Must be 1 for the single-bit vector, and 0 when cleared via andnot(w, w)
      (local.set $h
        (call $mix64
          (local.get $h)
          (i64.extend_i32_u
            (i32.or
              (v128.any_true (local.get $w))
              (i32.shl (v128.any_true (v128.andnot (local.get $w) (local.get $w))) (i32.const 1))))))

      (local.set $bit (i32.add (local.get $bit) (i32.const 1)))
      (br_if $walk128 (i32.lt_u (local.get $bit) (i32.const 128)))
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
      (call $prepare_buffers (local.get $round))
      (local.set $h (call $probe_load_variants (local.get $h)))
      (local.set $h (call $probe_all_lane_load_store (local.get $h)))
      (local.set $h (call $probe_bitwise_v128 (local.get $h)))

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $rounds (i32.lt_u (local.get $round) (i32.const 8)))
    )

    (local.get $h)
  )
)
