(module
  ;; ==========================================================================
  ;; Types & Function Table for Token-Driven Tail-Call State Machine
  ;; ==========================================================================
  (type $state_fn (func (param i32) (param i32) (param i32) (param i32) (result i32)))

  ;; 4 pages = 256 KiB linear memory
  (memory 4)

  ;; ==========================================================================
  ;; Extended Constant Expressions (Wasm 3.0 extended-const)
  ;; ==========================================================================
  (global $LUT_STATE_BASE i32 (i32.mul (i32.const 1) (i32.const 256)))
  (global $LUT_LIT_BASE   i32 (i32.mul (i32.const 2) (i32.const 256)))
  (global $LUT_MATCH_BASE i32 (i32.mul (i32.const 3) (i32.const 256)))
  (global $LUT_OFFSZ_BASE i32 (i32.mul (i32.const 4) (i32.const 256)))

  (global $ORIG_BASE  i32 (i32.mul (i32.const 16) (i32.const 1024)))
  (global $COMP_BASE  i32 (i32.add (i32.mul (i32.const 48) (i32.const 1024)) (i32.const 0)))
  (global $OUT_BASE   i32 (i32.mul (i32.const 96) (i32.const 1024)))
  (global $HASH_BASE  i32 (i32.mul (i32.const 144) (i32.const 1024)))
  (global $CORPUS_LEN i32 (i32.mul (i32.const 24) (i32.const 1024)))

  ;; FNV-1a 32-bit constants built via extended-const arithmetic
  (global $FNV_OFFSET i32
    (i32.add (i32.mul (i32.const 1083068130) (i32.const 2)) (i32.const 1)))
  (global $FNV_PRIME i32
    (i32.add (i32.mul (i32.const 4096) (i32.const 4096)) (i32.const 403)))

  ;; Seed template phrase placed via extended-const data offset (16 + 16 = 32)
  (data (i32.add (i32.const 16) (i32.const 16))
    "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nX-Codec: LZSA1-V3\r\nCache-Control: immutable\r\n\r\n"
  )

  ;; Dispatch table for token handler states
  (table $state_tbl 4 funcref)
  (elem (table $state_tbl) (i32.const 0) func
    $state_fast_off8
    $state_fast_off16
    $state_ext_lit
    $state_ext_match
  )

  ;; ==========================================================================
  ;; Token LUT Initialization (Eliminates Bit-Shifting During Decompression)
  ;; ==========================================================================
  (func $init_token_luts
    (local $tok i32)
    (local $o i32)
    (local $l i32)
    (local $m i32)
    (local $st i32)

    (local.set $tok (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $tok) (i32.const 256)))

        (local.set $o (i32.shr_u (local.get $tok) (i32.const 7)))
        (local.set $l (i32.and (i32.shr_u (local.get $tok) (i32.const 4)) (i32.const 7)))
        (local.set $m (i32.and (local.get $tok) (i32.const 15)))

        ;; State classification:
        ;;   2: extended literal (l == 7)
        ;;   3: short literal + extended match (m == 15)
        ;;   0: fast short literal + short match + 8-bit offset (o == 0)
        ;;   1: fast short literal + short match + 16-bit offset (o == 1)
        (if (i32.eq (local.get $l) (i32.const 7))
          (then (local.set $st (i32.const 2)))
          (else
            (if (i32.eq (local.get $m) (i32.const 15))
              (then (local.set $st (i32.const 3)))
              (else (local.set $st (local.get $o)))
            )
          )
        )

        (i32.store8 (i32.add (global.get $LUT_STATE_BASE) (local.get $tok)) (local.get $st))
        (i32.store8 (i32.add (global.get $LUT_LIT_BASE)   (local.get $tok)) (local.get $l))
        (i32.store8 (i32.add (global.get $LUT_MATCH_BASE) (local.get $tok)) (i32.add (local.get $m) (i32.const 3)))
        (i32.store8 (i32.add (global.get $LUT_OFFSZ_BASE) (local.get $tok)) (i32.add (local.get $o) (i32.const 1)))

        (local.set $tok (i32.add (local.get $tok) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; ==========================================================================
  ;; LZSA1 Decompressor: Zero-Bit-Shift Tail-Call State Machine
  ;; ==========================================================================
  (func $dispatch_token (param $src i32) (param $dst i32) (param $out_base i32) (result i32)
    (local $tok i32)
    (local.set $tok (i32.load8_u (local.get $src)))
    (return_call_indirect $state_tbl (type $state_fn)
      (local.get $tok)
      (i32.add (local.get $src) (i32.const 1))
      (local.get $dst)
      (local.get $out_base)
      (i32.load8_u (i32.add (global.get $LUT_STATE_BASE) (local.get $tok)))
    )
  )

  ;; Fast path 0: short literal (0..6), 8-bit negative offset (dist 1..256), short match (3..17)
  (func $state_fast_off8 (type $state_fn)
    (param $tok i32) (param $src i32) (param $dst i32) (param $out_base i32) (result i32)
    (local $lit i32)
    (local $dist i32)
    (local $mlen i32)

    (local.set $lit (i32.load8_u (i32.add (global.get $LUT_LIT_BASE) (local.get $tok))))
    (if (local.get $lit)
      (then
        (memory.copy (local.get $dst) (local.get $src) (local.get $lit))
        (local.set $src (i32.add (local.get $src) (local.get $lit)))
        (local.set $dst (i32.add (local.get $dst) (local.get $lit)))
      )
    )

    (local.set $dist (i32.sub (i32.const 256) (i32.load8_u (local.get $src))))
    (local.set $src (i32.add (local.get $src) (i32.const 1)))
    (local.set $mlen (i32.load8_u (i32.add (global.get $LUT_MATCH_BASE) (local.get $tok))))

    (if (i32.ge_u (local.get $dist) (local.get $mlen))
      (then
        (memory.copy (local.get $dst) (i32.sub (local.get $dst) (local.get $dist)) (local.get $mlen))
        (return_call $dispatch_token
          (local.get $src)
          (i32.add (local.get $dst) (local.get $mlen))
          (local.get $out_base)
        )
      )
    )
    (return_call $state_overlap_copy
      (local.get $src)
      (local.get $dst)
      (local.get $dist)
      (local.get $mlen)
      (local.get $out_base)
    )
  )

  ;; Fast path 1: short literal (0..6), 16-bit negative offset (dist 1..65536), short match (3..17)
  (func $state_fast_off16 (type $state_fn)
    (param $tok i32) (param $src i32) (param $dst i32) (param $out_base i32) (result i32)
    (local $lit i32)
    (local $dist i32)
    (local $mlen i32)

    (local.set $lit (i32.load8_u (i32.add (global.get $LUT_LIT_BASE) (local.get $tok))))
    (if (local.get $lit)
      (then
        (memory.copy (local.get $dst) (local.get $src) (local.get $lit))
        (local.set $src (i32.add (local.get $src) (local.get $lit)))
        (local.set $dst (i32.add (local.get $dst) (local.get $lit)))
      )
    )

    (local.set $dist (i32.sub (i32.const 65536) (i32.load16_u (local.get $src))))
    (local.set $src (i32.add (local.get $src) (i32.const 2)))
    (local.set $mlen (i32.load8_u (i32.add (global.get $LUT_MATCH_BASE) (local.get $tok))))

    (if (i32.ge_u (local.get $dist) (local.get $mlen))
      (then
        (memory.copy (local.get $dst) (i32.sub (local.get $dst) (local.get $dist)) (local.get $mlen))
        (return_call $dispatch_token
          (local.get $src)
          (i32.add (local.get $dst) (local.get $mlen))
          (local.get $out_base)
        )
      )
    )
    (return_call $state_overlap_copy
      (local.get $src)
      (local.get $dst)
      (local.get $dist)
      (local.get $mlen)
      (local.get $out_base)
    )
  )

  ;; State 2: extended literal length (LLL == 7)
  (func $state_ext_lit (type $state_fn)
    (param $tok i32) (param $src i32) (param $dst i32) (param $out_base i32) (result i32)
    (local $b i32)
    (local $lit i32)

    (local.set $b (i32.load8_u (local.get $src)))
    (local.set $src (i32.add (local.get $src) (i32.const 1)))

    (if (i32.lt_u (local.get $b) (i32.const 249))
      (then
        (local.set $lit (i32.add (i32.const 7) (local.get $b)))
      )
      (else
        (if (i32.eq (local.get $b) (i32.const 249))
          (then
            (local.set $lit (i32.add (i32.const 256) (i32.load8_u (local.get $src))))
            (local.set $src (i32.add (local.get $src) (i32.const 1)))
          )
          (else
            ;; b == 250: 16-bit literal length
            (local.set $lit (i32.load16_u (local.get $src)))
            (local.set $src (i32.add (local.get $src) (i32.const 2)))
          )
        )
      )
    )

    (memory.copy (local.get $dst) (local.get $src) (local.get $lit))
    (return_call $state_decode_match
      (local.get $tok)
      (i32.add (local.get $src) (local.get $lit))
      (i32.add (local.get $dst) (local.get $lit))
      (local.get $out_base)
    )
  )

  ;; State 3: short literal (0..6) + extended match length (MMMM == 15) / EOD
  (func $state_ext_match (type $state_fn)
    (param $tok i32) (param $src i32) (param $dst i32) (param $out_base i32) (result i32)
    (local $lit i32)

    (local.set $lit (i32.load8_u (i32.add (global.get $LUT_LIT_BASE) (local.get $tok))))
    (if (local.get $lit)
      (then
        (memory.copy (local.get $dst) (local.get $src) (local.get $lit))
        (local.set $src (i32.add (local.get $src) (local.get $lit)))
        (local.set $dst (i32.add (local.get $dst) (local.get $lit)))
      )
    )
    (return_call $state_decode_match
      (local.get $tok)
      (local.get $src)
      (local.get $dst)
      (local.get $out_base)
    )
  )

  ;; Shared offset & extended match length decoder (including EOD termination)
  (func $state_decode_match
    (param $tok i32) (param $src i32) (param $dst i32) (param $out_base i32) (result i32)
    (local $offsz i32)
    (local $dist i32)
    (local $mlen i32)
    (local $b i32)

    (local.set $offsz (i32.load8_u (i32.add (global.get $LUT_OFFSZ_BASE) (local.get $tok))))
    (if (i32.eq (local.get $offsz) (i32.const 1))
      (then
        (local.set $dist (i32.sub (i32.const 256) (i32.load8_u (local.get $src))))
        (local.set $src (i32.add (local.get $src) (i32.const 1)))
      )
      (else
        (local.set $dist (i32.sub (i32.const 65536) (i32.load16_u (local.get $src))))
        (local.set $src (i32.add (local.get $src) (i32.const 2)))
      )
    )

    (local.set $mlen (i32.load8_u (i32.add (global.get $LUT_MATCH_BASE) (local.get $tok))))
    (if (i32.eq (local.get $mlen) (i32.const 18))
      (then
        (local.set $b (i32.load8_u (local.get $src)))
        (local.set $src (i32.add (local.get $src) (i32.const 1)))
        (if (i32.lt_u (local.get $b) (i32.const 238))
          (then
            (local.set $mlen (i32.add (i32.const 18) (local.get $b)))
          )
          (else
            (if (i32.eq (local.get $b) (i32.const 238))
              (then
                (local.set $mlen (i32.add (i32.const 256) (i32.load8_u (local.get $src))))
                (local.set $src (i32.add (local.get $src) (i32.const 1)))
              )
              (else
                ;; b == 239: 16-bit match length; 0 signals LZSA1 End-Of-Data
                (local.set $mlen (i32.load16_u (local.get $src)))
                (local.set $src (i32.add (local.get $src) (i32.const 2)))
                (if (i32.eqz (local.get $mlen))
                  (then
                    (return (i32.sub (local.get $dst) (local.get $out_base)))
                  )
                )
              )
            )
          )
        )
      )
    )

    (if (i32.ge_u (local.get $dist) (local.get $mlen))
      (then
        (memory.copy (local.get $dst) (i32.sub (local.get $dst) (local.get $dist)) (local.get $mlen))
        (return_call $dispatch_token
          (local.get $src)
          (i32.add (local.get $dst) (local.get $mlen))
          (local.get $out_base)
        )
      )
    )
    (return_call $state_overlap_copy
      (local.get $src)
      (local.get $dst)
      (local.get $dist)
      (local.get $mlen)
      (local.get $out_base)
    )
  )

  ;; Overlapping match copy via bulk-memory RLE fill (dist == 1) or doubling memory.copy
  (func $state_overlap_copy
    (param $src i32) (param $dst i32) (param $dist i32) (param $mlen i32) (param $out_base i32) (result i32)
    (local $span i32)
    (local $rem i32)
    (local $chunk i32)

    (if (i32.eq (local.get $dist) (i32.const 1))
      (then
        (memory.fill
          (local.get $dst)
          (i32.load8_u (i32.sub (local.get $dst) (i32.const 1)))
          (local.get $mlen)
        )
        (return_call $dispatch_token
          (local.get $src)
          (i32.add (local.get $dst) (local.get $mlen))
          (local.get $out_base)
        )
      )
    )

    (local.set $span (local.get $dist))
    (local.set $rem (local.get $mlen))
    (block $done
      (loop $lp
        (br_if $done (i32.eqz (local.get $rem)))
        (local.set $chunk
          (select (local.get $span) (local.get $rem)
            (i32.lt_u (local.get $span) (local.get $rem)))
        )
        (memory.copy
          (local.get $dst)
          (i32.sub (local.get $dst) (local.get $span))
          (local.get $chunk)
        )
        (local.set $dst (i32.add (local.get $dst) (local.get $chunk)))
        (local.set $rem (i32.sub (local.get $rem) (local.get $chunk)))
        (local.set $span (i32.add (local.get $span) (local.get $span)))
        (br $lp)
      )
    )

    (return_call $dispatch_token (local.get $src) (local.get $dst) (local.get $out_base))
  )

  ;; ==========================================================================
  ;; Deterministic Multi-Regime Corpus Generator (24 KiB)
  ;; Exercises: 8-bit offsets, 16-bit far offsets, RLE/periodic overlap copies,
  ;; extended literal runs (>256 B), and extended match lengths (>256 B).
  ;; ==========================================================================
  (func $generate_corpus
    (local $p i32)
    (local $end i32)
    (local $rng i32)
    (local $seg i32)
    (local $k i32)
    (local $len i32)
    (local $base i32)

    (local.set $base (global.get $ORIG_BASE))
    (local.set $p (local.get $base))
    (local.set $end (i32.add (local.get $base) (global.get $CORPUS_LEN)))
    (local.set $rng (i32.const 0x6C7A7361))
    (local.set $seg (i32.const 0))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $p) (local.get $end)))

        ;; Xorshift32
        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))

        (local.set $k (i32.and (local.get $seg) (i32.const 3)))
        (if (i32.eq (local.get $k) (i32.const 0))
          (then
            ;; Regime 0: HTTP header template with mutated byte (short/medium matches)
            (local.set $len (i32.sub (local.get $end) (local.get $p)))
            (if (i32.gt_u (local.get $len) (i32.const 104))
              (then (local.set $len (i32.const 104)))
            )
            (memory.copy (local.get $p) (i32.const 32) (local.get $len))
            (if (i32.gt_u (local.get $len) (i32.const 12))
              (then
                (i32.store8 (i32.add (local.get $p) (i32.const 10))
                  (i32.add (i32.const 48) (i32.and (local.get $rng) (i32.const 7))))
              )
            )
            (local.set $p (i32.add (local.get $p) (local.get $len)))
          )
          (else
            (if (i32.eq (local.get $k) (i32.const 1))
              (then
                ;; Regime 1: Long RLE / periodic repeating block (overlap copy + extended match >= 256)
                (local.set $len (i32.add (i32.const 280) (i32.and (local.get $rng) (i32.const 63))))
                (if (i32.gt_u (i32.add (local.get $p) (local.get $len)) (local.get $end))
                  (then (local.set $len (i32.sub (local.get $end) (local.get $p))))
                )
                (if (i32.and (local.get $seg) (i32.const 4))
                  (then
                    ;; Single-byte RLE run (dist == 1)
                    (memory.fill (local.get $p) (i32.add (i32.const 65) (i32.and (local.get $rng) (i32.const 15))) (local.get $len))
                    (local.set $p (i32.add (local.get $p) (local.get $len)))
                  )
                  (else
                    ;; 5-byte periodic pattern (dist == 5, overlapping doubling copy)
                    (local.set $k (i32.const 0))
                    (block $p_done
                      (loop $p_lp
                        (br_if $p_done (i32.ge_u (local.get $k) (local.get $len)))
                        (i32.store8 (i32.add (local.get $p) (local.get $k))
                          (i32.add (i32.const 97) (i32.rem_u (local.get $k) (i32.const 5))))
                        (local.set $k (i32.add (local.get $k) (i32.const 1)))
                        (br $p_lp)
                      )
                    )
                    (local.set $p (i32.add (local.get $p) (local.get $len)))
                  )
                )
              )
              (else
                (if (i32.eq (local.get $k) (i32.const 2))
                  (then
                    ;; Regime 2: High-entropy literal burst (>260 bytes -> extended literal LLL == 7, b == 249)
                    (local.set $len (i32.add (i32.const 272) (i32.and (local.get $rng) (i32.const 63))))
                    (if (i32.gt_u (i32.add (local.get $p) (local.get $len)) (local.get $end))
                      (then (local.set $len (i32.sub (local.get $end) (local.get $p))))
                    )
                    (local.set $k (i32.const 0))
                    (block $r_done
                      (loop $r_lp
                        (br_if $r_done (i32.ge_u (local.get $k) (local.get $len)))
                        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
                        (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
                        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))
                        (i32.store8 (i32.add (local.get $p) (local.get $k)) (i32.and (local.get $rng) (i32.const 255)))
                        (local.set $k (i32.add (local.get $k) (i32.const 1)))
                        (br $r_lp)
                      )
                    )
                    (local.set $p (i32.add (local.get $p) (local.get $len)))
                  )
                  (else
                    ;; Regime 3: Far-distance back-reference echo (forces 16-bit offsets O == 1!)
                    (local.set $len (i32.add (i32.const 48) (i32.and (local.get $rng) (i32.const 63))))
                    (if (i32.gt_u (i32.add (local.get $p) (local.get $len)) (local.get $end))
                      (then (local.set $len (i32.sub (local.get $end) (local.get $p))))
                    )
                    (if (i32.gt_u (i32.sub (local.get $p) (local.get $base)) (i32.const 512))
                      (then
                        (memory.copy (local.get $p) (i32.add (local.get $base) (i32.and (local.get $rng) (i32.const 255))) (local.get $len))
                      )
                      (else
                        (memory.fill (local.get $p) (i32.const 0x5A) (local.get $len))
                      )
                    )
                    (local.set $p (i32.add (local.get $p) (local.get $len)))
                  )
                )
              )
            )
          )
        )

        (local.set $seg (i32.add (local.get $seg) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Emit One Valid LZSA1 Command (Token + ExtLit + Literals + Offset + ExtMatch)
  ;; ==========================================================================
  (func $emit_cmd
    (param $out i32) (param $lit_ptr i32) (param $lit_len i32)
    (param $dist i32) (param $mlen i32) (param $is_eod i32)
    (result i32)
    (local $tok i32)
    (local $enc_l i32)
    (local $enc_m i32)
    (local $use16 i32)

    ;; Offset size: 16-bit if EOD or dist > 256
    (local.set $use16
      (i32.or (local.get $is_eod) (i32.gt_u (local.get $dist) (i32.const 256))))

    ;; Encode LLL
    (local.set $enc_l
      (select (local.get $lit_len) (i32.const 7) (i32.lt_u (local.get $lit_len) (i32.const 7))))

    ;; Encode MMMM
    (if (local.get $is_eod)
      (then (local.set $enc_m (i32.const 15)))
      (else
        (if (i32.lt_u (local.get $mlen) (i32.const 18))
          (then (local.set $enc_m (i32.sub (local.get $mlen) (i32.const 3))))
          (else (local.set $enc_m (i32.const 15)))
        )
      )
    )

    ;; Assemble token byte: (use16 << 7) | (enc_l << 4) | enc_m
    (local.set $tok
      (i32.or
        (i32.shl (local.get $use16) (i32.const 7))
        (i32.or (i32.shl (local.get $enc_l) (i32.const 4)) (local.get $enc_m))
      )
    )
    (i32.store8 (local.get $out) (local.get $tok))
    (local.set $out (i32.add (local.get $out) (i32.const 1)))

    ;; Extended literal length
    (if (i32.ge_u (local.get $lit_len) (i32.const 7))
      (then
        (if (i32.lt_u (local.get $lit_len) (i32.const 256))
          (then
            (i32.store8 (local.get $out) (i32.sub (local.get $lit_len) (i32.const 7)))
            (local.set $out (i32.add (local.get $out) (i32.const 1)))
          )
          (else
            (if (i32.lt_u (local.get $lit_len) (i32.const 512))
              (then
                (i32.store8 (local.get $out) (i32.const 249))
                (i32.store8 (i32.add (local.get $out) (i32.const 1)) (i32.sub (local.get $lit_len) (i32.const 256)))
                (local.set $out (i32.add (local.get $out) (i32.const 2)))
              )
              (else
                (i32.store8 (local.get $out) (i32.const 250))
                (i32.store16 (i32.add (local.get $out) (i32.const 1)) (local.get $lit_len))
                (local.set $out (i32.add (local.get $out) (i32.const 3)))
              )
            )
          )
        )
      )
    )

    ;; Literal bytes
    (if (local.get $lit_len)
      (then
        (memory.copy (local.get $out) (local.get $lit_ptr) (local.get $lit_len))
        (local.set $out (i32.add (local.get $out) (local.get $lit_len)))
      )
    )

    ;; Match offset (negative 8-bit or 16-bit, or 0x0000 for EOD)
    (if (local.get $is_eod)
      (then
        (i32.store16 (local.get $out) (i32.const 0))
        (local.set $out (i32.add (local.get $out) (i32.const 2)))
        (i32.store8 (local.get $out) (i32.const 239))
        (i32.store16 (i32.add (local.get $out) (i32.const 1)) (i32.const 0))
        (return (i32.add (local.get $out) (i32.const 3)))
      )
    )

    (if (local.get $use16)
      (then
        (i32.store16 (local.get $out) (i32.sub (i32.const 65536) (local.get $dist)))
        (local.set $out (i32.add (local.get $out) (i32.const 2)))
      )
      (else
        (i32.store8 (local.get $out) (i32.sub (i32.const 256) (local.get $dist)))
        (local.set $out (i32.add (local.get $out) (i32.const 1)))
      )
    )

    ;; Extended match length
    (if (i32.ge_u (local.get $mlen) (i32.const 18))
      (then
        (if (i32.lt_u (local.get $mlen) (i32.const 256))
          (then
            (i32.store8 (local.get $out) (i32.sub (local.get $mlen) (i32.const 18)))
            (local.set $out (i32.add (local.get $out) (i32.const 1)))
          )
          (else
            (if (i32.lt_u (local.get $mlen) (i32.const 512))
              (then
                (i32.store8 (local.get $out) (i32.const 238))
                (i32.store8 (i32.add (local.get $out) (i32.const 1)) (i32.sub (local.get $mlen) (i32.const 256)))
                (local.set $out (i32.add (local.get $out) (i32.const 2)))
              )
              (else
                (i32.store8 (local.get $out) (i32.const 239))
                (i32.store16 (i32.add (local.get $out) (i32.const 1)) (local.get $mlen))
                (local.set $out (i32.add (local.get $out) (i32.const 3)))
              )
            )
          )
        )
      )
    )

    (local.get $out)
  )

  ;; ==========================================================================
  ;; Fast Hash-Table LZSA1 Compressor (Generates Authentic Compressed Stream)
  ;; ==========================================================================
  (func $lzsa1_compress (param $src i32) (param $len i32) (param $dst i32) (result i32)
    (local $end i32)
    (local $p i32)
    (local $anchor i32)
    (local $out i32)
    (local $h i32)
    (local $ref i32)
    (local $dist i32)
    (local $mlen i32)
    (local $max_m i32)

    ;; Reset 4096-entry hash table to 0xFFFFFFFF (-1)
    (memory.fill (global.get $HASH_BASE) (i32.const 255) (i32.const 16384))

    (local.set $end (i32.add (local.get $src) (local.get $len)))
    (local.set $p (local.get $src))
    (local.set $anchor (local.get $src))
    (local.set $out (local.get $dst))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (i32.add (local.get $p) (i32.const 4)) (local.get $end)))

        ;; 3-byte hash -> slot 0..4095
        (local.set $h
          (i32.and
            (i32.shr_u
              (i32.mul
                (i32.and (i32.load (local.get $p)) (i32.const 0xFFFFFF))
                (i32.const 2654435761)
              )
              (i32.const 20)
            )
            (i32.const 4095)
          )
        )
        (local.set $ref (i32.load (i32.add (global.get $HASH_BASE) (i32.shl (local.get $h) (i32.const 2)))))
        (i32.store (i32.add (global.get $HASH_BASE) (i32.shl (local.get $h) (i32.const 2))) (local.get $p))

        ;; Check match validity (within 65535 bytes, >= 3 matching bytes)
        (if
          (i32.and
            (i32.ne (local.get $ref) (i32.const -1))
            (i32.le_u (i32.sub (local.get $p) (local.get $ref)) (i32.const 65535))
          )
          (then
            (if
              (i32.and
                (i32.eq (i32.load16_u (local.get $ref)) (i32.load16_u (local.get $p)))
                (i32.eq
                  (i32.load8_u (i32.add (local.get $ref) (i32.const 2)))
                  (i32.load8_u (i32.add (local.get $p) (i32.const 2)))
                )
              )
              (then
                (local.set $dist (i32.sub (local.get $p) (local.get $ref)))
                (local.set $max_m (i32.sub (local.get $end) (local.get $p)))
                (if (i32.gt_u (local.get $max_m) (i32.const 1024))
                  (then (local.set $max_m (i32.const 1024)))
                )
                (local.set $mlen (i32.const 3))
                (block $m_done
                  (loop $m_lp
                    (br_if $m_done (i32.ge_u (local.get $mlen) (local.get $max_m)))
                    (br_if $m_done
                      (i32.ne
                        (i32.load8_u (i32.add (local.get $ref) (local.get $mlen)))
                        (i32.load8_u (i32.add (local.get $p) (local.get $mlen)))
                      )
                    )
                    (local.set $mlen (i32.add (local.get $mlen) (i32.const 1)))
                    (br $m_lp)
                  )
                )

                (local.set $out
                  (call $emit_cmd
                    (local.get $out)
                    (local.get $anchor)
                    (i32.sub (local.get $p) (local.get $anchor))
                    (local.get $dist)
                    (local.get $mlen)
                    (i32.const 0)
                  )
                )
                (local.set $p (i32.add (local.get $p) (local.get $mlen)))
                (local.set $anchor (local.get $p))
                (br $lp)
              )
            )
          )
        )

        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (br $lp)
      )
    )

    ;; Emit trailing literals + EOD terminator
    (local.set $out
      (call $emit_cmd
        (local.get $out)
        (local.get $anchor)
        (i32.sub (local.get $end) (local.get $anchor))
        (i32.const 0)
        (i32.const 0)
        (i32.const 1)
      )
    )
    (i32.sub (local.get $out) (local.get $dst))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $comp_len i32)
    (local $dec_len i32)
    (local $round i32)
    (local $i i32)
    (local $acc i32)
    (local $orig_b i32)
    (local $out_b i32)

    (call $init_token_luts)
    (call $generate_corpus)

    ;; Compress corpus into a genuine byte-aligned LZSA1 stream
    (local.set $comp_len
      (call $lzsa1_compress (global.get $ORIG_BASE) (global.get $CORPUS_LEN) (global.get $COMP_BASE)))

    ;; Confirm genuine compression occurred
    (if (i32.ge_u (local.get $comp_len) (global.get $CORPUS_LEN))
      (then (return (i32.const 0xDEAD0001)))
    )

    (local.set $acc (i32.xor (global.get $FNV_OFFSET) (local.get $comp_len)))
    (local.set $acc (i32.mul (local.get $acc) (global.get $FNV_PRIME)))

    ;; Run 24 full LZSA1 tail-call decompression passes and verify round-trip integrity
    (local.set $round (i32.const 0))
    (block $rounds_done
      (loop $round_lp
        (br_if $rounds_done (i32.ge_u (local.get $round) (i32.const 24)))

        ;; Clear output buffer before each decode pass
        (memory.fill (global.get $OUT_BASE) (i32.const 0) (global.get $CORPUS_LEN))

        ;; Execute zero-bit-shift tail-call LZSA1 decompressor
        (local.set $dec_len
          (call $dispatch_token (global.get $COMP_BASE) (global.get $OUT_BASE) (global.get $OUT_BASE)))

        (if (i32.ne (local.get $dec_len) (global.get $CORPUS_LEN))
          (then (return (i32.const 0xDEAD0002)))
        )

        ;; Verify exact byte-for-byte reconstruction & fold checksum on first/last/stride passes
        (local.set $i (i32.const 0))
        (block $chk_done
          (loop $chk_lp
            (br_if $chk_done (i32.ge_u (local.get $i) (global.get $CORPUS_LEN)))
            (local.set $orig_b (i32.load (i32.add (global.get $ORIG_BASE) (local.get $i))))
            (local.set $out_b  (i32.load (i32.add (global.get $OUT_BASE)  (local.get $i))))
            (if (i32.ne (local.get $orig_b) (local.get $out_b))
              (then (return (i32.const 0xDEAD0003)))
            )
            (local.set $acc
              (i32.mul
                (i32.xor (local.get $acc) (local.get $out_b))
                (global.get $FNV_PRIME)
              )
            )
            (local.set $i (i32.add (local.get $i) (i32.const 4)))
            (br $chk_lp)
          )
        )

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $round_lp)
      )
    )

    (local.get $acc)
  )
)
