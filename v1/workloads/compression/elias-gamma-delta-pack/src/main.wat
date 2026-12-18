;; Elias Gamma and Elias Delta universal integer codec (WebAssembly 1.0 MVP)
;;
;; Memory layout (4 pages = 256 KiB):
;;   0x00000 .. 0x03FFF : Input gap array (4096 x u32 = 16 KiB)
;;   0x08000 .. 0x17FFF : Elias Gamma compressed bitstream (64 KiB)
;;   0x18000 .. 0x27FFF : Elias Delta compressed bitstream (64 KiB)
;;   0x28000 .. 0x2BFFF : Decoded gap output array (4096 x u32 = 16 KiB)
;;   0x30000 .. 0x30017 : Bitstream cursor state:
;;       +0x00 (i32) : buf_base
;;       +0x04 (i32) : byte_pos
;;       +0x08 (i64) : bit_accum (right-aligned buffered bits)
;;       +0x10 (i32) : bit_count (0..63)
;;       +0x14 (i32) : total_bits

(module
  (memory 4)

  ;; -------------------------------------------------------------------------
  ;; Bitstream cursor helpers (MSB-first, zero-overhead linear memory cursor)
  ;; -------------------------------------------------------------------------

  (func $cursor_init (param $base i32)
    (i32.store (i32.const 0x30000) (local.get $base))
    (i32.store (i32.const 0x30004) (i32.const 0))
    (i64.store (i32.const 0x30008) (i64.const 0))
    (i32.store (i32.const 0x30010) (i32.const 0))
    (i32.store (i32.const 0x30014) (i32.const 0))
  )

  ;; Write the lowest `nbits` (0..31) of `val` into the bitstream MSB-first.
  (func $write_bits (param $val i32) (param $nbits i32)
    (local $accum i64)
    (local $cnt i32)
    (local $pos i32)
    (local $base i32)
    (local $mask i64)

    (if (i32.le_s (local.get $nbits) (i32.const 0))
      (then (return))
    )

    ;; total_bits += nbits
    (i32.store (i32.const 0x30014)
      (i32.add (i32.load (i32.const 0x30014)) (local.get $nbits)))

    ;; mask = (1 << nbits) - 1
    (local.set $mask
      (i64.sub
        (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $nbits)))
        (i64.const 1)))

    ;; accum = (accum << nbits) | (val & mask)
    (local.set $accum
      (i64.or
        (i64.shl (i64.load (i32.const 0x30008)) (i64.extend_i32_u (local.get $nbits)))
        (i64.and (i64.extend_i32_u (local.get $val)) (local.get $mask))))

    (local.set $cnt (i32.add (i32.load (i32.const 0x30010)) (local.get $nbits)))
    (local.set $pos (i32.load (i32.const 0x30004)))
    (local.set $base (i32.load (i32.const 0x30000)))

    ;; Emit complete bytes while cnt >= 8
    (block $done
      (loop $flush_byte
        (br_if $done (i32.lt_u (local.get $cnt) (i32.const 8)))
        (local.set $cnt (i32.sub (local.get $cnt) (i32.const 8)))
        (i32.store8
          (i32.add (local.get $base) (local.get $pos))
          (i32.and
            (i32.wrap_i64 (i64.shr_u (local.get $accum) (i64.extend_i32_u (local.get $cnt))))
            (i32.const 0xFF)))
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (br $flush_byte)
      )
    )

    ;; Keep only the remaining cnt (< 8) bits in accum
    (local.set $accum
      (i64.and
        (local.get $accum)
        (i64.sub
          (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $cnt)))
          (i64.const 1))))

    (i32.store (i32.const 0x30004) (local.get $pos))
    (i64.store (i32.const 0x30008) (local.get $accum))
    (i32.store (i32.const 0x30010) (local.get $cnt))
  )

  ;; Pad remaining partial byte with zero bits and return total byte length.
  (func $flush_writer (result i32)
    (local $cnt i32)
    (local $pos i32)
    (local $base i32)
    (local $accum i64)

    (local.set $cnt (i32.load (i32.const 0x30010)))
    (local.set $pos (i32.load (i32.const 0x30004)))
    (if (i32.gt_u (local.get $cnt) (i32.const 0))
      (then
        (local.set $base (i32.load (i32.const 0x30000)))
        (local.set $accum (i64.load (i32.const 0x30008)))
        (i32.store8
          (i32.add (local.get $base) (local.get $pos))
          (i32.and
            (i32.wrap_i64
              (i64.shl (local.get $accum) (i64.extend_i32_u (i32.sub (i32.const 8) (local.get $cnt)))))
            (i32.const 0xFF)))
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (i32.store (i32.const 0x30004) (local.get $pos))
        (i64.store (i32.const 0x30008) (i64.const 0))
        (i32.store (i32.const 0x30010) (i32.const 0))
      )
    )
    (local.get $pos)
  )

  ;; Read `nbits` (0..31) MSB-first from the bitstream.
  (func $read_bits (param $nbits i32) (result i32)
    (local $accum i64)
    (local $cnt i32)
    (local $pos i32)
    (local $base i32)
    (local $res i32)

    (if (i32.le_s (local.get $nbits) (i32.const 0))
      (then (return (i32.const 0)))
    )

    (local.set $accum (i64.load (i32.const 0x30008)))
    (local.set $cnt (i32.load (i32.const 0x30010)))
    (local.set $pos (i32.load (i32.const 0x30004)))
    (local.set $base (i32.load (i32.const 0x30000)))

    ;; Refill until cnt >= nbits
    (block $ready
      (loop $refill
        (br_if $ready (i32.ge_u (local.get $cnt) (local.get $nbits)))
        (local.set $accum
          (i64.or
            (i64.shl (local.get $accum) (i64.const 8))
            (i64.extend_i32_u (i32.load8_u (i32.add (local.get $base) (local.get $pos))))))
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (local.set $cnt (i32.add (local.get $cnt) (i32.const 8)))
        (br $refill)
      )
    )

    (local.set $cnt (i32.sub (local.get $cnt) (local.get $nbits)))
    (local.set $res
      (i32.and
        (i32.wrap_i64 (i64.shr_u (local.get $accum) (i64.extend_i32_u (local.get $cnt))))
        (i32.sub (i32.shl (i32.const 1) (local.get $nbits)) (i32.const 1))))

    ;; Clear consumed top bits
    (local.set $accum
      (i64.and
        (local.get $accum)
        (i64.sub
          (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $cnt)))
          (i64.const 1))))

    (i32.store (i32.const 0x30004) (local.get $pos))
    (i64.store (i32.const 0x30008) (local.get $accum))
    (i32.store (i32.const 0x30010) (local.get $cnt))
    (i32.store (i32.const 0x30014)
      (i32.add (i32.load (i32.const 0x30014)) (local.get $nbits)))

    (local.get $res)
  )

  ;; Unary prefix length counter: count consecutive 0 bits and consume the terminating 1 bit.
  (func $read_unary_zeros (result i32)
    (local $zeros i32)
    (local.set $zeros (i32.const 0))
    (block $found_one
      (loop $scan
        (br_if $found_one (i32.ne (call $read_bits (i32.const 1)) (i32.const 0)))
        (local.set $zeros (i32.add (local.get $zeros) (i32.const 1)))
        (if (i32.gt_u (local.get $zeros) (i32.const 31))
          (then (unreachable))
        )
        (br $scan)
      )
    )
    (local.get $zeros)
  )

  ;; -------------------------------------------------------------------------
  ;; Elias Gamma & Elias Delta universal codecs (for x >= 1, x < 2^30)
  ;; -------------------------------------------------------------------------

  ;; Elias Gamma encode: n = floor(log2(x)); emit n zeros then (n + 1)-bit binary of x.
  (func $gamma_encode (param $x i32)
    (local $n i32)
    (local.set $n (i32.sub (i32.const 31) (i32.clz (local.get $x))))
    (call $write_bits (i32.const 0) (local.get $n))
    (call $write_bits (local.get $x) (i32.add (local.get $n) (i32.const 1)))
  )

  ;; Elias Gamma decode: n = unary zeros (consuming leading 1); read n trailing bits.
  (func $gamma_decode (result i32)
    (local $n i32)
    (local.set $n (call $read_unary_zeros))
    (i32.or
      (i32.shl (i32.const 1) (local.get $n))
      (call $read_bits (local.get $n)))
  )

  ;; Elias Delta encode: len = floor(log2(x)) + 1; emit gamma(len) then (len - 1) lower bits of x.
  (func $delta_encode (param $x i32)
    (local $n i32)
    (local.set $n (i32.sub (i32.const 31) (i32.clz (local.get $x))))
    (call $gamma_encode (i32.add (local.get $n) (i32.const 1)))
    (call $write_bits (local.get $x) (local.get $n))
  )

  ;; Elias Delta decode: len = gamma_decode(); n = len - 1; return (1 << n) | read_bits(n).
  (func $delta_decode (result i32)
    (local $n i32)
    (local.set $n (i32.sub (call $gamma_decode) (i32.const 1)))
    (i32.or
      (i32.shl (i32.const 1) (local.get $n))
      (call $read_bits (local.get $n)))
  )

  ;; -------------------------------------------------------------------------
  ;; Deterministic FNV-1a 64-bit hashing & posting-list gap synthesis
  ;; -------------------------------------------------------------------------

  (func $fnv1a_u64 (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 1099511628211))
  )

  (func $fnv1a_bytes (param $h i64) (param $ptr i32) (param $len i32) (result i64)
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $step
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i64.mul
            (i64.xor
              (local.get $h)
              (i64.extend_i32_u (i32.load8_u (i32.add (local.get $ptr) (local.get $i)))))
            (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $step)
      )
    )
    (local.get $h)
  )

  ;; Xorshift32 PRNG step
  (func $xorshift32 (param $s i32) (result i32)
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 13))))
    (local.set $s (i32.xor (local.get $s) (i32.shr_u (local.get $s) (i32.const 17))))
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 5))))
    (local.get $s)
  )

  ;; Fill 4096 positive integer gaps at 0x00000 for distribution `mode` (0..3).
  (func $generate_gaps (param $mode i32) (param $count i32)
    (local $i i32)
    (local $rng i32)
    (local $bucket i32)
    (local $gap i32)

    ;; Seed uniquely per mode
    (local.set $rng (i32.xor (i32.const 0x6A09E667) (i32.mul (local.get $mode) (i32.const 0x9E3779B9))))
    (if (i32.eqz (local.get $rng))
      (then (local.set $rng (i32.const 1)))
    )

    ;; Inject exact boundary values at the start of mode 0 (1, 2, 3, 4, 7, 8, 15, 16, 255, 256, 65535, 65536, 16777215)
    (local.set $i (i32.const 0))
    (if (i32.eqz (local.get $mode))
      (then
        (i32.store (i32.const 0) (i32.const 1))
        (i32.store (i32.const 4) (i32.const 2))
        (i32.store (i32.const 8) (i32.const 3))
        (i32.store (i32.const 12) (i32.const 4))
        (i32.store (i32.const 16) (i32.const 7))
        (i32.store (i32.const 20) (i32.const 8))
        (i32.store (i32.const 24) (i32.const 15))
        (i32.store (i32.const 28) (i32.const 16))
        (i32.store (i32.const 32) (i32.const 255))
        (i32.store (i32.const 36) (i32.const 256))
        (i32.store (i32.const 40) (i32.const 65535))
        (i32.store (i32.const 44) (i32.const 65536))
        (i32.store (i32.const 48) (i32.const 16777215))
        (local.set $i (i32.const 13))
      )
    )

    (block $done
      (loop $fill
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $rng (call $xorshift32 (local.get $rng)))
        (local.set $bucket (i32.and (local.get $rng) (i32.const 31)))

        (if (i32.eq (local.get $mode) (i32.const 0))
          (then
            ;; Mode 0: Dense hot-term posting list (mostly small gaps 1..15)
            (if (i32.lt_u (local.get $bucket) (i32.const 24))
              (then (local.set $gap (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 7)) (i32.const 1))))
              (else (local.set $gap (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 255)) (i32.const 1))))
            )
          )
          (else
            (if (i32.eq (local.get $mode) (i32.const 1))
              (then
                ;; Mode 1: Power-law / Zipfian inverted-index gaps
                (if (i32.lt_u (local.get $bucket) (i32.const 16))
                  (then (local.set $gap (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 7)) (i32.const 1))))
                  (else
                    (if (i32.lt_u (local.get $bucket) (i32.const 24))
                      (then (local.set $gap (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 63)) (i32.const 9))))
                      (else
                        (if (i32.lt_u (local.get $bucket) (i32.const 29))
                          (then (local.set $gap (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 1023)) (i32.const 65))))
                          (else (local.set $gap (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 65535)) (i32.const 1025))))
                        )
                      )
                    )
                  )
                )
              )
              (else
                (if (i32.eq (local.get $mode) (i32.const 2))
                  (then
                    ;; Mode 2: Sparse rare-term posting list (large gaps favoring Elias Delta)
                    (local.set $gap
                      (i32.add
                        (i32.and (i32.shr_u (local.get $rng) (i32.const 6)) (i32.const 262143))
                        (i32.const 16)))
                  )
                  (else
                    ;; Mode 3: Bursty telemetry deltas (long runs of gap=1 + periodic spikes)
                    (if (i32.ne (i32.and (local.get $i) (i32.const 15)) (i32.const 0))
                      (then (local.set $gap (i32.add (i32.and (local.get $rng) (i32.const 1)) (i32.const 1))))
                      (else
                        (local.set $gap
                          (i32.add
                            (i32.and (i32.shr_u (local.get $rng) (i32.const 5)) (i32.const 1048575))
                            (i32.const 257)))
                      )
                    )
                  )
                )
              )
            )
          )
        )

        (i32.store (i32.shl (local.get $i) (i32.const 2)) (local.get $gap))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $fill)
      )
    )
  )

  ;; Verify decoded buffer at 0x28000 matches input buffer at 0x00000 exactly.
  (func $verify_roundtrip (param $count i32)
    (local $i i32)
    (local $off i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $cmp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $off (i32.shl (local.get $i) (i32.const 2)))
        (if (i32.ne
              (i32.load (local.get $off))
              (i32.load (i32.add (i32.const 0x28000) (local.get $off))))
          (then (unreachable))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $cmp)
      )
    )
  )

  ;; -------------------------------------------------------------------------
  ;; Main exported benchmark entrypoint (pure, idempotent, zero imports)
  ;; -------------------------------------------------------------------------

  (func (export "benchmark") (result i64)
    (local $mode i32)
    (local $i i32)
    (local $count i32)
    (local $gamma_bytes i32)
    (local $gamma_bits i32)
    (local $delta_bytes i32)
    (local $delta_bits i32)
    (local $hash i64)

    (local.set $count (i32.const 4096))
    (local.set $hash (i64.const 14695981039346656037))
    (local.set $mode (i32.const 0))

    (block $all_modes
      (loop $mode_loop
        (br_if $all_modes (i32.ge_u (local.get $mode) (i32.const 4)))

        ;; 1. Generate deterministic positive integer gap sequence
        (call $generate_gaps (local.get $mode) (local.get $count))

        ;; 2. Elias Gamma encode -> 0x08000
        (call $cursor_init (i32.const 0x08000))
        (local.set $i (i32.const 0))
        (block $ge_done
          (loop $ge_loop
            (br_if $ge_done (i32.ge_u (local.get $i) (local.get $count)))
            (call $gamma_encode (i32.load (i32.shl (local.get $i) (i32.const 2))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $ge_loop)
          )
        )
        (local.set $gamma_bytes (call $flush_writer))
        (local.set $gamma_bits (i32.load (i32.const 0x30014)))

        ;; 3. Elias Gamma decode 0x08000 -> 0x28000 & verify bit-exact round-trip
        (call $cursor_init (i32.const 0x08000))
        (local.set $i (i32.const 0))
        (block $gd_done
          (loop $gd_loop
            (br_if $gd_done (i32.ge_u (local.get $i) (local.get $count)))
            (i32.store
              (i32.add (i32.const 0x28000) (i32.shl (local.get $i) (i32.const 2)))
              (call $gamma_decode))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $gd_loop)
          )
        )
        (if (i32.ne (i32.load (i32.const 0x30014)) (local.get $gamma_bits))
          (then (unreachable))
        )
        (call $verify_roundtrip (local.get $count))

        ;; 4. Elias Delta encode -> 0x18000
        (call $cursor_init (i32.const 0x18000))
        (local.set $i (i32.const 0))
        (block $de_done
          (loop $de_loop
            (br_if $de_done (i32.ge_u (local.get $i) (local.get $count)))
            (call $delta_encode (i32.load (i32.shl (local.get $i) (i32.const 2))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $de_loop)
          )
        )
        (local.set $delta_bytes (call $flush_writer))
        (local.set $delta_bits (i32.load (i32.const 0x30014)))

        ;; 5. Elias Delta decode 0x18000 -> 0x28000 & verify bit-exact round-trip
        (call $cursor_init (i32.const 0x18000))
        (local.set $i (i32.const 0))
        (block $dd_done
          (loop $dd_loop
            (br_if $dd_done (i32.ge_u (local.get $i) (local.get $count)))
            (i32.store
              (i32.add (i32.const 0x28000) (i32.shl (local.get $i) (i32.const 2)))
              (call $delta_decode))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $dd_loop)
          )
        )
        (if (i32.ne (i32.load (i32.const 0x30014)) (local.get $delta_bits))
          (then (unreachable))
        )
        (call $verify_roundtrip (local.get $count))

        ;; 6. Fold compressed bit-counts and bitstream digests into final checksum
        (local.set $hash (call $fnv1a_u64 (local.get $hash) (i64.extend_i32_u (local.get $gamma_bits))))
        (local.set $hash (call $fnv1a_u64 (local.get $hash) (i64.extend_i32_u (local.get $delta_bits))))
        (local.set $hash (call $fnv1a_bytes (local.get $hash) (i32.const 0x08000) (local.get $gamma_bytes)))
        (local.set $hash (call $fnv1a_bytes (local.get $hash) (i32.const 0x18000) (local.get $delta_bytes)))

        (local.set $mode (i32.add (local.get $mode) (i32.const 1)))
        (br $mode_loop)
      )
    )

    (local.get $hash)
  )
)
