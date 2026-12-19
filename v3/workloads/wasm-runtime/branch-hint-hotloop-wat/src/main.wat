(module
  ;; ==========================================================================
  ;; branch-hint-hotloop-wat
  ;; Handcrafted Wasm 3.0 hot-loop binary packet filter, SWAR ASCII/UTF-8
  ;; scanner, and LEB128 varint decoder heavily annotated with
  ;; (@metadata.code.branch_hint "\01") hot paths and "\00" cold trap paths,
  ;; plus extended-const layout constants and tail-call cold-path dispatch.
  ;; ==========================================================================

  (memory (export "memory") 5)

  ;; Extended-const memory layout & hashing constants (Wasm 3.0)
  (global $PKT_BASE i32 (i32.mul (i32.const 64) (i32.const 64)))            ;; 4096
  (global $OUT_BASE i32 (i32.mul (i32.const 2048) (i32.const 64)))          ;; 131072
  (global $TXT_BASE i32
    (i32.add (i32.mul (i32.const 2048) (i32.const 64))
             (i32.mul (i32.const 1024) (i32.const 64))))                    ;; 196608
  (global $VAR_BASE i32 (i32.mul (i32.const 4096) (i32.const 64)))          ;; 262144

  (global $FNV_OFFSET i32
    (i32.add (i32.mul (i32.const 1083068130) (i32.const 2)) (i32.const 1))) ;; 2166136261
  (global $FNV_PRIME i32
    (i32.add (i32.mul (i32.const 4096) (i32.const 4096)) (i32.const 403)))  ;; 16777619

  ;; Mutable scanner state (fully reset on every benchmark invocation)
  (global $rng (mut i32) (i32.const 0))
  (global $pkt_end (mut i32) (i32.const 0))
  (global $out_cnt (mut i32) (i32.const 0))
  (global $fault_magic (mut i32) (i32.const 0))
  (global $fault_len (mut i32) (i32.const 0))
  (global $fault_crc (mut i32) (i32.const 0))
  (global $escaped_cnt (mut i32) (i32.const 0))
  (global $utf8_multibyte (mut i32) (i32.const 0))
  (global $utf8_faults (mut i32) (i32.const 0))
  (global $varint_multi (mut i32) (i32.const 0))
  (global $varint_faults (mut i32) (i32.const 0))

  ;; Xorshift32 PRNG for deterministic stream synthesis
  (func $next_u32 (result i32)
    (local $x i32)
    (local.set $x (global.get $rng))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
    (global.set $rng (local.get $x))
    (local.get $x)
  )

  ;; FNV-1a mix helper
  (func $fnv_mix (param $h i32) (param $v i32) (result i32)
    (i32.mul (i32.xor (local.get $h) (local.get $v)) (global.get $FNV_PRIME))
  )

  ;; ==========================================================================
  ;; Stream Synthesis: 99%+ clean hot-path records, <1% rare slow/fault records
  ;; ==========================================================================
  (func $synth_packets (param $count i32)
    (local $i i32)
    (local $pos i32)
    (local $r i32)
    (local $plen i32)
    (local $flags i32)
    (local $k i32)
    (local $b i32)
    (local $crc i32)

    (local.set $pos (global.get $PKT_BASE))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))

        (local.set $r (call $next_u32))
        ;; Payload length 8..23 (always 4-byte aligned header + payload + crc)
        (local.set $plen (i32.add (i32.const 8) (i32.and (local.get $r) (i32.const 15))))
        (local.set $flags (i32.const 0))

        ;; 0.4% escaped flag (slow path)
        (@metadata.code.branch_hint "\00")
        (if (i32.eq (i32.and (local.get $r) (i32.const 255)) (i32.const 17))
          (then (local.set $flags (i32.const 1)))
        )

        ;; Default valid magic 0xA55A
        (i32.store16 (local.get $pos) (i32.const 0xA55A))

        ;; 0.1% corrupt magic (cold trap)
        (@metadata.code.branch_hint "\00")
        (if (i32.eq (i32.and (local.get $r) (i32.const 1023)) (i32.const 777))
          (then (i32.store16 (local.get $pos) (i32.const 0xDEAD)))
        )

        ;; 0.1% illegal payload length > 24 (cold trap, still advances safely)
        (@metadata.code.branch_hint "\00")
        (if (i32.eq (i32.and (local.get $r) (i32.const 1023)) (i32.const 513))
          (then
            (i32.store8 (i32.add (local.get $pos) (i32.const 2)) (local.get $flags))
            (i32.store8 (i32.add (local.get $pos) (i32.const 3)) (i32.const 99))
            ;; Write sync sentinel after 4-byte corrupt header so recovery can resync
            (local.set $pos (i32.add (local.get $pos) (i32.const 4)))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $lp)
          )
        )

        (i32.store8 (i32.add (local.get $pos) (i32.const 2)) (local.get $flags))
        (i32.store8 (i32.add (local.get $pos) (i32.const 3)) (local.get $plen))

        ;; Fill payload bytes & compute rolling checksum byte
        (local.set $crc (i32.xor (local.get $flags) (local.get $plen)))
        (local.set $k (i32.const 0))
        (loop $plp
          (local.set $b
            (i32.add
              (i32.const 33)
              (i32.rem_u
                (i32.add (local.get $r) (i32.mul (local.get $k) (i32.const 29)))
                (i32.const 90))))
          (i32.store8 (i32.add (i32.add (local.get $pos) (i32.const 4)) (local.get $k)) (local.get $b))
          (local.set $crc (i32.and (i32.add (i32.xor (local.get $crc) (local.get $b)) (i32.const 13)) (i32.const 255)))
          (local.set $k (i32.add (local.get $k) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $plp (i32.lt_u (local.get $k) (local.get $plen)))
        )

        ;; 0.1% corrupt CRC (cold trap)
        (@metadata.code.branch_hint "\00")
        (if (i32.eq (i32.and (local.get $r) (i32.const 1023)) (i32.const 333))
          (then (local.set $crc (i32.xor (local.get $crc) (i32.const 0xFF))))
        )

        (i32.store8 (i32.add (i32.add (local.get $pos) (i32.const 4)) (local.get $plen)) (local.get $crc))
        (local.set $pos (i32.add (local.get $pos) (i32.add (local.get $plen) (i32.const 5))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $lp)
      )
    )
    (global.set $pkt_end (local.get $pos))
  )

  ;; Synthesize 48 KiB text stream (99.4% pure ASCII, 0.4% valid 2-byte UTF-8, 0.2% invalid)
  (func $synth_text (param $len i32)
    (local $i i32)
    (local $base i32)
    (local $r i32)
    (local.set $base (global.get $TXT_BASE))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))

        (local.set $r (call $next_u32))
        ;; Fast 99.4%: emit 4 clean printable ASCII bytes at once
        (@metadata.code.branch_hint "\01")
        (if (i32.and
              (i32.le_u (i32.add (local.get $i) (i32.const 4)) (local.get $len))
              (i32.gt_u (i32.and (local.get $r) (i32.const 511)) (i32.const 2)))
          (then
            (i32.store (i32.add (local.get $base) (local.get $i))
              (i32.or
                (i32.and (local.get $r) (i32.const 0x3F3F3F3F))
                (i32.const 0x40404040)))
            (local.set $i (i32.add (local.get $i) (i32.const 4)))
            (br $lp)
          )
        )

        ;; Rare path: either valid 2-byte UTF-8 or invalid sentinel byte
        (@metadata.code.branch_hint "\01")
        (if (i32.and
              (i32.lt_u (i32.add (local.get $i) (i32.const 1)) (local.get $len))
              (i32.ne (i32.and (local.get $r) (i32.const 3)) (i32.const 0)))
          (then
            ;; Valid 2-byte UTF-8: 0xC3 0xA9 ('e' acute)
            (i32.store8 (i32.add (local.get $base) (local.get $i)) (i32.const 0xC3))
            (i32.store8 (i32.add (local.get $base) (i32.add (local.get $i) (i32.const 1))) (i32.const 0xA9))
            (local.set $i (i32.add (local.get $i) (i32.const 2)))
          )
          (else
            ;; Invalid UTF-8 byte 0xFF
            (i32.store8 (i32.add (local.get $base) (local.get $i)) (i32.const 0xFF))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
          )
        )
        (@metadata.code.branch_hint "\01")
        (br $lp)
      )
    )
  )

  ;; Synthesize LEB128 varint buffer (99% 1-byte fast path, 0.8% 2-byte, 0.2% 6-byte overflow)
  (func $synth_varints (param $count i32) (result i32)
    (local $i i32)
    (local $pos i32)
    (local $r i32)
    (local.set $pos (global.get $VAR_BASE))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $r (call $next_u32))

        (@metadata.code.branch_hint "\01")
        (if (i32.gt_u (i32.and (local.get $r) (i32.const 127)) (i32.const 1))
          (then
            ;; Hot 1-byte varint 0..127
            (i32.store8 (local.get $pos) (i32.and (i32.shr_u (local.get $r) (i32.const 8)) (i32.const 0x7F)))
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
          )
          (else
            (@metadata.code.branch_hint "\01")
            (if (i32.ne (i32.and (local.get $r) (i32.const 511)) (i32.const 0))
              (then
                ;; 2-byte varint
                (i32.store8 (local.get $pos) (i32.or (i32.and (local.get $r) (i32.const 0x7F)) (i32.const 0x80)))
                (i32.store8 (i32.add (local.get $pos) (i32.const 1))
                  (i32.and (i32.shr_u (local.get $r) (i32.const 16)) (i32.const 0x3F)))
                (local.set $pos (i32.add (local.get $pos) (i32.const 2)))
              )
              (else
                ;; Cold 6-byte overflowing varint (triggers overflow trap handler)
                (i32.store8 (local.get $pos) (i32.const 0x81))
                (i32.store8 (i32.add (local.get $pos) (i32.const 1)) (i32.const 0x82))
                (i32.store8 (i32.add (local.get $pos) (i32.const 2)) (i32.const 0x83))
                (i32.store8 (i32.add (local.get $pos) (i32.const 3)) (i32.const 0x84))
                (i32.store8 (i32.add (local.get $pos) (i32.const 4)) (i32.const 0x85))
                (i32.store8 (i32.add (local.get $pos) (i32.const 5)) (i32.const 0x06))
                (local.set $pos (i32.add (local.get $pos) (i32.const 6)))
              )
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $lp)
      )
    )
    (local.get $pos)
  )

  ;; ==========================================================================
  ;; Pass 1: Branch-Hinted Binary Packet Hot-Loop Scanner + Cold Tail-Call Traps
  ;; ==========================================================================

  ;; Cold trap handler: corrupt magic header -> record fault and resync to next 0xA55A
  (func $cold_bad_magic (param $pos i32) (param $end i32) (param $acc i32) (result i32)
    (local $p i32)
    (global.set $fault_magic (i32.add (global.get $fault_magic) (i32.const 1)))
    (local.set $acc (call $fnv_mix (local.get $acc) (i32.xor (local.get $pos) (i32.const 0xBAD1))))
    ;; Advance past bad header and scan forward for next 0xA55A magic
    (local.set $p (i32.add (local.get $pos) (i32.const 2)))
    (block $found
      (loop $resync
        (@metadata.code.branch_hint "\00")
        (br_if $found (i32.ge_u (i32.add (local.get $p) (i32.const 2)) (local.get $end)))
        (@metadata.code.branch_hint "\00")
        (br_if $found (i32.eq (i32.load16_u (local.get $p)) (i32.const 0xA55A)))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $resync)
      )
    )
    (return_call $scan_packets_loop (local.get $p) (local.get $end) (local.get $acc))
  )

  ;; Cold trap handler: illegal payload length -> record fault and step past 4B header
  (func $cold_bad_len (param $pos i32) (param $end i32) (param $acc i32) (result i32)
    (global.set $fault_len (i32.add (global.get $fault_len) (i32.const 1)))
    (local.set $acc (call $fnv_mix (local.get $acc) (i32.xor (local.get $pos) (i32.const 0xBAD2))))
    (return_call $scan_packets_loop (i32.add (local.get $pos) (i32.const 4)) (local.get $end) (local.get $acc))
  )

  ;; Cold trap handler: CRC mismatch -> record fault and advance to next packet
  (func $cold_bad_crc (param $next_pos i32) (param $end i32) (param $acc i32) (result i32)
    (global.set $fault_crc (i32.add (global.get $fault_crc) (i32.const 1)))
    (local.set $acc (call $fnv_mix (local.get $acc) (i32.xor (local.get $next_pos) (i32.const 0xBAD3))))
    (return_call $scan_packets_loop (local.get $next_pos) (local.get $end) (local.get $acc))
  )

  ;; Slow-path escaped packet processor
  (func $slow_escaped_fold (param $ptr i32) (param $plen i32) (result i32)
    (local $k i32)
    (local $s i32)
    (global.set $escaped_cnt (i32.add (global.get $escaped_cnt) (i32.const 1)))
    (local.set $s (i32.const 0x55AA))
    (local.set $k (i32.const 0))
    (loop $lp
      (local.set $s
        (i32.add
          (i32.rotl (local.get $s) (i32.const 3))
          (i32.xor (i32.load8_u (i32.add (local.get $ptr) (local.get $k))) (i32.const 0x5C))))
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp (i32.lt_u (local.get $k) (local.get $plen)))
    )
    (local.get $s)
  )

  ;; Hot-loop binary packet scanner with branch hints on every guard
  (func $scan_packets_loop (param $pos i32) (param $end i32) (param $acc i32) (result i32)
    (local $magic i32)
    (local $flags i32)
    (local $plen i32)
    (local $k i32)
    (local $b i32)
    (local $crc i32)
    (local $sum i32)
    (local $next_pos i32)
    (local $expected_crc i32)
    (local $out_idx i32)

    (block $done
      (loop $lp
        ;; Cold exit check: almost always more packets to scan
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.gt_u (i32.add (local.get $pos) (i32.const 5)) (local.get $end)))

        ;; Hot guard 1: magic header == 0xA55A
        (local.set $magic (i32.load16_u (local.get $pos)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $magic) (i32.const 0xA55A))
          (then
            (return_call $cold_bad_magic (local.get $pos) (local.get $end) (local.get $acc))
          )
        )

        (local.set $flags (i32.load8_u (i32.add (local.get $pos) (i32.const 2))))
        (local.set $plen (i32.load8_u (i32.add (local.get $pos) (i32.const 3))))
        (local.set $next_pos (i32.add (local.get $pos) (i32.add (local.get $plen) (i32.const 5))))

        ;; Cold guard 2: invalid length or truncated packet
        (@metadata.code.branch_hint "\00")
        (if (i32.or
              (i32.or (i32.lt_u (local.get $plen) (i32.const 4)) (i32.gt_u (local.get $plen) (i32.const 24)))
              (i32.gt_u (local.get $next_pos) (local.get $end)))
          (then
            (return_call $cold_bad_len (local.get $pos) (local.get $end) (local.get $acc))
          )
        )

        ;; Hot payload checksum + sum loop
        (local.set $crc (i32.xor (local.get $flags) (local.get $plen)))
        (local.set $sum (i32.const 0))
        (local.set $k (i32.const 0))
        (loop $plp
          (local.set $b (i32.load8_u (i32.add (i32.add (local.get $pos) (i32.const 4)) (local.get $k))))
          (local.set $crc (i32.and (i32.add (i32.xor (local.get $crc) (local.get $b)) (i32.const 13)) (i32.const 255)))
          (local.set $sum (i32.add (local.get $sum) (local.get $b)))
          (local.set $k (i32.add (local.get $k) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $plp (i32.lt_u (local.get $k) (local.get $plen)))
        )

        ;; Cold guard 3: CRC mismatch
        (local.set $expected_crc (i32.load8_u (i32.sub (local.get $next_pos) (i32.const 1))))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $crc) (local.get $expected_crc))
          (then
            (return_call $cold_bad_crc (local.get $next_pos) (local.get $end) (local.get $acc))
          )
        )

        ;; Cold guard 4: rare escaped flag slow path
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $flags) (i32.const 0))
          (then
            (local.set $sum
              (i32.xor (local.get $sum)
                (call $slow_escaped_fold (i32.add (local.get $pos) (i32.const 4)) (local.get $plen))))
          )
        )

        ;; Hot predicate filter: store matching packet summaries into OUT_BASE
        (@metadata.code.branch_hint "\01")
        (if (i32.ne (i32.and (local.get $sum) (i32.const 7)) (i32.const 0))
          (then
            (local.set $out_idx (global.get $out_cnt))
            (@metadata.code.branch_hint "\01")
            (if (i32.lt_u (local.get $out_idx) (i32.const 16384))
              (then
                (i32.store
                  (i32.add (global.get $OUT_BASE) (i32.shl (local.get $out_idx) (i32.const 2)))
                  (local.get $sum))
                (global.set $out_cnt (i32.add (local.get $out_idx) (i32.const 1)))
              )
            )
            (local.set $acc (call $fnv_mix (local.get $acc) (local.get $sum)))
          )
        )

        (local.set $pos (local.get $next_pos))
        (@metadata.code.branch_hint "\01")
        (br $lp)
      )
    )
    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Pass 2: Branch-Hinted SWAR ASCII / UTF-8 Fast-Path Validator
  ;; ==========================================================================
  (func $cold_utf8_fault (param $pos i32) (param $end i32) (param $acc i32) (result i32)
    (global.set $utf8_faults (i32.add (global.get $utf8_faults) (i32.const 1)))
    (local.set $acc (call $fnv_mix (local.get $acc) (i32.xor (local.get $pos) (i32.const 0xE8F1))))
    (return_call $scan_utf8_loop (i32.add (local.get $pos) (i32.const 1)) (local.get $end) (local.get $acc))
  )

  (func $scan_utf8_loop (param $pos i32) (param $end i32) (param $acc i32) (result i32)
    (local $word i32)
    (local $b0 i32)
    (local $b1 i32)

    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $pos) (local.get $end)))

        ;; Hot SWAR 4-byte ASCII fast path (taken ~98% of iterations)
        (@metadata.code.branch_hint "\01")
        (if (i32.le_u (i32.add (local.get $pos) (i32.const 4)) (local.get $end))
          (then
            (local.set $word (i32.load (local.get $pos)))
            (@metadata.code.branch_hint "\01")
            (if (i32.eqz (i32.and (local.get $word) (i32.const 0x80808080)))
              (then
                (local.set $acc (call $fnv_mix (local.get $acc) (local.get $word)))
                (local.set $pos (i32.add (local.get $pos) (i32.const 4)))
                (br $lp)
              )
            )
          )
        )

        ;; Byte-by-byte fallback for non-ASCII or tail bytes
        (local.set $b0 (i32.load8_u (local.get $pos)))
        (@metadata.code.branch_hint "\01")
        (if (i32.lt_u (local.get $b0) (i32.const 0x80))
          (then
            (local.set $acc (call $fnv_mix (local.get $acc) (local.get $b0)))
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
            (br $lp)
          )
        )

        ;; Cold 2-byte UTF-8 sequence check: 0xC2..0xDF followed by 0x80..0xBF
        (@metadata.code.branch_hint "\01")
        (if (i32.and
              (i32.and (i32.ge_u (local.get $b0) (i32.const 0xC2)) (i32.le_u (local.get $b0) (i32.const 0xDF)))
              (i32.lt_u (i32.add (local.get $pos) (i32.const 1)) (local.get $end)))
          (then
            (local.set $b1 (i32.load8_u (i32.add (local.get $pos) (i32.const 1))))
            (@metadata.code.branch_hint "\01")
            (if (i32.eq (i32.and (local.get $b1) (i32.const 0xC0)) (i32.const 0x80))
              (then
                (global.set $utf8_multibyte (i32.add (global.get $utf8_multibyte) (i32.const 1)))
                (local.set $acc
                  (call $fnv_mix (local.get $acc)
                    (i32.or (i32.shl (i32.and (local.get $b0) (i32.const 0x1F)) (i32.const 6))
                            (i32.and (local.get $b1) (i32.const 0x3F)))))
                (local.set $pos (i32.add (local.get $pos) (i32.const 2)))
                (br $lp)
              )
            )
          )
        )

        ;; Cold trap: invalid UTF-8 byte sequence
        (return_call $cold_utf8_fault (local.get $pos) (local.get $end) (local.get $acc))
      )
    )
    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Pass 3: Branch-Hinted LEB128 Varint Hot-Loop Decoder + Cold Overflow Trap
  ;; ==========================================================================
  (func $cold_varint_overflow (param $pos i32) (param $end i32) (param $acc i32) (result i32)
    (local $p i32)
    (global.set $varint_faults (i32.add (global.get $varint_faults) (i32.const 1)))
    (local.set $acc (call $fnv_mix (local.get $acc) (i32.xor (local.get $pos) (i32.const 0xFA07))))
    ;; Drain remaining continuation bytes of malformed varint
    (local.set $p (local.get $pos))
    (block $drained
      (loop $dlp
        (@metadata.code.branch_hint "\00")
        (br_if $drained (i32.ge_u (local.get $p) (local.get $end)))
        (@metadata.code.branch_hint "\01")
        (if (i32.eqz (i32.and (i32.load8_u (local.get $p)) (i32.const 0x80)))
          (then
            (local.set $p (i32.add (local.get $p) (i32.const 1)))
            (br $drained)
          )
        )
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (br $dlp)
      )
    )
    (return_call $scan_varints_loop (local.get $p) (local.get $end) (local.get $acc))
  )

  (func $scan_varints_loop (param $pos i32) (param $end i32) (param $acc i32) (result i32)
    (local $b i32)
    (local $val i32)
    (local $shift i32)

    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $pos) (local.get $end)))

        (local.set $b (i32.load8_u (local.get $pos)))
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))

        ;; Hot 99% 1-byte LEB128 fast path
        (@metadata.code.branch_hint "\01")
        (if (i32.lt_u (local.get $b) (i32.const 0x80))
          (then
            (local.set $acc (call $fnv_mix (local.get $acc) (local.get $b)))
            (br $lp)
          )
        )

        ;; Cold multi-byte LEB128 slow path
        (global.set $varint_multi (i32.add (global.get $varint_multi) (i32.const 1)))
        (local.set $val (i32.and (local.get $b) (i32.const 0x7F)))
        (local.set $shift (i32.const 7))

        (block $decoded
          (loop $mlp
            (@metadata.code.branch_hint "\00")
            (if (i32.or (i32.ge_u (local.get $pos) (local.get $end))
                        (i32.ge_u (local.get $shift) (i32.const 35)))
              (then
                (return_call $cold_varint_overflow (local.get $pos) (local.get $end) (local.get $acc))
              )
            )
            (local.set $b (i32.load8_u (local.get $pos)))
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
            (local.set $val
              (i32.or (local.get $val)
                (i32.shl (i32.and (local.get $b) (i32.const 0x7F)) (local.get $shift))))
            (@metadata.code.branch_hint "\01")
            (br_if $decoded (i32.lt_u (local.get $b) (i32.const 0x80)))
            (local.set $shift (i32.add (local.get $shift) (i32.const 7)))
            (br $mlp)
          )
        )

        (local.set $acc (call $fnv_mix (local.get $acc) (local.get $val)))
        (@metadata.code.branch_hint "\01")
        (br $lp)
      )
    )
    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure & Idempotent)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $round i32)
    (local $acc i32)
    (local $var_end i32)
    (local $i i32)

    ;; Reset all mutable globals for strict idempotence
    (global.set $rng (i32.const 0x13579BDF))
    (global.set $fault_magic (i32.const 0))
    (global.set $fault_len (i32.const 0))
    (global.set $fault_crc (i32.const 0))
    (global.set $escaped_cnt (i32.const 0))
    (global.set $utf8_multibyte (i32.const 0))
    (global.set $utf8_faults (i32.const 0))
    (global.set $varint_multi (i32.const 0))
    (global.set $varint_faults (i32.const 0))

    (local.set $acc (global.get $FNV_OFFSET))
    (local.set $round (i32.const 0))

    (block $rounds_done
      (loop $round_lp
        (@metadata.code.branch_hint "\00")
        (br_if $rounds_done (i32.ge_u (local.get $round) (i32.const 16)))

        (global.set $out_cnt (i32.const 0))

        ;; 1. Synthesize & scan 4,096 binary packets
        (call $synth_packets (i32.const 4096))
        (local.set $acc
          (call $scan_packets_loop (global.get $PKT_BASE) (global.get $pkt_end) (local.get $acc)))

        ;; Fold filtered output buffer summaries
        (local.set $i (i32.const 0))
        (block $out_done
          (loop $out_lp
            (@metadata.code.branch_hint "\00")
            (br_if $out_done (i32.ge_u (local.get $i) (global.get $out_cnt)))
            (local.set $acc
              (call $fnv_mix (local.get $acc)
                (i32.load (i32.add (global.get $OUT_BASE) (i32.shl (local.get $i) (i32.const 2))))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br $out_lp)
          )
        )

        ;; 2. Synthesize & scan 48 KiB ASCII/UTF-8 stream
        (call $synth_text (i32.const 49152))
        (local.set $acc
          (call $scan_utf8_loop (global.get $TXT_BASE)
            (i32.add (global.get $TXT_BASE) (i32.const 49152)) (local.get $acc)))

        ;; 3. Synthesize & scan 16,384 LEB128 varints
        (local.set $var_end (call $synth_varints (i32.const 16384)))
        (local.set $acc
          (call $scan_varints_loop (global.get $VAR_BASE) (local.get $var_end) (local.get $acc)))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $round_lp)
      )
    )

    ;; Fold all cold-path fault & slow-path telemetry counters into checksum
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $fault_magic)))
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $fault_len)))
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $fault_crc)))
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $escaped_cnt)))
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $utf8_multibyte)))
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $utf8_faults)))
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $varint_multi)))
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $varint_faults)))

    (local.get $acc)
  )
)
