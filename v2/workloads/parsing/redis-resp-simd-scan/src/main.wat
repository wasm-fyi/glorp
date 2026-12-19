(module $redis_resp_simd_scan
  ;; Linear memory layout (4 pages = 256 KiB):
  ;;   0x00000 .. 0x0FFFF : Pipelined Redis RESP command/response buffer (up to 64 KiB)
  ;;   0x10000 .. 0x2FFFF : Stage-1 SIMD `\r\n` boundary offset table (up to 32768 u32 entries)
  ;;   0x30000 .. 0x33FFF : Bulk-string payload scratch buffer (16 KiB)
  ;;   0x34000 .. 0x3403F : Parser telemetry counters (frames, nulls, embedded_skips, int_sum)
  (memory (export "memory") 4)

  ;; Passive 343-byte pipelined Redis RESP batch containing:
  ;;   - Arrays (*3, *2, *5, *4, *4, *-1 null array)
  ;;   - Bulk strings including embedded \r\n ($22), lone \r ($14), lone \n ($10), empty ($0), null ($-1)
  ;;   - Signed integers (:-4294967, :1048576)
  ;;   - Simple string (+OK) and Error (-ERR ...)
  (data $resp_batch
    "*3\0d\0a$3\0d\0aSET\0d\0a$11\0d\0asession:901\0d\0a$22\0d\0ahello\0d\0aembedded\0d\0acrlf!\0d\0a"
    "*2\0d\0a$3\0d\0aGET\0d\0a$11\0d\0asession:901\0d\0a"
    "*5\0d\0a$4\0d\0aHSET\0d\0a$9\0d\0auser:4096\0d\0a$4\0d\0aname\0d\0a$12\0d\0aAda Lovelace\0d\0a$5\0d\0ascore\0d\0a"
    ":-4294967\0d\0a"
    ":1048576\0d\0a"
    "+OK\0d\0a"
    "-ERR syntax error near ZADD\0d\0a"
    "$-1\0d\0a"
    "*-1\0d\0a"
    "$0\0d\0a\0d\0a"
    "*4\0d\0a$4\0d\0aZADD\0d\0a$11\0d\0aleaderboard\0d\0a$6\0d\0a-12.75\0d\0a$14\0d\0aplayer:cr\0dtest\0d\0a"
    "*4\0d\0a$4\0d\0aMSET\0d\0a$2\0d\0ak1\0d\0a$10\0d\0aline1\0alin2\0d\0a$2\0d\0ak2\0d\0a"
  )

  ;; FNV-1a 64-bit step for a single u64 value
  (func $fnv_u64 (param $h i64) (param $v i64) (result i64)
    (local $i i32)
    (loop $L
      (local.set $h
        (i64.mul
          (i64.xor (local.get $h) (i64.and (i64.shr_u (local.get $v) (i64.extend_i32_u (local.get $i))) (i64.const 255)))
          (i64.const 1099511628211)))
      (local.set $i (i32.add (local.get $i) (i32.const 8)))
      (br_if $L (i32.lt_u (local.get $i) (i32.const 64)))
    )
    (local.get $h)
  )

  ;; Stage 1: Branchless simd128 `\r\n` adjacent-pair bitmask scanner.
  ;; Scans 16 bytes per iteration using i8x16.eq + i8x16.bitmask, tracks cross-chunk CR carry,
  ;; and extracts exact `\r` offsets via i32.ctz + Kernighan bit-clear (`m & (m - 1)`).
  ;; Returns total number of `\r\n` pairs written into `$out_table`.
  (func $simd_scan_crlf (param $buf i32) (param $len i32) (param $out_table i32) (result i32)
    (local $off i32)
    (local $prev_cr i32)
    (local $chunk v128)
    (local $cr_mask i32)
    (local $lf_mask i32)
    (local $pair_mask i32)
    (local $bit i32)
    (local $crlf_pos i32)
    (local $count i32)
    (local $v_cr v128)
    (local $v_lf v128)

    (local.set $v_cr (v128.const i8x16 13 13 13 13 13 13 13 13 13 13 13 13 13 13 13 13))
    (local.set $v_lf (v128.const i8x16 10 10 10 10 10 10 10 10 10 10 10 10 10 10 10 10))
    (local.set $off (i32.const 0))
    (local.set $prev_cr (i32.const 0))
    (local.set $count (i32.const 0))

    ;; Main 16-byte SIMD loop (buffer is zero-padded to >= len+16 by memory.fill)
    (block $done
      (loop $scan
        (br_if $done (i32.ge_u (local.get $off) (local.get $len)))

        (local.set $chunk (v128.load (i32.add (local.get $buf) (local.get $off))))
        (local.set $cr_mask (i8x16.bitmask (i8x16.eq (local.get $chunk) (local.get $v_cr))))
        (local.set $lf_mask (i8x16.bitmask (i8x16.eq (local.get $chunk) (local.get $v_lf))))

        ;; Pair mask: lane k is 1 iff byte (off+k-1) == '\r' AND byte (off+k) == '\n'
        (local.set $pair_mask
          (i32.and
            (i32.or (i32.shl (local.get $cr_mask) (i32.const 1)) (local.get $prev_cr))
            (local.get $lf_mask)))
        (local.set $prev_cr (i32.shr_u (local.get $cr_mask) (i32.const 15)))

        ;; Extract all set bits in pair_mask without per-byte branching
        (block $no_bits
          (loop $bits
            (br_if $no_bits (i32.eqz (local.get $pair_mask)))
            (local.set $bit (i32.ctz (local.get $pair_mask)))
            (local.set $crlf_pos (i32.sub (i32.add (local.get $off) (local.get $bit)) (i32.const 1)))
            ;; Only record pairs whose `\n` lies within `$len`
            (if (i32.lt_u (i32.add (local.get $crlf_pos) (i32.const 1)) (local.get $len))
              (then
                (i32.store
                  (i32.add (local.get $out_table) (i32.shl (local.get $count) (i32.const 2)))
                  (local.get $crlf_pos))
                (local.set $count (i32.add (local.get $count) (i32.const 1)))
              )
            )
            (local.set $pair_mask
              (i32.and (local.get $pair_mask) (i32.sub (local.get $pair_mask) (i32.const 1))))
            (br $bits)
          )
        )

        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br $scan)
      )
    )
    (local.get $count)
  )

  ;; Signed RESP integer parser using Wasm 2.0 sign-extension (`i32.extend8_s`, `i64.extend8_s`).
  ;; Parses optional leading `-` or `+` followed by base-10 digits in [ptr, end).
  (func $parse_signed_int (param $ptr i32) (param $end i32) (result i64)
    (local $neg i32)
    (local $b i32)
    (local $digit i64)
    (local $acc i64)
    (local $sign_mask i64)

    (if (i32.ge_u (local.get $ptr) (local.get $end))
      (then (return (i64.const 0)))
    )

    ;; Load first byte and sign-extend via i32.extend8_s
    (local.set $b (i32.extend8_s (i32.load8_u (local.get $ptr))))
    (if (i32.eq (local.get $b) (i32.const 45)) ;; '-'
      (then
        (local.set $neg (i32.const 1))
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
      )
      (else
        (if (i32.eq (local.get $b) (i32.const 43)) ;; '+'
          (then (local.set $ptr (i32.add (local.get $ptr) (i32.const 1))))
        )
      )
    )

    (local.set $acc (i64.const 0))
    (block $done
      (loop $digits
        (br_if $done (i32.ge_u (local.get $ptr) (local.get $end)))
        ;; Sign-extend byte delta (byte - '0') using i64.extend8_s
        (local.set $digit
          (i64.extend8_s (i64.sub (i64.load8_u (local.get $ptr)) (i64.const 48))))
        (if (i64.le_u (local.get $digit) (i64.const 9))
          (then
            (local.set $acc (i64.add (i64.mul (local.get $acc) (i64.const 10)) (local.get $digit)))
          )
        )
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
        (br $digits)
      )
    )

    ;; Branchless two's-complement negation via sign-extension mask
    (local.set $sign_mask (i64.sub (i64.const 0) (i64.extend_i32_u (local.get $neg))))
    (i64.sub (i64.xor (local.get $acc) (local.get $sign_mask)) (local.get $sign_mask))
  )

  ;; Hash a payload slice using SIMD128 16-byte lane reduction + sign-extended tail bytes
  (func $hash_span_simd (param $h i64) (param $ptr i32) (param $len i32) (result i64)
    (local $end i32)
    (local $acc v128)
    (local $chunk v128)
    (local $lane0 i64)
    (local $lane1 i64)

    (local.set $end (i32.add (local.get $ptr) (local.get $len)))
    (local.set $acc (v128.const i64x2 0x9e3779b97f4a7c15 0xbf58476d1ce4e5b9))

    (block $tail
      (loop $vloop
        (br_if $tail (i32.gt_u (i32.add (local.get $ptr) (i32.const 16)) (local.get $end)))
        (local.set $chunk (v128.load (local.get $ptr)))
        (local.set $acc (i64x2.add (v128.xor (local.get $acc) (local.get $chunk)) (i64x2.shl (local.get $acc) (i32.const 5))))
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 16)))
        (br $vloop)
      )
    )

    (local.set $lane0 (i64x2.extract_lane 0 (local.get $acc)))
    (local.set $lane1 (i64x2.extract_lane 1 (local.get $acc)))
    (local.set $h (call $fnv_u64 (local.get $h) (i64.xor (local.get $lane0) (local.get $lane1))))

    ;; Tail bytes folded via i64.extend8_s
    (block $done
      (loop $tloop
        (br_if $done (i32.ge_u (local.get $ptr) (local.get $end)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.extend8_s (i64.load8_u (local.get $ptr))))
            (i64.const 1099511628211)))
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
        (br $tloop)
      )
    )
    (local.get $h)
  )

  ;; Stage 2: RESP pipelined frame walker consuming Stage-1 SIMD `\r\n` index table.
  ;; Writes telemetry to 0x34000:
  ;;   +0  : frame_count (i32)
  ;;   +4  : null_count (i32)
  ;;   +8  : embedded_crlf_skipped (i32)
  ;;   +12 : bulk_bytes_total (i32)
  ;;   +16 : signed_int_sum (i64)
  (func $walk_resp_pipeline (param $buf i32) (param $len i32) (param $crlf_table i32) (param $crlf_cnt i32) (result i64)
    (local $pos i32)
    (local $ci i32)
    (local $crlf i32)
    (local $tag i32)
    (local $val i64)
    (local $plen i32)
    (local $pstart i32)
    (local $pend i32)
    (local $frames i32)
    (local $nulls i32)
    (local $emb_skips i32)
    (local $bulk_bytes i32)
    (local $int_sum i64)
    (local $h i64)

    (local.set $h (i64.const 14695981039346656037))
    (local.set $pos (i32.const 0))
    (local.set $ci (i32.const 0))

    (block $done
      (loop $walk
        (br_if $done (i32.ge_u (local.get $pos) (local.get $len)))

        ;; Advance CRLF cursor to first `\r\n` at or after `$pos`
        (block $found_crlf
          (loop $adv_ci
            (br_if $done (i32.ge_u (local.get $ci) (local.get $crlf_cnt)))
            (local.set $crlf (i32.load (i32.add (local.get $crlf_table) (i32.shl (local.get $ci) (i32.const 2)))))
            (br_if $found_crlf (i32.ge_u (local.get $crlf) (local.get $pos)))
            (local.set $ci (i32.add (local.get $ci) (i32.const 1)))
            (br $adv_ci)
          )
        )

        (local.set $tag (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))
        (local.set $frames (i32.add (local.get $frames) (i32.const 1)))
        (local.set $h (call $fnv_u64 (local.get $h) (i64.extend_i32_u (local.get $tag))))

        ;; Dispatch RESP prefix byte: '*', '$', ':', '+', '-'
        (if (i32.eq (local.get $tag) (i32.const 42)) ;; '*' Array
          (then
            (local.set $val
              (call $parse_signed_int
                (i32.add (local.get $buf) (i32.add (local.get $pos) (i32.const 1)))
                (i32.add (local.get $buf) (local.get $crlf))))
            (local.set $h (call $fnv_u64 (local.get $h) (local.get $val)))
            (if (i64.lt_s (local.get $val) (i64.const 0))
              (then (local.set $nulls (i32.add (local.get $nulls) (i32.const 1))))
            )
            (local.set $pos (i32.add (local.get $crlf) (i32.const 2)))
            (local.set $ci (i32.add (local.get $ci) (i32.const 1)))
          )
          (else
            (if (i32.eq (local.get $tag) (i32.const 36)) ;; '$' Bulk String
              (then
                (local.set $val
                  (call $parse_signed_int
                    (i32.add (local.get $buf) (i32.add (local.get $pos) (i32.const 1)))
                    (i32.add (local.get $buf) (local.get $crlf))))
                (local.set $h (call $fnv_u64 (local.get $h) (local.get $val)))
                (if (i64.lt_s (local.get $val) (i64.const 0))
                  (then
                    ;; Null bulk string `$-1\r\n`
                    (local.set $nulls (i32.add (local.get $nulls) (i32.const 1)))
                    (local.set $pos (i32.add (local.get $crlf) (i32.const 2)))
                    (local.set $ci (i32.add (local.get $ci) (i32.const 1)))
                  )
                  (else
                    (local.set $plen (i32.wrap_i64 (local.get $val)))
                    (local.set $pstart (i32.add (local.get $crlf) (i32.const 2)))
                    (local.set $pend (i32.add (local.get $pstart) (local.get $plen)))
                    ;; Bounds check payload + trailing \r\n
                    (br_if $done (i32.gt_u (i32.add (local.get $pend) (i32.const 2)) (local.get $len)))
                    ;; Copy payload to scratch buffer via bulk-memory `memory.copy` and SIMD-hash it
                    (if (i32.gt_u (local.get $plen) (i32.const 0))
                      (then
                        (memory.copy
                          (i32.const 0x30000)
                          (i32.add (local.get $buf) (local.get $pstart))
                          (local.get $plen))
                        (local.set $h (call $hash_span_simd (local.get $h) (i32.const 0x30000) (local.get $plen)))
                      )
                    )
                    (local.set $bulk_bytes (i32.add (local.get $bulk_bytes) (local.get $plen)))
                    ;; Fast-forward `$ci` past any embedded `\r\n` that occurred inside the bulk payload
                    (local.set $ci (i32.add (local.get $ci) (i32.const 1)))
                    (block $skip_done
                      (loop $skip_emb
                        (br_if $skip_done (i32.ge_u (local.get $ci) (local.get $crlf_cnt)))
                        (if (i32.lt_u
                              (i32.load (i32.add (local.get $crlf_table) (i32.shl (local.get $ci) (i32.const 2))))
                              (local.get $pend))
                          (then
                            (local.set $emb_skips (i32.add (local.get $emb_skips) (i32.const 1)))
                            (local.set $ci (i32.add (local.get $ci) (i32.const 1)))
                            (br $skip_emb)
                          )
                        )
                        (br $skip_done)
                      )
                    )
                    ;; Verify exact terminating `\r\n` at `$pend`
                    (if (i32.and
                          (i32.eq (i32.load8_u (i32.add (local.get $buf) (local.get $pend))) (i32.const 13))
                          (i32.eq (i32.load8_u (i32.add (local.get $buf) (i32.add (local.get $pend) (i32.const 1)))) (i32.const 10)))
                      (then
                        (local.set $pos (i32.add (local.get $pend) (i32.const 2)))
                        (local.set $ci (i32.add (local.get $ci) (i32.const 1)))
                      )
                      (else
                        (return (i64.const 0xDEAD0099))
                      )
                    )
                  )
                )
              )
              (else
                (if (i32.eq (local.get $tag) (i32.const 58)) ;; ':' Integer
                  (then
                    (local.set $val
                      (call $parse_signed_int
                        (i32.add (local.get $buf) (i32.add (local.get $pos) (i32.const 1)))
                        (i32.add (local.get $buf) (local.get $crlf))))
                    (local.set $int_sum (i64.add (local.get $int_sum) (local.get $val)))
                    (local.set $h (call $fnv_u64 (local.get $h) (local.get $val)))
                    (local.set $pos (i32.add (local.get $crlf) (i32.const 2)))
                    (local.set $ci (i32.add (local.get $ci) (i32.const 1)))
                  )
                  (else
                    ;; '+' Simple String or '-' Error
                    (local.set $h
                      (call $hash_span_simd
                        (local.get $h)
                        (i32.add (local.get $buf) (i32.add (local.get $pos) (i32.const 1)))
                        (i32.sub (local.get $crlf) (i32.add (local.get $pos) (i32.const 1)))))
                    (local.set $pos (i32.add (local.get $crlf) (i32.const 2)))
                    (local.set $ci (i32.add (local.get $ci) (i32.const 1)))
                  )
                )
              )
            )
          )
        )
        (br $walk)
      )
    )

    ;; Record telemetry for KAT & final hash mixing
    (i32.store (i32.const 0x34000) (local.get $frames))
    (i32.store (i32.const 0x34004) (local.get $nulls))
    (i32.store (i32.const 0x34008) (local.get $emb_skips))
    (i32.store (i32.const 0x3400C) (local.get $bulk_bytes))
    (i64.store (i32.const 0x34010) (local.get $int_sum))

    (local.set $h (call $fnv_u64 (local.get $h) (i64.extend_i32_u (local.get $frames))))
    (local.set $h (call $fnv_u64 (local.get $h) (i64.extend_i32_u (local.get $nulls))))
    (local.set $h (call $fnv_u64 (local.get $h) (i64.extend_i32_u (local.get $emb_skips))))
    (local.set $h (call $fnv_u64 (local.get $h) (i64.extend_i32_u (local.get $bulk_bytes))))
    (local.set $h (call $fnv_u64 (local.get $h) (local.get $int_sum)))
    (local.get $h)
  )

  ;; Synthesize N copies of the 343-byte RESP batch into 0x0000 using bulk-memory ops
  (func $build_pipeline_buf (param $copies i32) (result i32)
    (local $i i32)
    (local $off i32)
    ;; Initialize first copy directly from passive data segment via memory.init
    (memory.init $resp_batch (i32.const 0) (i32.const 0) (i32.const 343))
    (local.set $off (i32.const 343))
    (local.set $i (i32.const 1))
    (block $done
      (loop $rep
        (br_if $done (i32.ge_u (local.get $i) (local.get $copies)))
        (memory.copy (local.get $off) (i32.const 0) (i32.const 343))
        (local.set $off (i32.add (local.get $off) (i32.const 343)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $rep)
      )
    )
    ;; Zero-pad 32 bytes past end via memory.fill for safe 16-byte SIMD over-read
    (memory.fill (local.get $off) (i32.const 0) (i32.const 32))
    (local.get $off)
  )

  (func (export "benchmark") (result i64)
    (local $len i32)
    (local $crlf_cnt i32)
    (local $pass i32)
    (local $h i64)
    (local $pass_h i64)

    ;; 1. KAT self-test on 1 copy (343 bytes):
    ;;    Expected: 30 frames, 2 nulls ($-1 and *-1), 2 embedded CRLFs skipped inside $22 payload,
    ;;    signed int sum = -4294967 + 1048576 = -3246391.
    (local.set $len (call $build_pipeline_buf (i32.const 1)))
    (local.set $crlf_cnt (call $simd_scan_crlf (i32.const 0) (local.get $len) (i32.const 0x10000)))
    (local.set $pass_h (call $walk_resp_pipeline (i32.const 0) (local.get $len) (i32.const 0x10000) (local.get $crlf_cnt)))
    (if (i32.ne (i32.load (i32.const 0x34000)) (i32.const 30))
      (then (return (i64.const 0xDEAD0001)))
    )
    (if (i32.ne (i32.load (i32.const 0x34004)) (i32.const 2))
      (then (return (i64.const 0xDEAD0002)))
    )
    (if (i32.ne (i32.load (i32.const 0x34008)) (i32.const 2))
      (then (return (i64.const 0xDEAD0003)))
    )
    (if (i64.ne (i64.load (i32.const 0x34010)) (i64.const -3246391))
      (then (return (i64.const 0xDEAD0004)))
    )

    ;; 2. Full benchmark: 128x pipelined RESP buffer (43,904 bytes = 2744 SIMD chunks,
    ;;    every alignment phase 0..15 exercised!) scanned & parsed across 8 passes.
    (local.set $len (call $build_pipeline_buf (i32.const 128)))
    (local.set $h (local.get $pass_h))
    (local.set $pass (i32.const 0))
    (block $passes_done
      (loop $ploop
        (br_if $passes_done (i32.ge_u (local.get $pass) (i32.const 8)))
        (local.set $crlf_cnt (call $simd_scan_crlf (i32.const 0) (local.get $len) (i32.const 0x10000)))
        (local.set $pass_h (call $walk_resp_pipeline (i32.const 0) (local.get $len) (i32.const 0x10000) (local.get $crlf_cnt)))
        (local.set $h (call $fnv_u64 (local.get $h) (local.get $pass_h)))
        (local.set $h (call $fnv_u64 (local.get $h) (i64.extend_i32_u (local.get $crlf_cnt))))
        (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
        (br $ploop)
      )
    )

    (local.get $h)
  )
)
