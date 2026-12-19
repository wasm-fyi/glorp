(module
  ;; ==========================================================================
  ;; 16-State Zero-Stack Tail-Call Protocol Trampoline (Wasm 3.0)
  ;;
  ;; Implements a framed binary telemetry & RPC wire-protocol state machine
  ;; executing 110,000+ state transitions in O(1) call stack space across:
  ;;   - direct `return_call`
  ;;   - indirect `return_call_indirect`
  ;;   - typed function reference `return_call_ref`
  ;; ==========================================================================

  ;; Uniform state handler signature shared by all 16 protocol states
  (type $state_fn (func
    (param $pos i32)
    (param $end i32)
    (param $rem i32)
    (param $flags i32)
    (param $key i32)
    (param $crc i32)
    (param $acc i64)
    (param $trans i32)
    (result i64)
  ))

  ;; Linear memory: 2 pages (128 KiB)
  ;;   0x00000 .. 0x1BFFF : Deterministic synthesized wire packet stream
  ;;   0x1E000 .. 0x1E03F : Per-state transition counters (16 x i32)
  ;;   0x1E040 .. 0x1E07F : Per-stream packet counters (16 x i32)
  ;;   0x1E080 .. 0x1E09F : Protocol metrics (valid, ack, ctrl, bad_ver, bad_crc, bad_mac, resyncs)
  (memory $mem 2)

  ;; Indirect funcref table for `return_call_indirect`
  (table $indirect_tbl 16 funcref)
  (elem (table $indirect_tbl) (i32.const 0) func
    $s00_sync_a
    $s01_sync_b
    $s02_version
    $s03_flags
    $s04_stream
    $s05_seq_hi
    $s06_seq_lo
    $s07_len_hi
    $s08_len_lo
    $s09_hdr_crc
    $s10_pay_plain
    $s11_pay_xor
    $s12_pay_rle_tok
    $s13_pay_rle_data
    $s14_trailer_ack
    $s15_resync
  )

  ;; Typed function reference table for `return_call_ref`
  (table $typed_tbl 16 (ref null $state_fn))
  (elem (table $typed_tbl) (i32.const 0) (ref null $state_fn)
    (ref.func $s00_sync_a)
    (ref.func $s01_sync_b)
    (ref.func $s02_version)
    (ref.func $s03_flags)
    (ref.func $s04_stream)
    (ref.func $s05_seq_hi)
    (ref.func $s06_seq_lo)
    (ref.func $s07_len_hi)
    (ref.func $s08_len_lo)
    (ref.func $s09_hdr_crc)
    (ref.func $s10_pay_plain)
    (ref.func $s11_pay_xor)
    (ref.func $s12_pay_rle_tok)
    (ref.func $s13_pay_rle_data)
    (ref.func $s14_trailer_ack)
    (ref.func $s15_resync)
  )

  ;; Scratch protocol header & sub-state registers (reset every benchmark() call)
  (global $g_hdr_xor (mut i32) (i32.const 0))
  (global $g_stream_id (mut i32) (i32.const 0))
  (global $g_seq (mut i32) (i32.const 0))
  (global $g_rle_mode (mut i32) (i32.const 0))
  (global $g_rle_cnt (mut i32) (i32.const 0))
  (global $g_mac_hi (mut i32) (i32.const 0))

  ;; Constants
  (global $STATS_STATE_OFF i32 (i32.const 0x1E000))
  (global $STATS_STREAM_OFF i32 (i32.const 0x1E040))
  (global $STATS_METRIC_OFF i32 (i32.const 0x1E080))

  ;; ==========================================================================
  ;; Helpers: CRC-16/CCITT-like rolling mix, counter bump, PRNG, stream synth
  ;; ==========================================================================

  (func $bump_state (param $id i32)
    (local $addr i32)
    (local.set $addr (i32.add (global.get $STATS_STATE_OFF) (i32.shl (local.get $id) (i32.const 2))))
    (i32.store (local.get $addr) (i32.add (i32.load (local.get $addr)) (i32.const 1)))
  )

  (func $bump_metric (param $idx i32)
    (local $addr i32)
    (local.set $addr (i32.add (global.get $STATS_METRIC_OFF) (i32.shl (local.get $idx) (i32.const 2))))
    (i32.store (local.get $addr) (i32.add (i32.load (local.get $addr)) (i32.const 1)))
  )

  (func $bump_stream (param $sid i32)
    (local $addr i32)
    (local.set $addr
      (i32.add (global.get $STATS_STREAM_OFF)
        (i32.shl (i32.and (local.get $sid) (i32.const 15)) (i32.const 2))))
    (i32.store (local.get $addr) (i32.add (i32.load (local.get $addr)) (i32.const 1)))
  )

  ;; Rolling 16-bit CRC step
  (func $crc_step (param $crc i32) (param $b i32) (result i32)
    (local $x i32)
    (local.set $x (i32.xor (i32.and (i32.shr_u (local.get $crc) (i32.const 8)) (i32.const 0xFF)) (local.get $b)))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 4))))
    (i32.and
      (i32.xor
        (i32.shl (local.get $crc) (i32.const 8))
        (i32.xor
          (i32.shl (local.get $x) (i32.const 12))
          (i32.xor (i32.shl (local.get $x) (i32.const 5)) (local.get $x))))
      (i32.const 0xFFFF))
  )

  ;; Mix byte into 64-bit accumulator
  (func $mix64 (param $acc i64) (param $v i64) (result i64)
    (local $h i64)
    (local.set $h (i64.xor (local.get $acc) (local.get $v)))
    (local.set $h (i64.mul (local.get $h) (i64.const 0x100000001b3)))
    (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 29)))
  )

  ;; Advance 32-bit LCG keystream
  (func $next_key (param $k i32) (result i32)
    (i32.add (i32.mul (local.get $k) (i32.const 1664525)) (i32.const 1013904223))
  )

  ;; Finalize checksum when stream reaches end
  (func $finish (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $i i32)
    (local $h i64)
    (local.set $h (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $trans))))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $crc))))
    ;; Fold all 16 state counters, 16 stream counters, and 8 protocol metric slots
    (local.set $i (i32.const 0))
    (loop $lp
      (local.set $h
        (call $mix64 (local.get $h)
          (i64.extend_i32_u (i32.load (i32.add (global.get $STATS_STATE_OFF) (i32.shl (local.get $i) (i32.const 2)))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $lp (i32.lt_u (local.get $i) (i32.const 40)))
    )
    (local.get $h)
  )

  ;; ==========================================================================
  ;; 16 Mutual Tail-Recursive Protocol State Functions
  ;; ==========================================================================

  ;; State 0: S00_SYNC_A — hunt for sync byte 0xA5
  (func $s00_sync_a (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 0))
    (local.set $b (i32.load8_u (local.get $pos)))
    (if (i32.eq (local.get $b) (i32.const 0xA5))
      (then
        (return_call $s01_sync_b
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $end)
          (i32.const 0)
          (i32.const 0)
          (local.get $key)
          (i32.const 0xFFFF)
          (local.get $acc)
          (i32.add (local.get $trans) (i32.const 1)))
      )
    )
    ;; Noise byte before sync: self tail-call via direct return_call
    (return_call $s00_sync_a
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.const 0)
      (i32.const 0)
      (local.get $key)
      (local.get $crc)
      (local.get $acc)
      (i32.add (local.get $trans) (i32.const 1)))
  )

  ;; State 1: S01_SYNC_B — verify second sync byte 0x5A
  (func $s01_sync_b (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 1))
    (local.set $b (i32.load8_u (local.get $pos)))
    (if (i32.eq (local.get $b) (i32.const 0x5A))
      (then
        (global.set $g_hdr_xor (i32.const 0))
        (return_call $s02_version
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $end)
          (i32.const 0)
          (i32.const 0)
          (local.get $key)
          (i32.const 0xFFFF)
          (local.get $acc)
          (i32.add (local.get $trans) (i32.const 1)))
      )
    )
    ;; False sync start; return to S00_SYNC_A (re-examining current byte if 0xA5)
    (return_call $s00_sync_a
      (select (local.get $pos) (i32.add (local.get $pos) (i32.const 1)) (i32.eq (local.get $b) (i32.const 0xA5)))
      (local.get $end)
      (i32.const 0)
      (i32.const 0)
      (local.get $key)
      (local.get $crc)
      (local.get $acc)
      (i32.add (local.get $trans) (i32.const 1)))
  )

  ;; State 2: S02_VERSION — require protocol version 0x03; dispatch via return_call_indirect
  (func $s02_version (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (local $next i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 2))
    (local.set $b (i32.load8_u (local.get $pos)))
    (if (i32.eq (local.get $b) (i32.const 0x03))
      (then
        (global.set $g_hdr_xor (local.get $b))
        (local.set $next (i32.const 3)) ;; S03_FLAGS
      )
      (else
        (call $bump_metric (i32.const 3)) ;; bad_ver
        (local.set $next (i32.const 15)) ;; S15_RESYNC
      )
    )
    (return_call_indirect $indirect_tbl (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.const 0)
      (i32.const 0)
      (local.get $key)
      (call $crc_step (local.get $crc) (local.get $b))
      (local.get $acc)
      (i32.add (local.get $trans) (i32.const 1))
      (local.get $next))
  )

  ;; State 3: S03_FLAGS — capture mode/ack/priority flags; dispatch via return_call_ref
  (func $s03_flags (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 3))
    (local.set $b (i32.load8_u (local.get $pos)))
    (global.set $g_hdr_xor (i32.xor (global.get $g_hdr_xor) (local.get $b)))
    (return_call_ref $state_fn
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.const 0)
      (local.get $b)
      (local.get $key)
      (call $crc_step (local.get $crc) (local.get $b))
      (local.get $acc)
      (i32.add (local.get $trans) (i32.const 1))
      (ref.as_non_null (table.get $typed_tbl (i32.const 4))))
  )

  ;; State 4: S04_STREAM — capture stream ID and seed per-packet key; direct return_call
  (func $s04_stream (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 4))
    (local.set $b (i32.load8_u (local.get $pos)))
    (global.set $g_hdr_xor (i32.xor (global.get $g_hdr_xor) (local.get $b)))
    (global.set $g_stream_id (local.get $b))
    (return_call $s05_seq_hi
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.const 0)
      (local.get $flags)
      (call $next_key (i32.xor (i32.const 0x9E3779B9) (i32.shl (local.get $b) (i32.const 16))))
      (call $crc_step (local.get $crc) (local.get $b))
      (local.get $acc)
      (i32.add (local.get $trans) (i32.const 1)))
  )

  ;; State 5: S05_SEQ_HI — high byte of sequence number; return_call_indirect
  (func $s05_seq_hi (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 5))
    (local.set $b (i32.load8_u (local.get $pos)))
    (global.set $g_hdr_xor (i32.xor (global.get $g_hdr_xor) (local.get $b)))
    (global.set $g_seq (i32.shl (local.get $b) (i32.const 8)))
    (return_call_indirect $indirect_tbl (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.const 0)
      (local.get $flags)
      (i32.xor (local.get $key) (i32.shl (local.get $b) (i32.const 8)))
      (call $crc_step (local.get $crc) (local.get $b))
      (local.get $acc)
      (i32.add (local.get $trans) (i32.const 1))
      (i32.const 6))
  )

  ;; State 6: S06_SEQ_LO — low byte of sequence number; return_call_ref
  (func $s06_seq_lo (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 6))
    (local.set $b (i32.load8_u (local.get $pos)))
    (global.set $g_hdr_xor (i32.xor (global.get $g_hdr_xor) (local.get $b)))
    (global.set $g_seq (i32.or (global.get $g_seq) (local.get $b)))
    (return_call_ref $state_fn
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.const 0)
      (local.get $flags)
      (call $next_key (i32.xor (local.get $key) (local.get $b)))
      (call $crc_step (local.get $crc) (local.get $b))
      (local.get $acc)
      (i32.add (local.get $trans) (i32.const 1))
      (ref.as_non_null (table.get $typed_tbl (i32.const 7))))
  )

  ;; State 7: S07_LEN_HI — high byte of payload length; direct return_call
  (func $s07_len_hi (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 7))
    (local.set $b (i32.load8_u (local.get $pos)))
    (global.set $g_hdr_xor (i32.xor (global.get $g_hdr_xor) (local.get $b)))
    (return_call $s08_len_lo
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.shl (local.get $b) (i32.const 8))
      (local.get $flags)
      (local.get $key)
      (call $crc_step (local.get $crc) (local.get $b))
      (local.get $acc)
      (i32.add (local.get $trans) (i32.const 1)))
  )

  ;; State 8: S08_LEN_LO — low byte of payload length; return_call_ref
  (func $s08_len_lo (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 8))
    (local.set $b (i32.load8_u (local.get $pos)))
    (global.set $g_hdr_xor (i32.xor (global.get $g_hdr_xor) (local.get $b)))
    (return_call_ref $state_fn
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.or (local.get $rem) (local.get $b))
      (local.get $flags)
      (local.get $key)
      (call $crc_step (local.get $crc) (local.get $b))
      (local.get $acc)
      (i32.add (local.get $trans) (i32.const 1))
      (ref.as_non_null (table.get $typed_tbl (i32.const 9))))
  )

  ;; State 9: S09_HDR_CRC — verify header checksum and fan out by payload mode
  ;;   mode 0 -> S10_PAY_PLAIN (return_call_indirect)
  ;;   mode 1 -> S11_PAY_XOR   (return_call_indirect)
  ;;   mode 2 -> S12_PAY_RLE   (return_call_indirect)
  ;;   mode 3 -> control/ping  (rem == 0 -> S14_TRAILER_ACK)
  ;;   error  -> S15_RESYNC    (direct return_call)
  (func $s09_hdr_crc (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (local $mode i32)
    (local $next i32)
    (local $next_rem i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 9))
    (local.set $b (i32.load8_u (local.get $pos)))
    (if (i32.ne (local.get $b) (i32.and (global.get $g_hdr_xor) (i32.const 0xFF)))
      (then
        (call $bump_metric (i32.const 4)) ;; bad_crc
        (return_call $s15_resync
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $end)
          (i32.const 0)
          (local.get $flags)
          (local.get $key)
          (local.get $crc)
          (local.get $acc)
          (i32.add (local.get $trans) (i32.const 1)))
      )
    )
    (local.set $mode (i32.and (local.get $flags) (i32.const 3)))
    (local.set $next_rem (local.get $rem))
    (if (i32.or (i32.eqz (local.get $rem)) (i32.eq (local.get $mode) (i32.const 3)))
      (then
        (if (i32.eq (local.get $mode) (i32.const 3))
          (then (call $bump_metric (i32.const 2))) ;; ctrl frame
        )
        (local.set $next (i32.const 14)) ;; S14_TRAILER_ACK
        (local.set $next_rem (i32.const 2))
      )
      (else
        (local.set $next (i32.add (i32.const 10) (local.get $mode))) ;; 10, 11, or 12
      )
    )
    (return_call_indirect $indirect_tbl (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (local.get $next_rem)
      (local.get $flags)
      (local.get $key)
      (call $crc_step (local.get $crc) (local.get $b))
      (call $mix64 (local.get $acc) (i64.extend_i32_u (global.get $g_seq)))
      (i32.add (local.get $trans) (i32.const 1))
      (local.get $next))
  )

  ;; State 10: S10_PAY_PLAIN — process plain payload byte-by-byte via direct return_call
  (func $s10_pay_plain (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (local $ncrc i32)
    (local $nacc i64)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 10))
    (local.set $b (i32.load8_u (local.get $pos)))
    (local.set $ncrc (call $crc_step (local.get $crc) (local.get $b)))
    (local.set $nacc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $b))))
    (if (i32.gt_u (local.get $rem) (i32.const 1))
      (then
        (return_call $s10_pay_plain
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $end)
          (i32.sub (local.get $rem) (i32.const 1))
          (local.get $flags)
          (local.get $key)
          (local.get $ncrc)
          (local.get $nacc)
          (i32.add (local.get $trans) (i32.const 1)))
      )
    )
    ;; Finished payload -> transition to S14_TRAILER_ACK via return_call_ref
    (return_call_ref $state_fn
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.const 2)
      (local.get $flags)
      (local.get $key)
      (local.get $ncrc)
      (local.get $nacc)
      (i32.add (local.get $trans) (i32.const 1))
      (ref.as_non_null (table.get $typed_tbl (i32.const 14))))
  )

  ;; State 11: S11_PAY_XOR — stream-cipher XOR decrypt byte-by-byte via return_call_indirect
  (func $s11_pay_xor (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $raw i32)
    (local $nkey i32)
    (local $plain i32)
    (local $ncrc i32)
    (local $nacc i64)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 11))
    (local.set $raw (i32.load8_u (local.get $pos)))
    (local.set $nkey (call $next_key (local.get $key)))
    (local.set $plain (i32.xor (local.get $raw) (i32.and (i32.shr_u (local.get $nkey) (i32.const 24)) (i32.const 0xFF))))
    ;; CRC is computed over wire bytes; acc mixes decrypted plaintext
    (local.set $ncrc (call $crc_step (local.get $crc) (local.get $raw)))
    (local.set $nacc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $plain))))
    (if (i32.gt_u (local.get $rem) (i32.const 1))
      (then
        (return_call_indirect $indirect_tbl (type $state_fn)
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $end)
          (i32.sub (local.get $rem) (i32.const 1))
          (local.get $flags)
          (local.get $nkey)
          (local.get $ncrc)
          (local.get $nacc)
          (i32.add (local.get $trans) (i32.const 1))
          (i32.const 11))
      )
    )
    (return_call_ref $state_fn
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.const 2)
      (local.get $flags)
      (local.get $nkey)
      (local.get $ncrc)
      (local.get $nacc)
      (i32.add (local.get $trans) (i32.const 1))
      (ref.as_non_null (table.get $typed_tbl (i32.const 14))))
  )

  ;; State 12: S12_PAY_RLE_TOK — decode RLE token (run vs literal) and dispatch to S13 via return_call_ref
  (func $s12_pay_rle_tok (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $tok i32)
    (local $ncrc i32)
    (local $nrem i32)
    (local $cnt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 12))
    (if (i32.eqz (local.get $rem))
      (then
        (return_call_ref $state_fn
          (local.get $pos)
          (local.get $end)
          (i32.const 2)
          (local.get $flags)
          (local.get $key)
          (local.get $crc)
          (local.get $acc)
          (i32.add (local.get $trans) (i32.const 1))
          (ref.as_non_null (table.get $typed_tbl (i32.const 14))))
      )
    )
    (local.set $tok (i32.load8_u (local.get $pos)))
    (local.set $ncrc (call $crc_step (local.get $crc) (local.get $tok)))
    (local.set $nrem (i32.sub (local.get $rem) (i32.const 1)))
    (if (i32.eqz (local.get $nrem))
      (then
        (return_call_ref $state_fn
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $end)
          (i32.const 2)
          (local.get $flags)
          (local.get $key)
          (local.get $ncrc)
          (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $tok)))
          (i32.add (local.get $trans) (i32.const 1))
          (ref.as_non_null (table.get $typed_tbl (i32.const 14))))
      )
    )
    (local.set $cnt (i32.add (i32.and (local.get $tok) (i32.const 0x0F)) (i32.const 1)))
    (if (i32.and (local.get $tok) (i32.const 0x80))
      (then
        ;; Repeat-run mode: next single byte repeats $cnt times
        (global.set $g_rle_mode (i32.const 1))
        (global.set $g_rle_cnt (local.get $cnt))
      )
      (else
        ;; Literal-run mode: clamp $cnt to remaining wire bytes
        (global.set $g_rle_mode (i32.const 0))
        (global.set $g_rle_cnt (select (local.get $cnt) (local.get $nrem) (i32.le_u (local.get $cnt) (local.get $nrem))))
      )
    )
    (return_call_ref $state_fn
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (local.get $nrem)
      (local.get $flags)
      (local.get $key)
      (local.get $ncrc)
      (local.get $acc)
      (i32.add (local.get $trans) (i32.const 1))
      (ref.as_non_null (table.get $typed_tbl (i32.const 13))))
  )

  ;; State 13: S13_PAY_RLE_DATA — expand RLE run or consume literal byte
  (func $s13_pay_rle_data (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (local $ncrc i32)
    (local $nacc i64)
    (local $nrem i32)
    (local $k i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 13))
    (local.set $b (i32.load8_u (local.get $pos)))
    (local.set $ncrc (call $crc_step (local.get $crc) (local.get $b)))
    (local.set $nrem (i32.sub (local.get $rem) (i32.const 1)))
    (local.set $nacc (local.get $acc))

    (if (global.get $g_rle_mode)
      (then
        ;; Repeat-run: fold $b $g_rle_cnt times, then return to S12_PAY_RLE_TOK
        (local.set $k (global.get $g_rle_cnt))
        (loop $rep
          (local.set $nacc (call $mix64 (local.get $nacc) (i64.extend_i32_u (local.get $b))))
          (local.set $k (i32.sub (local.get $k) (i32.const 1)))
          (br_if $rep (i32.gt_s (local.get $k) (i32.const 0)))
        )
        (return_call_indirect $indirect_tbl (type $state_fn)
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $end)
          (local.get $nrem)
          (local.get $flags)
          (local.get $key)
          (local.get $ncrc)
          (local.get $nacc)
          (i32.add (local.get $trans) (i32.const 1))
          (i32.const 12))
      )
    )

    ;; Literal-run: fold single byte
    (local.set $nacc (call $mix64 (local.get $nacc) (i64.extend_i32_u (local.get $b))))
    (local.set $k (i32.sub (global.get $g_rle_cnt) (i32.const 1)))
    (global.set $g_rle_cnt (local.get $k))
    (if (i32.and (i32.gt_s (local.get $k) (i32.const 0)) (i32.gt_u (local.get $nrem) (i32.const 0)))
      (then
        (return_call $s13_pay_rle_data
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $end)
          (local.get $nrem)
          (local.get $flags)
          (local.get $key)
          (local.get $ncrc)
          (local.get $nacc)
          (i32.add (local.get $trans) (i32.const 1)))
      )
    )
    (return_call_indirect $indirect_tbl (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (local.get $nrem)
      (local.get $flags)
      (local.get $key)
      (local.get $ncrc)
      (local.get $nacc)
      (i32.add (local.get $trans) (i32.const 1))
      (i32.const 12))
  )

  ;; State 14: S14_TRAILER_ACK — verify 2-byte trailer MAC and finalize ACK/stream accounting
  (func $s14_trailer_ack (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (local $mac i32)
    (local $nacc i64)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 14))
    (local.set $b (i32.load8_u (local.get $pos)))
    (if (i32.eq (local.get $rem) (i32.const 2))
      (then
        (global.set $g_mac_hi (local.get $b))
        (return_call $s14_trailer_ack
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $end)
          (i32.const 1)
          (local.get $flags)
          (local.get $key)
          (local.get $crc)
          (local.get $acc)
          (i32.add (local.get $trans) (i32.const 1)))
      )
    )
    ;; Second MAC byte: compare against 16-bit running CRC
    (local.set $mac (i32.or (i32.shl (global.get $g_mac_hi) (i32.const 8)) (local.get $b)))
    (if (i32.eq (local.get $mac) (local.get $crc))
      (then
        (call $bump_metric (i32.const 0)) ;; valid packets
        (call $bump_stream (global.get $g_stream_id))
        (local.set $nacc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $mac))))
        (if (i32.and (local.get $flags) (i32.const 8))
          (then
            (call $bump_metric (i32.const 1)) ;; ack-required packets
            (local.set $nacc (call $mix64 (local.get $nacc) (i64.extend_i32_u (global.get $g_stream_id))))
          )
        )
        (return_call_ref $state_fn
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $end)
          (i32.const 0)
          (i32.const 0)
          (local.get $key)
          (i32.const 0xFFFF)
          (local.get $nacc)
          (i32.add (local.get $trans) (i32.const 1))
          (ref.as_non_null (table.get $typed_tbl (i32.const 0))))
      )
    )
    ;; MAC mismatch -> resync via return_call_indirect
    (call $bump_metric (i32.const 5)) ;; bad_mac
    (return_call_indirect $indirect_tbl (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.const 0)
      (i32.const 0)
      (local.get $key)
      (i32.const 0xFFFF)
      (call $mix64 (local.get $acc) (i64.const 0xBAD0F00D))
      (i32.add (local.get $trans) (i32.const 1))
      (i32.const 15))
  )

  ;; State 15: S15_RESYNC — scan past corrupted framing until 0xA5 reappears
  (func $s15_resync (type $state_fn)
    (param $pos i32) (param $end i32) (param $rem i32) (param $flags i32)
    (param $key i32) (param $crc i32) (param $acc i64) (param $trans i32) (result i64)
    (local $b i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (call $finish (local.get $crc) (local.get $acc) (local.get $trans))))
    )
    (call $bump_state (i32.const 15))
    (local.set $b (i32.load8_u (local.get $pos)))
    (if (i32.eq (local.get $b) (i32.const 0xA5))
      (then
        (call $bump_metric (i32.const 6)) ;; resyncs recovered
        (return_call_ref $state_fn
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $end)
          (i32.const 0)
          (i32.const 0)
          (local.get $key)
          (i32.const 0xFFFF)
          (local.get $acc)
          (i32.add (local.get $trans) (i32.const 1))
          (ref.as_non_null (table.get $typed_tbl (i32.const 1))))
      )
    )
    (return_call $s15_resync
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.const 0)
      (i32.const 0)
      (local.get $key)
      (local.get $crc)
      (local.get $acc)
      (i32.add (local.get $trans) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; Deterministic Wire Stream Synthesizer (~108,000 bytes, ~2,000 packets)
  ;; Generates plain, XOR, RLE, control, inter-frame noise, and ~5% fault frames
  ;; ==========================================================================
  (func $build_stream (result i32)
    (local $p i32)
    (local $pkt i32)
    (local $rng i32)
    (local $mode i32)
    (local $flags i32)
    (local $sid i32)
    (local $len i32)
    (local $ver i32)
    (local $hx i32)
    (local $crc i32)
    (local $i i32)
    (local $b i32)
    (local $tok i32)
    (local $run i32)
    (local $rem i32)

    (local.set $p (i32.const 0))
    (local.set $pkt (i32.const 0))
    (local.set $rng (i32.const 0x13579BDF))

    (block $done
      (loop $pkt_lp
        (br_if $done (i32.ge_u (local.get $p) (i32.const 108000)))
        (local.set $rng (call $next_key (local.get $rng)))

        ;; Occasional inter-frame noise bytes (avoid 0xA5)
        (if (i32.eqz (i32.and (local.get $pkt) (i32.const 7)))
          (then
            (local.set $i (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 3)) (i32.const 1)))
            (loop $noise_lp
              (local.set $rng (call $next_key (local.get $rng)))
              (local.set $b (i32.and (i32.shr_u (local.get $rng) (i32.const 24)) (i32.const 0x7F)))
              (i32.store8 (local.get $p) (local.get $b))
              (local.set $p (i32.add (local.get $p) (i32.const 1)))
              (local.set $i (i32.sub (local.get $i) (i32.const 1)))
              (br_if $noise_lp (i32.gt_s (local.get $i) (i32.const 0)))
            )
          )
        )

        ;; Sync magic 0xA5 0x5A
        (i32.store8 (local.get $p) (i32.const 0xA5))
        (i32.store8 (i32.add (local.get $p) (i32.const 1)) (i32.const 0x5A))
        (local.set $p (i32.add (local.get $p) (i32.const 2)))

        ;; Pick mode 0..3 and flags
        (local.set $mode (i32.and (local.get $pkt) (i32.const 3)))
        ;; Make payload-bearing modes more frequent than empty control frames
        (if (i32.and (i32.eq (local.get $mode) (i32.const 3)) (i32.ne (i32.and (local.get $pkt) (i32.const 12)) (i32.const 12)))
          (then (local.set $mode (i32.rem_u (local.get $pkt) (i32.const 3))))
        )
        (local.set $flags
          (i32.or (local.get $mode)
            (i32.and (i32.shr_u (local.get $rng) (i32.const 12)) (i32.const 0x0C))))
        (local.set $sid (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 0x0F)))

        ;; Payload length
        (if (i32.eq (local.get $mode) (i32.const 3))
          (then (local.set $len (i32.const 0)))
          (else (local.set $len (i32.add (i32.const 28) (i32.and (i32.shr_u (local.get $rng) (i32.const 18)) (i32.const 63)))))
        )

        ;; Inject occasional fault frames to exercise S15_RESYNC:
        ;;   every 37th packet -> bad version (0x02)
        ;;   every 53rd packet -> corrupted header CRC
        ;;   every 71st packet -> corrupted trailer MAC
        (local.set $ver (select (i32.const 0x02) (i32.const 0x03) (i32.eqz (i32.rem_u (local.get $pkt) (i32.const 37)))))

        (local.set $crc (i32.const 0xFFFF))
        (local.set $hx (i32.const 0))

        ;; Version
        (i32.store8 (local.get $p) (local.get $ver))
        (local.set $crc (call $crc_step (local.get $crc) (local.get $ver)))
        (local.set $hx (i32.xor (local.get $hx) (local.get $ver)))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))

        ;; Flags
        (i32.store8 (local.get $p) (local.get $flags))
        (local.set $crc (call $crc_step (local.get $crc) (local.get $flags)))
        (local.set $hx (i32.xor (local.get $hx) (local.get $flags)))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))

        ;; Stream ID
        (i32.store8 (local.get $p) (local.get $sid))
        (local.set $crc (call $crc_step (local.get $crc) (local.get $sid)))
        (local.set $hx (i32.xor (local.get $hx) (local.get $sid)))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))

        ;; Seq hi & lo
        (local.set $b (i32.and (i32.shr_u (local.get $pkt) (i32.const 8)) (i32.const 0xFF)))
        (i32.store8 (local.get $p) (local.get $b))
        (local.set $crc (call $crc_step (local.get $crc) (local.get $b)))
        (local.set $hx (i32.xor (local.get $hx) (local.get $b)))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))

        (local.set $b (i32.and (local.get $pkt) (i32.const 0xFF)))
        (i32.store8 (local.get $p) (local.get $b))
        (local.set $crc (call $crc_step (local.get $crc) (local.get $b)))
        (local.set $hx (i32.xor (local.get $hx) (local.get $b)))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))

        ;; Len hi & lo
        (local.set $b (i32.and (i32.shr_u (local.get $len) (i32.const 8)) (i32.const 0xFF)))
        (i32.store8 (local.get $p) (local.get $b))
        (local.set $crc (call $crc_step (local.get $crc) (local.get $b)))
        (local.set $hx (i32.xor (local.get $hx) (local.get $b)))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))

        (local.set $b (i32.and (local.get $len) (i32.const 0xFF)))
        (i32.store8 (local.get $p) (local.get $b))
        (local.set $crc (call $crc_step (local.get $crc) (local.get $b)))
        (local.set $hx (i32.xor (local.get $hx) (local.get $b)))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))

        ;; Header CRC (corrupt on every 53rd packet)
        (local.set $b (i32.and (local.get $hx) (i32.const 0xFF)))
        (if (i32.eqz (i32.rem_u (local.get $pkt) (i32.const 53)))
          (then (local.set $b (i32.xor (local.get $b) (i32.const 0x1D))))
        )
        (i32.store8 (local.get $p) (local.get $b))
        (local.set $crc (call $crc_step (local.get $crc) (local.get $b)))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))

        ;; Payload bytes
        (if (i32.eq (local.get $mode) (i32.const 2))
          (then
            ;; Well-formed RLE byte stream of exact length $len
            (local.set $rem (local.get $len))
            (block $rle_done
              (loop $rle_lp
                (br_if $rle_done (i32.le_s (local.get $rem) (i32.const 0)))
                (local.set $rng (call $next_key (local.get $rng)))
                (if (i32.eq (local.get $rem) (i32.const 1))
                  (then
                    (local.set $b (i32.const 0x00))
                    (i32.store8 (local.get $p) (local.get $b))
                    (local.set $crc (call $crc_step (local.get $crc) (local.get $b)))
                    (local.set $p (i32.add (local.get $p) (i32.const 1)))
                    (local.set $rem (i32.const 0))
                    (br $rle_done)
                  )
                )
                (if (i32.and (i32.shr_u (local.get $rng) (i32.const 20)) (i32.const 1))
                  (then
                    ;; Repeat token + 1 value byte (2 wire bytes)
                    (local.set $tok (i32.or (i32.const 0x80) (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 0x07))))
                    (i32.store8 (local.get $p) (local.get $tok))
                    (local.set $crc (call $crc_step (local.get $crc) (local.get $tok)))
                    (local.set $p (i32.add (local.get $p) (i32.const 1)))
                    (local.set $b (i32.and (i32.shr_u (local.get $rng) (i32.const 24)) (i32.const 0x7F)))
                    (i32.store8 (local.get $p) (local.get $b))
                    (local.set $crc (call $crc_step (local.get $crc) (local.get $b)))
                    (local.set $p (i32.add (local.get $p) (i32.const 1)))
                    (local.set $rem (i32.sub (local.get $rem) (i32.const 2)))
                  )
                  (else
                    ;; Literal token + run literal bytes
                    (local.set $run (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 0x05)) (i32.const 1)))
                    (if (i32.ge_s (local.get $run) (local.get $rem))
                      (then (local.set $run (i32.sub (local.get $rem) (i32.const 1))))
                    )
                    (local.set $tok (i32.sub (local.get $run) (i32.const 1)))
                    (i32.store8 (local.get $p) (local.get $tok))
                    (local.set $crc (call $crc_step (local.get $crc) (local.get $tok)))
                    (local.set $p (i32.add (local.get $p) (i32.const 1)))
                    (local.set $rem (i32.sub (local.get $rem) (i32.const 1)))
                    (local.set $i (local.get $run))
                    (loop $lit_lp
                      (local.set $rng (call $next_key (local.get $rng)))
                      (local.set $b (i32.and (i32.shr_u (local.get $rng) (i32.const 24)) (i32.const 0x7F)))
                      (i32.store8 (local.get $p) (local.get $b))
                      (local.set $crc (call $crc_step (local.get $crc) (local.get $b)))
                      (local.set $p (i32.add (local.get $p) (i32.const 1)))
                      (local.set $rem (i32.sub (local.get $rem) (i32.const 1)))
                      (local.set $i (i32.sub (local.get $i) (i32.const 1)))
                      (br_if $lit_lp (i32.gt_s (local.get $i) (i32.const 0)))
                    )
                  )
                )
                (br $rle_lp)
              )
            )
          )
          (else
            ;; Plain or XOR payload bytes (mask to avoid accidental 0xA5 on resync tests)
            (local.set $i (local.get $len))
            (block $pay_done
              (loop $pay_lp
                (br_if $pay_done (i32.le_s (local.get $i) (i32.const 0)))
                (local.set $rng (call $next_key (local.get $rng)))
                (local.set $b (i32.and (i32.shr_u (local.get $rng) (i32.const 24)) (i32.const 0xFF)))
                (if (i32.eq (local.get $b) (i32.const 0xA5))
                  (then (local.set $b (i32.const 0xA4)))
                )
                (i32.store8 (local.get $p) (local.get $b))
                (local.set $crc (call $crc_step (local.get $crc) (local.get $b)))
                (local.set $p (i32.add (local.get $p) (i32.const 1)))
                (local.set $i (i32.sub (local.get $i) (i32.const 1)))
                (br $pay_lp)
              )
            )
          )
        )

        ;; 2-byte trailer MAC (corrupt on every 71st packet)
        (if (i32.eqz (i32.rem_u (local.get $pkt) (i32.const 71)))
          (then (local.set $crc (i32.xor (local.get $crc) (i32.const 0x00FF))))
        )
        (i32.store8 (local.get $p) (i32.and (i32.shr_u (local.get $crc) (i32.const 8)) (i32.const 0xFF)))
        (i32.store8 (i32.add (local.get $p) (i32.const 1)) (i32.and (local.get $crc) (i32.const 0xFF)))
        (local.set $p (i32.add (local.get $p) (i32.const 2)))

        (local.set $pkt (i32.add (local.get $pkt) (i32.const 1)))
        (br $pkt_lp)
      )
    )
    (local.get $p)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $end i32)
    ;; Reset globals and stats area for strict idempotency
    (global.set $g_hdr_xor (i32.const 0))
    (global.set $g_stream_id (i32.const 0))
    (global.set $g_seq (i32.const 0))
    (global.set $g_rle_mode (i32.const 0))
    (global.set $g_rle_cnt (i32.const 0))
    (global.set $g_mac_hi (i32.const 0))
    (memory.fill (global.get $STATS_STATE_OFF) (i32.const 0) (i32.const 256))

    ;; Synthesize deterministic wire stream
    (local.set $end (call $build_stream))

    ;; Launch 16-state zero-stack tail-call protocol trampoline (110,000+ transitions)
    (return_call $s00_sync_a
      (i32.const 0)
      (local.get $end)
      (i32.const 0)
      (i32.const 0)
      (i32.const 0x5A5A1234)
      (i32.const 0xFFFF)
      (i64.const 0xcbf29ce484222325)
      (i32.const 0))
  )
)
