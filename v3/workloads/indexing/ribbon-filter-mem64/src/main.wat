(module
  ;; ==========================================================================
  ;; Multi-Memory + Memory64 128-bit Banded Ribbon Filter (100,000+ keys)
  ;;
  ;; Dillinger & Walzer (ESA 2021) banded Gaussian elimination & back-sub
  ;; spread across 3 distinct Wasm 3.0 memory64 slabs:
  ;;   memory 0 ($coeff_mem, i64): 128-bit matrix band rows (c_lo, c_hi) + rhs
  ;;   memory 1 ($sol_mem,   i64): solved 8-bit Ribbon solution weights + snaps
  ;;   memory 2 ($key_mem,   i64): 100,000 positive keys + 25,000 negative keys
  ;; ==========================================================================

  (memory $coeff_mem i64 36)
  (memory $sol_mem   i64 8)
  (memory $key_mem   i64 20)

  ;; ==========================================================================
  ;; Extended Constant Expressions (Wasm 3.0) for 64-bit slab geometry & seeds
  ;; ==========================================================================
  (global $N_KEYS       i64 (i64.mul (i64.const 1000) (i64.const 100)))
  (global $N_NEG        i64 (i64.mul (i64.const 1000) (i64.const 25)))
  (global $M_SLOTS      i64 (i64.add (i64.mul (i64.const 1000) (i64.const 110)) (i64.const 0)))
  (global $NUM_STARTS   i64 (i64.sub (i64.mul (i64.const 1000) (i64.const 110)) (i64.const 127)))
  (global $COEFF_BYTES  i64 (i64.mul (i64.const 110000) (i64.const 16)))
  (global $RHS_OFF      i64 (i64.add (i64.mul (i64.const 110000) (i64.const 16)) (i64.const 1280)))
  (global $NEG_KEYS_OFF i64 (i64.add (i64.mul (i64.const 100000) (i64.const 8)) (i64.const 2816)))
  (global $SOL_SNAP_OFF i64 (i64.mul (i64.const 1024) (i64.const 128)))
  (global $RHS_DIAG_OFF i64 (i64.mul (i64.const 1024) (i64.const 256)))

  (global $FNV_OFFSET   i64 (i64.add (i64.mul (i64.const 6348085134832494918) (i64.const 2)) (i64.const 1)))
  (global $FNV_PRIME    i64 (i64.add (i64.mul (i64.const 1099511628) (i64.const 1000)) (i64.const 211)))

  ;; ==========================================================================
  ;; SplitMix64 mixing function (deterministic 64-bit bijection)
  ;; ==========================================================================
  (func $splitmix64 (param $x i64) (result i64)
    (local.set $x (i64.add (local.get $x) (i64.const -7046029254386353131))) ;; + 0x9E3779B97F4A7C15
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 30)))
                           (i64.const -4658895280553007687)))               ;; * 0xBF58476D1CE4E5B9
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27)))
                           (i64.const -7723592293110705685)))               ;; * 0x94D049BB133111EB
    (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31)))
  )

  ;; ==========================================================================
  ;; Derive Ribbon row parameters (start, coeff_lo, coeff_hi, fp8) for (key, seed)
  ;; ==========================================================================
  (func $hash_ribbon (param $key i64) (param $seed i64) (result i64 i64 i64 i32)
    (local $h0 i64)
    (local $h1 i64)
    (local $h2 i64)
    (local $start i64)
    (local $c_lo i64)
    (local $c_hi i64)
    (local $fp i32)

    (local.set $h0 (call $splitmix64
      (i64.xor (local.get $key) (i64.mul (local.get $seed) (i64.const -7046029254386353131)))))
    (local.set $h1 (call $splitmix64 (i64.xor (local.get $h0) (i64.const 0x517CC1B727220A95))))
    (local.set $h2 (call $splitmix64 (i64.xor (local.get $h1) (i64.const 0x2545F4914F6CDD1D))))

    (local.set $start (i64.rem_u (i64.shr_u (local.get $h0) (i64.const 16)) (global.get $NUM_STARTS)))
    ;; Force bit 0 = 1 so every initial band starts at `start`
    (local.set $c_lo (i64.or (local.get $h1) (i64.const 1)))
    (local.set $c_hi (local.get $h2))
    (local.set $fp (i32.and (i32.wrap_i64 (local.get $h0)) (i32.const 255)))

    (local.get $start)
    (local.get $c_lo)
    (local.get $c_hi)
    (local.get $fp)
  )

  ;; ==========================================================================
  ;; Populate $key_mem (memory 2) with 100,000 positive keys & 25,000 neg keys
  ;; ==========================================================================
  (func $generate_keys
    (local $i i64)
    (local $k i64)

    ;; 100,000 distinct positive keys
    (local.set $i (i64.const 0))
    (block $pos_done
      (loop $pos_lp
        (br_if $pos_done (i64.ge_u (local.get $i) (global.get $N_KEYS)))
        (local.set $k (call $splitmix64 (i64.add (local.get $i) (i64.const 0x10000001))))
        (i64.store $key_mem (i64.shl (local.get $i) (i64.const 3)) (local.get $k))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $pos_lp)
      )
    )

    ;; 25,000 disjoint negative probe keys
    (local.set $i (i64.const 0))
    (block $neg_done
      (loop $neg_lp
        (br_if $neg_done (i64.ge_u (local.get $i) (global.get $N_NEG)))
        (local.set $k (call $splitmix64 (i64.add (local.get $i) (i64.const 0x77770001))))
        (i64.store $key_mem
          (i64.add (global.get $NEG_KEYS_OFF) (i64.shl (local.get $i) (i64.const 3)))
          (local.get $k))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $neg_lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Insert a single key into the 128-bit banded linear system in $coeff_mem
  ;; Returns 1 on success, 0 on linear dependence conflict (triggers reseed)
  ;; ==========================================================================
  (func $insert_row (param $key i64) (param $seed i64) (result i32)
    (local $start i64)
    (local $c_lo i64)
    (local $c_hi i64)
    (local $fp i32)
    (local $off i64)
    (local $r_lo i64)
    (local $r_hi i64)
    (local $r_fp i32)
    (local $tz i64)
    (local $inv_tz i64)

    (call $hash_ribbon (local.get $key) (local.get $seed))
    (local.set $fp)
    (local.set $c_hi)
    (local.set $c_lo)
    (local.set $start)

    (block $fail
      (loop $elim
        (local.set $off (i64.shl (local.get $start) (i64.const 4)))
        (local.set $r_lo (i64.load $coeff_mem (local.get $off)))
        (local.set $r_hi (i64.load $coeff_mem (i64.add (local.get $off) (i64.const 8))))

        ;; Empty pivot slot -> store row and succeed!
        (if (i64.eqz (i64.or (local.get $r_lo) (local.get $r_hi)))
          (then
            (i64.store $coeff_mem (local.get $off) (local.get $c_lo))
            (i64.store $coeff_mem (i64.add (local.get $off) (i64.const 8)) (local.get $c_hi))
            (i32.store8 $coeff_mem (i64.add (global.get $RHS_OFF) (local.get $start)) (local.get $fp))
            (return (i32.const 1))
          )
        )

        ;; Eliminate leading bit by XORing with existing pivot row
        (local.set $c_lo (i64.xor (local.get $c_lo) (local.get $r_lo)))
        (local.set $c_hi (i64.xor (local.get $c_hi) (local.get $r_hi)))
        (local.set $r_fp (i32.load8_u $coeff_mem (i64.add (global.get $RHS_OFF) (local.get $start))))
        (local.set $fp (i32.xor (local.get $fp) (local.get $r_fp)))

        ;; Check for zero row (redundant if fp == 0, conflict if fp != 0)
        (if (i64.eqz (i64.or (local.get $c_lo) (local.get $c_hi)))
          (then
            (if (i32.eqz (local.get $fp))
              (then (return (i32.const 1)))
              (else (br $fail))
            )
          )
        )

        ;; Normalize 128-bit band right so bit 0 of c_lo is 1 again
        (if (i64.eqz (local.get $c_lo))
          (then
            (local.set $tz (i64.ctz (local.get $c_hi)))
            (local.set $c_lo (i64.shr_u (local.get $c_hi) (local.get $tz)))
            (local.set $c_hi (i64.const 0))
            (local.set $start (i64.add (local.get $start) (i64.add (i64.const 64) (local.get $tz))))
          )
          (else
            (local.set $tz (i64.ctz (local.get $c_lo)))
            (if (i64.ne (local.get $tz) (i64.const 0))
              (then
                (local.set $inv_tz (i64.sub (i64.const 64) (local.get $tz)))
                (local.set $c_lo
                  (i64.or
                    (i64.shr_u (local.get $c_lo) (local.get $tz))
                    (i64.shl (local.get $c_hi) (local.get $inv_tz))))
                (local.set $c_hi (i64.shr_u (local.get $c_hi) (local.get $tz)))
                (local.set $start (i64.add (local.get $start) (local.get $tz)))
              )
            )
          )
        )

        (br $elim)
      )
    )
    (i32.const 0)
  )

  ;; ==========================================================================
  ;; Build the banded system for all 100,000 keys (retries with next seed on conflict)
  ;; Returns winning seed
  ;; ==========================================================================
  (func $build_matrix (result i64)
    (local $seed i64)
    (local $i i64)
    (local $k i64)
    (local $ok i32)

    (local.set $seed (i64.const 1))
    (block $built
      (loop $try_seed
        ;; Zero entire coefficient + rhs slab in $coeff_mem using bulk-memory on i64 addr
        (memory.fill $coeff_mem (i64.const 0) (i32.const 0) (global.get $COEFF_BYTES))
        (memory.fill $coeff_mem (global.get $RHS_OFF) (i32.const 0) (global.get $M_SLOTS))

        (local.set $ok (i32.const 1))
        (local.set $i (i64.const 0))
        (block $ins_done
          (loop $ins_lp
            (br_if $ins_done (i64.ge_u (local.get $i) (global.get $N_KEYS)))
            (local.set $k (i64.load $key_mem (i64.shl (local.get $i) (i64.const 3))))
            (if (i32.eqz (call $insert_row (local.get $k) (local.get $seed)))
              (then
                (local.set $ok (i32.const 0))
                (br $ins_done)
              )
            )
            (local.set $i (i64.add (local.get $i) (i64.const 1)))
            (br $ins_lp)
          )
        )

        (br_if $built (local.get $ok))
        (local.set $seed (i64.add (local.get $seed) (i64.const 1)))
        (br $try_seed)
      )
    )
    (local.get $seed)
  )

  ;; ==========================================================================
  ;; Bit-parallel 128-bit Ribbon Back-Substitution
  ;; Reads upper-triangular 128-bit rows from $coeff_mem (memory 0) and writes
  ;; solved 8-bit weights into $sol_mem (memory 1), keeping all 8 sliding
  ;; 128-bit state windows (16 x i64) in Wasm locals!
  ;; ==========================================================================
  (func $back_substitute
    (local $i i64)
    (local $off i64)
    (local $c_lo i64)
    (local $c_hi i64)
    (local $r i32)
    (local $sol i32)
    (local $b i32)

    ;; 8 bit-planes of 128-bit sliding solution window
    (local $lo0 i64) (local $hi0 i64)
    (local $lo1 i64) (local $hi1 i64)
    (local $lo2 i64) (local $hi2 i64)
    (local $lo3 i64) (local $hi3 i64)
    (local $lo4 i64) (local $hi4 i64)
    (local $lo5 i64) (local $hi5 i64)
    (local $lo6 i64) (local $hi6 i64)
    (local $lo7 i64) (local $hi7 i64)

    (memory.fill $sol_mem (i64.const 0) (i32.const 0) (global.get $M_SLOTS))

    (local.set $i (global.get $M_SLOTS))
    (block $done
      (loop $lp
        (br_if $done (i64.eqz (local.get $i)))
        (local.set $i (i64.sub (local.get $i) (i64.const 1)))

        ;; Shift all 8 128-bit sliding windows left by 1 bit
        (local.set $hi0 (i64.or (i64.shl (local.get $hi0) (i64.const 1)) (i64.shr_u (local.get $lo0) (i64.const 63))))
        (local.set $lo0 (i64.shl (local.get $lo0) (i64.const 1)))
        (local.set $hi1 (i64.or (i64.shl (local.get $hi1) (i64.const 1)) (i64.shr_u (local.get $lo1) (i64.const 63))))
        (local.set $lo1 (i64.shl (local.get $lo1) (i64.const 1)))
        (local.set $hi2 (i64.or (i64.shl (local.get $hi2) (i64.const 1)) (i64.shr_u (local.get $lo2) (i64.const 63))))
        (local.set $lo2 (i64.shl (local.get $lo2) (i64.const 1)))
        (local.set $hi3 (i64.or (i64.shl (local.get $hi3) (i64.const 1)) (i64.shr_u (local.get $lo3) (i64.const 63))))
        (local.set $lo3 (i64.shl (local.get $lo3) (i64.const 1)))
        (local.set $hi4 (i64.or (i64.shl (local.get $hi4) (i64.const 1)) (i64.shr_u (local.get $lo4) (i64.const 63))))
        (local.set $lo4 (i64.shl (local.get $lo4) (i64.const 1)))
        (local.set $hi5 (i64.or (i64.shl (local.get $hi5) (i64.const 1)) (i64.shr_u (local.get $lo5) (i64.const 63))))
        (local.set $lo5 (i64.shl (local.get $lo5) (i64.const 1)))
        (local.set $hi6 (i64.or (i64.shl (local.get $hi6) (i64.const 1)) (i64.shr_u (local.get $lo6) (i64.const 63))))
        (local.set $lo6 (i64.shl (local.get $lo6) (i64.const 1)))
        (local.set $hi7 (i64.or (i64.shl (local.get $hi7) (i64.const 1)) (i64.shr_u (local.get $lo7) (i64.const 63))))
        (local.set $lo7 (i64.shl (local.get $lo7) (i64.const 1)))

        (local.set $off (i64.shl (local.get $i) (i64.const 4)))
        (local.set $c_lo (i64.load $coeff_mem (local.get $off)))
        (local.set $c_hi (i64.load $coeff_mem (i64.add (local.get $off) (i64.const 8))))

        (if (i64.ne (i64.or (local.get $c_lo) (local.get $c_hi)) (i64.const 0))
          (then
            (local.set $r (i32.load8_u $coeff_mem (i64.add (global.get $RHS_OFF) (local.get $i))))
            (local.set $sol (i32.const 0))

            ;; Bit 0
            (local.set $b
              (i32.and
                (i32.xor
                  (local.get $r)
                  (i32.wrap_i64 (i64.add
                    (i64.popcnt (i64.and (local.get $c_lo) (local.get $lo0)))
                    (i64.popcnt (i64.and (local.get $c_hi) (local.get $hi0))))))
                (i32.const 1)))
            (local.set $lo0 (i64.or (local.get $lo0) (i64.extend_i32_u (local.get $b))))
            (local.set $sol (i32.or (local.get $sol) (local.get $b)))

            ;; Bit 1
            (local.set $b
              (i32.and
                (i32.xor
                  (i32.shr_u (local.get $r) (i32.const 1))
                  (i32.wrap_i64 (i64.add
                    (i64.popcnt (i64.and (local.get $c_lo) (local.get $lo1)))
                    (i64.popcnt (i64.and (local.get $c_hi) (local.get $hi1))))))
                (i32.const 1)))
            (local.set $lo1 (i64.or (local.get $lo1) (i64.extend_i32_u (local.get $b))))
            (local.set $sol (i32.or (local.get $sol) (i32.shl (local.get $b) (i32.const 1))))

            ;; Bit 2
            (local.set $b
              (i32.and
                (i32.xor
                  (i32.shr_u (local.get $r) (i32.const 2))
                  (i32.wrap_i64 (i64.add
                    (i64.popcnt (i64.and (local.get $c_lo) (local.get $lo2)))
                    (i64.popcnt (i64.and (local.get $c_hi) (local.get $hi2))))))
                (i32.const 1)))
            (local.set $lo2 (i64.or (local.get $lo2) (i64.extend_i32_u (local.get $b))))
            (local.set $sol (i32.or (local.get $sol) (i32.shl (local.get $b) (i32.const 2))))

            ;; Bit 3
            (local.set $b
              (i32.and
                (i32.xor
                  (i32.shr_u (local.get $r) (i32.const 3))
                  (i32.wrap_i64 (i64.add
                    (i64.popcnt (i64.and (local.get $c_lo) (local.get $lo3)))
                    (i64.popcnt (i64.and (local.get $c_hi) (local.get $hi3))))))
                (i32.const 1)))
            (local.set $lo3 (i64.or (local.get $lo3) (i64.extend_i32_u (local.get $b))))
            (local.set $sol (i32.or (local.get $sol) (i32.shl (local.get $b) (i32.const 3))))

            ;; Bit 4
            (local.set $b
              (i32.and
                (i32.xor
                  (i32.shr_u (local.get $r) (i32.const 4))
                  (i32.wrap_i64 (i64.add
                    (i64.popcnt (i64.and (local.get $c_lo) (local.get $lo4)))
                    (i64.popcnt (i64.and (local.get $c_hi) (local.get $hi4))))))
                (i32.const 1)))
            (local.set $lo4 (i64.or (local.get $lo4) (i64.extend_i32_u (local.get $b))))
            (local.set $sol (i32.or (local.get $sol) (i32.shl (local.get $b) (i32.const 4))))

            ;; Bit 5
            (local.set $b
              (i32.and
                (i32.xor
                  (i32.shr_u (local.get $r) (i32.const 5))
                  (i32.wrap_i64 (i64.add
                    (i64.popcnt (i64.and (local.get $c_lo) (local.get $lo5)))
                    (i64.popcnt (i64.and (local.get $c_hi) (local.get $hi5))))))
                (i32.const 1)))
            (local.set $lo5 (i64.or (local.get $lo5) (i64.extend_i32_u (local.get $b))))
            (local.set $sol (i32.or (local.get $sol) (i32.shl (local.get $b) (i32.const 5))))

            ;; Bit 6
            (local.set $b
              (i32.and
                (i32.xor
                  (i32.shr_u (local.get $r) (i32.const 6))
                  (i32.wrap_i64 (i64.add
                    (i64.popcnt (i64.and (local.get $c_lo) (local.get $lo6)))
                    (i64.popcnt (i64.and (local.get $c_hi) (local.get $hi6))))))
                (i32.const 1)))
            (local.set $lo6 (i64.or (local.get $lo6) (i64.extend_i32_u (local.get $b))))
            (local.set $sol (i32.or (local.get $sol) (i32.shl (local.get $b) (i32.const 6))))

            ;; Bit 7
            (local.set $b
              (i32.and
                (i32.xor
                  (i32.shr_u (local.get $r) (i32.const 7))
                  (i32.wrap_i64 (i64.add
                    (i64.popcnt (i64.and (local.get $c_lo) (local.get $lo7)))
                    (i64.popcnt (i64.and (local.get $c_hi) (local.get $hi7))))))
                (i32.const 1)))
            (local.set $lo7 (i64.or (local.get $lo7) (i64.extend_i32_u (local.get $b))))
            (local.set $sol (i32.or (local.get $sol) (i32.shl (local.get $b) (i32.const 7))))

            (i32.store8 $sol_mem (local.get $i) (local.get $sol))
          )
        )

        (br $lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Query Ribbon filter in $sol_mem at base offset `sol_base`
  ;; Returns (matched: i32, computed_fp: i32)
  ;; ==========================================================================
  (func $query_key (param $key i64) (param $seed i64) (param $sol_base i64) (result i32 i32)
    (local $start i64)
    (local $c_lo i64)
    (local $c_hi i64)
    (local $fp i32)
    (local $acc i32)
    (local $tz i64)
    (local $base i64)

    (call $hash_ribbon (local.get $key) (local.get $seed))
    (local.set $fp)
    (local.set $c_hi)
    (local.set $c_lo)
    (local.set $start)

    (local.set $base (i64.add (local.get $sol_base) (local.get $start)))
    (local.set $acc (i32.const 0))

    ;; Accumulate XOR across set bits of lower 64-bit band
    (block $lo_done
      (loop $lo_lp
        (br_if $lo_done (i64.eqz (local.get $c_lo)))
        (local.set $tz (i64.ctz (local.get $c_lo)))
        (local.set $acc (i32.xor (local.get $acc)
          (i32.load8_u $sol_mem (i64.add (local.get $base) (local.get $tz)))))
        (local.set $c_lo (i64.and (local.get $c_lo) (i64.sub (local.get $c_lo) (i64.const 1))))
        (br $lo_lp)
      )
    )

    ;; Accumulate XOR across set bits of upper 64-bit band
    (local.set $base (i64.add (local.get $base) (i64.const 64)))
    (block $hi_done
      (loop $hi_lp
        (br_if $hi_done (i64.eqz (local.get $c_hi)))
        (local.set $tz (i64.ctz (local.get $c_hi)))
        (local.set $acc (i32.xor (local.get $acc)
          (i32.load8_u $sol_mem (i64.add (local.get $base) (local.get $tz)))))
        (local.set $c_hi (i64.and (local.get $c_hi) (i64.sub (local.get $c_hi) (i64.const 1))))
        (br $hi_lp)
      )
    )

    (i32.eq (local.get $acc) (local.get $fp))
    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, returns u64 checksum)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $seed i64)
    (local $i i64)
    (local $k i64)
    (local $hit i32)
    (local $fp i32)
    (local $tp_count i64)
    (local $fn_count i64)
    (local $fp_count i64)
    (local $hash i64)

    ;; 1. Generate 100,000 positive keys and 25,000 negative keys into $key_mem
    (call $generate_keys)

    ;; 2. Construct 128-bit banded linear system in $coeff_mem (memory 0)
    (local.set $seed (call $build_matrix))

    ;; 3. Solve via 8-plane bit-parallel back-substitution into $sol_mem (memory 1)
    (call $back_substitute)

    ;; 4. Multi-memory & intra-memory bulk copies (snapshot solution & copy RHS diag)
    (memory.copy $sol_mem $sol_mem (global.get $SOL_SNAP_OFF) (i64.const 0) (global.get $M_SLOTS))
    (memory.copy $sol_mem $coeff_mem (global.get $RHS_DIAG_OFF) (global.get $RHS_OFF) (i64.const 8192))

    ;; 5. Verify ALL 100,000 positive keys against the snapshot in $sol_mem (MUST have 0 false negatives!)
    (local.set $hash (global.get $FNV_OFFSET))
    (local.set $tp_count (i64.const 0))
    (local.set $fn_count (i64.const 0))
    (local.set $i (i64.const 0))
    (block $pos_q_done
      (loop $pos_q_lp
        (br_if $pos_q_done (i64.ge_u (local.get $i) (global.get $N_KEYS)))
        (local.set $k (i64.load $key_mem (i64.shl (local.get $i) (i64.const 3))))
        (call $query_key (local.get $k) (local.get $seed) (global.get $SOL_SNAP_OFF))
        (local.set $fp)
        (local.set $hit)
        (if (local.get $hit)
          (then (local.set $tp_count (i64.add (local.get $tp_count) (i64.const 1))))
          (else (local.set $fn_count (i64.add (local.get $fn_count) (i64.const 1))))
        )
        (local.set $hash
          (i64.mul
            (i64.xor (local.get $hash) (i64.extend_i32_u (local.get $fp)))
            (global.get $FNV_PRIME)))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $pos_q_lp)
      )
    )

    ;; Assert zero false negatives (trap if Ribbon invariant violated)
    (if (i64.ne (local.get $fn_count) (i64.const 0))
      (then (unreachable))
    )

    ;; 6. Probe all 25,000 negative keys against primary $sol_mem and measure false positive count
    (local.set $fp_count (i64.const 0))
    (local.set $i (i64.const 0))
    (block $neg_q_done
      (loop $neg_q_lp
        (br_if $neg_q_done (i64.ge_u (local.get $i) (global.get $N_NEG)))
        (local.set $k (i64.load $key_mem
          (i64.add (global.get $NEG_KEYS_OFF) (i64.shl (local.get $i) (i64.const 3)))))
        (call $query_key (local.get $k) (local.get $seed) (i64.const 0))
        (local.set $fp)
        (local.set $hit)
        (if (local.get $hit)
          (then (local.set $fp_count (i64.add (local.get $fp_count) (i64.const 1))))
        )
        (local.set $hash
          (i64.mul
            (i64.xor (local.get $hash) (i64.extend_i32_u (i32.add (local.get $fp) (i32.shl (local.get $hit) (i32.const 8)))))
            (global.get $FNV_PRIME)))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $neg_q_lp)
      )
    )

    ;; 7. Fold copied RHS diagnostic window from $sol_mem + counts + seed into final checksum
    (local.set $i (i64.const 0))
    (block $diag_done
      (loop $diag_lp
        (br_if $diag_done (i64.ge_u (local.get $i) (i64.const 1024)))
        (local.set $hash
          (i64.mul
            (i64.xor (local.get $hash)
              (i64.load $sol_mem (i64.add (global.get $RHS_DIAG_OFF) (i64.shl (local.get $i) (i64.const 3)))))
            (global.get $FNV_PRIME)))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $diag_lp)
      )
    )

    (local.set $hash (i64.mul (i64.xor (local.get $hash) (local.get $tp_count)) (global.get $FNV_PRIME)))
    (local.set $hash (i64.mul (i64.xor (local.get $hash) (local.get $fp_count)) (global.get $FNV_PRIME)))
    (local.set $hash (i64.mul (i64.xor (local.get $hash) (local.get $seed)) (global.get $FNV_PRIME)))
    (local.get $hash)
  )
)
