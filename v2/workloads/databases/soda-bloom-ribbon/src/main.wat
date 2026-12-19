(module
  ;; ============================================================================
  ;; Ribbon Filter (Rapid Incremental Boolean Banding) - Wasm 2.0 WAT
  ;; Parameters: w = 128-bit SIMD bands, r = 8-bit result fingerprint, m = 1024
  ;; Features: simd128, bulk-memory, sign-extension, saturating-float-to-int,
  ;;           reference-types, multi-value
  ;; ============================================================================

  (type $mix_sig (func (param i64 i64) (result i64 i64)))

  (memory $mem 2 2)

  ;; Reference-types table for pluggable 128-bit hash family dispatch
  (table $hash_fns 4 funcref)
  (elem declare func $mix_splitmix64 $mix_murmur64)

  ;; Global constants for linear memory layout
  (global $ECHELON_COEFF i32 (i32.const 0x1000)) ;; 1024 * 16 = 16384 bytes (0x1000..0x4FFF)
  (global $ECHELON_RES   i32 (i32.const 0x5000)) ;; 1024 * 1  = 1024 bytes  (0x5000..0x53FF)
  (global $SOLUTION      i32 (i32.const 0x6000)) ;; 1024 + 128 zero tail    (0x6000..0x64FF)
  (global $ARCHIVE_BASE  i32 (i32.const 0x7000)) ;; 8 * 1024 = 8192 bytes   (0x7000..0x8FFF)
  (global $KEYS_BASE     i32 (i32.const 0xA000)) ;; 1024 * 8 = 8192 bytes   (0xA000..0xBFFF)

  (global $NUM_SLOTS     i32 (i32.const 1024))
  (global $MAX_START     i32 (i32.const 896))    ;; NUM_SLOTS - 128
  (global $NUM_KEYS      i32 (i32.const 832))    ;; 81.25% load factor per SSTable

  ;; --------------------------------------------------------------------------
  ;; Multi-value 64-bit hash mixer #0: SplitMix64 dual-stream
  ;; --------------------------------------------------------------------------
  (func $mix_splitmix64 (type $mix_sig)
    (local $x i64)
    (local $y i64)
    (local.set $x (i64.add (local.get 0) (i64.xor (local.get 1) (i64.const 0x9e3779b97f4a7c15))))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 30)))
                           (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27)))
                           (i64.const 0x94d049bb133111eb)))
    (local.set $x (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31))))

    (local.set $y (i64.add (local.get $x) (i64.const 0x9e3779b97f4a7c15)))
    (local.set $y (i64.mul (i64.xor (local.get $y) (i64.shr_u (local.get $y) (i64.const 30)))
                           (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $y (i64.mul (i64.xor (local.get $y) (i64.shr_u (local.get $y) (i64.const 27)))
                           (i64.const 0x94d049bb133111eb)))
    (local.set $y (i64.xor (local.get $y) (i64.shr_u (local.get $y) (i64.const 31))))
    (local.get $x)
    (local.get $y)
  )

  ;; --------------------------------------------------------------------------
  ;; Multi-value 64-bit hash mixer #1: Murmur3 fmix64 dual-stream
  ;; --------------------------------------------------------------------------
  (func $mix_murmur64 (type $mix_sig)
    (local $x i64)
    (local $y i64)
    (local.set $x (i64.xor (local.get 0) (i64.mul (local.get 1) (i64.const 0x517cc1b727220a95))))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 33)))
                           (i64.const 0xff51afd7ed558ccd)))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 33)))
                           (i64.const 0xc4ceb9fe1a85ec53)))
    (local.set $x (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 33))))

    (local.set $y (i64.xor (local.get $x) (i64.const 0x2545f4914f6cdd1d)))
    (local.set $y (i64.mul (i64.xor (local.get $y) (i64.shr_u (local.get $y) (i64.const 33)))
                           (i64.const 0xff51afd7ed558ccd)))
    (local.set $y (i64.mul (i64.xor (local.get $y) (i64.shr_u (local.get $y) (i64.const 33)))
                           (i64.const 0xc4ceb9fe1a85ec53)))
    (local.set $y (i64.xor (local.get $y) (i64.shr_u (local.get $y) (i64.const 33))))
    (local.get $x)
    (local.get $y)
  )

  ;; --------------------------------------------------------------------------
  ;; Multi-value key -> (start_slot: i32, coeff_row: v128, result_u8: i32)
  ;; --------------------------------------------------------------------------
  (func $hash_key (param $key i64) (param $seed i64) (param $fn_idx i32)
                  (result i32 v128 i32)
    (local $h0 i64)
    (local $h1 i64)
    (local $h2 i64)
    (local $start i32)
    (local $res i32)
    (local $coeff v128)

    ;; Dispatch through funcref table
    (call_indirect $hash_fns (type $mix_sig) (local.get $key) (local.get $seed) (local.get $fn_idx))
    (local.set $h1)
    (local.set $h0)

    ;; Derive upper 64 bits of 128-bit coefficient row
    (local.set $h2 (i64.mul (i64.xor (local.get $h0) (i64.rotl (local.get $h1) (i64.const 19)))
                            (i64.const 0x9e3779b185ebca87)))
    (local.set $h2 (i64.xor (local.get $h2) (i64.shr_u (local.get $h2) (i64.const 29))))

    ;; start in [0, 895]
    (local.set $start (i32.rem_u (i32.wrap_i64 (local.get $h0)) (global.get $MAX_START)))

    ;; 8-bit result fingerprint
    (local.set $res (i32.and (i32.wrap_i64 (i64.shr_u (local.get $h0) (i64.const 32))) (i32.const 255)))

    ;; Force bit 0 = 1 so every equation leads at start
    (local.set $coeff
      (i64x2.replace_lane 1
        (i64x2.splat (i64.or (local.get $h1) (i64.const 1)))
        (local.get $h2)))

    (local.get $start)
    (local.get $coeff)
    (local.get $res)
  )

  ;; --------------------------------------------------------------------------
  ;; 128-bit count trailing zeros on nonzero v128
  ;; --------------------------------------------------------------------------
  (func $v128_ctz (param $v v128) (result i32)
    (local $lo i64)
    (local.set $lo (i64x2.extract_lane 0 (local.get $v)))
    (if (result i32) (i64.ne (local.get $lo) (i64.const 0))
      (then (i32.wrap_i64 (i64.ctz (local.get $lo))))
      (else (i32.add (i32.const 64)
                     (i32.wrap_i64 (i64.ctz (i64x2.extract_lane 1 (local.get $v))))))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; 128-bit logical right shift on v128 by s in [1, 127]
  ;; --------------------------------------------------------------------------
  (func $v128_shr_u (param $v v128) (param $s i32) (result v128)
    (local $lo i64)
    (local $hi i64)
    (local $s64 i64)
    (local $nlo i64)
    (local $nhi i64)

    (local.set $lo (i64x2.extract_lane 0 (local.get $v)))
    (local.set $hi (i64x2.extract_lane 1 (local.get $v)))

    (if (i32.lt_u (local.get $s) (i32.const 64))
      (then
        (local.set $s64 (i64.extend_i32_u (local.get $s)))
        (local.set $nlo
          (i64.or (i64.shr_u (local.get $lo) (local.get $s64))
                  (i64.shl (local.get $hi) (i64.sub (i64.const 64) (local.get $s64)))))
        (local.set $nhi (i64.shr_u (local.get $hi) (local.get $s64)))
      )
      (else
        (local.set $s64 (i64.extend_i32_u (i32.sub (local.get $s) (i32.const 64))))
        (local.set $nlo (i64.shr_u (local.get $hi) (local.get $s64)))
        (local.set $nhi (i64.const 0))
      )
    )
    (i64x2.replace_lane 1 (i64x2.splat (local.get $nlo)) (local.get $nhi))
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 1: Incremental Gaussian Elimination insertion of (start, coeff, res)
  ;; Returns 1 on success, 0 on inconsistent linear dependency
  ;; --------------------------------------------------------------------------
  (func $ribbon_insert (param $start i32) (param $coeff v128) (param $res i32) (result i32)
    (local $ptr i32)
    (local $cur v128)
    (local $tz i32)

    (loop $elim
      (local.set $ptr (i32.add (global.get $ECHELON_COEFF) (i32.shl (local.get $start) (i32.const 4))))
      (local.set $cur (v128.load (local.get $ptr)))

      ;; Empty row-echelon slot: store pivot equation directly
      (if (i32.eqz (v128.any_true (local.get $cur)))
        (then
          (v128.store (local.get $ptr) (local.get $coeff))
          (i32.store8 (i32.add (global.get $ECHELON_RES) (local.get $start)) (local.get $res))
          (return (i32.const 1))
        )
      )

      ;; Pivot collision: XOR out leading bit at $start
      (local.set $coeff (v128.xor (local.get $coeff) (local.get $cur)))
      (local.set $res
        (i32.xor (local.get $res)
                 (i32.load8_u (i32.add (global.get $ECHELON_RES) (local.get $start)))))

      ;; Check for zero row (redundant or inconsistent)
      (if (i32.eqz (v128.any_true (local.get $coeff)))
        (then
          (return (i32.eqz (local.get $res)))
        )
      )

      ;; Re-normalize leading 1 bit via 128-bit ctz + shift
      (local.set $tz (call $v128_ctz (local.get $coeff)))
      (local.set $start (i32.add (local.get $start) (local.get $tz)))
      (local.set $coeff (call $v128_shr_u (local.get $coeff) (local.get $tz)))
      (br $elim)
    )
    (i32.const 0)
  )

  ;; --------------------------------------------------------------------------
  ;; SIMD128 16-lane helper: mask 16 bytes of solution using 16-bit bitmask
  ;; --------------------------------------------------------------------------
  (func $mask16_and_load (param $addr i32) (param $mask16 i32) (result v128)
    (local $sp v128)
    (local $shuf v128)
    (local $mask v128)
    (local.set $sp (i16x8.splat (local.get $mask16)))
    (local.set $shuf (i8x16.shuffle 0 0 0 0 0 0 0 0 1 1 1 1 1 1 1 1 (local.get $sp) (local.get $sp)))
    (local.set $mask
      (i8x16.ne
        (v128.and (local.get $shuf)
                  (v128.const i8x16 1 2 4 8 16 32 64 128 1 2 4 8 16 32 64 128))
        (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)))
    (v128.and (v128.load (local.get $addr)) (local.get $mask))
  )

  ;; --------------------------------------------------------------------------
  ;; SIMD128 128-slot XOR dot product: XOR_{j=0..127} (bit_j(coeff) ? sol[start+j] : 0)
  ;; --------------------------------------------------------------------------
  (func $ribbon_dot (param $sol_base i32) (param $start i32) (param $coeff v128) (result i32)
    (local $base i32)
    (local $acc v128)

    (local.set $base (i32.add (local.get $sol_base) (local.get $start)))

    (local.set $acc
      (call $mask16_and_load (local.get $base) (i16x8.extract_lane_u 0 (local.get $coeff))))
    (local.set $acc (v128.xor (local.get $acc)
      (call $mask16_and_load (i32.add (local.get $base) (i32.const 16)) (i16x8.extract_lane_u 1 (local.get $coeff)))))
    (local.set $acc (v128.xor (local.get $acc)
      (call $mask16_and_load (i32.add (local.get $base) (i32.const 32)) (i16x8.extract_lane_u 2 (local.get $coeff)))))
    (local.set $acc (v128.xor (local.get $acc)
      (call $mask16_and_load (i32.add (local.get $base) (i32.const 48)) (i16x8.extract_lane_u 3 (local.get $coeff)))))
    (local.set $acc (v128.xor (local.get $acc)
      (call $mask16_and_load (i32.add (local.get $base) (i32.const 64)) (i16x8.extract_lane_u 4 (local.get $coeff)))))
    (local.set $acc (v128.xor (local.get $acc)
      (call $mask16_and_load (i32.add (local.get $base) (i32.const 80)) (i16x8.extract_lane_u 5 (local.get $coeff)))))
    (local.set $acc (v128.xor (local.get $acc)
      (call $mask16_and_load (i32.add (local.get $base) (i32.const 96)) (i16x8.extract_lane_u 6 (local.get $coeff)))))
    (local.set $acc (v128.xor (local.get $acc)
      (call $mask16_and_load (i32.add (local.get $base) (i32.const 112)) (i16x8.extract_lane_u 7 (local.get $coeff)))))

    ;; Horizontal SIMD XOR tree reduction: 16 bytes -> 1 byte
    (local.set $acc (v128.xor (local.get $acc)
      (i8x16.shuffle 8 9 10 11 12 13 14 15 0 0 0 0 0 0 0 0 (local.get $acc) (local.get $acc))))
    (local.set $acc (v128.xor (local.get $acc)
      (i8x16.shuffle 4 5 6 7 0 0 0 0 0 0 0 0 0 0 0 0 (local.get $acc) (local.get $acc))))
    (local.set $acc (v128.xor (local.get $acc)
      (i8x16.shuffle 2 3 0 0 0 0 0 0 0 0 0 0 0 0 0 0 (local.get $acc) (local.get $acc))))
    (local.set $acc (v128.xor (local.get $acc)
      (i8x16.shuffle 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 (local.get $acc) (local.get $acc))))

    (i8x16.extract_lane_u 0 (local.get $acc))
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 2: Back-substitution (bottom-up from slot m-1 down to 0)
  ;; --------------------------------------------------------------------------
  (func $ribbon_back_substitute
    (local $i i32)
    (local $coeff v128)
    (local $rhs i32)
    (local $dot i32)

    ;; Bulk-zero solution array + 128-byte zero padding tail
    (memory.fill (global.get $SOLUTION) (i32.const 0) (i32.const 1152))

    (local.set $i (i32.sub (global.get $NUM_SLOTS) (i32.const 1)))
    (loop $back
      (local.set $coeff
        (v128.load (i32.add (global.get $ECHELON_COEFF) (i32.shl (local.get $i) (i32.const 4)))))
      (if (v128.any_true (local.get $coeff))
        (then
          ;; Since solution[i] == 0 currently, dot computes XOR over j=1..127!
          (local.set $dot (call $ribbon_dot (global.get $SOLUTION) (local.get $i) (local.get $coeff)))
          (local.set $rhs (i32.load8_u (i32.add (global.get $ECHELON_RES) (local.get $i))))
          (i32.store8 (i32.add (global.get $SOLUTION) (local.get $i))
                      (i32.xor (local.get $rhs) (local.get $dot)))
        )
      )
      (local.set $i (i32.sub (local.get $i) (i32.const 1)))
      (br_if $back (i32.ge_s (local.get $i) (i32.const 0)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 3: Compact Ribbon Query against solution at $sol_base
  ;; Returns 1 if key matches fingerprint, 0 otherwise
  ;; --------------------------------------------------------------------------
  (func $ribbon_query (param $sol_base i32) (param $key i64) (param $seed i64) (param $fn_idx i32)
                      (result i32)
    (local $start i32)
    (local $coeff v128)
    (local $expected i32)
    (call $hash_key (local.get $key) (local.get $seed) (local.get $fn_idx))
    (local.set $expected)
    (local.set $coeff)
    (local.set $start)
    (i32.eq (call $ribbon_dot (local.get $sol_base) (local.get $start) (local.get $coeff))
            (local.get $expected))
  )

  ;; --------------------------------------------------------------------------
  ;; FNV-1a 64-bit hash mixer
  ;; --------------------------------------------------------------------------
  (func $fnv1a_u64 (param $h i64) (param $v i64) (result i64)
    (local $s i64)
    (local.set $s (i64.const 0))
    (loop $mix
      (local.set $h (i64.mul (i64.xor (local.get $h)
                                      (i64.and (i64.shr_u (local.get $v) (local.get $s)) (i64.const 255)))
                             (i64.const 1099511628211)))
      (local.set $s (i64.add (local.get $s) (i64.const 8)))
      (br_if $mix (i64.lt_u (local.get $s) (i64.const 64)))
    )
    (local.get $h)
  )

  ;; --------------------------------------------------------------------------
  ;; Build, archive, verify (0 FN + FPR probe) one SSTable Ribbon filter block
  ;; Multi-value return: (false_positives: i32, bit_popcnt: i32) or (-1, err)
  ;; --------------------------------------------------------------------------
  (func $build_and_verify_sstable (param $block_id i32) (param $fn_idx i32) (result i32 i32)
    (local $i i32)
    (local $seed i64)
    (local $seed_tries i32)
    (local $ok i32)
    (local $start i32)
    (local $coeff v128)
    (local $res i32)
    (local $key i64)
    (local $archive_ptr i32)
    (local $fp_count i32)
    (local $popcnt i32)
    (local $pv v128)
    (local $lane i32)

    ;; Generate deterministic SSTable keys into $KEYS_BASE
    (local.set $i (i32.const 0))
    (loop $gen_keys
      (local.set $key
        (i64.add
          (i64.shl (i64.extend_i32_u (local.get $block_id)) (i64.const 32))
          (i64.mul (i64.extend_i32_u (i32.add (local.get $i) (i32.const 1)))
                   (i64.const 0x9e3779b97f4a7c15))))
      (i64.store (i32.add (global.get $KEYS_BASE) (i32.shl (local.get $i) (i32.const 3)))
                 (local.get $key))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $gen_keys (i32.lt_u (local.get $i) (global.get $NUM_KEYS)))
    )

    ;; Attempt Ribbon Gaussian elimination with seed-bump retry
    (local.set $seed_tries (i32.const 0))
    (local.set $ok (i32.const 0))
    (block $solved
      (loop $try_seed
        (local.set $seed
          (i64.add (i64.mul (i64.extend_i32_u (i32.add (local.get $block_id) (i32.const 1)))
                            (i64.const 0x243f6a8885a308d3))
                   (i64.extend_i32_u (local.get $seed_tries))))

        ;; Bulk-memory reset of echelon tables
        (memory.fill (global.get $ECHELON_COEFF) (i32.const 0) (i32.const 16384))
        (memory.fill (global.get $ECHELON_RES)   (i32.const 0) (i32.const 1024))

        (local.set $ok (i32.const 1))
        (local.set $i (i32.const 0))
        (block $abort_seed
          (loop $ins_loop
            (local.set $key (i64.load (i32.add (global.get $KEYS_BASE) (i32.shl (local.get $i) (i32.const 3)))))
            (call $hash_key (local.get $key) (local.get $seed) (local.get $fn_idx))
            (local.set $res)
            (local.set $coeff)
            (local.set $start)
            (if (i32.eqz (call $ribbon_insert (local.get $start) (local.get $coeff) (local.get $res)))
              (then
                (local.set $ok (i32.const 0))
                (br $abort_seed)
              )
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br_if $ins_loop (i32.lt_u (local.get $i) (global.get $NUM_KEYS)))
          )
        )

        (br_if $solved (local.get $ok))
        (local.set $seed_tries (i32.add (local.get $seed_tries) (i32.const 1)))
        (br_if $try_seed (i32.lt_u (local.get $seed_tries) (i32.const 32)))
      )
    )

    (if (i32.eqz (local.get $ok))
      (then (return (i32.const -1) (i32.const 1)))
    )

    ;; Back-substitute linear system into compact 1024-byte solution array
    (call $ribbon_back_substitute)

    ;; Archive solved SSTable filter block via bulk-memory copy
    (local.set $archive_ptr (i32.add (global.get $ARCHIVE_BASE) (i32.shl (local.get $block_id) (i32.const 10))))
    (memory.copy (local.get $archive_ptr) (global.get $SOLUTION) (global.get $NUM_SLOTS))

    ;; Strict invariant check: ZERO false negatives across all inserted keys!
    (local.set $i (i32.const 0))
    (loop $pos_check
      (local.set $key (i64.load (i32.add (global.get $KEYS_BASE) (i32.shl (local.get $i) (i32.const 3)))))
      (if (i32.eqz (call $ribbon_query (global.get $SOLUTION) (local.get $key) (local.get $seed) (local.get $fn_idx)))
        (then (return (i32.const -1) (i32.add (i32.const 100) (local.get $i))))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $pos_check (i32.lt_u (local.get $i) (global.get $NUM_KEYS)))
    )

    ;; Probe 2048 disjoint negative keys to measure empirical false-positive rate
    (local.set $fp_count (i32.const 0))
    (local.set $i (i32.const 0))
    (loop $neg_probe
      (local.set $key
        (i64.xor
          (i64.const 0x55aa55aa00000000)
          (i64.add (i64.shl (i64.extend_i32_u (local.get $block_id)) (i64.const 24))
                   (i64.mul (i64.extend_i32_u (i32.add (local.get $i) (i32.const 9001)))
                            (i64.const 0x632be59bd9b4e019)))))
      (local.set $fp_count
        (i32.add (local.get $fp_count)
                 (call $ribbon_query (global.get $SOLUTION) (local.get $key) (local.get $seed) (local.get $fn_idx))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $neg_probe (i32.lt_u (local.get $i) (i32.const 2048)))
    )

    ;; Sanity check: r = 8 -> expected FP ~ 2048 / 256 = 8; reject if >= 36
    (if (i32.ge_u (local.get $fp_count) (i32.const 36))
      (then (return (i32.const -1) (i32.const 999)))
    )

    ;; Compute exact bit population count of the 1024-byte Ribbon filter using SIMD128 i8x16.popcnt
    (local.set $popcnt (i32.const 0))
    (local.set $i (i32.const 0))
    (loop $pop_loop
      (local.set $pv (i8x16.popcnt (v128.load (i32.add (local.get $archive_ptr) (local.get $i)))))
      (local.set $popcnt
        (i32.add (local.get $popcnt)
          (i32.add
            (i32.add (i32.add (i8x16.extract_lane_u 0 (local.get $pv)) (i8x16.extract_lane_u 1 (local.get $pv)))
                     (i32.add (i8x16.extract_lane_u 2 (local.get $pv)) (i8x16.extract_lane_u 3 (local.get $pv))))
            (i32.add (i32.add (i8x16.extract_lane_u 4 (local.get $pv)) (i8x16.extract_lane_u 5 (local.get $pv)))
                     (i32.add (i8x16.extract_lane_u 6 (local.get $pv)) (i8x16.extract_lane_u 7 (local.get $pv)))))))
      (local.set $popcnt
        (i32.add (local.get $popcnt)
          (i32.add
            (i32.add (i32.add (i8x16.extract_lane_u 8 (local.get $pv)) (i8x16.extract_lane_u 9 (local.get $pv)))
                     (i32.add (i8x16.extract_lane_u 10 (local.get $pv)) (i8x16.extract_lane_u 11 (local.get $pv))))
            (i32.add (i32.add (i8x16.extract_lane_u 12 (local.get $pv)) (i8x16.extract_lane_u 13 (local.get $pv)))
                     (i32.add (i8x16.extract_lane_u 14 (local.get $pv)) (i8x16.extract_lane_u 15 (local.get $pv)))))))
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $pop_loop (i32.lt_u (local.get $i) (global.get $NUM_SLOTS)))
    )

    (local.get $fp_count)
    (local.get $popcnt)
  )

  ;; --------------------------------------------------------------------------
  ;; Exported pure idempotent benchmark entrypoint
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $h i64)
    (local $blk i32)
    (local $fn_idx i32)
    (local $fp i32)
    (local $pop i32)
    (local $fpr_bps i32)
    (local $j i32)
    (local $b_signed i32)
    (local $archive_ptr i32)

    ;; Populate funcref dispatch table dynamically (exercises Wasm 2.0 reference-types)
    (table.set $hash_fns (i32.const 0) (ref.func $mix_splitmix64))
    (table.set $hash_fns (i32.const 1) (ref.func $mix_murmur64))
    (if (ref.is_null (table.get $hash_fns (i32.const 0)))
      (then (return (i64.const 0xDEAD0001)))
    )
    (if (ref.is_null (table.get $hash_fns (i32.const 1)))
      (then (return (i64.const 0xDEAD0002)))
    )

    ;; Reset archive region for strict idempotency
    (memory.fill (global.get $ARCHIVE_BASE) (i32.const 0) (i32.const 8192))

    (local.set $h (i64.const 14695981039346656037))
    (local.set $blk (i32.const 0))

    ;; Build & verify 8 SSTable Ribbon filters (6,656 total keys + 16,384 negative probes)
    (loop $sstable_loop
      (local.set $fn_idx (i32.and (local.get $blk) (i32.const 1)))
      (call $build_and_verify_sstable (local.get $blk) (local.get $fn_idx))
      (local.set $pop)
      (local.set $fp)

      (if (i32.lt_s (local.get $fp) (i32.const 0))
        (then (return (i64.or (i64.const 0xDEAD1000) (i64.extend_i32_u (local.get $pop)))))
      )

      ;; Compute FPR in ppm using saturating float-to-int (Wasm 2.0 nontrapping-fptoint)
      (local.set $fpr_bps
        (i32.trunc_sat_f64_u
          (f64.div
            (f64.mul (f64.convert_i32_u (local.get $fp)) (f64.const 100000.0))
            (f64.const 2048.0))))

      ;; Mix block metrics using sign-extension ops (i64.extend32_s, i32.extend8_s)
      (local.set $h (call $fnv1a_u64 (local.get $h) (i64.extend32_s (i64.extend_i32_s (local.get $fp)))))
      (local.set $h (call $fnv1a_u64 (local.get $h) (i64.extend_i32_u (local.get $pop))))
      (local.set $h (call $fnv1a_u64 (local.get $h) (i64.extend_i32_u (local.get $fpr_bps))))

      ;; Digest archived 1024-byte filter solution using sign-extended byte mixing
      (local.set $archive_ptr (i32.add (global.get $ARCHIVE_BASE) (i32.shl (local.get $blk) (i32.const 10))))
      (local.set $j (i32.const 0))
      (loop $hash_sol
        (local.set $b_signed (i32.extend8_s (i32.load8_u (i32.add (local.get $archive_ptr) (local.get $j)))))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.extend_i32_s (local.get $b_signed)))
            (i64.const 1099511628211)))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br_if $hash_sol (i32.lt_u (local.get $j) (global.get $NUM_SLOTS)))
      )

      (local.set $blk (i32.add (local.get $blk) (i32.const 1)))
      (br_if $sstable_loop (i32.lt_u (local.get $blk) (i32.const 8)))
    )

    (local.get $h)
  )
)
