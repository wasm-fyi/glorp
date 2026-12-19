(module
  ;; ==========================================================================
  ;; branch-hint-pgo-pass: Profile-Guided Optimization (PGO) pass emitting
  ;; canonical Wasm 3.0 `metadata.code.branch_hint` custom sections.
  ;;
  ;; Uses Wasm 3.0 features:
  ;;   - branch-hinting (`@metadata.code.branch_hint`)
  ;;   - multi-memory ($cfg_mem = memory 0, $out_mem = memory 1)
  ;; ==========================================================================

  ;; Memory 0: CFG branch-site descriptors, simulated profile counters, scratch
  (memory $cfg_mem 4)
  ;; Memory 1: Emitted binary `metadata.code.branch_hint` payload & section
  (memory $out_mem 2)

  ;; Canonical custom section name at $cfg_mem[0..25]
  (data (memory $cfg_mem) (i32.const 0) "metadata.code.branch_hint")

  ;; Layout constants in $cfg_mem:
  ;;   0x0000: "metadata.code.branch_hint" (25 bytes)
  ;;   0x0100: function metadata table (64 * 16 = 1024 bytes)
  ;;           [+0: site_start, +4: site_count, +8: hotness_tier, +12: exec_iters]
  ;;   0x0800: branch-site table (up to 3072 sites * 24 bytes = 73728 bytes)
  ;;           [+0: func_idx, +4: code_offset, +8: branch_kind,
  ;;            +12: loop_depth, +16: taken_cnt, +20: not_taken_cnt]
  ;;   0x14000: per-function scratch hint array (max 128 * 8 bytes)
  ;;           [+0: code_offset, +4: hint_val]
  ;;
  ;; Layout constants in $out_mem:
  ;;   0x0000: temporary encoded function-entries payload (without func_count)
  ;;   0x8000: complete canonical custom section (id + len + name + count + body)

  (global $FN_TBL i32 (i32.const 0x0100))
  (global $SITE_TBL i32 (i32.const 0x0800))
  (global $SCRATCH_HINTS i32 (i32.const 0x14000))
  (global $OUT_BODY i32 (i32.const 0x0000))
  (global $OUT_SEC i32 (i32.const 0x8000))
  (global $NUM_FUNCS i32 (i32.const 64))

  ;; Mutable PRNG & pass state (reset on every benchmark() call)
  (global $rng (mut i32) (i32.const 0))
  (global $total_sites (mut i32) (i32.const 0))
  (global $annotated_funcs (mut i32) (i32.const 0))
  (global $body_len (mut i32) (i32.const 0))
  (global $sec_len (mut i32) (i32.const 0))

  ;; --------------------------------------------------------------------------
  ;; Deterministic xorshift32 PRNG
  ;; --------------------------------------------------------------------------
  (func $next_rand (result i32)
    (local $x i32)
    (local.set $x (global.get $rng))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
    (global.set $rng (local.get $x))
    (local.get $x)
  )

  ;; --------------------------------------------------------------------------
  ;; ULEB128 encoder into $out_mem at $pos; returns new $pos
  ;; --------------------------------------------------------------------------
  (func $write_uleb128 (param $pos i32) (param $val i32) (result i32)
    (local $byte i32)
    (loop $l
      (local.set $byte (i32.and (local.get $val) (i32.const 0x7f)))
      (local.set $val (i32.shr_u (local.get $val) (i32.const 7)))
      (i32.ne (local.get $val) (i32.const 0))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (i32.store8 $out_mem (local.get $pos) (i32.or (local.get $byte) (i32.const 0x80)))
          (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
          (br $l)
        )
        (else
          (i32.store8 $out_mem (local.get $pos) (local.get $byte))
          (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        )
      )
    )
    (local.get $pos)
  )

  ;; --------------------------------------------------------------------------
  ;; ULEB128 decoder from $out_mem at $pos; returns (value, new_pos)
  ;; --------------------------------------------------------------------------
  (func $read_uleb128 (param $pos i32) (result i32 i32)
    (local $res i32)
    (local $shift i32)
    (local $b i32)
    (loop $l
      (local.set $b (i32.load8_u $out_mem (local.get $pos)))
      (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
      (local.set $res
        (i32.or (local.get $res)
          (i32.shl (i32.and (local.get $b) (i32.const 0x7f)) (local.get $shift))))
      (local.set $shift (i32.add (local.get $shift) (i32.const 7)))
      (i32.and (local.get $b) (i32.const 0x80))
      (@metadata.code.branch_hint "\00")
      (br_if $l)
    )
    (local.get $res)
    (local.get $pos)
  )

  ;; --------------------------------------------------------------------------
  ;; Stage 1: Synthesize 64-function CFG and collect simulated edge profiles
  ;; --------------------------------------------------------------------------
  (func $build_cfg_and_profile (param $round i32)
    (local $f i32)
    (local $fn_ptr i32)
    (local $site_idx i32)
    (local $site_ptr i32)
    (local $nsites i32)
    (local $i i32)
    (local $r i32)
    (local $off i32)
    (local $kind i32)
    (local $depth i32)
    (local $tier i32)
    (local $iters i32)
    (local $taken i32)
    (local $not_taken i32)
    (local $s i32)
    (local $roll i32)
    (local $thresh i32)

    (local.set $site_idx (i32.const 0))
    (local.set $f (i32.const 0))

    (loop $fn_loop
      (local.set $fn_ptr (i32.add (global.get $FN_TBL) (i32.shl (local.get $f) (i32.const 4))))
      (local.set $r (call $next_rand))
      ;; 16..47 branch sites per function
      (local.set $nsites (i32.add (i32.const 16) (i32.and (local.get $r) (i32.const 31))))
      ;; Function hotness tier: 0=cold, 1=warm, 2=hot, 3=superhot
      (local.set $tier (i32.and (i32.shr_u (local.get $r) (i32.const 8)) (i32.const 3)))
      (local.set $iters
        (i32.shl (i32.const 12) (local.get $tier))) ;; 12, 24, 48, or 96 trace samples

      (i32.store $cfg_mem (local.get $fn_ptr) (local.get $site_idx))
      (i32.store $cfg_mem (i32.add (local.get $fn_ptr) (i32.const 4)) (local.get $nsites))
      (i32.store $cfg_mem (i32.add (local.get $fn_ptr) (i32.const 8)) (local.get $tier))
      (i32.store $cfg_mem (i32.add (local.get $fn_ptr) (i32.const 12)) (local.get $iters))

      (local.set $off (i32.add (i32.const 8) (i32.and (local.get $round) (i32.const 7))))
      (local.set $i (i32.const 0))
      (loop $site_loop
        (local.set $r (call $next_rand))
        ;; Bytecode offsets advance nonlinearly; every 5th site swaps order slightly
        ;; so the PGO emitter must sort offsets canonically.
        (local.set $off (i32.add (local.get $off) (i32.add (i32.const 7) (i32.and (local.get $r) (i32.const 31)))))
        ;; Branch kind:
        ;;   0 = loop backedge (strongly taken ~95%)
        ;;   1 = bounds/trap guard (strongly not-taken ~96%)
        ;;   2 = fast-path check (strongly taken ~91%)
        ;;   3 = data-dependent 50/50 branch (unbiased -> no hint)
        ;;   4 = cold error handler (strongly not-taken ~94%)
        (local.set $kind (i32.rem_u (i32.shr_u (local.get $r) (i32.const 6)) (i32.const 5)))
        (local.set $depth (i32.and (i32.shr_u (local.get $r) (i32.const 12)) (i32.const 3)))

        ;; Simulate edge execution counts for this branch site
        (local.set $taken (i32.const 0))
        (local.set $not_taken (i32.const 0))

        ;; Determine taken probability out of 256 based on branch kind
        (if (i32.eq (local.get $kind) (i32.const 0))
          (then (local.set $thresh (i32.const 244))) ;; 95.3% taken
          (else
            (if (i32.eq (local.get $kind) (i32.const 1))
              (then (local.set $thresh (i32.const 10))) ;; 3.9% taken
              (else
                (if (i32.eq (local.get $kind) (i32.const 2))
                  (then (local.set $thresh (i32.const 234))) ;; 91.4% taken
                  (else
                    (if (i32.eq (local.get $kind) (i32.const 3))
                      (then (local.set $thresh (i32.const 128))) ;; 50.0% unbiased
                      (else (local.set $thresh (i32.const 16))) ;; 6.25% taken
                    )
                  )
                )
              )
            )
          )
        )

        ;; Accumulate simulated execution trace weighted by loop_depth
        (local.set $s (i32.mul (local.get $iters) (i32.add (local.get $depth) (i32.const 1))))
        (loop $sample_loop
          (local.set $roll (i32.and (call $next_rand) (i32.const 255)))
          (i32.lt_u (local.get $roll) (local.get $thresh))
          (@metadata.code.branch_hint "\01")
          (if
            (then
              (local.set $taken (i32.add (local.get $taken) (i32.const 1)))
            )
            (else
              (local.set $not_taken (i32.add (local.get $not_taken) (i32.const 1)))
            )
          )
          (local.set $s (i32.sub (local.get $s) (i32.const 1)))
          (i32.gt_s (local.get $s) (i32.const 0))
          (@metadata.code.branch_hint "\01")
          (br_if $sample_loop)
        )

        ;; Store site descriptor in $cfg_mem (24 bytes/site)
        (local.set $site_ptr (i32.add (global.get $SITE_TBL) (i32.mul (local.get $site_idx) (i32.const 24))))
        (i32.store $cfg_mem (local.get $site_ptr) (local.get $f))
        ;; Introduce controlled out-of-order bytecode offset jitter for CFG layout vs binary order
        (i32.store $cfg_mem (i32.add (local.get $site_ptr) (i32.const 4))
          (i32.xor (local.get $off) (i32.and (i32.shl (local.get $i) (i32.const 2)) (i32.const 0x1c))))
        (i32.store $cfg_mem (i32.add (local.get $site_ptr) (i32.const 8)) (local.get $kind))
        (i32.store $cfg_mem (i32.add (local.get $site_ptr) (i32.const 12)) (local.get $depth))
        (i32.store $cfg_mem (i32.add (local.get $site_ptr) (i32.const 16)) (local.get $taken))
        (i32.store $cfg_mem (i32.add (local.get $site_ptr) (i32.const 20)) (local.get $not_taken))

        (local.set $site_idx (i32.add (local.get $site_idx) (i32.const 1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (i32.lt_u (local.get $i) (local.get $nsites))
        (@metadata.code.branch_hint "\01")
        (br_if $site_loop)
      )

      (local.set $f (i32.add (local.get $f) (i32.const 1)))
      (i32.lt_u (local.get $f) (global.get $NUM_FUNCS))
      (@metadata.code.branch_hint "\01")
      (br_if $fn_loop)
    )
    (global.set $total_sites (local.get $site_idx))
  )

  ;; --------------------------------------------------------------------------
  ;; Insertion sort on $cfg_mem[$SCRATCH_HINTS .. +n*8] by ascending code_offset
  ;; Returns deduplicated count.
  ;; --------------------------------------------------------------------------
  (func $sort_and_dedup_hints (param $n i32) (result i32)
    (local $i i32)
    (local $j i32)
    (local $key_off i32)
    (local $key_hint i32)
    (local $cur_off i32)
    (local $ptr i32)
    (local $out_idx i32)
    (local $prev_off i32)

    (i32.le_u (local.get $n) (i32.const 1))
    (@metadata.code.branch_hint "\00")
    (if (then (return (local.get $n))))

    ;; Insertion sort
    (local.set $i (i32.const 1))
    (loop $outer
      (local.set $ptr (i32.add (global.get $SCRATCH_HINTS) (i32.shl (local.get $i) (i32.const 3))))
      (local.set $key_off (i32.load $cfg_mem (local.get $ptr)))
      (local.set $key_hint (i32.load $cfg_mem (i32.add (local.get $ptr) (i32.const 4))))
      (local.set $j (i32.sub (local.get $i) (i32.const 1)))
      (block $done_inner
        (loop $inner
          (i32.lt_s (local.get $j) (i32.const 0))
          (@metadata.code.branch_hint "\00")
          (br_if $done_inner)
          (local.set $ptr (i32.add (global.get $SCRATCH_HINTS) (i32.shl (local.get $j) (i32.const 3))))
          (local.set $cur_off (i32.load $cfg_mem (local.get $ptr)))
          (i32.le_u (local.get $cur_off) (local.get $key_off))
          (@metadata.code.branch_hint "\01")
          (br_if $done_inner)
          ;; Shift entry j -> j+1
          (i32.store $cfg_mem (i32.add (local.get $ptr) (i32.const 8)) (local.get $cur_off))
          (i32.store $cfg_mem (i32.add (local.get $ptr) (i32.const 12))
            (i32.load $cfg_mem (i32.add (local.get $ptr) (i32.const 4))))
          (local.set $j (i32.sub (local.get $j) (i32.const 1)))
          (br $inner)
        )
      )
      (local.set $ptr (i32.add (global.get $SCRATCH_HINTS) (i32.shl (i32.add (local.get $j) (i32.const 1)) (i32.const 3))))
      (i32.store $cfg_mem (local.get $ptr) (local.get $key_off))
      (i32.store $cfg_mem (i32.add (local.get $ptr) (i32.const 4)) (local.get $key_hint))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (local.get $n))
      (@metadata.code.branch_hint "\01")
      (br_if $outer)
    )

    ;; Deduplicate identical offsets (keep first) so offsets are strictly ascending
    (local.set $out_idx (i32.const 1))
    (local.set $prev_off (i32.load $cfg_mem (global.get $SCRATCH_HINTS)))
    (local.set $i (i32.const 1))
    (loop $dedup
      (local.set $ptr (i32.add (global.get $SCRATCH_HINTS) (i32.shl (local.get $i) (i32.const 3))))
      (local.set $cur_off (i32.load $cfg_mem (local.get $ptr)))
      (i32.gt_u (local.get $cur_off) (local.get $prev_off))
      (@metadata.code.branch_hint "\01")
      (if
        (then
          (local.set $prev_off (local.get $cur_off))
          (i32.store $cfg_mem
            (i32.add (global.get $SCRATCH_HINTS) (i32.shl (local.get $out_idx) (i32.const 3)))
            (local.get $cur_off))
          (i32.store $cfg_mem
            (i32.add (global.get $SCRATCH_HINTS) (i32.add (i32.shl (local.get $out_idx) (i32.const 3)) (i32.const 4)))
            (i32.load $cfg_mem (i32.add (local.get $ptr) (i32.const 4))))
          (local.set $out_idx (i32.add (local.get $out_idx) (i32.const 1)))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (local.get $n))
      (@metadata.code.branch_hint "\01")
      (br_if $dedup)
    )
    (local.get $out_idx)
  )

  ;; --------------------------------------------------------------------------
  ;; Stage 2: PGO pass - classify hot biased branches & encode function entries
  ;; into $out_mem[$OUT_BODY..]
  ;; --------------------------------------------------------------------------
  (func $run_pgo_pass
    (local $f i32)
    (local $fn_ptr i32)
    (local $start i32)
    (local $count i32)
    (local $i i32)
    (local $site_ptr i32)
    (local $taken i32)
    (local $not_taken i32)
    (local $total i32)
    (local $depth i32)
    (local $min_samples i32)
    (local $hint_cnt i32)
    (local $hptr i32)
    (local $out_pos i32)
    (local $ann_funcs i32)

    (local.set $out_pos (global.get $OUT_BODY))
    (local.set $ann_funcs (i32.const 0))
    (local.set $f (i32.const 0))

    (loop $fn_loop
      (local.set $fn_ptr (i32.add (global.get $FN_TBL) (i32.shl (local.get $f) (i32.const 4))))
      (local.set $start (i32.load $cfg_mem (local.get $fn_ptr)))
      (local.set $count (i32.load $cfg_mem (i32.add (local.get $fn_ptr) (i32.const 4))))
      (local.set $hint_cnt (i32.const 0))

      ;; Collect qualifying hints for function $f
      (local.set $i (i32.const 0))
      (loop $site_loop
        (local.set $site_ptr
          (i32.add (global.get $SITE_TBL) (i32.mul (i32.add (local.get $start) (local.get $i)) (i32.const 24))))
        (local.set $depth (i32.load $cfg_mem (i32.add (local.get $site_ptr) (i32.const 12))))
        (local.set $taken (i32.load $cfg_mem (i32.add (local.get $site_ptr) (i32.const 16))))
        (local.set $not_taken (i32.load $cfg_mem (i32.add (local.get $site_ptr) (i32.const 20))))
        (local.set $total (i32.add (local.get $taken) (local.get $not_taken)))

        ;; Confidence threshold scales down slightly for deeper hot loops
        (local.set $min_samples (i32.shr_u (i32.const 32) (i32.and (local.get $depth) (i32.const 1))))
        (i32.ge_u (local.get $total) (local.get $min_samples))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            ;; Likely if taken >= 86% of samples
            (i32.ge_u (i32.mul (local.get $taken) (i32.const 100)) (i32.mul (local.get $total) (i32.const 86)))
            (@metadata.code.branch_hint "\00")
            (if
              (then
                (local.set $hptr (i32.add (global.get $SCRATCH_HINTS) (i32.shl (local.get $hint_cnt) (i32.const 3))))
                (i32.store $cfg_mem (local.get $hptr) (i32.load $cfg_mem (i32.add (local.get $site_ptr) (i32.const 4))))
                (i32.store $cfg_mem (i32.add (local.get $hptr) (i32.const 4)) (i32.const 1))
                (local.set $hint_cnt (i32.add (local.get $hint_cnt) (i32.const 1)))
              )
              (else
                ;; Unlikely if not_taken >= 86% of samples
                (i32.ge_u (i32.mul (local.get $not_taken) (i32.const 100)) (i32.mul (local.get $total) (i32.const 86)))
                (@metadata.code.branch_hint "\00")
                (if
                  (then
                    (local.set $hptr (i32.add (global.get $SCRATCH_HINTS) (i32.shl (local.get $hint_cnt) (i32.const 3))))
                    (i32.store $cfg_mem (local.get $hptr) (i32.load $cfg_mem (i32.add (local.get $site_ptr) (i32.const 4))))
                    (i32.store $cfg_mem (i32.add (local.get $hptr) (i32.const 4)) (i32.const 0))
                    (local.set $hint_cnt (i32.add (local.get $hint_cnt) (i32.const 1)))
                  )
                )
              )
            )
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (i32.lt_u (local.get $i) (local.get $count))
        (@metadata.code.branch_hint "\01")
        (br_if $site_loop)
      )

      ;; Emit sorted, deduplicated hints for function $f into $out_mem
      (i32.gt_u (local.get $hint_cnt) (i32.const 0))
      (@metadata.code.branch_hint "\01")
      (if
        (then
          (local.set $hint_cnt (call $sort_and_dedup_hints (local.get $hint_cnt)))
          (local.set $ann_funcs (i32.add (local.get $ann_funcs) (i32.const 1)))
          ;; func_idx
          (local.set $out_pos (call $write_uleb128 (local.get $out_pos) (local.get $f)))
          ;; hint_vec count
          (local.set $out_pos (call $write_uleb128 (local.get $out_pos) (local.get $hint_cnt)))
          (local.set $i (i32.const 0))
          (loop $emit_loop
            (local.set $hptr (i32.add (global.get $SCRATCH_HINTS) (i32.shl (local.get $i) (i32.const 3))))
            ;; offset (ULEB128)
            (local.set $out_pos (call $write_uleb128 (local.get $out_pos) (i32.load $cfg_mem (local.get $hptr))))
            ;; reserved_len = 0x01
            (i32.store8 $out_mem (local.get $out_pos) (i32.const 1))
            ;; hint_value = 0x00 or 0x01
            (i32.store8 $out_mem (i32.add (local.get $out_pos) (i32.const 1))
              (i32.load $cfg_mem (i32.add (local.get $hptr) (i32.const 4))))
            (local.set $out_pos (i32.add (local.get $out_pos) (i32.const 2)))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (i32.lt_u (local.get $i) (local.get $hint_cnt))
            (@metadata.code.branch_hint "\01")
            (br_if $emit_loop)
          )
        )
      )

      (local.set $f (i32.add (local.get $f) (i32.const 1)))
      (i32.lt_u (local.get $f) (global.get $NUM_FUNCS))
      (@metadata.code.branch_hint "\01")
      (br_if $fn_loop)
    )

    (global.set $annotated_funcs (local.get $ann_funcs))
    (global.set $body_len (i32.sub (local.get $out_pos) (global.get $OUT_BODY)))
  )

  ;; --------------------------------------------------------------------------
  ;; Stage 3: Frame canonical custom section in $out_mem[$OUT_SEC..]
  ;;   [0x00] [ULEB128 payload_len] [0x19 "metadata.code.branch_hint"]
  ;;   [ULEB128 annotated_funcs] [body...]
  ;; --------------------------------------------------------------------------
  (func $frame_custom_section
    (local $pos i32)
    (local $count_len i32)
    (local $payload_len i32)
    (local $tmp_end i32)
    (local $i i32)

    ;; Measure ULEB128 length of annotated_funcs using scratch at $OUT_SEC
    (local.set $tmp_end (call $write_uleb128 (global.get $OUT_SEC) (global.get $annotated_funcs)))
    (local.set $count_len (i32.sub (local.get $tmp_end) (global.get $OUT_SEC)))

    ;; Total custom section payload = 1 (name len byte 0x19) + 25 (name) + count_len + body_len
    (local.set $payload_len (i32.add (i32.const 26) (i32.add (local.get $count_len) (global.get $body_len))))

    (local.set $pos (global.get $OUT_SEC))
    ;; Section ID 0 (custom section)
    (i32.store8 $out_mem (local.get $pos) (i32.const 0))
    (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
    ;; Section byte length
    (local.set $pos (call $write_uleb128 (local.get $pos) (local.get $payload_len)))
    ;; Section name length (25)
    (i32.store8 $out_mem (local.get $pos) (i32.const 25))
    (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
    ;; Cross-memory copy of "metadata.code.branch_hint" from $cfg_mem[0..25] -> $out_mem[$pos..]
    (memory.copy $out_mem $cfg_mem (local.get $pos) (i32.const 0) (i32.const 25))
    (local.set $pos (i32.add (local.get $pos) (i32.const 25)))
    ;; Function count ULEB128
    (local.set $pos (call $write_uleb128 (local.get $pos) (global.get $annotated_funcs)))
    ;; Copy encoded function hint entries from $out_mem[$OUT_BODY..] -> $out_mem[$pos..]
    (memory.copy $out_mem $out_mem (local.get $pos) (global.get $OUT_BODY) (global.get $body_len))
    (local.set $pos (i32.add (local.get $pos) (global.get $body_len)))

    (global.set $sec_len (i32.sub (local.get $pos) (global.get $OUT_SEC)))
  )

  ;; --------------------------------------------------------------------------
  ;; Stage 4: Decode & verify emitted custom section + FNV-1a 64-bit hash
  ;; --------------------------------------------------------------------------
  (func $verify_and_hash (param $hash i64) (result i64)
    (local $pos i32)
    (local $end i32)
    (local $sec_payload i32)
    (local $name_len i32)
    (local $nfuncs i32)
    (local $fi i32)
    (local $func_idx i32)
    (local $prev_func i32)
    (local $nhints i32)
    (local $hi i32)
    (local $off i32)
    (local $prev_off i32)
    (local $rlen i32)
    (local $hval i32)
    (local $likely_tot i32)
    (local $unlikely_tot i32)
    (local $i i32)

    (local.set $pos (global.get $OUT_SEC))
    (local.set $end (i32.add (local.get $pos) (global.get $sec_len)))

    ;; Verify section ID == 0
    (i32.ne (i32.load8_u $out_mem (local.get $pos)) (i32.const 0))
    (@metadata.code.branch_hint "\00")
    (if (then (unreachable)))
    (local.set $pos (i32.add (local.get $pos) (i32.const 1)))

    ;; Verify payload length matches remaining bytes
    (call $read_uleb128 (local.get $pos))
    (local.set $pos)
    (local.set $sec_payload)
    (i32.ne (i32.add (local.get $pos) (local.get $sec_payload)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (unreachable)))

    ;; Verify section name == "metadata.code.branch_hint"
    (call $read_uleb128 (local.get $pos))
    (local.set $pos)
    (local.set $name_len)
    (i32.ne (local.get $name_len) (i32.const 25))
    (@metadata.code.branch_hint "\00")
    (if (then (unreachable)))

    (local.set $i (i32.const 0))
    (loop $cmp_name
      (i32.ne
        (i32.load8_u $out_mem (i32.add (local.get $pos) (local.get $i)))
        (i32.load8_u $cfg_mem (local.get $i)))
      (@metadata.code.branch_hint "\00")
      (if (then (unreachable)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 25))
      (@metadata.code.branch_hint "\01")
      (br_if $cmp_name)
    )
    (local.set $pos (i32.add (local.get $pos) (i32.const 25)))

    ;; Decode function entries and verify canonical ordering invariants
    (call $read_uleb128 (local.get $pos))
    (local.set $pos)
    (local.set $nfuncs)
    (local.set $prev_func (i32.const -1))
    (local.set $likely_tot (i32.const 0))
    (local.set $unlikely_tot (i32.const 0))

    (local.set $fi (i32.const 0))
    (loop $v_fn
      (i32.ge_u (local.get $fi) (local.get $nfuncs))
      (@metadata.code.branch_hint "\00")
      (if (then)
        (else
          (call $read_uleb128 (local.get $pos))
          (local.set $pos)
          (local.set $func_idx)
          (i32.le_s (local.get $func_idx) (local.get $prev_func))
          (@metadata.code.branch_hint "\00")
          (if (then (unreachable)))
          (local.set $prev_func (local.get $func_idx))

          (call $read_uleb128 (local.get $pos))
          (local.set $pos)
          (local.set $nhints)
          (local.set $prev_off (i32.const -1))
          (local.set $hi (i32.const 0))
          (loop $v_hint
            (call $read_uleb128 (local.get $pos))
            (local.set $pos)
            (local.set $off)
            (i32.le_s (local.get $off) (local.get $prev_off))
            (@metadata.code.branch_hint "\00")
            (if (then (unreachable)))
            (local.set $prev_off (local.get $off))

            (local.set $rlen (i32.load8_u $out_mem (local.get $pos)))
            (local.set $hval (i32.load8_u $out_mem (i32.add (local.get $pos) (i32.const 1))))
            (local.set $pos (i32.add (local.get $pos) (i32.const 2)))

            (i32.or (i32.ne (local.get $rlen) (i32.const 1)) (i32.gt_u (local.get $hval) (i32.const 1)))
            (@metadata.code.branch_hint "\00")
            (if (then (unreachable)))

            (if (i32.eq (local.get $hval) (i32.const 1))
              (then (local.set $likely_tot (i32.add (local.get $likely_tot) (i32.const 1))))
              (else (local.set $unlikely_tot (i32.add (local.get $unlikely_tot) (i32.const 1))))
            )

            (local.set $hi (i32.add (local.get $hi) (i32.const 1)))
            (i32.lt_u (local.get $hi) (local.get $nhints))
            (@metadata.code.branch_hint "\01")
            (br_if $v_hint)
          )

          (local.set $fi (i32.add (local.get $fi) (i32.const 1)))
          (i32.lt_u (local.get $fi) (local.get $nfuncs))
          (@metadata.code.branch_hint "\01")
          (br_if $v_fn)
        )
      )
    )

    ;; Verify exact end of section
    (i32.ne (local.get $pos) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (unreachable)))

    ;; FNV-1a 64-bit hash over all emitted custom section bytes
    (local.set $pos (global.get $OUT_SEC))
    (loop $hash_loop
      (local.set $hash
        (i64.mul
          (i64.xor (local.get $hash) (i64.extend_i32_u (i32.load8_u $out_mem (local.get $pos))))
          (i64.const 1099511628211)))
      (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
      (i32.lt_u (local.get $pos) (local.get $end))
      (@metadata.code.branch_hint "\01")
      (br_if $hash_loop)
    )

    ;; Fold summary counts into hash
    (local.set $hash
      (i64.mul
        (i64.xor (local.get $hash)
          (i64.or
            (i64.shl (i64.extend_i32_u (local.get $likely_tot)) (i64.const 32))
            (i64.extend_i32_u (local.get $unlikely_tot))))
        (i64.const 1099511628211)))

    (local.get $hash)
  )

  ;; --------------------------------------------------------------------------
  ;; Exported pure, idempotent benchmark entry point
  ;; Runs 10 rounds of CFG profile ingestion, PGO classification, canonical
  ;; `metadata.code.branch_hint` emission, and full binary section verification.
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $round i32)
    (local $hash i64)

    ;; Deterministic reset
    (global.set $rng (i32.const 0x51a7f3c9))
    (global.set $total_sites (i32.const 0))
    (global.set $annotated_funcs (i32.const 0))
    (global.set $body_len (i32.const 0))
    (global.set $sec_len (i32.const 0))

    (local.set $hash (i64.const 14695981039346656037))
    (local.set $round (i32.const 0))

    (loop $round_loop
      (call $build_cfg_and_profile (local.get $round))
      (call $run_pgo_pass)
      (call $frame_custom_section)
      (local.set $hash (call $verify_and_hash (local.get $hash)))

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (i32.lt_u (local.get $round) (i32.const 10))
      (@metadata.code.branch_hint "\01")
      (br_if $round_loop)
    )

    (local.get $hash)
  )
)
