(module
  ;; ============================================================================
  ;; int-bitops-divrem-matrix (Wasm 1.0 MVP)
  ;; Exhaustive i32/i64 bitop, modulo-shift/rotate, and trap-safe div/rem matrix.
  ;; Exercises:
  ;;   - i32/i64: clz, ctz, popcnt (with algebraic complement & pow2 checks)
  ;;   - i32/i64: shl, shr_s, shr_u, rotl, rotr (with unmasked modulo shift counts)
  ;;   - i32/i64: div_s, div_u, rem_s, rem_u (with trap-safe guards and direct
  ;;              execution of INT_MIN % -1 == 0 without trapping)
  ;; Strictly pure, zero imports, Wasm 1.0 MVP compliant, idempotent.
  ;; ============================================================================

  ;; Linear memory layout (1 page = 64 KiB):
  ;;   0x0000..0x007F : 32 x i32 static boundary table (128 B)
  ;;   0x0100..0x01FF : 32 x i64 static boundary table (256 B)
  ;;   0x0200..0x023F : 16 x i32 shift/rotate counts (64 B)
  ;;   0x0280..0x02FF : 16 x i64 shift/rotate counts (128 B)
  ;;   0x1000..0x107F : 32 x i32 dynamic working table (128 B)
  ;;   0x1100..0x11FF : 32 x i64 dynamic working table (256 B)
  (memory 1)

  ;; 32 x i32 boundary operand table (little-endian)
  ;;   0, 1, -1, 2, -2, 3, -3, 7,
  ;;   -7, 15, 16, 31, 32, 33, 0x55555555, 0xAAAAAAAA,
  ;;   0x0000FFFF, 0xFFFF0000, 0x00FF00FF, 0x7FFFFFFE, 0x7FFFFFFF, 0x80000000, 0x80000001, 0x80000002,
  ;;   0xC0000000, 0x01010101, 0x80000003, 0x3FFFFFFF, 0x40000000, 0x7F000001, 0xFFFFFFFE, 0x12345678
  (data (i32.const 0x0000)
    "\00\00\00\00\01\00\00\00\ff\ff\ff\ff\02\00\00\00"
    "\fe\ff\ff\ff\03\00\00\00\fd\ff\ff\ff\07\00\00\00"
    "\f9\ff\ff\ff\0f\00\00\00\10\00\00\00\1f\00\00\00"
    "\20\00\00\00\21\00\00\00\55\55\55\55\aa\aa\aa\aa"
    "\ff\ff\00\00\00\00\ff\ff\ff\00\ff\00\fe\ff\ff\7f"
    "\ff\ff\ff\7f\00\00\00\80\01\00\00\80\02\00\00\80"
    "\00\00\00\c0\01\01\01\01\03\00\00\80\ff\ff\ff\3f"
    "\00\00\00\40\01\00\00\7f\fe\ff\ff\ff\78\56\34\12"
  )

  ;; 32 x i64 boundary operand table (little-endian)
  ;;   0, 1, -1, 2, -2, 3, -3, 31,
  ;;   32, 33, 63, 64, 65, 0x7FFFFFFF, 0x80000000, 0xFFFFFFFF,
  ;;   0x100000000, 0x7FFFFFFFFFFFFFFE, 0x7FFFFFFFFFFFFFFF, 0x8000000000000000,
  ;;   0x8000000000000001, 0x8000000000000002, 0xFFFFFFFF80000000, 0x5555555555555555,
  ;;   0xAAAAAAAAAAAAAAAA, 0x0102030405060708, 0x8000000000000003, 0x3FFFFFFFFFFFFFFF,
  ;;   0x4000000000000000, 0xC000000000000000, 0xFFFFFFFFFFFFFFFE, 0xDEADBEEFCAFEBABE
  (data (i32.const 0x0100)
    "\00\00\00\00\00\00\00\00\01\00\00\00\00\00\00\00"
    "\ff\ff\ff\ff\ff\ff\ff\ff\02\00\00\00\00\00\00\00"
    "\fe\ff\ff\ff\ff\ff\ff\ff\03\00\00\00\00\00\00\00"
    "\fd\ff\ff\ff\ff\ff\ff\ff\1f\00\00\00\00\00\00\00"
    "\20\00\00\00\00\00\00\00\21\00\00\00\00\00\00\00"
    "\3f\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00"
    "\41\00\00\00\00\00\00\00\ff\ff\ff\7f\00\00\00\00"
    "\00\00\00\80\00\00\00\00\ff\ff\ff\ff\00\00\00\00"
    "\00\00\00\00\01\00\00\00\fe\ff\ff\ff\ff\ff\ff\7f"
    "\ff\ff\ff\ff\ff\ff\ff\7f\00\00\00\00\00\00\00\80"
    "\01\00\00\00\00\00\00\80\02\00\00\00\00\00\00\80"
    "\00\00\00\80\ff\ff\ff\ff\55\55\55\55\55\55\55\55"
    "\aa\aa\aa\aa\aa\aa\aa\aa\08\07\06\05\04\03\02\01"
    "\03\00\00\00\00\00\00\80\ff\ff\ff\ff\ff\ff\ff\3f"
    "\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00\c0"
    "\fe\ff\ff\ff\ff\ff\ff\ff\be\ba\fe\ca\ef\be\ad\de"
  )

  ;; 16 x i32 shift/rotate counts (exercising modulo-32 behavior, negatives, high bits)
  ;;   0, 1, 7, 15, 16, 31, 32, 33, 63, 64, 65, -1, -31, -33, 0x7FFFFFFF, 0x80000000
  (data (i32.const 0x0200)
    "\00\00\00\00\01\00\00\00\07\00\00\00\0f\00\00\00"
    "\10\00\00\00\1f\00\00\00\20\00\00\00\21\00\00\00"
    "\3f\00\00\00\40\00\00\00\41\00\00\00\ff\ff\ff\ff"
    "\e1\ff\ff\ff\df\ff\ff\ff\ff\ff\ff\7f\00\00\00\80"
  )

  ;; 16 x i64 shift/rotate counts (exercising modulo-64 behavior, negatives, upper 32 bits)
  ;;   0, 1, 7, 31, 32, 33, 63, 64, 65, 127, 128, -1, -63, -65, 0x7FFFFFFFFFFFFFFF, 0x8000000000000000
  (data (i32.const 0x0280)
    "\00\00\00\00\00\00\00\00\01\00\00\00\00\00\00\00"
    "\07\00\00\00\00\00\00\00\1f\00\00\00\00\00\00\00"
    "\20\00\00\00\00\00\00\00\21\00\00\00\00\00\00\00"
    "\3f\00\00\00\00\00\00\00\40\00\00\00\00\00\00\00"
    "\41\00\00\00\00\00\00\00\7f\00\00\00\00\00\00\00"
    "\80\00\00\00\00\00\00\00\ff\ff\ff\ff\ff\ff\ff\ff"
    "\c1\ff\ff\ff\ff\ff\ff\ff\bf\ff\ff\ff\ff\ff\ff\ff"
    "\ff\ff\ff\ff\ff\ff\ff\7f\00\00\00\00\00\00\00\80"
  )

  ;; ----------------------------------------------------------------------------
  ;; SplitMix64-inspired 64-bit mixing step
  ;; ----------------------------------------------------------------------------
  (func $mix64 (param $acc i64) (param $val i64) (result i64)
    (local $z i64)
    (local.set $z (i64.xor (local.get $acc) (i64.add (local.get $val) (i64.const 0x9e3779b97f4a7c15))))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  ;; ----------------------------------------------------------------------------
  ;; i32 unary bitops (clz, ctz, popcnt) with algebraic invariant checks
  ;; ----------------------------------------------------------------------------
  (func $test_i32_unary (param $x i32) (result i64)
    (local $lz i32)
    (local $tz i32)
    (local $pc i32)
    (local $pc_inv i32)
    (local $err i32)

    (local.set $lz (i32.clz (local.get $x)))
    (local.set $tz (i32.ctz (local.get $x)))
    (local.set $pc (i32.popcnt (local.get $x)))
    (local.set $pc_inv (i32.popcnt (i32.xor (local.get $x) (i32.const -1))))

    ;; Invariant 1: popcnt(x) + popcnt(~x) == 32
    (if (i32.ne (i32.add (local.get $pc) (local.get $pc_inv)) (i32.const 32))
      (then (local.set $err (i32.or (local.get $err) (i32.const 1))))
    )
    ;; Invariant 2: x == 0 => clz==32, ctz==32, popcnt==0
    (if (i32.eqz (local.get $x))
      (then
        (if (i32.or
              (i32.or (i32.ne (local.get $lz) (i32.const 32))
                      (i32.ne (local.get $tz) (i32.const 32)))
              (i32.ne (local.get $pc) (i32.const 0)))
          (then (local.set $err (i32.or (local.get $err) (i32.const 2))))
        )
      )
      (else
        ;; Non-zero: clz + ctz <= 31, and equals 31 iff popcnt == 1 (power of 2)
        (if (i32.gt_u (i32.add (local.get $lz) (local.get $tz)) (i32.const 31))
          (then (local.set $err (i32.or (local.get $err) (i32.const 4))))
        )
        (if (i32.eqz (i32.and (local.get $x) (i32.sub (local.get $x) (i32.const 1))))
          (then
            (if (i32.or (i32.ne (i32.add (local.get $lz) (local.get $tz)) (i32.const 31))
                        (i32.ne (local.get $pc) (i32.const 1)))
              (then (local.set $err (i32.or (local.get $err) (i32.const 8))))
            )
          )
        )
      )
    )

    ;; Pack results + error bits into i64
    (i64.or
      (i64.shl (i64.extend_i32_u (local.get $x)) (i64.const 32))
      (i64.extend_i32_u
        (i32.or
          (i32.or (local.get $lz) (i32.shl (local.get $tz) (i32.const 8)))
          (i32.or (i32.shl (local.get $pc) (i32.const 16))
                  (i32.shl (local.get $err) (i32.const 24)))
        )
      )
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; i64 unary bitops (clz, ctz, popcnt) with algebraic invariant checks
  ;; ----------------------------------------------------------------------------
  (func $test_i64_unary (param $x i64) (result i64)
    (local $lz i64)
    (local $tz i64)
    (local $pc i64)
    (local $pc_inv i64)
    (local $err i64)

    (local.set $lz (i64.clz (local.get $x)))
    (local.set $tz (i64.ctz (local.get $x)))
    (local.set $pc (i64.popcnt (local.get $x)))
    (local.set $pc_inv (i64.popcnt (i64.xor (local.get $x) (i64.const -1))))

    ;; Invariant 1: popcnt(x) + popcnt(~x) == 64
    (if (i64.ne (i64.add (local.get $pc) (local.get $pc_inv)) (i64.const 64))
      (then (local.set $err (i64.or (local.get $err) (i64.const 1))))
    )
    ;; Invariant 2: x == 0 vs non-zero pow2
    (if (i64.eqz (local.get $x))
      (then
        (if (i32.or
              (i32.or (i64.ne (local.get $lz) (i64.const 64))
                      (i64.ne (local.get $tz) (i64.const 64)))
              (i64.ne (local.get $pc) (i64.const 0)))
          (then (local.set $err (i64.or (local.get $err) (i64.const 2))))
        )
      )
      (else
        (if (i64.gt_u (i64.add (local.get $lz) (local.get $tz)) (i64.const 63))
          (then (local.set $err (i64.or (local.get $err) (i64.const 4))))
        )
        (if (i64.eqz (i64.and (local.get $x) (i64.sub (local.get $x) (i64.const 1))))
          (then
            (if (i32.or (i64.ne (i64.add (local.get $lz) (local.get $tz)) (i64.const 63))
                        (i64.ne (local.get $pc) (i64.const 1)))
              (then (local.set $err (i64.or (local.get $err) (i64.const 8))))
            )
          )
        )
      )
    )

    (i64.xor
      (local.get $x)
      (i64.or
        (i64.or (local.get $lz) (i64.shl (local.get $tz) (i64.const 8)))
        (i64.or (i64.shl (local.get $pc) (i64.const 16))
                (i64.shl (local.get $err) (i64.const 48)))
      )
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; i32 shifts & rotates (shl, shr_s, shr_u, rotl, rotr) with modulo-32 checks
  ;; ----------------------------------------------------------------------------
  (func $test_i32_shift_rot (param $x i32) (param $s i32) (result i64)
    (local $m i32)
    (local $shl_v i32)
    (local $shrs_v i32)
    (local $shru_v i32)
    (local $rotl_v i32)
    (local $rotr_v i32)
    (local $err i32)

    (local.set $m (i32.and (local.get $s) (i32.const 31)))
    (local.set $shl_v (i32.shl (local.get $x) (local.get $s)))
    (local.set $shrs_v (i32.shr_s (local.get $x) (local.get $s)))
    (local.set $shru_v (i32.shr_u (local.get $x) (local.get $s)))
    (local.set $rotl_v (i32.rotl (local.get $x) (local.get $s)))
    (local.set $rotr_v (i32.rotr (local.get $x) (local.get $s)))

    ;; Verify modulo-32 shift-count equivalence
    (if (i32.ne (local.get $shl_v) (i32.shl (local.get $x) (local.get $m)))
      (then (local.set $err (i32.or (local.get $err) (i32.const 1))))
    )
    (if (i32.ne (local.get $shrs_v) (i32.shr_s (local.get $x) (local.get $m)))
      (then (local.set $err (i32.or (local.get $err) (i32.const 2))))
    )
    (if (i32.ne (local.get $shru_v) (i32.shr_u (local.get $x) (local.get $m)))
      (then (local.set $err (i32.or (local.get $err) (i32.const 4))))
    )
    (if (i32.ne (local.get $rotl_v) (i32.rotl (local.get $x) (local.get $m)))
      (then (local.set $err (i32.or (local.get $err) (i32.const 8))))
    )
    (if (i32.ne (local.get $rotr_v) (i32.rotr (local.get $x) (local.get $m)))
      (then (local.set $err (i32.or (local.get $err) (i32.const 16))))
    )
    ;; Verify rotate inverse identities: rotr(rotl(x, s), s) == x and rotl(rotr(x, s), s) == x
    (if (i32.ne (i32.rotr (local.get $rotl_v) (local.get $s)) (local.get $x))
      (then (local.set $err (i32.or (local.get $err) (i32.const 32))))
    )
    (if (i32.ne (i32.rotl (local.get $rotr_v) (local.get $s)) (local.get $x))
      (then (local.set $err (i32.or (local.get $err) (i32.const 64))))
    )
    ;; Verify popcnt invariance under rotation
    (if (i32.ne (i32.popcnt (local.get $rotl_v)) (i32.popcnt (local.get $x)))
      (then (local.set $err (i32.or (local.get $err) (i32.const 128))))
    )

    (i64.xor
      (i64.or
        (i64.shl (i64.extend_i32_u (i32.xor (local.get $shl_v) (local.get $shrs_v))) (i64.const 32))
        (i64.extend_i32_u (i32.xor (local.get $shru_v) (i32.add (local.get $rotl_v) (local.get $rotr_v))))
      )
      (i64.shl (i64.extend_i32_u (local.get $err)) (i64.const 40))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; i64 shifts & rotates (shl, shr_s, shr_u, rotl, rotr) with modulo-64 checks
  ;; ----------------------------------------------------------------------------
  (func $test_i64_shift_rot (param $x i64) (param $s i64) (result i64)
    (local $m i64)
    (local $shl_v i64)
    (local $shrs_v i64)
    (local $shru_v i64)
    (local $rotl_v i64)
    (local $rotr_v i64)
    (local $err i64)

    (local.set $m (i64.and (local.get $s) (i64.const 63)))
    (local.set $shl_v (i64.shl (local.get $x) (local.get $s)))
    (local.set $shrs_v (i64.shr_s (local.get $x) (local.get $s)))
    (local.set $shru_v (i64.shr_u (local.get $x) (local.get $s)))
    (local.set $rotl_v (i64.rotl (local.get $x) (local.get $s)))
    (local.set $rotr_v (i64.rotr (local.get $x) (local.get $s)))

    (if (i64.ne (local.get $shl_v) (i64.shl (local.get $x) (local.get $m)))
      (then (local.set $err (i64.or (local.get $err) (i64.const 1))))
    )
    (if (i64.ne (local.get $shrs_v) (i64.shr_s (local.get $x) (local.get $m)))
      (then (local.set $err (i64.or (local.get $err) (i64.const 2))))
    )
    (if (i64.ne (local.get $shru_v) (i64.shr_u (local.get $x) (local.get $m)))
      (then (local.set $err (i64.or (local.get $err) (i64.const 4))))
    )
    (if (i64.ne (local.get $rotl_v) (i64.rotl (local.get $x) (local.get $m)))
      (then (local.set $err (i64.or (local.get $err) (i64.const 8))))
    )
    (if (i64.ne (local.get $rotr_v) (i64.rotr (local.get $x) (local.get $m)))
      (then (local.set $err (i64.or (local.get $err) (i64.const 16))))
    )
    (if (i64.ne (i64.rotr (local.get $rotl_v) (local.get $s)) (local.get $x))
      (then (local.set $err (i64.or (local.get $err) (i64.const 32))))
    )
    (if (i64.ne (i64.rotl (local.get $rotr_v) (local.get $s)) (local.get $x))
      (then (local.set $err (i64.or (local.get $err) (i64.const 64))))
    )
    (if (i64.ne (i64.popcnt (local.get $rotr_v)) (i64.popcnt (local.get $x)))
      (then (local.set $err (i64.or (local.get $err) (i64.const 128))))
    )

    (i64.xor
      (i64.xor
        (i64.add (local.get $shl_v) (local.get $shrs_v))
        (i64.add (local.get $shru_v) (i64.xor (local.get $rotl_v) (local.get $rotr_v)))
      )
      (i64.shl (local.get $err) (i64.const 48))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; i32 div_s, div_u, rem_s, rem_u with trap-safe guards.
  ;; Crucially: INT32_MIN % -1 is NOT skipped; it executes i32.rem_s directly
  ;; and verifies result == 0 (Wasm spec edge case).
  ;; ----------------------------------------------------------------------------
  (func $test_i32_divrem (param $a i32) (param $b i32) (result i64)
    (local $qu i32)
    (local $ru i32)
    (local $qs i32)
    (local $rs i32)
    (local $err i32)

    ;; Guard divide-by-zero
    (if (i32.eqz (local.get $b))
      (then
        (return (i64.xor (i64.extend_i32_u (local.get $a)) (i64.const 0x5a5a5a5a5a5a5a5a)))
      )
    )

    ;; Unsigned div/rem: never overflows when b != 0
    (local.set $qu (i32.div_u (local.get $a) (local.get $b)))
    (local.set $ru (i32.rem_u (local.get $a) (local.get $b)))
    (if (i32.ne (i32.add (i32.mul (local.get $qu) (local.get $b)) (local.get $ru)) (local.get $a))
      (then (local.set $err (i32.or (local.get $err) (i32.const 1))))
    )
    (if (i32.ge_u (local.get $ru) (local.get $b))
      (then (local.set $err (i32.or (local.get $err) (i32.const 2))))
    )

    ;; Signed rem_s: NEVER traps when b != 0, even for (INT32_MIN, -1) -> 0
    (local.set $rs (i32.rem_s (local.get $a) (local.get $b)))

    ;; Signed div_s: trap-safe guard ONLY for (a == INT32_MIN && b == -1)
    (if (i32.and (i32.eq (local.get $a) (i32.const -2147483648))
                 (i32.eq (local.get $b) (i32.const -1)))
      (then
        (local.set $qs (i32.const 0x55AA55AA))
        (if (i32.ne (local.get $rs) (i32.const 0))
          (then (local.set $err (i32.or (local.get $err) (i32.const 4))))
        )
      )
      (else
        (local.set $qs (i32.div_s (local.get $a) (local.get $b)))
        (if (i32.ne (i32.add (i32.mul (local.get $qs) (local.get $b)) (local.get $rs)) (local.get $a))
          (then (local.set $err (i32.or (local.get $err) (i32.const 8))))
        )
      )
    )

    (i64.xor
      (i64.or
        (i64.shl (i64.extend_i32_u (i32.xor (local.get $qu) (local.get $qs))) (i64.const 32))
        (i64.extend_i32_u (i32.add (local.get $ru) (i32.rotl (local.get $rs) (i32.const 7))))
      )
      (i64.shl (i64.extend_i32_u (local.get $err)) (i64.const 56))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; i64 div_s, div_u, rem_s, rem_u with trap-safe guards.
  ;; Crucially: INT64_MIN % -1 executes i64.rem_s directly and verifies == 0.
  ;; ----------------------------------------------------------------------------
  (func $test_i64_divrem (param $a i64) (param $b i64) (result i64)
    (local $qu i64)
    (local $ru i64)
    (local $qs i64)
    (local $rs i64)
    (local $err i64)

    (if (i64.eqz (local.get $b))
      (then
        (return (i64.xor (local.get $a) (i64.const 0xa5a5a5a5a5a5a5a5)))
      )
    )

    (local.set $qu (i64.div_u (local.get $a) (local.get $b)))
    (local.set $ru (i64.rem_u (local.get $a) (local.get $b)))
    (if (i64.ne (i64.add (i64.mul (local.get $qu) (local.get $b)) (local.get $ru)) (local.get $a))
      (then (local.set $err (i64.or (local.get $err) (i64.const 1))))
    )
    (if (i64.ge_u (local.get $ru) (local.get $b))
      (then (local.set $err (i64.or (local.get $err) (i64.const 2))))
    )

    ;; Signed rem_s: NEVER traps when b != 0, including (INT64_MIN, -1) -> 0
    (local.set $rs (i64.rem_s (local.get $a) (local.get $b)))

    (if (i32.and (i64.eq (local.get $a) (i64.const -9223372036854775808))
                 (i64.eq (local.get $b) (i64.const -1)))
      (then
        (local.set $qs (i64.const 0x55AA55AA55AA55AA))
        (if (i64.ne (local.get $rs) (i64.const 0))
          (then (local.set $err (i64.or (local.get $err) (i64.const 4))))
        )
      )
      (else
        (local.set $qs (i64.div_s (local.get $a) (local.get $b)))
        (if (i64.ne (i64.add (i64.mul (local.get $qs) (local.get $b)) (local.get $rs)) (local.get $a))
          (then (local.set $err (i64.or (local.get $err) (i64.const 8))))
        )
      )
    )

    (i64.xor
      (i64.add
        (i64.xor (local.get $qu) (i64.rotl (local.get $qs) (i64.const 13)))
        (i64.xor (local.get $ru) (i64.rotr (local.get $rs) (i64.const 17)))
      )
      (i64.shl (local.get $err) (i64.const 56))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Populate dynamic working tables at 0x1000 (i32) and 0x1100 (i64) for round $r
  ;; Round 0 uses exact static boundary tables verbatim; rounds >= 1 perturb half
  ;; the entries around critical boundaries while keeping INT_MIN/-1/0 intact.
  ;; ----------------------------------------------------------------------------
  (func $init_round_tables (param $round i32) (param $seed i64)
    (local $i i32)
    (local $v32 i32)
    (local $v64 i64)
    (local $delta i64)

    (local.set $i (i32.const 0))
    (loop $L
      (local.set $v32 (i32.load (i32.shl (local.get $i) (i32.const 2))))
      (local.set $v64 (i64.load (i32.add (i32.const 0x0100) (i32.shl (local.get $i) (i32.const 3)))))

      (if (i32.and (i32.gt_u (local.get $round) (i32.const 0))
                   (i32.gt_u (local.get $i) (i32.const 7)))
        (then
          ;; Perturb upper entries deterministically near boundaries
          (local.set $seed (call $mix64 (local.get $seed) (i64.extend_i32_u (local.get $i))))
          (if (i32.and (local.get $i) (i32.const 1))
            (then
              ;; Small signed delta in [-4, +3] around boundary values (hits INT_MIN-k, INT_MIN+k, etc.)
              (local.set $delta (i64.sub (i64.and (local.get $seed) (i64.const 7)) (i64.const 4)))
              (local.set $v32 (i32.add (local.get $v32) (i32.wrap_i64 (local.get $delta))))
              (local.set $v64 (i64.add (local.get $v64) (local.get $delta)))
            )
            (else
              ;; Rotated / XOR-masked patterns for diverse bit densities
              (local.set $v32 (i32.xor (i32.rotl (local.get $v32) (local.get $round)) (i32.wrap_i64 (local.get $seed))))
              (local.set $v64 (i64.xor (i64.rotl (local.get $v64) (i64.extend_i32_u (local.get $round))) (local.get $seed)))
            )
          )
        )
      )

      (i32.store (i32.add (i32.const 0x1000) (i32.shl (local.get $i) (i32.const 2))) (local.get $v32))
      (i64.store (i32.add (i32.const 0x1100) (i32.shl (local.get $i) (i32.const 3))) (local.get $v64))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $i) (i32.const 32)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Run one full matrix sweep over the 32-entry working tables (i32 + i64)
  ;; ----------------------------------------------------------------------------
  (func $run_matrix_pass (param $acc i64) (result i64)
    (local $i i32)
    (local $j i32)
    (local $a32 i32)
    (local $b32 i32)
    (local $a64 i64)
    (local $b64 i64)

    ;; 1. Unary bitop sweep: 32 i32 + 32 i64
    (local.set $i (i32.const 0))
    (loop $L_un
      (local.set $a32 (i32.load (i32.add (i32.const 0x1000) (i32.shl (local.get $i) (i32.const 2)))))
      (local.set $a64 (i64.load (i32.add (i32.const 0x1100) (i32.shl (local.get $i) (i32.const 3)))))
      (local.set $acc (call $mix64 (local.get $acc) (call $test_i32_unary (local.get $a32))))
      (local.set $acc (call $mix64 (local.get $acc) (call $test_i64_unary (local.get $a64))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $L_un (i32.lt_u (local.get $i) (i32.const 32)))
    )

    ;; 2. Shift & rotate matrix: 32 values x 16 shift counts (i32 + i64)
    (local.set $i (i32.const 0))
    (loop $L_sr_i
      (local.set $a32 (i32.load (i32.add (i32.const 0x1000) (i32.shl (local.get $i) (i32.const 2)))))
      (local.set $a64 (i64.load (i32.add (i32.const 0x1100) (i32.shl (local.get $i) (i32.const 3)))))
      (local.set $j (i32.const 0))
      (loop $L_sr_j
        (local.set $b32 (i32.load (i32.add (i32.const 0x0200) (i32.shl (local.get $j) (i32.const 2)))))
        (local.set $b64 (i64.load (i32.add (i32.const 0x0280) (i32.shl (local.get $j) (i32.const 3)))))
        (local.set $acc (call $mix64 (local.get $acc) (call $test_i32_shift_rot (local.get $a32) (local.get $b32))))
        (local.set $acc (call $mix64 (local.get $acc) (call $test_i64_shift_rot (local.get $a64) (local.get $b64))))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br_if $L_sr_j (i32.lt_u (local.get $j) (i32.const 16)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $L_sr_i (i32.lt_u (local.get $i) (i32.const 32)))
    )

    ;; 3. Exhaustive div/rem pair matrix: 32 x 32 = 1024 pairs each for i32 and i64
    (local.set $i (i32.const 0))
    (loop $L_dr_i
      (local.set $a32 (i32.load (i32.add (i32.const 0x1000) (i32.shl (local.get $i) (i32.const 2)))))
      (local.set $a64 (i64.load (i32.add (i32.const 0x1100) (i32.shl (local.get $i) (i32.const 3)))))
      (local.set $j (i32.const 0))
      (loop $L_dr_j
        (local.set $b32 (i32.load (i32.add (i32.const 0x1000) (i32.shl (local.get $j) (i32.const 2)))))
        (local.set $b64 (i64.load (i32.add (i32.const 0x1100) (i32.shl (local.get $j) (i32.const 3)))))
        (local.set $acc (call $mix64 (local.get $acc) (call $test_i32_divrem (local.get $a32) (local.get $b32))))
        (local.set $acc (call $mix64 (local.get $acc) (call $test_i64_divrem (local.get $a64) (local.get $b64))))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br_if $L_dr_j (i32.lt_u (local.get $j) (i32.const 32)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $L_dr_i (i32.lt_u (local.get $i) (i32.const 32)))
    )

    (local.get $acc)
  )

  ;; ----------------------------------------------------------------------------
  ;; Exported benchmark entry point: 24 rounds of exhaustive matrix sweeps
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $round i32)
    (local $acc i64)

    (local.set $acc (i64.const 0x243f6a8885a308d3))
    (local.set $round (i32.const 0))
    (loop $L_rounds
      (call $init_round_tables (local.get $round) (local.get $acc))
      (local.set $acc (call $run_matrix_pass (local.get $acc)))
      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $L_rounds (i32.lt_u (local.get $round) (i32.const 24)))
    )

    (local.get $acc)
  )
)
