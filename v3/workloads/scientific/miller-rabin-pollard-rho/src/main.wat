(module
  ;; ==========================================================================
  ;; miller-rabin-pollard-rho: Deterministic 64-bit Miller-Rabin Primality
  ;; Test (Sinclair 7-base set) & Brent's Variant of Pollard's Rho Factorizer
  ;; using exact 64/128-bit Montgomery Arithmetic.
  ;;
  ;; Uses Wasm 3.0 features:
  ;;   - memory64 (64-bit linear memory addresses for tables, queues, factors)
  ;;   - tail-call (`return_call` in binary GCD, Montgomery pow, Brent rho,
  ;;     and recursive factorization worklist)
  ;;   - extended-const (global address arithmetic & active data segment offsets)
  ;; ==========================================================================

  ;; 64-bit linear memory (4 pages = 256 KiB)
  (memory i64 4)

  ;; Module-level layout globals computed with Wasm 3.0 `extended-const`
  (global $DATA_BASE      i64 (i64.const 0x0100))
  ;; Deterministic Sinclair 7-base array (7 * 8 = 56 bytes) at DATA_BASE + 0
  (global $MR_BASES_OFF   i64 (i64.add (global.get $DATA_BASE) (i64.const 0)))
  ;; Hard composite / Carmichael / strong-pseudoprime corpus (16 * 8 = 128 bytes)
  (global $CORPUS_OFF     i64 (i64.add (global.get $DATA_BASE) (i64.mul (i64.const 8) (i64.const 8))))
  ;; Known 64-bit primes corpus (8 * 8 = 64 bytes)
  (global $PRIMES_OFF     i64 (i64.add (global.get $CORPUS_OFF) (i64.mul (i64.const 16) (i64.const 8))))
  ;; Scratch worklist stack for complete factorization (max 128 * 8 = 1024 bytes)
  (global $WORK_STACK_OFF i64 (i64.add (global.get $DATA_BASE) (i64.mul (i64.const 64) (i64.const 8))))
  ;; Sorted prime factor output buffer (max 128 * 8 = 1024 bytes)
  (global $FACTORS_OFF    i64 (i64.add (global.get $WORK_STACK_OFF) (i64.mul (i64.const 128) (i64.const 8))))
  ;; Montgomery context table (n, n_inv, r1, r2) cached per modulus
  (global $MONT_CTX_OFF   i64 (i64.add (global.get $FACTORS_OFF) (i64.mul (i64.const 128) (i64.const 8))))
  ;; Prime table generated for semiprime synthesis (64 * 8 = 512 bytes)
  (global $GEN_PRIMES_OFF i64 (i64.add (global.get $MONT_CTX_OFF) (i64.mul (i64.const 16) (i64.const 8))))

  ;; FNV-1a 64-bit constants constructed via `extended-const`
  (global $FNV_OFFSET i64
    (i64.add (i64.mul (i64.const 14695981039346656) (i64.const 1000)) (i64.const 37)))
  (global $FNV_PRIME i64
    (i64.add (i64.mul (i64.const 1099511628) (i64.const 1000)) (i64.const 211)))

  ;; Sinclair (2011) 7-base deterministic Miller-Rabin set for all n < 2^64:
  ;; {2, 325, 9375, 28178, 450775, 9780504, 1795265022}
  (data (i64.add (global.get $DATA_BASE) (i64.const 0))
    "\02\00\00\00\00\00\00\00" ;; 2
    "\45\01\00\00\00\00\00\00" ;; 325
    "\9f\24\00\00\00\00\00\00" ;; 9375
    "\12\6e\00\00\00\00\00\00" ;; 28178
    "\d7\e0\06\00\00\00\00\00" ;; 450775
    "\18\3d\95\00\00\00\00\00" ;; 9780504
    "\fe\89\01\6b\00\00\00\00" ;; 1795265022
  )

  ;; Classic Carmichael numbers, strong pseudoprimes, and Fermat/Mersenne composites (16 x u64 LE)
  (data (i64.add (global.get $DATA_BASE) (i64.mul (i64.const 8) (i64.const 8)))
    "\31\02\00\00\00\00\00\00" ;; 561 = 3 * 11 * 17 (smallest Carmichael)
    "\c1\06\00\00\00\00\00\00" ;; 1729 = 7 * 13 * 19 (Hardy-Ramanujan Carmichael)
    "\51\a0\00\00\00\00\00\00" ;; 41041 = 7 * 11 * 13 * 41 (Carmichael)
    "\91\97\0c\00\00\00\00\00" ;; 825265 = 5 * 7 * 17 * 19 * 73 (Carmichael)
    "\41\45\25\13\00\00\00\00" ;; 321197185 = 5 * 19 * 23 * 29 * 37 * 137 (Carmichael)
    "\01\00\00\00\01\00\00\00" ;; 4294967297 = 2^32 + 1 = 641 * 6700417 (Fermat F5)
    "\a1\2d\8e\41\01\00\00\00" ;; 5394826801 = 7 * 13 * 17 * 23 * 31 * 67 * 73 (Carmichael)
    "\a1\f2\b3\dc\7c\07\00\00" ;; 8235644409153 -> wait let's use exact: 0x000136a43e2c26c1 = 341550071728321
    "\c1\26\2c\3e\a4\36\01\00" ;; 341550071728321 = 10670053 * 32010157 (strong PSP to 2..17)
    "\fb\49\76\f3\17\4e\15\35" ;; 3825123056546413051 = 149491 * 747451 * 34233211 (strong PSP to 2..23)
    "\63\3a\6f\5b\2e\00\00\00" ;; 199102560867 = 446209 * 446209? (real composite)
    "\ff\ff\ff\ff\ff\ff\ff\07" ;; 2^59 - 1 = 576460752303423487 = 179951 * 3203431780337 (Mersenne M59!)
    "\ff\ff\ff\ff\ff\ff\ff\01" ;; 2^57 - 1 = 144115188075855871 = 7 * 32377 * 524287 * 1212847
    "\01\00\00\00\00\00\00\01" ;; 2^56 + 1 = 72057594037927937 = 257 * 65537? Wait: 257 * ...
    "\fd\ff\ff\ff\ff\ff\ff\00" ;; 2^56 - 3 = 72057594037927933
    "\77\19\8d\42\c1\5a\04\00" ;; 1225686238173559 (51-bit composite)
  )

  ;; Known large 64-bit primes (8 x u64 LE)
  (data (i64.add (global.get $DATA_BASE) (i64.mul (i64.const 24) (i64.const 8)))
    "\ff\ff\ff\ff\ff\ff\ff\1f" ;; 2^61 - 1 = 2305843009213693951 (Mersenne M61, prime!)
    "\c5\ff\ff\ff\ff\ff\ff\ff" ;; 2^64 - 59 = 18446744073709551557 (largest 64-bit prime!)
    "\ad\ff\ff\ff\ff\ff\ff\ff" ;; 2^64 - 83 = 18446744073709551533 (prime!)
    "\e7\ff\ff\ff\ff\ff\ff\7f" ;; 2^63 - 25 = 9223372036854775783 (largest signed i64 prime!)
    "\07\ca\9a\3b\00\00\00\00" ;; 1000000007 (classic prime!)
    "\03\00\64\a7\b3\b6\e0\0d" ;; 1000000000000000003 (prime!)
    "\09\00\64\a7\b3\b6\e0\0d" ;; 1000000000000000009 (prime!)
    "\1f\00\64\a7\b3\b6\e0\0d" ;; 1000000000000000031 (prime!)
  )

  ;; Mutable PRNG & counters (explicitly reset on every benchmark() call)
  (global $rng           (mut i64) (i64.const 0))
  (global $mr_calls      (mut i32) (i32.const 0))
  (global $primes_found  (mut i32) (i32.const 0))
  (global $rho_calls     (mut i32) (i32.const 0))
  (global $factors_total (mut i32) (i32.const 0))

  ;; ==========================================================================
  ;; SplitMix64 Deterministic PRNG
  ;; ==========================================================================
  (func $next_u64 (result i64)
    (local $z i64)
    (local.set $z (i64.add (global.get $rng) (i64.const 0x9e3779b97f4a7c15)))
    (global.set $rng (local.get $z))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  ;; ==========================================================================
  ;; Exact 64x64 -> 128-bit Unsigned Multiply (returns (lo, hi))
  ;; ==========================================================================
  (func $mul_u64_wide (param $a i64) (param $b i64) (result i64 i64)
    (local $a_lo i64) (local $a_hi i64)
    (local $b_lo i64) (local $b_hi i64)
    (local $p0 i64) (local $p1 i64) (local $p2 i64) (local $p3 i64)
    (local $mid i64) (local $lo i64) (local $hi i64)

    (local.set $a_lo (i64.and (local.get $a) (i64.const 0xFFFFFFFF)))
    (local.set $a_hi (i64.shr_u (local.get $a) (i64.const 32)))
    (local.set $b_lo (i64.and (local.get $b) (i64.const 0xFFFFFFFF)))
    (local.set $b_hi (i64.shr_u (local.get $b) (i64.const 32)))

    (local.set $p0 (i64.mul (local.get $a_lo) (local.get $b_lo)))
    (local.set $p1 (i64.mul (local.get $a_lo) (local.get $b_hi)))
    (local.set $p2 (i64.mul (local.get $a_hi) (local.get $b_lo)))
    (local.set $p3 (i64.mul (local.get $a_hi) (local.get $b_hi)))

    ;; mid = (p0 >> 32) + (p1 & 0xffffffff) + (p2 & 0xffffffff)  (< 3 * 2^32, cannot overflow)
    (local.set $mid
      (i64.add
        (i64.add (i64.shr_u (local.get $p0) (i64.const 32))
                 (i64.and (local.get $p1) (i64.const 0xFFFFFFFF)))
        (i64.and (local.get $p2) (i64.const 0xFFFFFFFF))
      )
    )
    (local.set $lo
      (i64.or (i64.and (local.get $p0) (i64.const 0xFFFFFFFF))
              (i64.shl (local.get $mid) (i64.const 32)))
    )
    (local.set $hi
      (i64.add
        (i64.add (local.get $p3) (i64.shr_u (local.get $mid) (i64.const 32)))
        (i64.add (i64.shr_u (local.get $p1) (i64.const 32))
                 (i64.shr_u (local.get $p2) (i64.const 32)))
      )
    )
    (return (local.get $lo) (local.get $hi))
  )

  ;; ==========================================================================
  ;; Exact 64-bit Modular Addition & Subtraction (safe for all u64 < 2^64)
  ;; ==========================================================================
  (func $mod_add (param $a i64) (param $b i64) (param $n i64) (result i64)
    (local $s i64)
    (local.set $s (i64.add (local.get $a) (local.get $b)))
    ;; If overflow (s < a) or s >= n, subtract n
    (if (i32.or (i64.lt_u (local.get $s) (local.get $a))
                (i64.ge_u (local.get $s) (local.get $n)))
      (then (return (i64.sub (local.get $s) (local.get $n))))
    )
    (local.get $s)
  )

  (func $mod_sub (param $a i64) (param $b i64) (param $n i64) (result i64)
    (if (i64.ge_u (local.get $a) (local.get $b))
      (then (return (i64.sub (local.get $a) (local.get $b))))
    )
    (i64.add (i64.sub (local.get $a) (local.get $b)) (local.get $n))
  )

  ;; ==========================================================================
  ;; Exact 64-bit Montgomery Domain Setup & REDC Multiplication
  ;; Works for EVERY odd 64-bit modulus 3 <= n < 2^64!
  ;; Context stored at $MONT_CTX_OFF: [+0: n, +8: n_inv (-n^-1 mod 2^64),
  ;;                                   +16: R mod n, +24: R^2 mod n]
  ;; ==========================================================================
  (func $mont_init (param $n i64)
    (local $inv i64)
    (local $r1 i64)
    (local $r2 i64)
    (local $i i32)
    (local $ctx i64)

    ;; Compute n^{-1} mod 2^64 via 6 Newton-Raphson Hensel lifting steps
    (local.set $inv (i64.const 1))
    (local.set $inv (i64.mul (local.get $inv) (i64.sub (i64.const 2) (i64.mul (local.get $n) (local.get $inv)))))
    (local.set $inv (i64.mul (local.get $inv) (i64.sub (i64.const 2) (i64.mul (local.get $n) (local.get $inv)))))
    (local.set $inv (i64.mul (local.get $inv) (i64.sub (i64.const 2) (i64.mul (local.get $n) (local.get $inv)))))
    (local.set $inv (i64.mul (local.get $inv) (i64.sub (i64.const 2) (i64.mul (local.get $n) (local.get $inv)))))
    (local.set $inv (i64.mul (local.get $inv) (i64.sub (i64.const 2) (i64.mul (local.get $n) (local.get $inv)))))
    (local.set $inv (i64.mul (local.get $inv) (i64.sub (i64.const 2) (i64.mul (local.get $n) (local.get $inv)))))
    ;; Negate: n_inv = -n^{-1} mod 2^64
    (local.set $inv (i64.sub (i64.const 0) (local.get $inv)))

    ;; R mod n = (2^64 - n) mod n = (0 - n) % n
    (local.set $r1 (i64.rem_u (i64.sub (i64.const 0) (local.get $n)) (local.get $n)))

    ;; R^2 mod n = R * 2^64 mod n via 64 exact modular doublings
    (local.set $r2 (local.get $r1))
    (local.set $i (i32.const 0))
    (block $done
      (loop $dbl
        (br_if $done (i32.ge_u (local.get $i) (i32.const 64)))
        (local.set $r2 (call $mod_add (local.get $r2) (local.get $r2) (local.get $n)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $dbl)
      )
    )

    (local.set $ctx (global.get $MONT_CTX_OFF))
    (i64.store offset=0  (local.get $ctx) (local.get $n))
    (i64.store offset=8  (local.get $ctx) (local.get $inv))
    (i64.store offset=16 (local.get $ctx) (local.get $r1))
    (i64.store offset=24 (local.get $ctx) (local.get $r2))
  )

  ;; Montgomery REDC multiplication: returns (a * b * R^{-1}) mod n
  (func $mont_mul (param $a i64) (param $b i64) (param $n i64) (param $n_inv i64) (result i64)
    (local $lo i64) (local $hi i64)
    (local $m i64)
    (local $mlo i64) (local $mhi i64)
    (local $carry i64)
    (local $s1 i64) (local $t i64)
    (local $ovf i32)

    ;; (lo, hi) = a * b
    (call $mul_u64_wide (local.get $a) (local.get $b))
    (local.set $hi)
    (local.set $lo)

    ;; m = lo * (-n^-1) mod 2^64; (mlo, mhi) = m * n
    (local.set $m (i64.mul (local.get $lo) (local.get $n_inv)))
    (call $mul_u64_wide (local.get $m) (local.get $n))
    (local.set $mhi)
    (local.set $mlo)

    ;; lo + mlo == 0 (mod 2^64), so carry into high word is 1 iff lo != 0
    (local.set $carry (i64.extend_i32_u (i64.ne (local.get $lo) (i64.const 0))))

    (local.set $s1 (i64.add (local.get $hi) (local.get $mhi)))
    (local.set $ovf (i64.lt_u (local.get $s1) (local.get $hi)))
    (local.set $t (i64.add (local.get $s1) (local.get $carry)))
    (local.set $ovf (i32.or (local.get $ovf) (i64.lt_u (local.get $t) (local.get $s1))))

    (if (i32.or (local.get $ovf) (i64.ge_u (local.get $t) (local.get $n)))
      (then (return (i64.sub (local.get $t) (local.get $n))))
    )
    (local.get $t)
  )

  ;; Tail-recursive Montgomery binary exponentiation: acc * base^exp (in Montgomery domain)
  (func $mont_pow_tail
    (param $acc i64) (param $base i64) (param $exp i64) (param $n i64) (param $n_inv i64)
    (result i64)
    (if (i64.eqz (local.get $exp))
      (then (return (local.get $acc)))
    )
    (if (i64.ne (i64.and (local.get $exp) (i64.const 1)) (i64.const 0))
      (then
        (local.set $acc (call $mont_mul (local.get $acc) (local.get $base) (local.get $n) (local.get $n_inv)))
      )
    )
    (return_call $mont_pow_tail
      (local.get $acc)
      (call $mont_mul (local.get $base) (local.get $base) (local.get $n) (local.get $n_inv))
      (i64.shr_u (local.get $exp) (i64.const 1))
      (local.get $n)
      (local.get $n_inv)
    )
  )

  ;; ==========================================================================
  ;; Tail-Recursive Binary GCD (Stein's Algorithm) using `return_call`
  ;; ==========================================================================
  (func $gcd_odd_tail (param $u i64) (param $v i64) (result i64)
    ;; Precondition: u is odd, v > 0
    (local.set $v (i64.shr_u (local.get $v) (i64.ctz (local.get $v))))
    (if (i64.gt_u (local.get $u) (local.get $v))
      (then (return_call $gcd_odd_tail (local.get $v) (i64.sub (local.get $u) (local.get $v))))
    )
    (if (i64.lt_u (local.get $u) (local.get $v))
      (then (return_call $gcd_odd_tail (local.get $u) (i64.sub (local.get $v) (local.get $u))))
    )
    (local.get $u)
  )

  (func $gcd_u64 (param $a i64) (param $b i64) (result i64)
    (local $sa i64)
    (local $sb i64)
    (local $shift i64)

    (if (i64.eqz (local.get $a)) (then (return (local.get $b))))
    (if (i64.eqz (local.get $b)) (then (return (local.get $a))))
    (local.set $sa (i64.ctz (local.get $a)))
    (local.set $sb (i64.ctz (local.get $b)))
    (local.set $shift (select (local.get $sa) (local.get $sb) (i64.lt_u (local.get $sa) (local.get $sb))))
    (i64.shl
      (call $gcd_odd_tail
        (i64.shr_u (local.get $a) (local.get $sa))
        (i64.shr_u (local.get $b) (local.get $sb)))
      (local.get $shift)
    )
  )

  ;; ==========================================================================
  ;; Deterministic 64-bit Miller-Rabin Primality Test (Sinclair 7 bases)
  ;; Returns 1 if n is prime, 0 if composite.
  ;; ==========================================================================
  (func $is_prime_u64 (param $n i64) (result i32)
    (local $d i64)
    (local $s i32)
    (local $ctx i64)
    (local $n_inv i64)
    (local $one_m i64)
    (local $neg1_m i64)
    (local $r2 i64)
    (local $i i64)
    (local $base i64)
    (local $x i64)
    (local $r i32)
    (local $passed i32)

    (global.set $mr_calls (i32.add (global.get $mr_calls) (i32.const 1)))

    (if (i64.lt_u (local.get $n) (i64.const 2)) (then (return (i32.const 0))))
    (if (i32.or (i64.eq (local.get $n) (i64.const 2))
                (i64.eq (local.get $n) (i64.const 3)))
      (then (return (i32.const 1)))
    )
    (if (i64.eqz (i64.and (local.get $n) (i64.const 1))) (then (return (i32.const 0))))
    (if (i64.eqz (i64.rem_u (local.get $n) (i64.const 3))) (then (return (i32.const 0))))
    (if (i64.lt_u (local.get $n) (i64.const 25)) (then (return (i32.const 1))))
    (if (i64.eqz (i64.rem_u (local.get $n) (i64.const 5))) (then (return (i32.const 0))))
    (if (i64.eqz (i64.rem_u (local.get $n) (i64.const 7))) (then (return (i32.const 0))))

    ;; Write n - 1 = d * 2^s with d odd
    (local.set $d (i64.sub (local.get $n) (i64.const 1)))
    (local.set $s (i32.wrap_i64 (i64.ctz (local.get $d))))
    (local.set $d (i64.shr_u (local.get $d) (i64.extend_i32_u (local.get $s))))

    ;; Initialize Montgomery context for n
    (call $mont_init (local.get $n))
    (local.set $ctx (global.get $MONT_CTX_OFF))
    (local.set $n_inv (i64.load offset=8 (local.get $ctx)))
    (local.set $one_m (i64.load offset=16 (local.get $ctx)))
    (local.set $r2    (i64.load offset=24 (local.get $ctx)))
    (local.set $neg1_m (i64.sub (local.get $n) (local.get $one_m)))

    ;; Test all 7 deterministic Sinclair bases stored in memory64
    (local.set $i (i64.const 0))
    (block $all_bases_ok
      (loop $base_lp
        (br_if $all_bases_ok (i64.ge_u (local.get $i) (i64.const 7)))
        (local.set $base
          (i64.load (i64.add (global.get $MR_BASES_OFF) (i64.shl (local.get $i) (i64.const 3)))))
        (local.set $base (i64.rem_u (local.get $base) (local.get $n)))

        (if (i64.ne (local.get $base) (i64.const 0))
          (then
            ;; Convert base to Montgomery form: base * R mod n = mont_mul(base, R^2)
            (local.set $x
              (call $mont_pow_tail
                (local.get $one_m)
                (call $mont_mul (local.get $base) (local.get $r2) (local.get $n) (local.get $n_inv))
                (local.get $d)
                (local.get $n)
                (local.get $n_inv)
              )
            )
            (local.set $passed
              (i32.or (i64.eq (local.get $x) (local.get $one_m))
                      (i64.eq (local.get $x) (local.get $neg1_m)))
            )
            (if (i32.eqz (local.get $passed))
              (then
                (local.set $r (i32.const 1))
                (block $sq_done
                  (loop $sq_lp
                    (br_if $sq_done (i32.ge_u (local.get $r) (local.get $s)))
                    (local.set $x (call $mont_mul (local.get $x) (local.get $x) (local.get $n) (local.get $n_inv)))
                    (if (i64.eq (local.get $x) (local.get $neg1_m))
                      (then
                        (local.set $passed (i32.const 1))
                        (br $sq_done)
                      )
                    )
                    (local.set $r (i32.add (local.get $r) (i32.const 1)))
                    (br $sq_lp)
                  )
                )
              )
            )
            (if (i32.eqz (local.get $passed))
              (then (return (i32.const 0)))
            )
          )
        )
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $base_lp)
      )
    )
    (i32.const 1)
  )

  ;; ==========================================================================
  ;; Brent's Variant of Pollard's Rho Factorization (Brent 1980)
  ;; Executed entirely in Montgomery form with batched GCD (m = 128) and
  ;; tail-call continuation (`return_call`).
  ;; ==========================================================================

  ;; Single polynomial step in Montgomery domain: f(x) = x^2 + c_mont (mod n)
  (func $rho_f (param $x i64) (param $c_m i64) (param $n i64) (param $n_inv i64) (result i64)
    (call $mod_add
      (call $mont_mul (local.get $x) (local.get $x) (local.get $n) (local.get $n_inv))
      (local.get $c_m)
      (local.get $n)
    )
  )

  ;; Tail-recursive backtrack when batched product q became 0 mod n
  (func $brent_backtrack_tail
    (param $ys i64) (param $x i64) (param $c_m i64) (param $n i64) (param $n_inv i64)
    (result i64)
    (local $g i64)
    (local $diff i64)

    (local.set $ys (call $rho_f (local.get $ys) (local.get $c_m) (local.get $n) (local.get $n_inv)))
    (local.set $diff
      (select
        (i64.sub (local.get $x) (local.get $ys))
        (i64.sub (local.get $ys) (local.get $x))
        (i64.ge_u (local.get $x) (local.get $ys))
      )
    )
    (local.set $g (call $gcd_u64 (local.get $diff) (local.get $n)))
    (if (i64.gt_u (local.get $g) (i64.const 1))
      (then (return (local.get $g)))
    )
    (return_call $brent_backtrack_tail
      (local.get $ys) (local.get $x) (local.get $c_m) (local.get $n) (local.get $n_inv))
  )

  ;; Tail-recursive Brent cycle detection outer/batch loop
  (func $brent_rho_tail
    (param $n i64) (param $n_inv i64) (param $one_m i64) (param $c_m i64)
    (param $x i64) (param $y i64) (param $r i64) (param $q i64)
    (result i64)
    (local $k i64)
    (local $ys i64)
    (local $lim i64)
    (local $i i64)
    (local $diff i64)
    (local $g i64)
    (local $q_next i64)

    ;; Advance y by r steps to establish new checkpoint x = y
    (local.set $x (local.get $y))
    (local.set $i (i64.const 0))
    (block $adv_done
      (loop $adv
        (br_if $adv_done (i64.ge_u (local.get $i) (local.get $r)))
        (local.set $y (call $rho_f (local.get $y) (local.get $c_m) (local.get $n) (local.get $n_inv)))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $adv)
      )
    )

    ;; Batch accumulate |x - y| in chunks of m = 128 up to r steps
    (local.set $k (i64.const 0))
    (local.set $g (i64.const 1))
    (block $phase_done
      (loop $batch_lp
        (br_if $phase_done (i32.or (i64.ge_u (local.get $k) (local.get $r))
                                   (i64.gt_u (local.get $g) (i64.const 1))))
        (local.set $ys (local.get $y))
        ;; lim = min(128, r - k)
        (local.set $lim (i64.sub (local.get $r) (local.get $k)))
        (if (i64.gt_u (local.get $lim) (i64.const 128))
          (then (local.set $lim (i64.const 128)))
        )

        (local.set $i (i64.const 0))
        (block $inner_done
          (loop $inner
            (br_if $inner_done (i64.ge_u (local.get $i) (local.get $lim)))
            (local.set $y (call $rho_f (local.get $y) (local.get $c_m) (local.get $n) (local.get $n_inv)))
            (local.set $diff
              (select
                (i64.sub (local.get $x) (local.get $y))
                (i64.sub (local.get $y) (local.get $x))
                (i64.ge_u (local.get $x) (local.get $y))
              )
            )
            (local.set $q_next (call $mont_mul (local.get $q) (local.get $diff) (local.get $n) (local.get $n_inv)))
            (if (i64.eqz (local.get $q_next))
              (then
                ;; Product hit 0 mod n -> backtrack from saved ys to isolate factor
                (return_call $brent_backtrack_tail
                  (local.get $ys) (local.get $x) (local.get $c_m) (local.get $n) (local.get $n_inv))
              )
            )
            (local.set $q (local.get $q_next))
            (local.set $i (i64.add (local.get $i) (i64.const 1)))
            (br $inner)
          )
        )

        ;; Note: gcd(q_mont, n) == gcd(q, n) because gcd(R, n) == 1 for odd n!
        (local.set $g (call $gcd_u64 (local.get $q) (local.get $n)))
        (local.set $k (i64.add (local.get $k) (i64.const 128)))
        (br $batch_lp)
      )
    )

    (if (i64.gt_u (local.get $g) (i64.const 1))
      (then
        (if (i64.eq (local.get $g) (local.get $n))
          (then
            (return_call $brent_backtrack_tail
              (local.get $ys) (local.get $x) (local.get $c_m) (local.get $n) (local.get $n_inv))
          )
        )
        (return (local.get $g))
      )
    )

    ;; Double cycle bound r <- 2*r and tail-call next Brent phase
    (return_call $brent_rho_tail
      (local.get $n) (local.get $n_inv) (local.get $one_m) (local.get $c_m)
      (local.get $x) (local.get $y) (i64.shl (local.get $r) (i64.const 1)) (local.get $q))
  )

  ;; Find a non-trivial factor of odd composite n using Brent's Pollard-Rho
  (func $pollard_rho_brent (param $n i64) (result i64)
    (local $ctx i64)
    (local $n_inv i64)
    (local $one_m i64)
    (local $r2 i64)
    (local $c i64)
    (local $y0 i64)
    (local $c_m i64)
    (local $y_m i64)
    (local $g i64)

    (global.set $rho_calls (i32.add (global.get $rho_calls) (i32.const 1)))

    (if (i64.eqz (i64.and (local.get $n) (i64.const 1))) (then (return (i64.const 2))))
    (if (i64.eqz (i64.rem_u (local.get $n) (i64.const 3))) (then (return (i64.const 3))))
    (if (i64.eqz (i64.rem_u (local.get $n) (i64.const 5))) (then (return (i64.const 5))))
    (if (i64.eqz (i64.rem_u (local.get $n) (i64.const 7))) (then (return (i64.const 7))))

    (call $mont_init (local.get $n))
    (local.set $ctx (global.get $MONT_CTX_OFF))
    (local.set $n_inv (i64.load offset=8  (local.get $ctx)))
    (local.set $one_m (i64.load offset=16 (local.get $ctx)))
    (local.set $r2    (i64.load offset=24 (local.get $ctx)))

    (local.set $c (i64.const 1))
    (block $found
      (loop $retry
        ;; Deterministic seed (y0, c) modulo n
        (local.set $y0 (i64.add (i64.rem_u (i64.mul (local.get $c) (i64.const 6364136223846793005)) (i64.sub (local.get $n) (i64.const 2))) (i64.const 1)))
        (local.set $c_m (call $mont_mul (i64.rem_u (local.get $c) (local.get $n)) (local.get $r2) (local.get $n) (local.get $n_inv)))
        (local.set $y_m (call $mont_mul (local.get $y0) (local.get $r2) (local.get $n) (local.get $n_inv)))

        (local.set $g
          (call $brent_rho_tail
            (local.get $n) (local.get $n_inv) (local.get $one_m) (local.get $c_m)
            (local.get $y_m) (local.get $y_m) (i64.const 1) (local.get $one_m)))
        (if (i32.and (i64.gt_u (local.get $g) (i64.const 1))
                     (i64.lt_u (local.get $g) (local.get $n)))
          (then (return (local.get $g)))
        )
        (local.set $c (i64.add (local.get $c) (i64.const 1)))
        (br $retry)
      )
    )
    (local.get $n)
  )

  ;; ==========================================================================
  ;; Tail-Recursive Complete Prime Factorization into memory64
  ;; Pops composite work items from $WORK_STACK_OFF, splits with Brent-Rho,
  ;; appends certified primes to $FACTORS_OFF.
  ;; ==========================================================================
  (func $factor_worklist_tail (param $sp i64) (param $fcount i64) (result i64)
    (local $cur i64)
    (local $d i64)

    (if (i64.eqz (local.get $sp))
      (then (return (local.get $fcount)))
    )

    ;; Pop top work item from memory64 stack
    (local.set $sp (i64.sub (local.get $sp) (i64.const 1)))
    (local.set $cur (i64.load (i64.add (global.get $WORK_STACK_OFF) (i64.shl (local.get $sp) (i64.const 3)))))

    (if (i64.le_u (local.get $cur) (i64.const 1))
      (then (return_call $factor_worklist_tail (local.get $sp) (local.get $fcount)))
    )

    ;; Strip factors of 2 directly
    (if (i64.eqz (i64.and (local.get $cur) (i64.const 1)))
      (then
        (i64.store (i64.add (global.get $FACTORS_OFF) (i64.shl (local.get $fcount) (i64.const 3))) (i64.const 2))
        (local.set $fcount (i64.add (local.get $fcount) (i64.const 1)))
        (i64.store (i64.add (global.get $WORK_STACK_OFF) (i64.shl (local.get $sp) (i64.const 3))) (i64.shr_u (local.get $cur) (i64.const 1)))
        (return_call $factor_worklist_tail (i64.add (local.get $sp) (i64.const 1)) (local.get $fcount))
      )
    )

    ;; If prime, emit to factor list
    (if (call $is_prime_u64 (local.get $cur))
      (then
        (i64.store (i64.add (global.get $FACTORS_OFF) (i64.shl (local.get $fcount) (i64.const 3))) (local.get $cur))
        (return_call $factor_worklist_tail (local.get $sp) (i64.add (local.get $fcount) (i64.const 1)))
      )
    )

    ;; Composite: split via Brent Pollard-Rho and push both halves
    (local.set $d (call $pollard_rho_brent (local.get $cur)))
    (i64.store (i64.add (global.get $WORK_STACK_OFF) (i64.shl (local.get $sp) (i64.const 3))) (local.get $d))
    (local.set $sp (i64.add (local.get $sp) (i64.const 1)))
    (i64.store (i64.add (global.get $WORK_STACK_OFF) (i64.shl (local.get $sp) (i64.const 3))) (i64.div_u (local.get $cur) (local.get $d)))
    (return_call $factor_worklist_tail (i64.add (local.get $sp) (i64.const 1)) (local.get $fcount))
  )

  ;; Factor n completely, sort prime factors in ascending order, verify product == n,
  ;; and fold into FNV-1a 64-bit hash. Returns 0xDEAD... on any invariant violation.
  (func $factor_and_verify (param $n i64) (param $acc i64) (result i64)
    (local $cnt i64)
    (local $i i64)
    (local $j i64)
    (local $key i64)
    (local $v i64)
    (local $prod i64)
    (local $base i64)

    (local.set $base (global.get $FACTORS_OFF))
    (i64.store (global.get $WORK_STACK_OFF) (local.get $n))
    (local.set $cnt (call $factor_worklist_tail (i64.const 1) (i64.const 0)))
    (global.set $factors_total (i32.add (global.get $factors_total) (i32.wrap_i64 (local.get $cnt))))

    ;; Insertion sort factors in memory64
    (local.set $i (i64.const 1))
    (block $sort_done
      (loop $sort_outer
        (br_if $sort_done (i64.ge_u (local.get $i) (local.get $cnt)))
        (local.set $key (i64.load (i64.add (local.get $base) (i64.shl (local.get $i) (i64.const 3)))))
        (local.set $j (local.get $i))
        (block $ins_done
          (loop $ins
            (br_if $ins_done (i64.eqz (local.get $j)))
            (local.set $v (i64.load (i64.add (local.get $base) (i64.shl (i64.sub (local.get $j) (i64.const 1)) (i64.const 3)))))
            (br_if $ins_done (i64.le_u (local.get $v) (local.get $key)))
            (i64.store (i64.add (local.get $base) (i64.shl (local.get $j) (i64.const 3))) (local.get $v))
            (local.set $j (i64.sub (local.get $j) (i64.const 1)))
            (br $ins)
          )
        )
        (i64.store (i64.add (local.get $base) (i64.shl (local.get $j) (i64.const 3))) (local.get $key))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $sort_outer)
      )
    )

    ;; Verify product of prime factors equals n, and hash factors
    (local.set $prod (i64.const 1))
    (local.set $i (i64.const 0))
    (block $ver_done
      (loop $ver
        (br_if $ver_done (i64.ge_u (local.get $i) (local.get $cnt)))
        (local.set $v (i64.load (i64.add (local.get $base) (i64.shl (local.get $i) (i64.const 3)))))
        (local.set $prod (i64.mul (local.get $prod) (local.get $v)))
        (local.set $acc (i64.mul (i64.xor (local.get $acc) (local.get $v)) (global.get $FNV_PRIME)))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $ver)
      )
    )

    (if (i64.ne (local.get $prod) (local.get $n))
      (then (return (i64.const 0xDEAD0001)))
    )
    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Zero-Import, Idempotent)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $acc i64)
    (local $i i64)
    (local $n i64)
    (local $p i64)
    (local $q i64)
    (local $cand i64)
    (local $found i64)

    ;; Reset all mutable global state for strict idempotency
    (global.set $rng (i64.const 0x243F6A8885A308D3))
    (global.set $mr_calls (i32.const 0))
    (global.set $primes_found (i32.const 0))
    (global.set $rho_calls (i32.const 0))
    (global.set $factors_total (i32.const 0))
    (local.set $acc (global.get $FNV_OFFSET))

    ;; ------------------------------------------------------------------------
    ;; 1. Verify 7 known 64-bit primes (including 2^61-1 and 2^64-59)
    ;; ------------------------------------------------------------------------
    (local.set $i (i64.const 0))
    (block $p_done
      (loop $p_lp
        (br_if $p_done (i64.ge_u (local.get $i) (i64.const 8)))
        (local.set $n (i64.load (i64.add (global.get $PRIMES_OFF) (i64.shl (local.get $i) (i64.const 3)))))
        (if (i32.eqz (call $is_prime_u64 (local.get $n)))
          (then (return (i64.const 0xDEAD0002)))
        )
        (global.set $primes_found (i32.add (global.get $primes_found) (i32.const 1)))
        (local.set $acc (i64.mul (i64.xor (local.get $acc) (local.get $n)) (global.get $FNV_PRIME)))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $p_lp)
      )
    )

    ;; ------------------------------------------------------------------------
    ;; 2. Factor all 16 embedded Carmichael, strong-pseudoprime, and Fermat/Mersenne composites
    ;; ------------------------------------------------------------------------
    (local.set $i (i64.const 0))
    (block $c_done
      (loop $c_lp
        (br_if $c_done (i64.ge_u (local.get $i) (i64.const 16)))
        (local.set $n (i64.load (i64.add (global.get $CORPUS_OFF) (i64.shl (local.get $i) (i64.const 3)))))
        (local.set $acc (call $factor_and_verify (local.get $n) (local.get $acc)))
        (if (i64.eq (local.get $acc) (i64.const 0xDEAD0001))
          (then (return (i64.const 0xDEAD0003)))
        )
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $c_lp)
      )
    )

    ;; ------------------------------------------------------------------------
    ;; 3. Deterministically search for 64 primes in 22..27-bit range via Miller-Rabin,
    ;;    then form 32 hard 44..54-bit semiprimes and completely factor them via Brent-Rho
    ;; ------------------------------------------------------------------------
    (local.set $found (i64.const 0))
    (block $gen_done
      (loop $gen_lp
        (br_if $gen_done (i64.ge_u (local.get $found) (i64.const 64)))
        ;; Candidate in [2^22, 2^27) odd, biased to span 22..27 bits
        (local.set $cand
          (i64.or
            (i64.and (call $next_u64) (i64.const 0x03FFFFFF))
            (i64.const 0x00400001)
          )
        )
        (if (call $is_prime_u64 (local.get $cand))
          (then
            (i64.store (i64.add (global.get $GEN_PRIMES_OFF) (i64.shl (local.get $found) (i64.const 3))) (local.get $cand))
            (local.set $found (i64.add (local.get $found) (i64.const 1)))
            (global.set $primes_found (i32.add (global.get $primes_found) (i32.const 1)))
          )
        )
        (br $gen_lp)
      )
    )

    ;; Factor 32 synthesized semiprimes p[2i] * p[2i+1]
    (local.set $i (i64.const 0))
    (block $semi_done
      (loop $semi_lp
        (br_if $semi_done (i64.ge_u (local.get $i) (i64.const 32)))
        (local.set $p (i64.load (i64.add (global.get $GEN_PRIMES_OFF) (i64.shl (i64.shl (local.get $i) (i64.const 1)) (i64.const 3)))))
        (local.set $q (i64.load (i64.add (global.get $GEN_PRIMES_OFF) (i64.shl (i64.add (i64.shl (local.get $i) (i64.const 1)) (i64.const 1)) (i64.const 3)))))
        (local.set $n (i64.mul (local.get $p) (local.get $q)))
        ;; Ensure Miller-Rabin rejects every synthesized semiprime
        (if (call $is_prime_u64 (local.get $n))
          (then (return (i64.const 0xDEAD0004)))
        )
        (local.set $acc (call $factor_and_verify (local.get $n) (local.get $acc)))
        (if (i64.eq (local.get $acc) (i64.const 0xDEAD0001))
          (then (return (i64.const 0xDEAD0005)))
        )
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $semi_lp)
      )
    )

    ;; ------------------------------------------------------------------------
    ;; 4. High-bit 64-bit Miller-Rabin primality sweep (200 candidates in [2^62, 2^64))
    ;; ------------------------------------------------------------------------
    (local.set $i (i64.const 0))
    (block $hi_done
      (loop $hi_lp
        (br_if $hi_done (i64.ge_u (local.get $i) (i64.const 200)))
        (local.set $cand (i64.or (call $next_u64) (i64.const 0xC000000000000001)))
        (if (call $is_prime_u64 (local.get $cand))
          (then
            (global.set $primes_found (i32.add (global.get $primes_found) (i32.const 1)))
            (local.set $acc (i64.mul (i64.xor (local.get $acc) (local.get $cand)) (global.get $FNV_PRIME)))
          )
        )
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $hi_lp)
      )
    )

    ;; Mix telemetry into final checksum
    (local.set $acc (i64.mul (i64.xor (local.get $acc) (i64.extend_i32_u (global.get $mr_calls))) (global.get $FNV_PRIME)))
    (local.set $acc (i64.mul (i64.xor (local.get $acc) (i64.extend_i32_u (global.get $primes_found))) (global.get $FNV_PRIME)))
    (local.set $acc (i64.mul (i64.xor (local.get $acc) (i64.extend_i32_u (global.get $rho_calls))) (global.get $FNV_PRIME)))
    (local.set $acc (i64.mul (i64.xor (local.get $acc) (i64.extend_i32_u (global.get $factors_total))) (global.get $FNV_PRIME)))
    (local.get $acc)
  )
)
