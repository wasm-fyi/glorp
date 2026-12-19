;; IEEE-754 binary16 Weight-Dequantizing Transformer Decoder GEMV (Handwritten Wasm 2.0)
;;
;; Memory layout (24 pages = 1.5 MiB):
;;   0x000000 .. 0x0007FF : x[512]      f32 activation vector (2 KiB)
;;   0x000800 .. 0x000FFF : y[512]      f32 intermediate activation vector (2 KiB)
;;   0x001000 .. 0x0017FF : bias[512]   f32 projection bias vector (2 KiB)
;;   0x001800 .. 0x001FFF : resid[512]  f32 residual skip vector (2 KiB)
;;   0x002000 .. 0x081FFF : W_up[512x512]   packed IEEE-754 binary16 weights (512 KiB)
;;   0x082000 .. 0x101FFF : W_down[512x512] packed IEEE-754 binary16 weights (512 KiB)

(module
  (memory (export "memory") 24)

  ;; Branchless SIMD128 IEEE-754 binary16 -> binary32 conversion (4 lanes in parallel).
  ;; Handles exact signed zeros, all binary16 subnormals, all normals, and Inf/NaN.
  ;; Input:  $h4 = v128 with 4 u16 half-floats zero-extended in i32x4 lanes.
  ;; Output: v128 with 4 exact IEEE-754 f32 values.
  (func $fp16x4_to_f32x4 (param $h4 v128) (result v128)
    (local $sign v128)
    (local $exp v128)
    (local $mant_shl v128)
    (local $norm_val v128)
    (local $sub_val v128)
    (local $inf_val v128)
    (local $mag v128)

    ;; sign = (h & 0x8000) << 16
    (local.set $sign
      (i32x4.shl
        (v128.and (local.get $h4) (v128.const i32x4 0x8000 0x8000 0x8000 0x8000))
        (i32.const 16)))

    ;; exp = (h & 0x7C00) >> 10
    (local.set $exp
      (i32x4.shr_u
        (v128.and (local.get $h4) (v128.const i32x4 0x7C00 0x7C00 0x7C00 0x7C00))
        (i32.const 10)))

    ;; mant_shl = (h & 0x03FF) << 13
    (local.set $mant_shl
      (i32x4.shl
        (v128.and (local.get $h4) (v128.const i32x4 0x03FF 0x03FF 0x03FF 0x03FF))
        (i32.const 13)))

    ;; Normal numbers: ((exp + 112) << 23) | mant_shl
    (local.set $norm_val
      (v128.or
        (i32x4.shl
          (i32x4.add (local.get $exp) (v128.const i32x4 112 112 112 112))
          (i32.const 23))
        (local.get $mant_shl)))

    ;; Subnormals & zero: f32(0x38800000 | mant_shl) - 2^-14
    ;; For exp == 0, mant == 0 -> exact +0.0; mant != 0 -> exact mant * 2^-24
    (local.set $sub_val
      (f32x4.sub
        (v128.or (v128.const i32x4 0x38800000 0x38800000 0x38800000 0x38800000) (local.get $mant_shl))
        (v128.const f32x4 0x1p-14 0x1p-14 0x1p-14 0x1p-14)))

    ;; Inf & NaN: 0x7F800000 | mant_shl
    (local.set $inf_val
      (v128.or (v128.const i32x4 0x7F800000 0x7F800000 0x7F800000 0x7F800000) (local.get $mant_shl)))

    ;; Branchless lane selection: zero/subnormal vs normal vs inf/nan
    (local.set $mag
      (v128.bitselect
        (local.get $sub_val)
        (local.get $norm_val)
        (i32x4.eq (local.get $exp) (v128.const i32x4 0 0 0 0))))
    (local.set $mag
      (v128.bitselect
        (local.get $inf_val)
        (local.get $mag)
        (i32x4.eq (local.get $exp) (v128.const i32x4 31 31 31 31))))

    ;; Restore IEEE-754 sign bit
    (v128.or (local.get $sign) (local.get $mag))
  )

  ;; Deterministic xorshift32 PRNG step
  (func $xorshift32 (param $s i32) (result i32)
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 13))))
    (local.set $s (i32.xor (local.get $s) (i32.shr_u (local.get $s) (i32.const 17))))
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 5))))
    (local.get $s)
  )

  ;; Populate a packed u16 binary16 weight matrix (count elements at byte offset $base).
  ;; Generates well-conditioned transformer weights spanning exact zeros, binary16 subnormals
  ;; (exp == 0), and small normals (exp in 1..11 => magnitudes up to ~2^-4).
  (func $init_fp16_matrix (param $base i32) (param $count i32) (param $seed i32) (result i32)
    (local $ptr i32)
    (local $end i32)
    (local $r i32)
    (local $sign i32)
    (local $exp i32)
    (local $mant i32)
    (local $h i32)

    (local.set $ptr (local.get $base))
    (local.set $end (i32.add (local.get $base) (i32.shl (local.get $count) (i32.const 1))))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $ptr) (local.get $end)))

        (local.set $seed (call $xorshift32 (local.get $seed)))
        (local.set $r (local.get $seed))

        ;; sign bit in bit 15
        (local.set $sign (i32.and (local.get $r) (i32.const 0x8000)))
        ;; exponent in [0..11]: ~8% subnormal/zero, ~92% small normals
        (local.set $exp (i32.rem_u (i32.shr_u (local.get $r) (i32.const 16)) (i32.const 12)))
        ;; mantissa (10 bits), force occasional exact zero when exp==0 and (r & 3)==0
        (local.set $mant (i32.and (i32.shr_u (local.get $r) (i32.const 4)) (i32.const 0x03FF)))
        (if (i32.and (i32.eqz (local.get $exp)) (i32.eqz (i32.and (local.get $r) (i32.const 3))))
          (then (local.set $mant (i32.const 0))))

        (local.set $h
          (i32.or
            (local.get $sign)
            (i32.or (i32.shl (local.get $exp) (i32.const 10)) (local.get $mant))))
        (i32.store16 (local.get $ptr) (local.get $h))

        (local.set $ptr (i32.add (local.get $ptr) (i32.const 2)))
        (br $lp)
      )
    )
    (local.get $seed)
  )

  ;; Initialize input activation vector x[512] and bias[512] using sign-extension (i32.extend16_s)
  (func $init_vectors (param $seed i32) (result i32)
    (local $i i32)
    (local $s16 i32)
    (local $fx f32)
    (local $fb f32)

    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 512)))

        (local.set $seed (call $xorshift32 (local.get $seed)))
        ;; Sign-extend low 16 bits to [-32768, 32767], scale to [-1.0, 1.0]
        (local.set $s16 (i32.extend16_s (local.get $seed)))
        (local.set $fx (f32.mul (f32.convert_i32_s (local.get $s16)) (f32.const 0x1p-15)))
        (f32.store (i32.shl (local.get $i) (i32.const 2)) (local.get $fx))

        ;; Sign-extend high 16 bits for small bias in [-0.0625, 0.0625]
        (local.set $s16 (i32.extend16_s (i32.shr_u (local.get $seed) (i32.const 16))))
        (local.set $fb (f32.mul (f32.convert_i32_s (local.get $s16)) (f32.const 0x1p-19)))
        (f32.store (i32.add (i32.const 0x1000) (i32.shl (local.get $i) (i32.const 2))) (local.get $fb))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $seed)
  )

  ;; Packed FP16 GEMV kernel: out[0..M-1] = dequant_fp16(W[M x K]) * x[0..K-1]
  ;; Streams 8 packed binary16 weights (16 bytes) per SIMD128 load, dequantizes low/high
  ;; halves to f32x4, and accumulates into dual f32x4 accumulators.
  ;; Assumes K is a multiple of 8 (here M=512, K=512).
  (func $gemv_fp16_simd (param $w_base i32) (param $x_base i32) (param $out_base i32)
                        (param $m i32) (param $k i32)
    (local $row i32)
    (local $w_ptr i32)
    (local $x_ptr i32)
    (local $x_end i32)
    (local $acc0 v128)
    (local $acc1 v128)
    (local $raw8 v128)
    (local $w_lo v128)
    (local $w_hi v128)
    (local $sum4 v128)
    (local $dot f32)

    (local.set $w_ptr (local.get $w_base))
    (local.set $x_end (i32.add (local.get $x_base) (i32.shl (local.get $k) (i32.const 2))))
    (local.set $row (i32.const 0))

    (block $rows_done
      (loop $row_lp
        (br_if $rows_done (i32.ge_u (local.get $row) (local.get $m)))

        (local.set $acc0 (v128.const f32x4 0.0 0.0 0.0 0.0))
        (local.set $acc1 (v128.const f32x4 0.0 0.0 0.0 0.0))
        (local.set $x_ptr (local.get $x_base))

        (block $cols_done
          (loop $col_lp
            (br_if $cols_done (i32.ge_u (local.get $x_ptr) (local.get $x_end)))

            ;; Load 8 packed u16 weights (16 bytes)
            (local.set $raw8 (v128.load (local.get $w_ptr)))
            ;; Dequantize low 4 lanes & high 4 lanes from binary16 to binary32
            (local.set $w_lo (call $fp16x4_to_f32x4 (i32x4.extend_low_i16x8_u (local.get $raw8))))
            (local.set $w_hi (call $fp16x4_to_f32x4 (i32x4.extend_high_i16x8_u (local.get $raw8))))

            ;; Multiply-accumulate against 8 fp32 activations
            (local.set $acc0
              (f32x4.add
                (local.get $acc0)
                (f32x4.mul (local.get $w_lo) (v128.load (local.get $x_ptr)))))
            (local.set $acc1
              (f32x4.add
                (local.get $acc1)
                (f32x4.mul (local.get $w_hi) (v128.load offset=16 (local.get $x_ptr)))))

            (local.set $w_ptr (i32.add (local.get $w_ptr) (i32.const 16)))
            (local.set $x_ptr (i32.add (local.get $x_ptr) (i32.const 32)))
            (br $col_lp)
          )
        )

        ;; Horizontal reduction of 8 fp32 accumulator lanes
        (local.set $sum4 (f32x4.add (local.get $acc0) (local.get $acc1)))
        (local.set $dot
          (f32.add
            (f32.add (f32x4.extract_lane 0 (local.get $sum4)) (f32x4.extract_lane 1 (local.get $sum4)))
            (f32.add (f32x4.extract_lane 2 (local.get $sum4)) (f32x4.extract_lane 3 (local.get $sum4)))))

        (f32.store
          (i32.add (local.get $out_base) (i32.shl (local.get $row) (i32.const 2)))
          (local.get $dot))

        (local.set $row (i32.add (local.get $row) (i32.const 1)))
        (br $row_lp)
      )
    )
  )

  ;; Add bias + ReLU nonlinearity in-place on y[0..511] via SIMD128
  (func $bias_relu_512 (param $y_base i32) (param $b_base i32)
    (local $off i32)
    (local $v v128)
    (local.set $off (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $off) (i32.const 2048)))
        (local.set $v
          (f32x4.add
            (v128.load (i32.add (local.get $y_base) (local.get $off)))
            (v128.load (i32.add (local.get $b_base) (local.get $off)))))
        (v128.store
          (i32.add (local.get $y_base) (local.get $off))
          (f32x4.max (local.get $v) (v128.const f32x4 0.0 0.0 0.0 0.0)))
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br $lp)
      )
    )
  )

  ;; Residual add + RMSNorm on x[0..511]: x = rms_norm(resid + x)
  (func $residual_rmsnorm_512 (param $x_base i32) (param $res_base i32)
    (local $off i32)
    (local $v v128)
    (local $sq v128)
    (local $mean_sq f32)
    (local $inv_rms v128)

    (local.set $sq (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $off (i32.const 0))
    (block $sum_done
      (loop $sum_lp
        (br_if $sum_done (i32.ge_u (local.get $off) (i32.const 2048)))
        (local.set $v
          (f32x4.add
            (v128.load (i32.add (local.get $x_base) (local.get $off)))
            (v128.load (i32.add (local.get $res_base) (local.get $off)))))
        (v128.store (i32.add (local.get $x_base) (local.get $off)) (local.get $v))
        (local.set $sq (f32x4.add (local.get $sq) (f32x4.mul (local.get $v) (local.get $v))))
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br $sum_lp)
      )
    )

    (local.set $mean_sq
      (f32.mul
        (f32.add
          (f32.add (f32x4.extract_lane 0 (local.get $sq)) (f32x4.extract_lane 1 (local.get $sq)))
          (f32.add (f32x4.extract_lane 2 (local.get $sq)) (f32x4.extract_lane 3 (local.get $sq))))
        (f32.const 0x1p-9))) ;; / 512.0

    (local.set $inv_rms
      (f32x4.splat
        (f32.div (f32.const 1.0) (f32.sqrt (f32.add (local.get $mean_sq) (f32.const 1e-5))))))

    (local.set $off (i32.const 0))
    (block $norm_done
      (loop $norm_lp
        (br_if $norm_done (i32.ge_u (local.get $off) (i32.const 2048)))
        (v128.store
          (i32.add (local.get $x_base) (local.get $off))
          (f32x4.mul
            (v128.load (i32.add (local.get $x_base) (local.get $off)))
            (local.get $inv_rms)))
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br $norm_lp)
      )
    )
  )

  ;; Copy 2048 bytes (512 f32s) via SIMD128 vector moves
  (func $copy_vec_512 (param $dst i32) (param $src i32)
    (local $off i32)
    (local.set $off (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $off) (i32.const 2048)))
        (v128.store
          (i32.add (local.get $dst) (local.get $off))
          (v128.load (i32.add (local.get $src) (local.get $off))))
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br $lp)
      )
    )
  )

  ;; Quantize f32 vector with saturating float-to-int (i32.trunc_sat_f32_s) and fold into FNV-1a u64
  (func $hash_vec_512 (param $h i64) (param $base i32) (result i64)
    (local $off i32)
    (local $q i32)
    (local.set $off (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $off) (i32.const 2048)))
        (local.set $q
          (i32.trunc_sat_f32_s
            (f32.mul (f32.load (i32.add (local.get $base) (local.get $off))) (f32.const 16384.0))))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.extend_i32_u (local.get $q)))
            (i64.const 1099511628211)))
        (local.set $off (i32.add (local.get $off) (i32.const 4)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  ;; Exported pure, idempotent benchmark entry point.
  ;; Executes 12 autoregressive transformer decoder FFN GEMV steps over packed binary16 weights.
  (func (export "benchmark") (result i64)
    (local $seed i32)
    (local $step i32)
    (local $h i64)

    ;; Deterministically re-initialize weights and activations every call (idempotent)
    (local.set $seed (i32.const 0x5F3759DF))
    (local.set $seed (call $init_vectors (local.get $seed)))
    (local.set $seed (call $init_fp16_matrix (i32.const 0x002000) (i32.const 262144) (local.get $seed)))
    (local.set $seed (call $init_fp16_matrix (i32.const 0x082000) (i32.const 262144) (local.get $seed)))

    (local.set $h (i64.const 14695981039346656037))
    (local.set $step (i32.const 0))

    (block $steps_done
      (loop $step_lp
        (br_if $steps_done (i32.ge_u (local.get $step) (i32.const 12)))

        ;; Save residual skip x -> resid
        (call $copy_vec_512 (i32.const 0x1800) (i32.const 0x0000))

        ;; Up-projection GEMV: y = dequant(W_up) * x
        (call $gemv_fp16_simd
          (i32.const 0x002000) (i32.const 0x0000) (i32.const 0x0800)
          (i32.const 512) (i32.const 512))

        ;; Bias + ReLU nonlinearity
        (call $bias_relu_512 (i32.const 0x0800) (i32.const 0x1000))

        ;; Down-projection GEMV: x = dequant(W_down) * y
        (call $gemv_fp16_simd
          (i32.const 0x082000) (i32.const 0x0800) (i32.const 0x0000)
          (i32.const 512) (i32.const 512))

        ;; Residual add + RMSNorm
        (call $residual_rmsnorm_512 (i32.const 0x0000) (i32.const 0x1800))

        ;; Fold step output into checksum
        (local.set $h (call $hash_vec_512 (local.get $h) (i32.const 0x0000)))

        (local.set $step (i32.add (local.get $step) (i32.const 1)))
        (br $step_lp)
      )
    )

    (local.get $h)
  )
)
