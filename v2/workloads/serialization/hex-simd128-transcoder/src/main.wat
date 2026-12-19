;; Branchless Wasm 2.0 simd128 Hex Encoder & Validating Decoder
;; Encodes 8 raw bytes -> 16 ASCII hex chars via i8x16.swizzle LUT
;; Decodes & validates 16 ASCII hex chars -> 8 raw bytes without branches

(module
  ;; Linear memory layout (5 pages = 320 KiB):
  ;;   0x00000 .. 0x0000F : lowercase hex LUT ("0123456789abcdef")
  ;;   0x00010 .. 0x0001F : uppercase hex LUT ("0123456789ABCDEF")
  ;;   0x00100 .. 0x001FF : invalid-input test vector staging (16 bytes)
  ;;   0x01000 .. 0x10FFF : raw source buffer (64 KiB = 65536 bytes)
  ;;   0x11000 .. 0x30FFF : hex encoded buffer (128 KiB = 131072 bytes)
  ;;   0x31000 .. 0x40FFF : decoded output buffer (64 KiB = 65536 bytes)
  (memory (export "memory") 5)

  (data (i32.const 0)  "0123456789abcdef")
  (data (i32.const 16) "0123456789ABCDEF")

  ;; Deterministic xorshift64* PRNG filling `len` bytes (multiple of 8) at `dst`
  (func $fill_corpus (param $dst i32) (param $len i32) (param $seed i64)
    (local $i i32)
    (local $s i64)
    (local $x i64)
    (local.set $s (local.get $seed))
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        ;; xorshift64*
        (local.set $s (i64.xor (local.get $s) (i64.shr_u (local.get $s) (i64.const 12))))
        (local.set $s (i64.xor (local.get $s) (i64.shl (local.get $s) (i64.const 25))))
        (local.set $s (i64.xor (local.get $s) (i64.shr_u (local.get $s) (i64.const 27))))
        (local.set $x (i64.mul (local.get $s) (i64.const 0x2545F4914F6CDD1D)))
        (i64.store (i32.add (local.get $dst) (local.get $i)) (local.get $x))
        (local.set $i (i32.add (local.get $i) (i32.const 8)))
        (br $loop)
      )
    )
    ;; Overwrite first 256 bytes with every byte value 0x00..0xFF for full domain coverage
    (local.set $i (i32.const 0))
    (block $done2
      (loop $loop2
        (br_if $done2 (i32.ge_u (local.get $i) (i32.const 256)))
        (i32.store8 (i32.add (local.get $dst) (local.get $i)) (local.get $i))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop2)
      )
    )
  )

  ;; Branchless SIMD128 hex encoder:
  ;; Encodes `len` raw bytes (multiple of 8) from `src` to `dst` (2*len bytes)
  ;; using the 16-byte ASCII LUT at `lut_ptr` (0 = lowercase, 16 = uppercase).
  (func $encode_hex_simd (param $src i32) (param $dst i32) (param $len i32) (param $lut_ptr i32)
    (local $lut v128)
    (local $mask_lo v128)
    (local $in_end i32)
    (local $raw v128)
    (local $hi v128)
    (local $lo v128)
    (local $nibbles v128)
    (local $ascii v128)

    (local.set $lut (v128.load (local.get $lut_ptr)))
    (local.set $mask_lo (v128.const i8x16 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15))
    (local.set $in_end (i32.add (local.get $src) (local.get $len)))

    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $src) (local.get $in_end)))

        ;; Load 8 raw bytes into lanes 0..7 (lanes 8..15 zeroed)
        (local.set $raw (v128.load64_zero (local.get $src)))

        ;; Split high nibbles (shift right by 4) and low nibbles (mask 0x0F)
        (local.set $hi (i8x16.shr_u (local.get $raw) (i32.const 4)))
        (local.set $lo (v128.and (local.get $raw) (local.get $mask_lo)))

        ;; Interleave high and low nibbles: [H0, L0, H1, L1, ..., H7, L7]
        (local.set $nibbles
          (i8x16.shuffle 0 16 1 17 2 18 3 19 4 20 5 21 6 22 7 23
            (local.get $hi)
            (local.get $lo)))

        ;; Translate 16 nibbles -> 16 ASCII hex chars via swizzle LUT
        (local.set $ascii (i8x16.swizzle (local.get $lut) (local.get $nibbles)))

        (v128.store (local.get $dst) (local.get $ascii))

        (local.set $src (i32.add (local.get $src) (i32.const 8)))
        (local.set $dst (i32.add (local.get $dst) (i32.const 16)))
        (br $loop)
      )
    )
  )

  ;; Branchless SIMD128 validating hex decoder:
  ;; Decodes `hex_len` ASCII hex bytes (multiple of 16) from `src` to `dst` (hex_len/2 bytes).
  ;; Accepts '0'..'9', 'a'..'f', 'A'..'F'.
  ;; Returns 1 if ALL input bytes were valid hex, 0 if ANY byte was invalid.
  (func $decode_hex_simd (param $src i32) (param $dst i32) (param $hex_len i32) (result i32)
    (local $in_end i32)
    (local $v_zero v128)
    (local $v_nine v128)
    (local $v_case_bit v128)
    (local $v_a v128)
    (local $v_five v128)
    (local $v_ten v128)
    (local $all_valid v128)

    (local $c v128)
    (local $d v128)
    (local $is_digit v128)
    (local $lower v128)
    (local $a v128)
    (local $is_alpha v128)
    (local $valid v128)
    (local $nibbles v128)
    (local $hi v128)
    (local $lo v128)
    (local $packed v128)

    (local.set $in_end (i32.add (local.get $src) (local.get $hex_len)))
    (local.set $v_zero     (v128.const i8x16 48 48 48 48 48 48 48 48 48 48 48 48 48 48 48 48))
    (local.set $v_nine     (v128.const i8x16 9  9  9  9  9  9  9  9  9  9  9  9  9  9  9  9))
    (local.set $v_case_bit (v128.const i8x16 32 32 32 32 32 32 32 32 32 32 32 32 32 32 32 32))
    (local.set $v_a        (v128.const i8x16 97 97 97 97 97 97 97 97 97 97 97 97 97 97 97 97))
    (local.set $v_five     (v128.const i8x16 5  5  5  5  5  5  5  5  5  5  5  5  5  5  5  5))
    (local.set $v_ten      (v128.const i8x16 10 10 10 10 10 10 10 10 10 10 10 10 10 10 10 10))
    (local.set $all_valid  (v128.const i8x16 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1))

    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $src) (local.get $in_end)))

        ;; Load 16 ASCII hex characters
        (local.set $c (v128.load (local.get $src)))

        ;; Branchless digit check: (c - '0') <=u 9
        (local.set $d (i8x16.sub (local.get $c) (local.get $v_zero)))
        (local.set $is_digit (i8x16.le_u (local.get $d) (local.get $v_nine)))

        ;; Branchless alpha check: ((c | 0x20) - 'a') <=u 5
        ;; Exact equivalence for ASCII: (c | 0x20) in ['a'..'f'] <=> c in ['A'..'F'] U ['a'..'f']
        (local.set $lower (v128.or (local.get $c) (local.get $v_case_bit)))
        (local.set $a (i8x16.sub (local.get $lower) (local.get $v_a)))
        (local.set $is_alpha (i8x16.le_u (local.get $a) (local.get $v_five)))

        ;; Accumulate lane-wise validity mask without branching
        (local.set $valid (v128.or (local.get $is_digit) (local.get $is_alpha)))
        (local.set $all_valid (v128.and (local.get $all_valid) (local.get $valid)))

        ;; Select nibble value: is_digit ? d : (a + 10)
        (local.set $nibbles
          (v128.bitselect
            (local.get $d)
            (i8x16.add (local.get $a) (local.get $v_ten))
            (local.get $is_digit)))

        ;; De-interleave even (high) and odd (low) nibbles and pack into 8 bytes
        (local.set $hi
          (i8x16.shuffle 0 2 4 6 8 10 12 14 0 0 0 0 0 0 0 0
            (local.get $nibbles)
            (local.get $nibbles)))
        (local.set $lo
          (i8x16.shuffle 1 3 5 7 9 11 13 15 0 0 0 0 0 0 0 0
            (local.get $nibbles)
            (local.get $nibbles)))
        (local.set $packed (v128.or (i8x16.shl (local.get $hi) (i32.const 4)) (local.get $lo)))

        ;; Store 8 decoded bytes (low 64-bit lane)
        (v128.store64_lane 0 (local.get $dst) (local.get $packed))

        (local.set $src (i32.add (local.get $src) (i32.const 16)))
        (local.set $dst (i32.add (local.get $dst) (i32.const 8)))
        (br $loop)
      )
    )

    ;; Return 1 iff every single lane of all_valid remained 0xFF
    (i8x16.all_true (local.get $all_valid))
  )

  ;; Toggle case on alternating hex characters using SIMD128 to exercise mixed-case decoding
  (func $mix_hex_case (param $buf i32) (param $len i32)
    (local $end i32)
    (local $c v128)
    (local $is_alpha v128)
    (local $alt_mask v128)
    (local $flip v128)
    (local.set $end (i32.add (local.get $buf) (local.get $len)))
    ;; Flip bit 5 (0x20) on alternating lanes when byte >= 'A' (65)
    (local.set $alt_mask (v128.const i8x16 32 0 32 0 32 0 32 0 32 0 32 0 32 0 32 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $buf) (local.get $end)))
        (local.set $c (v128.load (local.get $buf)))
        (local.set $is_alpha
          (i8x16.ge_u (local.get $c) (v128.const i8x16 65 65 65 65 65 65 65 65 65 65 65 65 65 65 65 65)))
        (local.set $flip (v128.and (local.get $is_alpha) (local.get $alt_mask)))
        (v128.store (local.get $buf) (v128.xor (local.get $c) (local.get $flip)))
        (local.set $buf (i32.add (local.get $buf) (i32.const 16)))
        (br $loop)
      )
    )
  )

  ;; Compare two 16-byte-aligned buffers using SIMD128; returns 1 if identical, 0 otherwise
  (func $memeq_simd (param $a i32) (param $b i32) (param $len i32) (result i32)
    (local $end i32)
    (local $eq v128)
    (local.set $end (i32.add (local.get $a) (local.get $len)))
    (local.set $eq (v128.const i8x16 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $a) (local.get $end)))
        (local.set $eq
          (v128.and
            (local.get $eq)
            (i8x16.eq (v128.load (local.get $a)) (v128.load (local.get $b)))))
        (local.set $a (i32.add (local.get $a) (i32.const 16)))
        (local.set $b (i32.add (local.get $b) (i32.const 16)))
        (br $loop)
      )
    )
    (i8x16.all_true (local.get $eq))
  )

  ;; FNV-1a 64-bit hash over `len` bytes (multiple of 8) at `ptr`
  (func $fnv1a64 (param $h i64) (param $ptr i32) (param $len i32) (result i64)
    (local $end i32)
    (local.set $end (i32.add (local.get $ptr) (local.get $len)))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $ptr) (local.get $end)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load (local.get $ptr)))
            (i64.const 0x100000001B3)))
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
        (br $loop)
      )
    )
    (local.get $h)
  )

  ;; Validate rejection of invalid ASCII characters across all 16 vector lanes.
  ;; Tests boundary chars: '/' (47), ':' (58), '@' (64), 'G' (71), '`' (96), 'g' (103), 0x00, 0xFF.
  ;; Returns count of correctly rejected vectors (expected: 128).
  (func $test_invalid_rejection (result i32)
    (local $lane i32)
    (local $case i32)
    (local $bad_char i32)
    (local $rejected i32)
    (local $ok i32)

    (local.set $rejected (i32.const 0))
    (local.set $case (i32.const 0))
    (block $done_cases
      (loop $loop_cases
        (br_if $done_cases (i32.ge_u (local.get $case) (i32.const 8)))

        ;; Select boundary invalid character for this case
        (local.set $bad_char
          (select (i32.const 47)
            (select (i32.const 58)
              (select (i32.const 64)
                (select (i32.const 71)
                  (select (i32.const 96)
                    (select (i32.const 103)
                      (select (i32.const 0) (i32.const 255)
                        (i32.eq (local.get $case) (i32.const 6)))
                      (i32.eq (local.get $case) (i32.const 5)))
                    (i32.eq (local.get $case) (i32.const 4)))
                  (i32.eq (local.get $case) (i32.const 3)))
                (i32.eq (local.get $case) (i32.const 2)))
              (i32.eq (local.get $case) (i32.const 1)))
            (i32.eq (local.get $case) (i32.const 0))))

        (local.set $lane (i32.const 0))
        (block $done_lanes
          (loop $loop_lanes
            (br_if $done_lanes (i32.ge_u (local.get $lane) (i32.const 16)))
            ;; Stage valid 16-byte hex vector "0123456789abcdef" at 0x100
            (v128.store (i32.const 256) (v128.load (i32.const 0)))
            ;; Inject single invalid byte at lane
            (i32.store8 (i32.add (i32.const 256) (local.get $lane)) (local.get $bad_char))
            ;; Decode into 0x120; must return 0 (invalid)
            (local.set $ok (call $decode_hex_simd (i32.const 256) (i32.const 288) (i32.const 16)))
            (local.set $rejected (i32.add (local.get $rejected) (i32.eqz (local.get $ok))))
            (local.set $lane (i32.add (local.get $lane) (i32.const 1)))
            (br $loop_lanes)
          )
        )

        (local.set $case (i32.add (local.get $case) (i32.const 1)))
        (br $loop_cases)
      )
    )
    (local.get $rejected)
  )

  ;; Main benchmark export: pure, idempotent, zero imports, returns u64 checksum
  (func (export "benchmark") (result i64)
    (local $round i32)
    (local $hash i64)
    (local $valid_lo i32)
    (local $eq_lo i32)
    (local $valid_hi i32)
    (local $eq_hi i32)
    (local $valid_mix i32)
    (local $eq_mix i32)
    (local $rejected i32)

    ;; FNV-1a offset basis
    (local.set $hash (i64.const 0xCBF29CE484222325))
    (local.set $round (i32.const 0))

    ;; Run 4 rounds over 64 KiB payloads (256 KiB encoded/decoded x3 = 768 KiB total raw)
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $round) (i32.const 4)))

        ;; Synthesize deterministic 64 KiB binary buffer at 0x1000
        (call $fill_corpus
          (i32.const 4096)
          (i32.const 65536)
          (i64.add (i64.const 0x9E3779B97F4A7C15) (i64.mul (i64.extend_i32_u (local.get $round)) (i64.const 0xBF58476D1CE4E5B9))))

        ;; 1. Lowercase SIMD encode (0x1000 -> 0x11000) & validating decode (0x11000 -> 0x31000)
        (call $encode_hex_simd (i32.const 4096) (i32.const 69632) (i32.const 65536) (i32.const 0))
        (local.set $hash (call $fnv1a64 (local.get $hash) (i32.const 69632) (i32.const 131072)))
        (local.set $valid_lo (call $decode_hex_simd (i32.const 69632) (i32.const 200704) (i32.const 131072)))
        (local.set $eq_lo (call $memeq_simd (i32.const 4096) (i32.const 200704) (i32.const 65536)))

        ;; 2. Uppercase SIMD encode (0x1000 -> 0x11000) & validating decode (0x11000 -> 0x31000)
        (call $encode_hex_simd (i32.const 4096) (i32.const 69632) (i32.const 65536) (i32.const 16))
        (local.set $hash (call $fnv1a64 (local.get $hash) (i32.const 69632) (i32.const 131072)))
        (local.set $valid_hi (call $decode_hex_simd (i32.const 69632) (i32.const 200704) (i32.const 131072)))
        (local.set $eq_hi (call $memeq_simd (i32.const 4096) (i32.const 200704) (i32.const 65536)))

        ;; 3. Mixed-case SIMD mutation & validating decode
        (call $mix_hex_case (i32.const 69632) (i32.const 131072))
        (local.set $valid_mix (call $decode_hex_simd (i32.const 69632) (i32.const 200704) (i32.const 131072)))
        (local.set $eq_mix (call $memeq_simd (i32.const 4096) (i32.const 200704) (i32.const 65536)))
        (local.set $hash (call $fnv1a64 (local.get $hash) (i32.const 200704) (i32.const 65536)))

        ;; Verify all round-trips succeeded (flags must equal 63) and fold into checksum
        (local.set $valid_lo
          (i32.or
            (i32.shl (local.get $valid_lo) (i32.const 0))
            (i32.or
              (i32.shl (local.get $eq_lo) (i32.const 1))
              (i32.or
                (i32.shl (local.get $valid_hi) (i32.const 2))
                (i32.or
                  (i32.shl (local.get $eq_hi) (i32.const 3))
                  (i32.or
                    (i32.shl (local.get $valid_mix) (i32.const 4))
                    (i32.shl (local.get $eq_mix) (i32.const 5))))))))
        (if (i32.ne (local.get $valid_lo) (i32.const 63))
          (then (unreachable)))
        (local.set $hash
          (i64.mul
            (i64.xor (local.get $hash) (i64.extend_i32_u (local.get $valid_lo)))
            (i64.const 0x100000001B3)))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $loop)
      )
    )

    ;; 4. Verify all 128 invalid boundary hex vectors are cleanly rejected
    (local.set $rejected (call $test_invalid_rejection))
    (if (i32.ne (local.get $rejected) (i32.const 128))
      (then (unreachable)))
    (local.set $hash
      (i64.mul
        (i64.xor (local.get $hash) (i64.extend_i32_u (local.get $rejected)))
        (i64.const 0x100000001B3)))

    (local.get $hash)
  )
)
