(module
  (import "main" "memory" (memory $m0 i64 64))

  ;; Dedicated memory64 secondary memory storing the N x N symmetric normalized
  ;; affinity matrix A = D^{-1/2} W D^{-1/2} (N <= 256 -> 256*256*4 = 262144 bytes).
  (memory $spec_mem (export "spec_mem") i64 8 16)

  ;; Zero-fill N*N floats in $spec_mem for idempotent benchmark invocations
  (func (export "spec_mem_reset") (param $n i64)
    (local $bytes i64)
    (local.set $bytes (i64.mul (i64.mul (local.get $n) (local.get $n)) (i64.const 4)))
    (memory.fill $spec_mem (i64.const 0) (i32.const 0) (local.get $bytes))
  )

  ;; Copy row `row_idx` (n f32 values) from primary memory $m0 into $spec_mem
  (func (export "spec_mem_store_row") (param $row_idx i64) (param $n i64) (param $src_ptr i64)
    (local $dst i64)
    (local $bytes i64)
    (local.set $bytes (i64.mul (local.get $n) (i64.const 4)))
    (local.set $dst (i64.mul (local.get $row_idx) (local.get $bytes)))
    (memory.copy $spec_mem $m0 (local.get $dst) (local.get $src_ptr) (local.get $bytes))
  )

  ;; Apply symmetric degree normalization A[i,j] = inv_sqrt_d[i] * W[i,j] * inv_sqrt_d[j]
  ;; directly inside $spec_mem using $m0's inv_sqrt_d vector and SIMD4 multiplication.
  (func (export "spec_mem_normalize_sym") (param $n i64) (param $inv_d_ptr i64)
    (local $i i64)
    (local $j i64)
    (local $row_off i64)
    (local $row_bytes i64)
    (local $di v128)
    (local $dj v128)
    (local $wij v128)

    (local.set $row_bytes (i64.mul (local.get $n) (i64.const 4)))
    (local.set $i (i64.const 0))
    (block $idone
      (loop $iloop
        (br_if $idone (i64.ge_u (local.get $i) (local.get $n)))
        (local.set $row_off (i64.mul (local.get $i) (local.get $row_bytes)))
        (local.set $di (f32x4.splat (f32.load $m0 (i64.add (local.get $inv_d_ptr) (i64.mul (local.get $i) (i64.const 4))))))

        (local.set $j (i64.const 0))
        (block $jdone
          (loop $jloop
            (br_if $jdone (i64.ge_u (local.get $j) (local.get $n)))
            (local.set $wij (v128.load $spec_mem (i64.add (local.get $row_off) (i64.mul (local.get $j) (i64.const 4)))))
            (local.set $dj (v128.load $m0 (i64.add (local.get $inv_d_ptr) (i64.mul (local.get $j) (i64.const 4)))))
            (local.set $wij (f32x4.mul (f32x4.mul (local.get $wij) (local.get $di)) (local.get $dj)))
            (v128.store $spec_mem (i64.add (local.get $row_off) (i64.mul (local.get $j) (i64.const 4))) (local.get $wij))
            (local.set $j (i64.add (local.get $j) (i64.const 4)))
            (br $jloop)
          )
        )
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $iloop)
      )
    )
  )

  ;; Compute y = A * v reading matrix A from $spec_mem and vector v from $m0,
  ;; accumulating lanes with Wasm 3.0 `f32x4.relaxed_madd` and storing y into $m0.
  ;; Assumes n is a multiple of 4.
  (func (export "spec_mem_matvec") (param $n i64) (param $v_ptr i64) (param $y_ptr i64)
    (local $i i64)
    (local $j i64)
    (local $row_off i64)
    (local $row_bytes i64)
    (local $acc v128)
    (local $va v128)
    (local $vv v128)
    (local $sum f32)

    (local.set $row_bytes (i64.mul (local.get $n) (i64.const 4)))
    (local.set $i (i64.const 0))
    (block $idone
      (loop $iloop
        (br_if $idone (i64.ge_u (local.get $i) (local.get $n)))
        (local.set $row_off (i64.mul (local.get $i) (local.get $row_bytes)))
        (local.set $acc (f32x4.splat (f32.const 0.0)))

        (local.set $j (i64.const 0))
        (block $jdone
          (loop $jloop
            (br_if $jdone (i64.ge_u (local.get $j) (local.get $n)))
            (local.set $va (v128.load $spec_mem (i64.add (local.get $row_off) (i64.mul (local.get $j) (i64.const 4)))))
            (local.set $vv (v128.load $m0 (i64.add (local.get $v_ptr) (i64.mul (local.get $j) (i64.const 4)))))
            (local.set $acc (f32x4.relaxed_madd (local.get $va) (local.get $vv) (local.get $acc)))
            (local.set $j (i64.add (local.get $j) (i64.const 4)))
            (br $jloop)
          )
        )

        (local.set $sum
          (f32.add
            (f32.add (f32x4.extract_lane 0 (local.get $acc)) (f32x4.extract_lane 1 (local.get $acc)))
            (f32.add (f32x4.extract_lane 2 (local.get $acc)) (f32x4.extract_lane 3 (local.get $acc)))))
        (f32.store $m0 (i64.add (local.get $y_ptr) (i64.mul (local.get $i) (i64.const 4))) (local.get $sum))

        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $iloop)
      )
    )
  )

  ;; Read row `row_idx` from $spec_mem into $m0 (used to evaluate Normalized Cut).
  (func (export "spec_mem_load_row") (param $row_idx i64) (param $n i64) (param $dst_ptr i64)
    (local $src i64)
    (local $bytes i64)
    (local.set $bytes (i64.mul (local.get $n) (i64.const 4)))
    (local.set $src (i64.mul (local.get $row_idx) (local.get $bytes)))
    (memory.copy $m0 $spec_mem (local.get $dst_ptr) (local.get $src) (local.get $bytes))
  )
)
