;; Sum-over-Subsets (SOS) Zeta, Mobius, Superset, and Fast Walsh-Hadamard Transforms
;; over N = 2^18 = 262,144 bitmasks using Wasm 2.0 SIMD128 (i64x2), bulk-memory,
;; sign-extension, and funcref table dispatch.
;;
;; Memory layout (132 pages = 8,650,752 bytes):
;;   0x000000 .. 0x1FFFFF : BUF_A    (2^18 * i64 = 2 MiB)
;;   0x200000 .. 0x3FFFFF : BUF_B    (2^18 * i64 = 2 MiB)
;;   0x400000 .. 0x5FFFFF : BUF_C    (2^18 * i64 = 2 MiB)
;;   0x600000 .. 0x7FFFFF : BUF_ORIG (2^18 * i64 = 2 MiB)

(module
  (memory (export "memory") 132)

  (type $conv_sig (func (param i32 i32 i32) (result i64)))
  (table $kernels 3 funcref)
  (elem (i32.const 0) func $convolve_or $convolve_and $convolve_xor)

  ;; Constants
  (global $N i32 (i32.const 262144))          ;; 2^18 elements
  (global $LOGN i32 (i32.const 18))           ;; n = 18 dimensions
  (global $BYTES i32 (i32.const 2097152))     ;; 2^18 * 8 bytes = 2 MiB
  (global $BUF_A i32 (i32.const 0))
  (global $BUF_B i32 (i32.const 2097152))
  (global $BUF_C i32 (i32.const 4194304))
  (global $BUF_ORIG i32 (i32.const 6291456))

  ;; --------------------------------------------------------------------------
  ;; FNV-1a 64-bit mixer
  ;; --------------------------------------------------------------------------
  (func $fnv64 (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 1099511628211)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Deterministic signal generator filling [dst .. dst + BYTES) with i64 values
  ;; bounded in [-7, 7] so all 18-dim Zeta/Mobius/FWHT products stay strictly
  ;; within signed 64-bit range (< 2^60). Uses sign-extension (i32.extend8_s).
  ;; --------------------------------------------------------------------------
  (func $init_signal (param $dst i32) (param $seed i32) (param $mode i32) (result i64)
    (local $i i32)
    (local $ptr i32)
    (local $s i32)
    (local $byte_val i32)
    (local $val i64)
    (local $sum i64)

    (local.set $s (local.get $seed))
    (local.set $ptr (local.get $dst))
    (local.set $i (i32.const 0))
    (local.set $sum (i64.const 0))

    (loop $gen
      ;; xorshift32
      (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 13))))
      (local.set $s (i32.xor (local.get $s) (i32.shr_u (local.get $s) (i32.const 17))))
      (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 5))))

      ;; Extract signed byte using sign-extension and map into [-7, 7]
      ;; Combine with bitmask popcount structure for rich subset/Walsh spectra
      (local.set $byte_val
        (i32.extend8_s
          (i32.add
            (i32.and (local.get $s) (i32.const 255))
            (i32.mul
              (i32.popcnt (local.get $i))
              (i32.add (local.get $mode) (i32.const 3))
            )
          )
        )
      )
      ;; Arithmetic shift right by 5 maps [-128, 127] -> [-4, 3], add bias from low bits -> [-7, 7]
      (local.set $val
        (i64.extend_i32_s
          (i32.add
            (i32.shr_s (local.get $byte_val) (i32.const 5))
            (i32.sub
              (i32.and (i32.shr_u (local.get $s) (i32.const 8)) (i32.const 7))
              (i32.const 3)
            )
          )
        )
      )

      (i64.store (local.get $ptr) (local.get $val))
      (local.set $sum (i64.add (local.get $sum) (local.get $val)))

      (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $gen (i32.lt_u (local.get $i) (global.get $N)))
    )
    (local.get $sum)
  )

  ;; --------------------------------------------------------------------------
  ;; In-place Subset Zeta Transform (SOS DP):
  ;;   F[mask] = sum_{sub subset mask} A[sub]
  ;; Uses SIMD128 i64x2 for all 18 dimensions.
  ;; --------------------------------------------------------------------------
  (func $subset_zeta (param $base i32)
    (local $end i32)
    (local $p i32)
    (local $q i32)
    (local $d i32)
    (local $half_bytes i32)
    (local $step_bytes i32)
    (local $blk i32)
    (local $blk_end i32)
    (local $v v128)
    (local $zero v128)
    (local $u v128)
    (local $w v128)

    (local.set $end (i32.add (local.get $base) (global.get $BYTES)))
    (local.set $zero (v128.const i64x2 0 0))

    ;; Dimension d = 0: within each 16-byte lane [x0, x1] -> [x0, x0 + x1]
    (local.set $p (local.get $base))
    (loop $dim0
      (local.set $v (v128.load (local.get $p)))
      ;; Build [0, x0] by shuffling lane 0 of $zero and lane 0 of $v
      (v128.store
        (local.get $p)
        (i64x2.add
          (local.get $v)
          (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23
            (local.get $zero)
            (local.get $v)
          )
        )
      )
      (local.set $p (i32.add (local.get $p) (i32.const 16)))
      (br_if $dim0 (i32.lt_u (local.get $p) (local.get $end)))
    )

    ;; Dimensions d = 1 .. 17: half_bytes = 8 << d >= 16 bytes (SIMD aligned)
    (local.set $d (i32.const 1))
    (loop $dim_loop
      (local.set $half_bytes (i32.shl (i32.const 8) (local.get $d)))
      (local.set $step_bytes (i32.shl (local.get $half_bytes) (i32.const 1)))
      (local.set $blk (local.get $base))

      (loop $block_loop
        (local.set $p (local.get $blk))
        (local.set $q (i32.add (local.get $blk) (local.get $half_bytes)))
        (local.set $blk_end (local.get $q))

        (loop $inner
          (local.set $u (v128.load (local.get $p)))
          (local.set $w (v128.load (local.get $q)))
          (v128.store (local.get $q) (i64x2.add (local.get $w) (local.get $u)))
          (local.set $p (i32.add (local.get $p) (i32.const 16)))
          (local.set $q (i32.add (local.get $q) (i32.const 16)))
          (br_if $inner (i32.lt_u (local.get $p) (local.get $blk_end)))
        )

        (local.set $blk (i32.add (local.get $blk) (local.get $step_bytes)))
        (br_if $block_loop (i32.lt_u (local.get $blk) (local.get $end)))
      )

      (local.set $d (i32.add (local.get $d) (i32.const 1)))
      (br_if $dim_loop (i32.lt_u (local.get $d) (global.get $LOGN)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; In-place Subset Mobius Transform (Inverse of Subset Zeta):
  ;;   A[mask] = sum_{sub subset mask} (-1)^(|mask| - |sub|) F[sub]
  ;; --------------------------------------------------------------------------
  (func $subset_mobius (param $base i32)
    (local $end i32)
    (local $p i32)
    (local $q i32)
    (local $d i32)
    (local $half_bytes i32)
    (local $step_bytes i32)
    (local $blk i32)
    (local $blk_end i32)
    (local $v v128)
    (local $zero v128)
    (local $u v128)
    (local $w v128)

    (local.set $end (i32.add (local.get $base) (global.get $BYTES)))
    (local.set $zero (v128.const i64x2 0 0))

    ;; Dimension d = 0: [x0, x1] -> [x0, x1 - x0]
    (local.set $p (local.get $base))
    (loop $dim0
      (local.set $v (v128.load (local.get $p)))
      (v128.store
        (local.get $p)
        (i64x2.sub
          (local.get $v)
          (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23
            (local.get $zero)
            (local.get $v)
          )
        )
      )
      (local.set $p (i32.add (local.get $p) (i32.const 16)))
      (br_if $dim0 (i32.lt_u (local.get $p) (local.get $end)))
    )

    ;; Dimensions d = 1 .. 17
    (local.set $d (i32.const 1))
    (loop $dim_loop
      (local.set $half_bytes (i32.shl (i32.const 8) (local.get $d)))
      (local.set $step_bytes (i32.shl (local.get $half_bytes) (i32.const 1)))
      (local.set $blk (local.get $base))

      (loop $block_loop
        (local.set $p (local.get $blk))
        (local.set $q (i32.add (local.get $blk) (local.get $half_bytes)))
        (local.set $blk_end (local.get $q))

        (loop $inner
          (local.set $u (v128.load (local.get $p)))
          (local.set $w (v128.load (local.get $q)))
          (v128.store (local.get $q) (i64x2.sub (local.get $w) (local.get $u)))
          (local.set $p (i32.add (local.get $p) (i32.const 16)))
          (local.set $q (i32.add (local.get $q) (i32.const 16)))
          (br_if $inner (i32.lt_u (local.get $p) (local.get $blk_end)))
        )

        (local.set $blk (i32.add (local.get $blk) (local.get $step_bytes)))
        (br_if $block_loop (i32.lt_u (local.get $blk) (local.get $end)))
      )

      (local.set $d (i32.add (local.get $d) (i32.const 1)))
      (br_if $dim_loop (i32.lt_u (local.get $d) (global.get $LOGN)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; In-place Superset Zeta Transform (for AND-convolution):
  ;;   F[mask] = sum_{sup supset mask} A[sup]
  ;; --------------------------------------------------------------------------
  (func $superset_zeta (param $base i32)
    (local $end i32)
    (local $p i32)
    (local $q i32)
    (local $d i32)
    (local $half_bytes i32)
    (local $step_bytes i32)
    (local $blk i32)
    (local $blk_end i32)
    (local $v v128)
    (local $zero v128)
    (local $u v128)
    (local $w v128)

    (local.set $end (i32.add (local.get $base) (global.get $BYTES)))
    (local.set $zero (v128.const i64x2 0 0))

    ;; Dimension d = 0: [x0, x1] -> [x0 + x1, x1]
    (local.set $p (local.get $base))
    (loop $dim0
      (local.set $v (v128.load (local.get $p)))
      ;; Build [x1, 0]
      (v128.store
        (local.get $p)
        (i64x2.add
          (local.get $v)
          (i8x16.shuffle 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23
            (local.get $v)
            (local.get $zero)
          )
        )
      )
      (local.set $p (i32.add (local.get $p) (i32.const 16)))
      (br_if $dim0 (i32.lt_u (local.get $p) (local.get $end)))
    )

    ;; Dimensions d = 1 .. 17: dst[p] += dst[q]
    (local.set $d (i32.const 1))
    (loop $dim_loop
      (local.set $half_bytes (i32.shl (i32.const 8) (local.get $d)))
      (local.set $step_bytes (i32.shl (local.get $half_bytes) (i32.const 1)))
      (local.set $blk (local.get $base))

      (loop $block_loop
        (local.set $p (local.get $blk))
        (local.set $q (i32.add (local.get $blk) (local.get $half_bytes)))
        (local.set $blk_end (local.get $q))

        (loop $inner
          (local.set $u (v128.load (local.get $p)))
          (local.set $w (v128.load (local.get $q)))
          (v128.store (local.get $p) (i64x2.add (local.get $u) (local.get $w)))
          (local.set $p (i32.add (local.get $p) (i32.const 16)))
          (local.set $q (i32.add (local.get $q) (i32.const 16)))
          (br_if $inner (i32.lt_u (local.get $p) (local.get $blk_end)))
        )

        (local.set $blk (i32.add (local.get $blk) (local.get $step_bytes)))
        (br_if $block_loop (i32.lt_u (local.get $blk) (local.get $end)))
      )

      (local.set $d (i32.add (local.get $d) (i32.const 1)))
      (br_if $dim_loop (i32.lt_u (local.get $d) (global.get $LOGN)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; In-place Superset Mobius Transform (Inverse of Superset Zeta)
  ;; --------------------------------------------------------------------------
  (func $superset_mobius (param $base i32)
    (local $end i32)
    (local $p i32)
    (local $q i32)
    (local $d i32)
    (local $half_bytes i32)
    (local $step_bytes i32)
    (local $blk i32)
    (local $blk_end i32)
    (local $v v128)
    (local $zero v128)
    (local $u v128)
    (local $w v128)

    (local.set $end (i32.add (local.get $base) (global.get $BYTES)))
    (local.set $zero (v128.const i64x2 0 0))

    ;; Dimension d = 0: [x0, x1] -> [x0 - x1, x1]
    (local.set $p (local.get $base))
    (loop $dim0
      (local.set $v (v128.load (local.get $p)))
      (v128.store
        (local.get $p)
        (i64x2.sub
          (local.get $v)
          (i8x16.shuffle 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23
            (local.get $v)
            (local.get $zero)
          )
        )
      )
      (local.set $p (i32.add (local.get $p) (i32.const 16)))
      (br_if $dim0 (i32.lt_u (local.get $p) (local.get $end)))
    )

    ;; Dimensions d = 1 .. 17: dst[p] -= dst[q]
    (local.set $d (i32.const 1))
    (loop $dim_loop
      (local.set $half_bytes (i32.shl (i32.const 8) (local.get $d)))
      (local.set $step_bytes (i32.shl (local.get $half_bytes) (i32.const 1)))
      (local.set $blk (local.get $base))

      (loop $block_loop
        (local.set $p (local.get $blk))
        (local.set $q (i32.add (local.get $blk) (local.get $half_bytes)))
        (local.set $blk_end (local.get $q))

        (loop $inner
          (local.set $u (v128.load (local.get $p)))
          (local.set $w (v128.load (local.get $q)))
          (v128.store (local.get $p) (i64x2.sub (local.get $u) (local.get $w)))
          (local.set $p (i32.add (local.get $p) (i32.const 16)))
          (local.set $q (i32.add (local.get $q) (i32.const 16)))
          (br_if $inner (i32.lt_u (local.get $p) (local.get $blk_end)))
        )

        (local.set $blk (i32.add (local.get $blk) (local.get $step_bytes)))
        (br_if $block_loop (i32.lt_u (local.get $blk) (local.get $end)))
      )

      (local.set $d (i32.add (local.get $d) (i32.const 1)))
      (br_if $dim_loop (i32.lt_u (local.get $d) (global.get $LOGN)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; In-place Fast Walsh-Hadamard Transform (FWHT) for XOR-convolution:
  ;;   (u, v) -> (u + v, u - v)
  ;; --------------------------------------------------------------------------
  (func $fwht (param $base i32)
    (local $end i32)
    (local $p i32)
    (local $q i32)
    (local $d i32)
    (local $half_bytes i32)
    (local $step_bytes i32)
    (local $blk i32)
    (local $blk_end i32)
    (local $v v128)
    (local $a v128)
    (local $b v128)
    (local $u v128)
    (local $w v128)

    (local.set $end (i32.add (local.get $base) (global.get $BYTES)))

    ;; Dimension d = 0: [x0, x1] -> [x0 + x1, x0 - x1]
    (local.set $p (local.get $base))
    (loop $dim0
      (local.set $v (v128.load (local.get $p)))
      ;; a = [x0, x0], b = [x1, x1]
      (local.set $a
        (i8x16.shuffle 0 1 2 3 4 5 6 7 0 1 2 3 4 5 6 7
          (local.get $v) (local.get $v)
        )
      )
      (local.set $b
        (i8x16.shuffle 8 9 10 11 12 13 14 15 8 9 10 11 12 13 14 15
          (local.get $v) (local.get $v)
        )
      )
      ;; lane0 = (a+b)[0] = x0+x1, lane1 = (a-b)[1] = x0-x1
      (v128.store
        (local.get $p)
        (i8x16.shuffle 0 1 2 3 4 5 6 7 24 25 26 27 28 29 30 31
          (i64x2.add (local.get $a) (local.get $b))
          (i64x2.sub (local.get $a) (local.get $b))
        )
      )
      (local.set $p (i32.add (local.get $p) (i32.const 16)))
      (br_if $dim0 (i32.lt_u (local.get $p) (local.get $end)))
    )

    ;; Dimensions d = 1 .. 17
    (local.set $d (i32.const 1))
    (loop $dim_loop
      (local.set $half_bytes (i32.shl (i32.const 8) (local.get $d)))
      (local.set $step_bytes (i32.shl (local.get $half_bytes) (i32.const 1)))
      (local.set $blk (local.get $base))

      (loop $block_loop
        (local.set $p (local.get $blk))
        (local.set $q (i32.add (local.get $blk) (local.get $half_bytes)))
        (local.set $blk_end (local.get $q))

        (loop $inner
          (local.set $u (v128.load (local.get $p)))
          (local.set $w (v128.load (local.get $q)))
          (v128.store (local.get $p) (i64x2.add (local.get $u) (local.get $w)))
          (v128.store (local.get $q) (i64x2.sub (local.get $u) (local.get $w)))
          (local.set $p (i32.add (local.get $p) (i32.const 16)))
          (local.set $q (i32.add (local.get $q) (i32.const 16)))
          (br_if $inner (i32.lt_u (local.get $p) (local.get $blk_end)))
        )

        (local.set $blk (i32.add (local.get $blk) (local.get $step_bytes)))
        (br_if $block_loop (i32.lt_u (local.get $blk) (local.get $end)))
      )

      (local.set $d (i32.add (local.get $d) (i32.const 1)))
      (br_if $dim_loop (i32.lt_u (local.get $d) (global.get $LOGN)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Pointwise SIMD128 multiply: dst[i] = a[i] * b[i]
  ;; --------------------------------------------------------------------------
  (func $pointwise_mul (param $a i32) (param $b i32) (param $dst i32)
    (local $i i32)
    (local.set $i (i32.const 0))
    (loop $mul_loop
      (v128.store
        (i32.add (local.get $dst) (local.get $i))
        (i64x2.mul
          (v128.load (i32.add (local.get $a) (local.get $i)))
          (v128.load (i32.add (local.get $b) (local.get $i)))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $mul_loop (i32.lt_u (local.get $i) (global.get $BYTES)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Arithmetic right shift by LOGN (18) for inverse FWHT scaling
  ;; --------------------------------------------------------------------------
  (func $scale_fwht_inv (param $base i32)
    (local $p i32)
    (local $end i32)
    (local.set $p (local.get $base))
    (local.set $end (i32.add (local.get $base) (global.get $BYTES)))
    (loop $shr_loop
      (v128.store
        (local.get $p)
        (i64x2.shr_s (v128.load (local.get $p)) (i32.const 18))
      )
      (local.set $p (i32.add (local.get $p) (i32.const 16)))
      (br_if $shr_loop (i32.lt_u (local.get $p) (local.get $end)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Compute sum of array elements (for convolution sum-conservation check)
  ;; --------------------------------------------------------------------------
  (func $sum_array (param $base i32) (result i64)
    (local $p i32)
    (local $end i32)
    (local $acc v128)
    (local.set $p (local.get $base))
    (local.set $end (i32.add (local.get $base) (global.get $BYTES)))
    (local.set $acc (v128.const i64x2 0 0))
    (loop $sum_loop
      (local.set $acc (i64x2.add (local.get $acc) (v128.load (local.get $p))))
      (local.set $p (i32.add (local.get $p) (i32.const 16)))
      (br_if $sum_loop (i32.lt_u (local.get $p) (local.get $end)))
    )
    (i64.add (i64x2.extract_lane 0 (local.get $acc)) (i64x2.extract_lane 1 (local.get $acc)))
  )

  ;; --------------------------------------------------------------------------
  ;; Hash full array into FNV-1a 64-bit digest
  ;; --------------------------------------------------------------------------
  (func $hash_array (param $base i32) (param $h i64) (result i64)
    (local $p i32)
    (local $end i32)
    (local.set $p (local.get $base))
    (local.set $end (i32.add (local.get $base) (global.get $BYTES)))
    (loop $hloop
      (local.set $h (call $fnv64 (local.get $h) (i64.load (local.get $p))))
      (local.set $p (i32.add (local.get $p) (i32.const 8)))
      (br_if $hloop (i32.lt_u (local.get $p) (local.get $end)))
    )
    (local.get $h)
  )

  ;; --------------------------------------------------------------------------
  ;; Verify two arrays are bit-identical; returns 1 if equal, 0 otherwise
  ;; --------------------------------------------------------------------------
  (func $arrays_equal (param $a i32) (param $b i32) (result i32)
    (local $i i32)
    (local $cmp v128)
    (local.set $i (i32.const 0))
    (loop $eq_loop
      (local.set $cmp
        (i64x2.eq
          (v128.load (i32.add (local.get $a) (local.get $i)))
          (v128.load (i32.add (local.get $b) (local.get $i)))
        )
      )
      (if (i32.eqz (i64x2.all_true (local.get $cmp)))
        (then (return (i32.const 0)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $eq_loop (i32.lt_u (local.get $i) (global.get $BYTES)))
    )
    (i32.const 1)
  )

  ;; --------------------------------------------------------------------------
  ;; Convolution kernels dispatched via funcref table:
  ;;   0: OR-convolution  via Subset Zeta -> Mul -> Subset Mobius
  ;;   1: AND-convolution via Superset Zeta -> Mul -> Superset Mobius
  ;;   2: XOR-convolution via FWHT -> Mul -> FWHT -> >> 18
  ;; Returns sum of resulting convolution array.
  ;; --------------------------------------------------------------------------
  (func $convolve_or (type $conv_sig) (param $a i32) (param $b i32) (param $c i32) (result i64)
    (call $subset_zeta (local.get $a))
    (call $subset_zeta (local.get $b))
    (call $pointwise_mul (local.get $a) (local.get $b) (local.get $c))
    (call $subset_mobius (local.get $c))
    (call $sum_array (local.get $c))
  )

  (func $convolve_and (type $conv_sig) (param $a i32) (param $b i32) (param $c i32) (result i64)
    (call $superset_zeta (local.get $a))
    (call $superset_zeta (local.get $b))
    (call $pointwise_mul (local.get $a) (local.get $b) (local.get $c))
    (call $superset_mobius (local.get $c))
    (call $sum_array (local.get $c))
  )

  (func $convolve_xor (type $conv_sig) (param $a i32) (param $b i32) (param $c i32) (result i64)
    (call $fwht (local.get $a))
    (call $fwht (local.get $b))
    (call $pointwise_mul (local.get $a) (local.get $b) (local.get $c))
    (call $fwht (local.get $c))
    (call $scale_fwht_inv (local.get $c))
    (call $sum_array (local.get $c))
  )

  ;; --------------------------------------------------------------------------
  ;; Main exported benchmark
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $h i64)
    (local $sum_a i64)
    (local $sum_b i64)
    (local $expected_sum i64)
    (local $conv_sum i64)
    (local $k i32)

    ;; Zero-clear BUF_C via bulk-memory fill for clean idempotence
    (memory.fill (global.get $BUF_C) (i32.const 0) (global.get $BYTES))

    (local.set $h (i64.const 14695981039346656037))

    ;; Stage 1: Exact Subset Zeta -> Subset Mobius inversion identity check
    (local.set $sum_a (call $init_signal (global.get $BUF_A) (i32.const 0x13579BDF) (i32.const 1)))
    (memory.copy (global.get $BUF_ORIG) (global.get $BUF_A) (global.get $BYTES))
    (call $subset_zeta (global.get $BUF_A))
    (local.set $h (call $hash_array (global.get $BUF_A) (local.get $h)))
    (call $subset_mobius (global.get $BUF_A))
    (if (i32.eqz (call $arrays_equal (global.get $BUF_A) (global.get $BUF_ORIG)))
      (then (return (i64.const 0xDEAD0001)))
    )

    ;; Stage 2: Exact Superset Zeta -> Superset Mobius inversion identity check
    (call $superset_zeta (global.get $BUF_A))
    (local.set $h (call $hash_array (global.get $BUF_A) (local.get $h)))
    (call $superset_mobius (global.get $BUF_A))
    (if (i32.eqz (call $arrays_equal (global.get $BUF_A) (global.get $BUF_ORIG)))
      (then (return (i64.const 0xDEAD0002)))
    )

    ;; Stage 3: Execute OR, AND, and XOR convolutions via funcref table dispatch
    (local.set $k (i32.const 0))
    (loop $conv_loop
      (local.set $sum_a
        (call $init_signal
          (global.get $BUF_A)
          (i32.add (i32.const 0x2468ACE1) (i32.mul (local.get $k) (i32.const 0x9E3779B9)))
          (local.get $k)
        )
      )
      (local.set $sum_b
        (call $init_signal
          (global.get $BUF_B)
          (i32.add (i32.const 0xFDB97531) (i32.mul (local.get $k) (i32.const 0x7F4A7C15)))
          (i32.add (local.get $k) (i32.const 2))
        )
      )
      (local.set $expected_sum (i64.mul (local.get $sum_a) (local.get $sum_b)))

      (local.set $conv_sum
        (call_indirect $kernels (type $conv_sig)
          (global.get $BUF_A)
          (global.get $BUF_B)
          (global.get $BUF_C)
          (local.get $k)
        )
      )

      ;; Verify sum-conservation invariant: sum(A * B) == sum(A) * sum(B)
      (if (i64.ne (local.get $conv_sum) (local.get $expected_sum))
        (then (return (i64.add (i64.const 0xDEAD0010) (i64.extend_i32_u (local.get $k)))))
      )

      (local.set $h (call $fnv64 (local.get $h) (local.get $conv_sum)))
      (local.set $h (call $hash_array (global.get $BUF_C) (local.get $h)))

      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br_if $conv_loop (i32.lt_u (local.get $k) (i32.const 3)))
    )

    (local.get $h)
  )
)
