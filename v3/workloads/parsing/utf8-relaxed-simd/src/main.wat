(module
  ;; ==========================================================================
  ;; High-Speed UTF-8 Surrogate/Overlong Validator & Scalar Counter
  ;; using Wasm 3.0 Relaxed SIMD (i8x16.relaxed_swizzle, i8x16.relaxed_laneselect),
  ;; Extended Constant Expressions, and Bulk Memory.
  ;;
  ;; Implements the 16-byte SIMD Keiser-Lemire 3-table UTF-8 DFA lookup pipeline
  ;; with strict 0..15 swizzle index masking and canonical 0x00/0xFF masks for
  ;; i8x16.relaxed_laneselect so results are 100% bit-exact across V8 & Wasmtime.
  ;; ==========================================================================

  (memory 4)

  ;; ==========================================================================
  ;; Extended Constant Expressions (Wasm 3.0)
  ;; ==========================================================================
  (global $CORPUS_VALID_OFF i32 (i32.mul (i32.const 16) (i32.const 16)))      ;; 256
  (global $CORPUS_BAD_OFF   i32 (i32.mul (i32.const 1024) (i32.const 4)))    ;; 4096
  (global $TAIL_BUF         i32 (i32.mul (i32.const 1024) (i32.const 6)))    ;; 6144 (32 B)
  (global $STAGE_BUF        i32 (i32.mul (i32.const 1024) (i32.const 8)))    ;; 8192 (48 KB)
  (global $FNV64_OFFSET i64
    (i64.add
      (i64.mul (i64.const 7347990517828348321) (i64.const 2))
      (i64.const 1)))                                                        ;; 0xcbf29ce484222325
  (global $FNV64_PRIME i64
    (i64.add
      (i64.mul (i64.const 1099511627776) (i64.const 1))
      (i64.const 435)))                                                      ;; 0x100000001b3

  ;; ==========================================================================
  ;; Embedded Valid Multi-Script UTF-8 Corpus at offset 256 (len = 869 bytes)
  ;; Covers ASCII, Latin-1/diacritics, Greek, Cyrillic, Arabic, CJK, Hangul,
  ;; boundary codepoints (U+007F, U+0080, U+07FF, U+0800, U+D7FF, U+E000,
  ;; U+FFFF, U+10000, U+10FFFF), and 4-byte Emoji.
  ;; ==========================================================================
  (data (i32.const 256)
    "WebAssembly 3.0 Relaxed-SIMD UTF-8 Validator: fast ASCII lane scanning & full RFC 3629 compliance.\n"
    "European: caf\c3\a9 na\c3\afve r\c3\a9sum\c3\a9 \c3\9cbergr\c3\b6\c3\9fe \c5\bc\c3\b3\c5\82\c4\87 \c3\be\c3\b0\c3\a6\c3\b8\c3\a5 \c4\8d\c5\a1\c5\be.\n"
    "Greek & Cyrillic: \ce\91\ce\b8\ce\ae\ce\bd\ce\b1 \cf\86\ce\b9\ce\bb\ce\bf\cf\83\ce\bf\cf\86\ce\af\ce\b1 | \d0\9f\d1\80\d0\b8\d0\b2\d0\b5\d1\82 \d0\bc\d0\b8\d1\80 \d0\9a\d0\b8\d1\80\d0\b8\d0\bb\d0\bb\d0\b8\d1\86\d0\b0.\n"
    "Arabic & Hebrew: \d9\85\d8\b1\d8\ad\d8\a8\d8\a7 \d8\a8\d8\a7\d9\84\d8\b9\d8\a7\d9\84\d9\85 | \d7\a9\d7\9c\d7\95\d7\9d \d7\a2\d7\95\d7\9c\d7\9d.\n"
    "CJK & Hangul: \e6\97\a5\e6\9c\ac\e8\aa\9e\e3\81\ae\e6\96\87\e5\ad\97\e5\88\97 | \e4\b8\ad\e6\96\87\e7\bc\96\e7\a0\81\e6\b5\8b\e8\af\95 | \ed\95\9c\ea\b5\ad\ec\96\b4 \ec\9c\a0\eb\8b\88\ec\bd\94\eb\93\9c.\n"
    "4-Byte Emoji & Math: \f0\9f\9a\80\f0\9f\94\a5\f0\9f\8c\8d\f0\9f\92\bb\f0\9f\a6\80\f0\9f\90\8d \f0\9d\90\b4\f0\9d\90\b5\f0\9d\91\86\f0\9d\91\92.\n"
    "Boundaries: [\7f][\c2\80][\df\bf][\e0\a0\80][\ed\9f\bf][\ee\80\80][\ef\bf\bf][\f0\90\80\80][\f4\8f\bf\bf]!\n"
    "Pure ASCII fast path block: 0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_-./:=?&#@!%*+~()\n"
    "Second ASCII block for SIMD fast-skip verification: The quick brown fox jumps over the lazy dog 1234567890.\n"
    "\00"
  )

  ;; ==========================================================================
  ;; Invalid & Edge-Case UTF-8 Test Vectors at offset 4096
  ;; Format: [len: u8] [bytes...] ... terminated by len=0
  ;; ==========================================================================
  (data (i32.const 4096)
    ;; 1. Overlong 2-byte NUL: C0 80 (len=5)
    "\05ok\c0\80!"
    ;; 2. Overlong 2-byte C1 BF (len=5)
    "\05ab\c1\bfz"
    ;; 3. Overlong 3-byte E0 80 80 (len=6)
    "\06xx\e0\80\80y"
    ;; 4. Overlong 3-byte boundary E0 9F BF (len=6)
    "\06xx\e0\9f\bfy"
    ;; 5. Overlong 4-byte F0 80 80 80 (len=7)
    "\07ab\f0\80\80\80c"
    ;; 6. Overlong 4-byte boundary F0 8F BF BF (len=7)
    "\07ab\f0\8f\bf\bfc"
    ;; 7. UTF-16 high surrogate U+D800: ED A0 80 (len=7)
    "\07hi\ed\a0\80lo"
    ;; 8. UTF-16 mid surrogate U+DB00: ED AC 80 (len=7)
    "\07hi\ed\ac\80lo"
    ;; 9. UTF-16 low surrogate U+DFFF: ED BF BF (len=7)
    "\07hi\ed\bf\bflo"
    ;; 10. Above U+10FFFF: F4 90 80 80 (len=6)
    "\06>\f4\90\80\80<"
    ;; 11. Illegal lead F5 80 80 80 (len=6)
    "\06>\f5\80\80\80<"
    ;; 12. Illegal byte FF (len=4)
    "\04abc\ff"
    ;; 13. Stray continuation byte 80 (len=5)
    "\05ab\80cd"
    ;; 14. Truncated 2-byte at EOF (len=4)
    "\04abc\c2"
    ;; 15. Truncated 3-byte at EOF (len=5)
    "\05abc\e2\82"
    ;; 16. Truncated 4-byte at EOF (len=6)
    "\06abc\f0\9f\98"
    ;; 17. Missing continuation mid-stream (len=6)
    "\06a\e2\82xyz"
    ;; 18. Surrogate straddling 16-byte SIMD chunk boundary (offset 15..17, len=20)
    "\140123456789abcde\ed\a0\80xy"
    ;; 19. Overlong 4-byte straddling 16-byte SIMD chunk boundary (offset 14..17, len=20)
    "\140123456789abcd\f0\8f\bf\bfxy"
    ;; 20. VALID 4-byte emoji straddling 16-byte SIMD chunk boundary (offset 14..17, len=20)
    "\140123456789abcd\f0\9f\9a\80xy"
    ;; 21. VALID U+D7FF & U+E000 flanking surrogates across chunk boundary (len=22)
    "\160123456789abcd\ed\9f\bf\ee\80\80xy"
    ;; Terminator
    "\00"
  )

  ;; ==========================================================================
  ;; Keiser-Lemire 16-Byte SIMD UTF-8 Validation Step
  ;; Returns (error_vec: v128) where non-zero lane bits indicate exact UTF-8
  ;; error class (TOO_SHORT=0x01, TOO_LONG=0x02, OVERLONG_3=0x04, SURROGATE=0x08,
  ;; OVERLONG_2=0x10, TOO_LARGE=0x20, OVERLONG_4/TOO_LARGE_1000=0x40, TWO_CONTS=0x80).
  ;;
  ;; Uses i8x16.relaxed_swizzle (indices masked to 0..15) and
  ;; i8x16.relaxed_laneselect (canonical 0x00/0xFF comparison masks).
  ;; ==========================================================================
  (func $validate_block_step
    (param $prev v128)
    (param $cur v128)
    (result v128)
    (local $prev1 v128)
    (local $prev2 v128)
    (local $prev3 v128)
    (local $idx_hi v128)
    (local $idx_lo v128)
    (local $cur_hi v128)
    (local $t1 v128)
    (local $t2 v128)
    (local $t3 v128)
    (local $sc v128)
    (local $is_3_or_4 v128)
    (local $must_cont v128)

    ;; Shift bytes across 16-byte boundary
    (local.set $prev1
      (i8x16.shuffle 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30
        (local.get $prev) (local.get $cur)))
    (local.set $prev2
      (i8x16.shuffle 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29
        (local.get $prev) (local.get $cur)))
    (local.set $prev3
      (i8x16.shuffle 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28
        (local.get $prev) (local.get $cur)))

    ;; Extract strictly 0..15 nibble indices so relaxed_swizzle is 100% deterministic
    (local.set $idx_hi (i8x16.shr_u (local.get $prev1) (i32.const 4)))
    (local.set $idx_lo (v128.and (local.get $prev1) (v128.const i8x16 0x0f 0x0f 0x0f 0x0f 0x0f 0x0f 0x0f 0x0f 0x0f 0x0f 0x0f 0x0f 0x0f 0x0f 0x0f 0x0f)))
    (local.set $cur_hi (i8x16.shr_u (local.get $cur) (i32.const 4)))

    ;; 3-table Keiser-Lemire lookup via i8x16.relaxed_swizzle
    (local.set $t1
      (i8x16.relaxed_swizzle
        (v128.const i8x16 0x02 0x02 0x02 0x02 0x02 0x02 0x02 0x02 0x80 0x80 0x80 0x80 0x11 0x01 0x0d 0x61)
        (local.get $idx_hi)))
    (local.set $t2
      (i8x16.relaxed_swizzle
        (v128.const i8x16 0xd7 0x93 0x83 0x83 0xa3 0xe3 0xe3 0xe3 0xe3 0xe3 0xe3 0xe3 0xe3 0xeb 0xe3 0xe3)
        (local.get $idx_lo)))
    (local.set $t3
      (i8x16.relaxed_swizzle
        (v128.const i8x16 0x01 0x01 0x01 0x01 0x01 0x01 0x01 0x01 0xd6 0xb6 0xba 0xba 0x01 0x01 0x01 0x01)
        (local.get $cur_hi)))

    (local.set $sc (v128.and (v128.and (local.get $t1) (local.get $t2)) (local.get $t3)))

    ;; Identify lanes that MUST be 3rd or 4th continuation bytes (prev2 >= 0xE0 || prev3 >= 0xF0)
    (local.set $is_3_or_4
      (v128.or
        (i8x16.ge_u (local.get $prev2) (v128.const i8x16 0xe0 0xe0 0xe0 0xe0 0xe0 0xe0 0xe0 0xe0 0xe0 0xe0 0xe0 0xe0 0xe0 0xe0 0xe0 0xe0))
        (i8x16.ge_u (local.get $prev3) (v128.const i8x16 0xf0 0xf0 0xf0 0xf0 0xf0 0xf0 0xf0 0xf0 0xf0 0xf0 0xf0 0xf0 0xf0 0xf0 0xf0 0xf0))))

    ;; Select 0x80 (TWO_CONTS) vs 0x00 using i8x16.relaxed_laneselect with canonical comparison mask
    (local.set $must_cont
      (i8x16.relaxed_laneselect
        (v128.const i8x16 0x80 0x80 0x80 0x80 0x80 0x80 0x80 0x80 0x80 0x80 0x80 0x80 0x80 0x80 0x80 0x80)
        (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
        (local.get $is_3_or_4)))

    ;; XOR clears TWO_CONTS when a 3rd/4th continuation is present and sets it if missing
    (v128.xor (local.get $sc) (local.get $must_cont))
  )

  ;; ==========================================================================
  ;; Count Unicode Scalar Values in a 16-Byte Chunk (with optional active mask)
  ;; A UTF-8 byte starts a scalar value iff (byte & 0xC0) != 0x80, i.e.,
  ;; signed i8 > -65. Uses i8x16.relaxed_laneselect to map valid starts to 1
  ;; and continuation/inactive lanes to 0, then horizontally reduces.
  ;; ==========================================================================
  (func $count_scalars_16 (param $v v128) (param $active_mask v128) (result i32)
    (local $is_start v128)
    (local $ones v128)
    (local $sum16 v128)
    (local $sum32 v128)

    (local.set $is_start
      (v128.and
        (i8x16.gt_s (local.get $v) (v128.const i8x16 -65 -65 -65 -65 -65 -65 -65 -65 -65 -65 -65 -65 -65 -65 -65 -65))
        (local.get $active_mask)))

    (local.set $ones
      (i8x16.relaxed_laneselect
        (v128.const i8x16 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1)
        (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
        (local.get $is_start)))

    (local.set $sum16 (i16x8.extadd_pairwise_i8x16_u (local.get $ones)))
    (local.set $sum32 (i32x4.extadd_pairwise_i16x8_u (local.get $sum16)))
    (i32.add
      (i32.add (i32x4.extract_lane 0 (local.get $sum32)) (i32x4.extract_lane 1 (local.get $sum32)))
      (i32.add (i32x4.extract_lane 2 (local.get $sum32)) (i32x4.extract_lane 3 (local.get $sum32))))
  )

  ;; ==========================================================================
  ;; Check whether chunk ends with an incomplete multibyte lead byte:
  ;; lane 13 >= 0xF0, lane 14 >= 0xE0, or lane 15 >= 0xC0
  ;; Uses i8x16.relaxed_laneselect against per-lane thresholds.
  ;; ==========================================================================
  (func $chunk_incomplete_mask (param $v v128) (result i32)
    (local $over v128)
    (local $flagged v128)
    (local.set $over
      (i8x16.ge_u
        (local.get $v)
        (v128.const i8x16 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xf0 0xe0 0xc0)))
    ;; Mask lanes 0..12 to 0 using relaxed_laneselect (only lanes 13..15 can start an incomplete sequence)
    (local.set $flagged
      (i8x16.relaxed_laneselect
        (local.get $over)
        (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
        (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0xff 0xff 0xff)))
    (i8x16.bitmask (local.get $flagged))
  )

  ;; ==========================================================================
  ;; Validate UTF-8 Byte Slice [ptr, ptr+len)
  ;; Returns multi-value: (error_bits: i32, scalar_count: i32, ascii_blocks: i32)
  ;;   error_bits == 0 iff the slice is 100% valid RFC 3629 UTF-8.
  ;; ==========================================================================
  (func $validate_utf8 (param $ptr i32) (param $len i32) (result i32 i32 i32)
    (local $pos i32)
    (local $full_end i32)
    (local $rem i32)
    (local $prev v128)
    (local $cur v128)
    (local $err_acc v128)
    (local $prev_incomp i32)
    (local $scalars i32)
    (local $ascii_blocks i32)
    (local $active_mask v128)
    (local $err_or i32)

    (local.set $pos (local.get $ptr))
    (local.set $rem (i32.and (local.get $len) (i32.const 15)))
    (local.set $full_end (i32.add (local.get $ptr) (i32.sub (local.get $len) (local.get $rem))))
    (local.set $prev (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))
    (local.set $err_acc (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))
    (local.set $prev_incomp (i32.const 0))
    (local.set $scalars (i32.const 0))
    (local.set $ascii_blocks (i32.const 0))

    ;; Main 16-byte SIMD loop
    (block $main_done
      (loop $main_loop
        (br_if $main_done (i32.ge_u (local.get $pos) (local.get $full_end)))
        (local.set $cur (v128.load (local.get $pos)))

        ;; Fast ASCII lane skip when chunk has no high bits AND previous chunk was complete
        (if (i32.eqz (i32.or (i8x16.bitmask (local.get $cur)) (local.get $prev_incomp)))
          (then
            (local.set $scalars (i32.add (local.get $scalars) (i32.const 16)))
            (local.set $ascii_blocks (i32.add (local.get $ascii_blocks) (i32.const 1)))
          )
          (else
            (local.set $err_acc
              (v128.or (local.get $err_acc) (call $validate_block_step (local.get $prev) (local.get $cur))))
            (local.set $scalars
              (i32.add (local.get $scalars)
                (call $count_scalars_16
                  (local.get $cur)
                  (v128.const i8x16 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff 0xff))))
            (local.set $prev_incomp (call $chunk_incomplete_mask (local.get $cur)))
          )
        )

        (local.set $prev (local.get $cur))
        (local.set $pos (i32.add (local.get $pos) (i32.const 16)))
        (br $main_loop)
      )
    )

    ;; Tail handling via bulk-memory fill + copy + zero-flush chunk
    (memory.fill (global.get $TAIL_BUF) (i32.const 0) (i32.const 32))
    (if (i32.gt_u (local.get $rem) (i32.const 0))
      (then
        (memory.copy (global.get $TAIL_BUF) (local.get $full_end) (local.get $rem))
        (local.set $cur (v128.load (global.get $TAIL_BUF)))
        (local.set $err_acc
          (v128.or (local.get $err_acc) (call $validate_block_step (local.get $prev) (local.get $cur))))

        ;; Count only lanes < rem using lane index comparison mask
        (local.set $active_mask
          (i8x16.lt_u
            (v128.const i8x16 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15)
            (i8x16.splat (local.get $rem))))
        (local.set $scalars
          (i32.add (local.get $scalars) (call $count_scalars_16 (local.get $cur) (local.get $active_mask))))

        ;; Flush any incomplete sequence ending in the last 3 bytes of tail chunk
        (local.set $err_acc
          (v128.or (local.get $err_acc)
            (call $validate_block_step (local.get $cur) (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))))
      )
      (else
        ;; Flush any incomplete sequence ending in the last full 16-byte chunk
        (if (local.get $prev_incomp)
          (then
            (local.set $err_acc
              (v128.or (local.get $err_acc)
                (call $validate_block_step (local.get $prev) (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))))
          )
        )
      )
    )

    ;; Reduce 16 error lanes via bitwise OR to get exact combined error bitmask (0 = valid)
    (local.set $err_or
      (i32.or
        (i32.or (i32x4.extract_lane 0 (local.get $err_acc)) (i32x4.extract_lane 1 (local.get $err_acc)))
        (i32.or (i32x4.extract_lane 2 (local.get $err_acc)) (i32x4.extract_lane 3 (local.get $err_acc)))))
    (local.set $err_or (i32.or (local.get $err_or) (i32.shr_u (local.get $err_or) (i32.const 16))))
    (local.set $err_or (i32.and (i32.or (local.get $err_or) (i32.shr_u (local.get $err_or) (i32.const 8))) (i32.const 255)))

    (local.get $err_or)
    (local.get $scalars)
    (local.get $ascii_blocks)
  )

  ;; ==========================================================================
  ;; FNV-1a 64-bit Mixing Helper
  ;; ==========================================================================
  (func $mix (param $h i64) (param $v i32) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (i64.extend_i32_u (local.get $v)))
      (global.get $FNV64_PRIME))
  )

  ;; ==========================================================================
  ;; Measure NUL-terminated embedded corpus length
  ;; ==========================================================================
  (func $cstrlen (param $p i32) (result i32)
    (local $cur i32)
    (local.set $cur (local.get $p))
    (block $done
      (loop $lp
        (br_if $done (i32.eqz (i32.load8_u (local.get $cur))))
        (local.set $cur (i32.add (local.get $cur) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.sub (local.get $cur) (local.get $p))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (pure, idempotent, zero imports)
  ;; 1. Stages a ~44 KB multi-script UTF-8 buffer via bulk-memory memory.copy
  ;;    with varying byte alignments (offsets 0..15) so multi-byte sequences
  ;;    straddle every possible 16-byte SIMD lane offset, validating & counting
  ;;    Unicode scalar values across 24 passes (~1 MB total validated).
  ;; 2. Validates all 21 adversarial invalid & boundary test vectors (overlongs,
  ;;    surrogates, >U+10FFFF, truncated sequences, chunk-straddling cases)
  ;;    across 64 rounds and folds exact error flags + counts into the checksum.
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $acc i64)
    (local $corpus_len i32)
    (local $stage_len i32)
    (local $i i32)
    (local $round i32)
    (local $err i32)
    (local $scalars i32)
    (local $ascii_blks i32)
    (local $p i32)
    (local $vlen i32)
    (local $valid_vecs i32)
    (local $invalid_vecs i32)

    (local.set $acc (global.get $FNV64_OFFSET))
    (local.set $corpus_len (call $cstrlen (global.get $CORPUS_VALID_OFF)))

    ;; Assemble ~44 KB staged multi-script UTF-8 buffer with bulk-memory copy
    (local.set $stage_len (i32.const 0))
    (local.set $i (i32.const 0))
    (block $build_done
      (loop $build_lp
        (br_if $build_done (i32.ge_u (local.get $i) (i32.const 48)))
        (memory.copy
          (i32.add (global.get $STAGE_BUF) (local.get $stage_len))
          (global.get $CORPUS_VALID_OFF)
          (local.get $corpus_len))
        (local.set $stage_len (i32.add (local.get $stage_len) (local.get $corpus_len)))
        ;; Insert 1..3 ASCII spaces between copies to shift 16-byte alignment across copies
        (local.set $vlen (i32.add (i32.const 1) (i32.and (local.get $i) (i32.const 3))))
        (memory.fill
          (i32.add (global.get $STAGE_BUF) (local.get $stage_len))
          (i32.const 32)
          (local.get $vlen))
        (local.set $stage_len (i32.add (local.get $stage_len) (local.get $vlen)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $build_lp)
      )
    )

    ;; Phase 1: Validate staged multi-script buffer 24 times (at varying valid ASCII prefixes)
    (local.set $round (i32.const 0))
    (block $p1_done
      (loop $p1_lp
        (br_if $p1_done (i32.ge_u (local.get $round) (i32.const 24)))
        ;; Shift start by 0..15 ASCII bytes (first 99 bytes of corpus are pure ASCII)
        (local.set $i (i32.and (local.get $round) (i32.const 15)))
        (call $validate_utf8
          (i32.add (global.get $STAGE_BUF) (local.get $i))
          (i32.sub (local.get $stage_len) (local.get $i)))
        (local.set $ascii_blks)
        (local.set $scalars)
        (local.set $err)

        (local.set $acc (call $mix (local.get $acc) (local.get $err)))
        (local.set $acc (call $mix (local.get $acc) (local.get $scalars)))
        (local.set $acc (call $mix (local.get $acc) (local.get $ascii_blks)))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $p1_lp)
      )
    )

    ;; Phase 2: Validate all 21 adversarial invalid/surrogate/overlong/boundary vectors (64 rounds)
    (local.set $valid_vecs (i32.const 0))
    (local.set $invalid_vecs (i32.const 0))
    (local.set $round (i32.const 0))
    (block $p2_done
      (loop $p2_lp
        (br_if $p2_done (i32.ge_u (local.get $round) (i32.const 64)))
        (local.set $p (global.get $CORPUS_BAD_OFF))
        (block $vec_done
          (loop $vec_lp
            (local.set $vlen (i32.load8_u (local.get $p)))
            (br_if $vec_done (i32.eqz (local.get $vlen)))
            (local.set $p (i32.add (local.get $p) (i32.const 1)))

            (call $validate_utf8 (local.get $p) (local.get $vlen))
            (local.set $ascii_blks)
            (local.set $scalars)
            (local.set $err)

            (if (i32.eqz (local.get $err))
              (then (local.set $valid_vecs (i32.add (local.get $valid_vecs) (i32.const 1))))
              (else (local.set $invalid_vecs (i32.add (local.get $invalid_vecs) (i32.const 1))))
            )

            (local.set $acc (call $mix (local.get $acc) (local.get $err)))
            (local.set $acc (call $mix (local.get $acc) (local.get $scalars)))
            (local.set $p (i32.add (local.get $p) (local.get $vlen)))
            (br $vec_lp)
          )
        )
        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $p2_lp)
      )
    )

    ;; Expected: 2 valid boundary vectors * 64 = 128 valid, 19 invalid vectors * 64 = 1216 invalid
    (local.set $acc (call $mix (local.get $acc) (local.get $valid_vecs)))
    (local.set $acc (call $mix (local.get $acc) (local.get $invalid_vecs)))
    (local.get $acc)
  )
)
