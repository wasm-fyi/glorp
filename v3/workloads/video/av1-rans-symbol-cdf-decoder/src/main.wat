(module
  ;; ==========================================================================
  ;; glorp v3: av1-rans-symbol-cdf-decoder
  ;; AV1 Multi-Symbol Adaptive rANS Entropy Codec (15-bit 16-symbol uint16 CDFs)
  ;; with Live Online AV1 CDF Probability Adaptation & Branch-Hinted Renorm.
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - multi-memory (4 isolated linear memories):
  ;;       $cdf_mem       : 128 active 16-symbol uint16 CDFs + default templates
  ;;       $bitstream_mem : 32 compressed rANS tile bitstreams + headers
  ;;       $syntax_mem    : decoded AV1 superblock syntax & histograms
  ;;       $trace_mem     : tile forward symbol/CDF trace for exact verification
  ;;   - extended-const (constant expressions for CDF geometry, rANS bounds,
  ;;       tile strides, and active data offsets)
  ;;   - branch-hinting (@metadata.code.branch_hint on rANS renormalization,
  ;;       16-symbol CDF search, and online adaptation saturation)
  ;;   - bulk-memory (memory.copy $cdf_mem $cdf_mem for instant per-tile CDF reset)
  ;; ==========================================================================

  (memory $cdf_mem       2)   ;; 128 KiB: active CDFs (0x0000) + default CDFs (0x2000)
  (memory $bitstream_mem 16)  ;; 1 MiB: 32 tiles x 32 KiB compressed rANS bitstreams
  (memory $syntax_mem    8)   ;; 512 KiB: decoded syntax elements & stats
  (memory $trace_mem     8)   ;; 512 KiB: per-tile symbol & CDF snapshot trace

  ;; Extended-const geometry & rANS constants (Wasm 3.0)
  (global $PROB_BITS     i32 (i32.const 15))
  (global $PROB_TOP      i32 (i32.mul (i32.const 32) (i32.const 1024)))          ;; 32768
  (global $PROB_MASK     i32 (i32.sub (i32.mul (i32.const 32) (i32.const 1024)) (i32.const 1))) ;; 32767
  (global $RANS_L        i32 (i32.mul (i32.const 128) (i32.const 65536)))        ;; 1 << 23 = 8388608

  (global $NUM_CTXS      i32 (i32.mul (i32.const 8) (i32.const 16)))             ;; 128 AV1 contexts
  (global $CTX_STRIDE    i32 (i32.mul (i32.const 18) (i32.const 2)))             ;; 36 B: 16*u16 cdf + nsyms + count
  (global $CDF_TBL_BYTES i32 (i32.mul (i32.mul (i32.const 8) (i32.const 16)) (i32.mul (i32.const 18) (i32.const 2)))) ;; 4608 B
  (global $CDF_INIT_OFF  i32 (i32.mul (i32.const 8) (i32.const 1024)))           ;; 0x2000 in $cdf_mem

  (global $NUM_TILES     i32 (i32.const 32))
  (global $SYMS_PER_TILE i32 (i32.mul (i32.const 32) (i32.const 128)))           ;; 4096 symbols/tile (32 SBs x 128)
  (global $TILE_BS_STRIDE i32 (i32.mul (i32.const 32) (i32.const 1024)))         ;; 32 KiB per tile in $bitstream_mem
  (global $TRACE_STRIDE  i32 (i32.const 8))                                      ;; 8 B/sym in $trace_mem

  (global $FNV_OFFSET    i64 (i64.add (i64.mul (i64.const 6348085134832494918) (i64.const 2)) (i64.const 1)))
  (global $FNV_PRIME     i64 (i64.add (i64.mul (i64.const 1099511628) (i64.const 1000)) (i64.const 211)))

  ;; Active data segment using extended-const offset in $cdf_mem (0x4000):
  ;; AV1 syntax family alphabet sizes (8 families x 16 contexts each = 128 contexts):
  ;;   0: partition (10), 1: intra_y (13), 2: uv_mode (14), 3: tx_type (16),
  ;;   4: eob_pt (11), 5: coeff_base (16), 6: coeff_br (16), 7: mv_class (12)
  (data (memory $cdf_mem) (i32.mul (i32.const 16) (i32.const 1024))
    "\0a\0d\0e\10\0b\10\10\0c"
  )
  (global $ALPH_SIZES_OFF i32 (i32.mul (i32.const 16) (i32.const 1024)))

  ;; ==========================================================================
  ;; Initialize 128 AV1 Default 16-Symbol uint16 CDF Templates at CDF_INIT_OFF
  ;; Creates realistic skewed geometric & modal initial probability profiles
  ;; strictly satisfying 1 <= cdf[0] < cdf[1] < ... < cdf[nsyms-1] == 32768.
  ;; ==========================================================================
  (func $init_default_cdfs
    (local $ctx i32)
    (local $fam i32)
    (local $nsyms i32)
    (local $base i32)
    (local $s i32)
    (local $w_sum i32)
    (local $w i32)
    (local $cum i32)
    (local $scaled i32)
    (local $prev i32)
    (local $max_allowed i32)
    (local $weights_base i32)

    ;; Temporary scratch area in $cdf_mem at 0x5000 for 16 i32 weights
    (local.set $weights_base (i32.const 0x5000))

    (local.set $ctx (i32.const 0))
    (block $c_done
      (loop $c_lp
        (@metadata.code.branch_hint "\00")
        (br_if $c_done (i32.ge_u (local.get $ctx) (global.get $NUM_CTXS)))

        (local.set $fam (i32.shr_u (local.get $ctx) (i32.const 4)))
        (local.set $nsyms (i32.load8_u $cdf_mem (i32.add (global.get $ALPH_SIZES_OFF) (local.get $fam))))
        (local.set $base (i32.add (global.get $CDF_INIT_OFF) (i32.mul (local.get $ctx) (global.get $CTX_STRIDE))))

        ;; Build realistic unnormalized symbol weights per AV1 syntax family
        (local.set $w_sum (i32.const 0))
        (local.set $s (i32.const 0))
        (block $w_done
          (loop $w_lp
            (@metadata.code.branch_hint "\00")
            (br_if $w_done (i32.ge_u (local.get $s) (local.get $nsyms)))
            ;; Skewed prior: lower symbols (e.g. zero coeff, DC_PRED, SPLIT_NONE) dominate
            (local.set $w (i32.add
              (i32.shr_u (i32.const 1024) (i32.shr_u (local.get $s) (i32.const 1)))
              (i32.mul (i32.and (i32.xor (local.get $ctx) (i32.mul (local.get $s) (i32.const 5))) (i32.const 7)) (i32.const 12))
            ))
            (if (i32.lt_u (local.get $w) (i32.const 16))
              (then (local.set $w (i32.const 16)))
            )
            (i32.store $cdf_mem (i32.add (local.get $weights_base) (i32.shl (local.get $s) (i32.const 2))) (local.get $w))
            (local.set $w_sum (i32.add (local.get $w_sum) (local.get $w)))
            (local.set $s (i32.add (local.get $s) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $w_lp (i32.lt_u (local.get $s) (local.get $nsyms)))
          )
        )

        ;; Normalize into strictly monotonic 15-bit CDF [1 .. 32768]
        (local.set $cum (i32.const 0))
        (local.set $prev (i32.const 0))
        (local.set $s (i32.const 0))
        (block $n_done
          (loop $n_lp
            (@metadata.code.branch_hint "\00")
            (br_if $n_done (i32.ge_u (local.get $s) (local.get $nsyms)))
            (local.set $cum (i32.add (local.get $cum)
              (i32.load $cdf_mem (i32.add (local.get $weights_base) (i32.shl (local.get $s) (i32.const 2))))))
            (if (i32.eq (local.get $s) (i32.sub (local.get $nsyms) (i32.const 1)))
              (then (local.set $scaled (global.get $PROB_TOP)))
              (else
                (local.set $scaled (i32.div_u (i32.mul (local.get $cum) (global.get $PROB_TOP)) (local.get $w_sum)))
                (if (i32.le_u (local.get $scaled) (local.get $prev))
                  (then (local.set $scaled (i32.add (local.get $prev) (i32.const 1))))
                )
                (local.set $max_allowed (i32.sub (global.get $PROB_TOP) (i32.sub (i32.sub (local.get $nsyms) (i32.const 1)) (local.get $s))))
                (if (i32.gt_u (local.get $scaled) (local.get $max_allowed))
                  (then (local.set $scaled (local.get $max_allowed)))
                )
              )
            )
            (i32.store16 $cdf_mem (i32.add (local.get $base) (i32.shl (local.get $s) (i32.const 1))) (local.get $scaled))
            (local.set $prev (local.get $scaled))
            (local.set $s (i32.add (local.get $s) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $n_lp (i32.lt_u (local.get $s) (local.get $nsyms)))
          )
        )

        ;; Pad unused CDF slots up to 16 with PROB_TOP
        (block $pad_done
          (loop $pad_lp
            (@metadata.code.branch_hint "\00")
            (br_if $pad_done (i32.ge_u (local.get $s) (i32.const 16)))
            (i32.store16 $cdf_mem (i32.add (local.get $base) (i32.shl (local.get $s) (i32.const 1))) (global.get $PROB_TOP))
            (local.set $s (i32.add (local.get $s) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $pad_lp (i32.lt_u (local.get $s) (i32.const 16)))
          )
        )

        ;; Store nsyms at +32 and initial adaptation count = 0 at +34
        (i32.store16 $cdf_mem (i32.add (local.get $base) (i32.const 32)) (local.get $nsyms))
        (i32.store16 $cdf_mem (i32.add (local.get $base) (i32.const 34)) (i32.const 0))

        (local.set $ctx (i32.add (local.get $ctx) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $c_lp (i32.lt_u (local.get $ctx) (global.get $NUM_CTXS)))
      )
    )
  )

  ;; Reset active CDF table in $cdf_mem (0x0000) from default templates (0x2000)
  (func $reset_active_cdfs
    (memory.copy $cdf_mem $cdf_mem (i32.const 0) (global.get $CDF_INIT_OFF) (global.get $CDF_TBL_BYTES))
  )

  ;; ==========================================================================
  ;; Exact AV1 Online CDF Adaptation (update_cdf) on 16-symbol uint16 CDFs
  ;; Preserves strict monotonicity 1 <= cdf[0] < ... < cdf[nsyms-1] == 32768.
  ;; ==========================================================================
  (func $update_cdf (param $ctx_base i32) (param $sym i32)
    (local $nsyms i32)
    (local $count i32)
    (local $rate i32)
    (local $limit i32)
    (local $i i32)
    (local $ptr i32)
    (local $c i32)
    (local $bound i32)

    (local.set $nsyms (i32.load16_u $cdf_mem (i32.add (local.get $ctx_base) (i32.const 32))))
    (local.set $count (i32.load16_u $cdf_mem (i32.add (local.get $ctx_base) (i32.const 34))))

    ;; AV1 adaptation rate: 4 (count 0..15), 5 (count 16..31), 6 (count >= 32)
    (local.set $rate (i32.add (i32.const 4) (i32.shr_u (local.get $count) (i32.const 4))))
    (local.set $limit (i32.sub (local.get $nsyms) (i32.const 1)))

    ;; Update cdf[0 .. nsyms - 2]
    (local.set $i (i32.const 0))
    (local.set $ptr (local.get $ctx_base))
    (block $u_done
      (loop $u_lp
        (@metadata.code.branch_hint "\00")
        (br_if $u_done (i32.ge_u (local.get $i) (local.get $limit)))

        (local.set $c (i32.load16_u $cdf_mem (local.get $ptr)))
        (if (i32.lt_u (local.get $i) (local.get $sym))
          (then
            ;; Pull down toward (i + 1) to widen [sym-1..sym]
            (local.set $bound (i32.add (local.get $i) (i32.const 1)))
            (local.set $c (i32.sub (local.get $c)
              (i32.shr_u (i32.sub (local.get $c) (local.get $bound)) (local.get $rate))))
          )
          (else
            ;; Pull up toward (32768 - (limit - i)) to widen [sym-1..sym]
            (local.set $bound (i32.sub (global.get $PROB_TOP) (i32.sub (local.get $limit) (local.get $i))))
            (local.set $c (i32.add (local.get $c)
              (i32.shr_u (i32.sub (local.get $bound) (local.get $c)) (local.get $rate))))
          )
        )
        (i32.store16 $cdf_mem (local.get $ptr) (local.get $c))

        (local.set $ptr (i32.add (local.get $ptr) (i32.const 2)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $u_lp (i32.lt_u (local.get $i) (local.get $limit)))
      )
    )

    ;; Saturating AV1 adaptation counter at 32 (usually saturated after first 32 syms)
    (@metadata.code.branch_hint "\00")
    (if (i32.lt_u (local.get $count) (i32.const 32))
      (then
        (i32.store16 $cdf_mem (i32.add (local.get $ctx_base) (i32.const 34))
          (i32.add (local.get $count) (i32.const 1)))
      )
    )
  )

  ;; ==========================================================================
  ;; Deterministic PRNG for realistic AV1 Superblock Syntax Stream Synthesis
  ;; ==========================================================================
  (func $next_prng (param $s i32) (result i32)
    ;; Xorshift32
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 13))))
    (local.set $s (i32.xor (local.get $s) (i32.shr_u (local.get $s) (i32.const 17))))
    (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 5)))
  )

  ;; ==========================================================================
  ;; Encode One AV1 Tile (4,096 Multi-Symbol Syntax Elements) via Adaptive rANS
  ;;   1. Forward pass: synthesize context-dependent AV1 syntax stream, snapshot
  ;;      (ctx_id, sym, cdf_lo, freq) in $trace_mem, and adapt CDFs online.
  ;;   2. Reverse pass: rANS-encode (cdf_lo, freq) backwards into $bitstream_mem,
  ;;      prepend 4-byte final rANS state, and write 16-byte tile header.
  ;; Returns compressed tile length in bytes.
  ;; ==========================================================================
  (func $encode_av1_tile (param $tile_idx i32) (result i32)
    (local $i i32)
    (local $rng i32)
    (local $sb i32)
    (local $pos i32)
    (local $fam i32)
    (local $ctx i32)
    (local $ctx_base i32)
    (local $nsyms i32)
    (local $sym i32)
    (local $prev_sym i32)
    (local $lo i32)
    (local $hi i32)
    (local $freq i32)
    (local $tr_ptr i32)
    (local $tile_base i32)
    (local $bs_ptr i32)
    (local $x i32)
    (local $x_max i32)
    (local $q i32)
    (local $r i32)
    (local $bs_len i32)
    (local $bias i32)

    (call $reset_active_cdfs)

    ;; Seed tile PRNG deterministically
    (local.set $rng (i32.xor (i32.mul (i32.add (local.get $tile_idx) (i32.const 1)) (i32.const 0x9E3779B9)) (i32.const 0x243F6A88)))
    (local.set $prev_sym (i32.const 0))

    ;; ---- Forward Pass: generate 4,096 AV1 syntax elements + live CDF trace ----
    (local.set $i (i32.const 0))
    (local.set $tr_ptr (i32.const 0))
    (block $fwd_done
      (loop $fwd_lp
        (@metadata.code.branch_hint "\00")
        (br_if $fwd_done (i32.ge_u (local.get $i) (global.get $SYMS_PER_TILE)))

        ;; Model AV1 superblock syntax progression (32 SBs x 128 elements)
        (local.set $sb (i32.shr_u (local.get $i) (i32.const 7)))
        (local.set $pos (i32.and (local.get $i) (i32.const 127)))

        ;; Map syntax slot to AV1 syntax family (partition, intra, uv, tx, eob, coeff_base, coeff_br, mv)
        (if (i32.lt_u (local.get $pos) (i32.const 8))
          (then (local.set $fam (i32.const 0)))
          (else (if (i32.lt_u (local.get $pos) (i32.const 20))
            (then (local.set $fam (i32.const 1)))
            (else (if (i32.lt_u (local.get $pos) (i32.const 32))
              (then (local.set $fam (i32.const 2)))
              (else (if (i32.lt_u (local.get $pos) (i32.const 44))
                (then (local.set $fam (i32.const 3)))
                (else (if (i32.lt_u (local.get $pos) (i32.const 56))
                  (then (local.set $fam (i32.const 4)))
                  (else (if (i32.lt_u (local.get $pos) (i32.const 92))
                    (then (local.set $fam (i32.const 5)))
                    (else (if (i32.lt_u (local.get $pos) (i32.const 116))
                      (then (local.set $fam (i32.const 6)))
                      (else (local.set $fam (i32.const 7)))
                    ))
                  ))
                ))
              ))
            ))
          ))
        )

        ;; Derive context id from family + spatial/neighbor prev_sym state
        (local.set $ctx (i32.or
          (i32.shl (local.get $fam) (i32.const 4))
          (i32.and (i32.xor (local.get $prev_sym) (i32.add (local.get $sb) (local.get $pos))) (i32.const 15))
        ))
        (local.set $ctx_base (i32.mul (local.get $ctx) (global.get $CTX_STRIDE)))
        (local.set $nsyms (i32.load16_u $cdf_mem (i32.add (local.get $ctx_base) (i32.const 32))))

        ;; Synthesize tile-adapted skewed symbol (realistic non-stationary video statistics!)
        (local.set $rng (call $next_prng (local.get $rng)))
        (local.set $bias (i32.and (i32.add (local.get $tile_idx) (local.get $fam)) (i32.const 3)))
        ;; Exponentially skewed symbol distribution matching real video residuals
        (local.set $sym (i32.and (local.get $rng) (i32.const 15)))
        (if (i32.gt_u (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 3)) (i32.const 0))
          (then (local.set $sym (i32.shr_u (local.get $sym) (i32.const 2))))
        )
        (local.set $sym (i32.rem_u (i32.add (local.get $sym) (local.get $bias)) (local.get $nsyms)))

        ;; Read current (lo, hi, freq) from active 16-symbol CDF
        (if (i32.eqz (local.get $sym))
          (then (local.set $lo (i32.const 0)))
          (else (local.set $lo (i32.load16_u $cdf_mem
            (i32.add (local.get $ctx_base) (i32.shl (i32.sub (local.get $sym) (i32.const 1)) (i32.const 1))))))
        )
        (local.set $hi (i32.load16_u $cdf_mem (i32.add (local.get $ctx_base) (i32.shl (local.get $sym) (i32.const 1)))))
        (local.set $freq (i32.sub (local.get $hi) (local.get $lo)))

        ;; Record trace entry in $trace_mem (ctx: u16, sym: u16, lo: u16, freq: u16)
        (i32.store16 $trace_mem (local.get $tr_ptr) (local.get $ctx))
        (i32.store16 $trace_mem (i32.add (local.get $tr_ptr) (i32.const 2)) (local.get $sym))
        (i32.store16 $trace_mem (i32.add (local.get $tr_ptr) (i32.const 4)) (local.get $lo))
        (i32.store16 $trace_mem (i32.add (local.get $tr_ptr) (i32.const 6)) (local.get $freq))

        ;; Adapt active CDF online!
        (call $update_cdf (local.get $ctx_base) (local.get $sym))
        (local.set $prev_sym (local.get $sym))

        (local.set $tr_ptr (i32.add (local.get $tr_ptr) (i32.const 8)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $fwd_lp (i32.lt_u (local.get $i) (global.get $SYMS_PER_TILE)))
      )
    )

    ;; ---- Reverse Pass: rANS-encode trace backwards into $bitstream_mem ----
    (local.set $tile_base (i32.mul (local.get $tile_idx) (global.get $TILE_BS_STRIDE)))
    (local.set $bs_ptr (i32.add (local.get $tile_base) (global.get $TILE_BS_STRIDE)))
    (local.set $x (global.get $RANS_L))

    (local.set $i (global.get $SYMS_PER_TILE))
    (block $rev_done
      (loop $rev_lp
        (@metadata.code.branch_hint "\00")
        (br_if $rev_done (i32.eqz (local.get $i)))
        (local.set $i (i32.sub (local.get $i) (i32.const 1)))
        (local.set $tr_ptr (i32.shl (local.get $i) (i32.const 3)))

        (local.set $lo (i32.load16_u $trace_mem (i32.add (local.get $tr_ptr) (i32.const 4))))
        (local.set $freq (i32.load16_u $trace_mem (i32.add (local.get $tr_ptr) (i32.const 6))))
        (local.set $x_max (i32.shl (local.get $freq) (i32.const 16)))

        ;; rANS encoder renormalization: emit low bytes while x >= freq << 16
        (block $eren_done
          (loop $eren_lp
            (@metadata.code.branch_hint "\01")
            (br_if $eren_done (i32.lt_u (local.get $x) (local.get $x_max)))
            (local.set $bs_ptr (i32.sub (local.get $bs_ptr) (i32.const 1)))
            (i32.store8 $bitstream_mem (local.get $bs_ptr) (i32.and (local.get $x) (i32.const 255)))
            (local.set $x (i32.shr_u (local.get $x) (i32.const 8)))
            (br $eren_lp)
          )
        )

        ;; Core rANS encoding step: x' = ((x / freq) << 15) + (x % freq) + lo
        (local.set $q (i32.div_u (local.get $x) (local.get $freq)))
        (local.set $r (i32.rem_u (local.get $x) (local.get $freq)))
        (local.set $x (i32.add (i32.add (i32.shl (local.get $q) (i32.const 15)) (local.get $r)) (local.get $lo)))

        (@metadata.code.branch_hint "\01")
        (br_if $rev_lp (i32.gt_u (local.get $i) (i32.const 0)))
      )
    )

    ;; Flush 4-byte big-endian final rANS state ahead of stream
    (local.set $bs_ptr (i32.sub (local.get $bs_ptr) (i32.const 4)))
    (i32.store8 $bitstream_mem (local.get $bs_ptr) (i32.and (i32.shr_u (local.get $x) (i32.const 24)) (i32.const 255)))
    (i32.store8 $bitstream_mem (i32.add (local.get $bs_ptr) (i32.const 1)) (i32.and (i32.shr_u (local.get $x) (i32.const 16)) (i32.const 255)))
    (i32.store8 $bitstream_mem (i32.add (local.get $bs_ptr) (i32.const 2)) (i32.and (i32.shr_u (local.get $x) (i32.const 8)) (i32.const 255)))
    (i32.store8 $bitstream_mem (i32.add (local.get $bs_ptr) (i32.const 3)) (i32.and (local.get $x) (i32.const 255)))

    ;; Write 16-byte tile header at tile_base in $bitstream_mem
    (local.set $bs_len (i32.sub (i32.add (local.get $tile_base) (global.get $TILE_BS_STRIDE)) (local.get $bs_ptr)))
    (i32.store $bitstream_mem (local.get $tile_base) (local.get $bs_ptr))
    (i32.store $bitstream_mem (i32.add (local.get $tile_base) (i32.const 4)) (local.get $bs_len))
    (i32.store $bitstream_mem (i32.add (local.get $tile_base) (i32.const 8)) (global.get $SYMS_PER_TILE))

    ;; Save ground-truth symbol checksum in tile header +12 for exact verification
    ;; (also copy ground truth symbols into $syntax_mem upper half if desired; we verify via checksum + exact trace)
    (local.set $i (i32.const 0))
    (local.set $q (i32.const 2166136261))
    (block $chk_done
      (loop $chk_lp
        (@metadata.code.branch_hint "\00")
        (br_if $chk_done (i32.ge_u (local.get $i) (global.get $SYMS_PER_TILE)))
        (local.set $q (i32.mul
          (i32.xor (local.get $q) (i32.load16_u $trace_mem (i32.add (i32.shl (local.get $i) (i32.const 3)) (i32.const 2))))
          (i32.const 16777619)
        ))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $chk_lp (i32.lt_u (local.get $i) (global.get $SYMS_PER_TILE)))
      )
    )
    (i32.store $bitstream_mem (i32.add (local.get $tile_base) (i32.const 12)) (local.get $q))
    (local.get $bs_len)
  )

  ;; ==========================================================================
  ;; Decode One AV1 Tile Forward from $bitstream_mem with Live CDF Adaptation
  ;; Uses branch-hinted 16-symbol uint16 CDF binary/linear search, rANS state
  ;; step, branch-hinted renormalization loop, and online AV1 update_cdf!
  ;; Stores decoded symbols into $syntax_mem and verifies exact tile CRC!
  ;; ==========================================================================
  (func $decode_av1_tile (param $tile_idx i32) (param $h i64) (result i64)
    (local $tile_base i32)
    (local $bs_ptr i32)
    (local $num_syms i32)
    (local $expected_crc i32)
    (local $dec_crc i32)
    (local $x i32)
    (local $i i32)
    (local $sb i32)
    (local $pos i32)
    (local $fam i32)
    (local $ctx i32)
    (local $ctx_base i32)
    (local $prev_sym i32)
    (local $slot i32)
    (local $sym i32)
    (local $cdf_ptr i32)
    (local $hi i32)
    (local $lo i32)
    (local $freq i32)
    (local $syn_ptr i32)
    (local $c_idx i32)

    ;; Reset active 128 CDFs to AV1 tile-start defaults via bulk-memory copy
    (call $reset_active_cdfs)

    ;; Read tile header from $bitstream_mem
    (local.set $tile_base (i32.mul (local.get $tile_idx) (global.get $TILE_BS_STRIDE)))
    (local.set $bs_ptr (i32.load $bitstream_mem (local.get $tile_base)))
    (local.set $num_syms (i32.load $bitstream_mem (i32.add (local.get $tile_base) (i32.const 8))))
    (local.set $expected_crc (i32.load $bitstream_mem (i32.add (local.get $tile_base) (i32.const 12))))

    ;; Load initial 32-bit big-endian rANS state from $bitstream_mem
    (local.set $x (i32.or
      (i32.or
        (i32.shl (i32.load8_u $bitstream_mem (local.get $bs_ptr)) (i32.const 24))
        (i32.shl (i32.load8_u $bitstream_mem (i32.add (local.get $bs_ptr) (i32.const 1))) (i32.const 16))
      )
      (i32.or
        (i32.shl (i32.load8_u $bitstream_mem (i32.add (local.get $bs_ptr) (i32.const 2))) (i32.const 8))
        (i32.load8_u $bitstream_mem (i32.add (local.get $bs_ptr) (i32.const 3)))
      )
    ))
    (local.set $bs_ptr (i32.add (local.get $bs_ptr) (i32.const 4)))

    (local.set $prev_sym (i32.const 0))
    (local.set $dec_crc (i32.const 2166136261))
    (local.set $syn_ptr (i32.mul (local.get $tile_idx) (i32.shl (global.get $SYMS_PER_TILE) (i32.const 1))))
    (local.set $i (i32.const 0))

    (block $dec_done
      (loop $dec_lp
        (@metadata.code.branch_hint "\00")
        (br_if $dec_done (i32.ge_u (local.get $i) (local.get $num_syms)))

        ;; Reconstruct exact AV1 syntax context from superblock position & neighbor prev_sym
        (local.set $sb (i32.shr_u (local.get $i) (i32.const 7)))
        (local.set $pos (i32.and (local.get $i) (i32.const 127)))

        (if (i32.lt_u (local.get $pos) (i32.const 8))
          (then (local.set $fam (i32.const 0)))
          (else (if (i32.lt_u (local.get $pos) (i32.const 20))
            (then (local.set $fam (i32.const 1)))
            (else (if (i32.lt_u (local.get $pos) (i32.const 32))
              (then (local.set $fam (i32.const 2)))
              (else (if (i32.lt_u (local.get $pos) (i32.const 44))
                (then (local.set $fam (i32.const 3)))
                (else (if (i32.lt_u (local.get $pos) (i32.const 56))
                  (then (local.set $fam (i32.const 4)))
                  (else (if (i32.lt_u (local.get $pos) (i32.const 92))
                    (then (local.set $fam (i32.const 5)))
                    (else (if (i32.lt_u (local.get $pos) (i32.const 116))
                      (then (local.set $fam (i32.const 6)))
                      (else (local.set $fam (i32.const 7)))
                    ))
                  ))
                ))
              ))
            ))
          ))
        )

        (local.set $ctx (i32.or
          (i32.shl (local.get $fam) (i32.const 4))
          (i32.and (i32.xor (local.get $prev_sym) (i32.add (local.get $sb) (local.get $pos))) (i32.const 15))
        ))
        (local.set $ctx_base (i32.mul (local.get $ctx) (global.get $CTX_STRIDE)))

        ;; Extract 15-bit rANS probability slot
        (local.set $slot (i32.and (local.get $x) (global.get $PROB_MASK)))

        ;; Branch-hinted 16-symbol uint16 CDF lookup (skewed low-index fast path!)
        (local.set $lo (i32.const 0))
        (local.set $sym (i32.const 0))
        (local.set $cdf_ptr (local.get $ctx_base))
        (block $found
          (loop $search_lp
            (local.set $hi (i32.load16_u $cdf_mem (local.get $cdf_ptr)))
            (@metadata.code.branch_hint "\00")
            (br_if $found (i32.lt_u (local.get $slot) (local.get $hi)))
            (local.set $lo (local.get $hi))
            (local.set $sym (i32.add (local.get $sym) (i32.const 1)))
            (local.set $cdf_ptr (i32.add (local.get $cdf_ptr) (i32.const 2)))
            (@metadata.code.branch_hint "\01")
            (br_if $search_lp (i32.lt_u (local.get $sym) (i32.const 16)))
          )
        )

        ;; Inverse rANS state transition: x = freq * (x >> 15) + (slot - lo)
        (local.set $freq (i32.sub (local.get $hi) (local.get $lo)))
        (local.set $x (i32.add
          (i32.mul (local.get $freq) (i32.shr_u (local.get $x) (i32.const 15)))
          (i32.sub (local.get $slot) (local.get $lo))
        ))

        ;; Branch-hinted rANS renormalization window refill from $bitstream_mem
        (block $renorm_done
          (loop $renorm_lp
            (@metadata.code.branch_hint "\01")
            (br_if $renorm_done (i32.ge_u (local.get $x) (global.get $RANS_L)))
            (local.set $x (i32.or
              (i32.shl (local.get $x) (i32.const 8))
              (i32.load8_u $bitstream_mem (local.get $bs_ptr))
            ))
            (local.set $bs_ptr (i32.add (local.get $bs_ptr) (i32.const 1)))
            (br $renorm_lp)
          )
        )

        ;; Live AV1 online CDF adaptation in $cdf_mem!
        (call $update_cdf (local.get $ctx_base) (local.get $sym))

        ;; Write decoded syntax element into $syntax_mem & update running CRC
        (i32.store16 $syntax_mem (local.get $syn_ptr) (local.get $sym))
        (local.set $syn_ptr (i32.add (local.get $syn_ptr) (i32.const 2)))
        (local.set $dec_crc (i32.mul (i32.xor (local.get $dec_crc) (local.get $sym)) (i32.const 16777619)))
        (local.set $prev_sym (local.get $sym))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $dec_lp (i32.lt_u (local.get $i) (local.get $num_syms)))
      )
    )

    ;; Strict lossless verification: decoded symbol stream MUST match ground-truth CRC!
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (local.get $dec_crc) (local.get $expected_crc))
      (then (unreachable))
    )

    ;; Fold decoded CRC, final rANS state, and adapted CDF summary into 64-bit checksum
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $dec_crc))) (global.get $FNV_PRIME)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $x))) (global.get $FNV_PRIME)))

    ;; Sample final adapted CDF entries across all 128 contexts
    (local.set $c_idx (i32.const 0))
    (block $ch_done
      (loop $ch_lp
        (@metadata.code.branch_hint "\00")
        (br_if $ch_done (i32.ge_u (local.get $c_idx) (global.get $NUM_CTXS)))
        (local.set $ctx_base (i32.mul (local.get $c_idx) (global.get $CTX_STRIDE)))
        (local.set $h (i64.mul
          (i64.xor (local.get $h) (i64.extend_i32_u (i32.load $cdf_mem (local.get $ctx_base))))
          (global.get $FNV_PRIME)
        ))
        (local.set $c_idx (i32.add (local.get $c_idx) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $ch_lp (i32.lt_u (local.get $c_idx) (global.get $NUM_CTXS)))
      )
    )
    (local.get $h)
  )

  ;; ==========================================================================
  ;; Exported pure, idempotent benchmark entry point
  ;; Encodes 32 AV1 tiles (131,072 multi-symbol syntax elements) into
  ;; $bitstream_mem, then executes 2 full adaptive rANS decoding passes
  ;; (262,144 decoded symbols + 262,144 online CDF updates) with exact CRC check.
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $t i32)
    (local $pass i32)
    (local $bs_bytes i64)
    (local $hash i64)

    (call $init_default_cdfs)
    (local.set $hash (global.get $FNV_OFFSET))
    (local.set $bs_bytes (i64.const 0))

    ;; Stage 1: Encode 32 AV1 tiles into $bitstream_mem
    (local.set $t (i32.const 0))
    (block $enc_done
      (loop $enc_lp
        (@metadata.code.branch_hint "\00")
        (br_if $enc_done (i32.ge_u (local.get $t) (global.get $NUM_TILES)))
        (local.set $bs_bytes (i64.add (local.get $bs_bytes) (i64.extend_i32_u (call $encode_av1_tile (local.get $t)))))
        (local.set $t (i32.add (local.get $t) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $enc_lp (i32.lt_u (local.get $t) (global.get $NUM_TILES)))
      )
    )

    ;; Stage 2: Decode all 32 tiles across 2 passes (262,144 adaptive rANS decodes)
    (local.set $pass (i32.const 0))
    (block $p_done
      (loop $p_lp
        (@metadata.code.branch_hint "\00")
        (br_if $p_done (i32.ge_u (local.get $pass) (i32.const 2)))
        (local.set $t (i32.const 0))
        (block $dec_t_done
          (loop $dec_t_lp
            (@metadata.code.branch_hint "\00")
            (br_if $dec_t_done (i32.ge_u (local.get $t) (global.get $NUM_TILES)))
            (local.set $hash (call $decode_av1_tile (local.get $t) (local.get $hash)))
            (local.set $t (i32.add (local.get $t) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $dec_t_lp (i32.lt_u (local.get $t) (global.get $NUM_TILES)))
          )
        )
        (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $p_lp (i32.lt_u (local.get $pass) (i32.const 2)))
      )
    )

    ;; Fold total compressed bitstream bytes into final checksum
    (i64.mul (i64.xor (local.get $hash) (local.get $bs_bytes)) (global.get $FNV_PRIME))
  )
)
