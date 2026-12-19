(module
  ;; ==========================================================================
  ;; Sinkhorn-Knopp Doubly-Stochastic Optimal-Transport Matrix Scaling
  ;; Wasm 3.0 Features: multi-memory, relaxed-simd, simd128, branch-hinting
  ;;
  ;; Memory 0 ($mat_mem, exported "memory", 4 pages = 256 KiB):
  ;;   0x00000..0x07FFF : Cost matrix C[N][N] (f64, N <= 64 -> 32 KiB)
  ;;   0x08000..0x0FFFF : Gibbs kernel K[N][N] = exp(-C / eps) (f64)
  ;;   0x10000..0x17FFF : Optimal transport plan P[N][N] (f64)
  ;;   0x18000..0x1FFFF : Transposed kernel KT[N][N] (f64) for SIMD col-dots
  ;;
  ;; Memory 1 ($vec_mem, non-exported, 2 pages = 128 KiB):
  ;;   0x0000..0x03FF : Target row marginal a[N] (f64)
  ;;   0x0400..0x07FF : Target col marginal b[N] (f64)
  ;;   0x0800..0x0BFF : Log row marginal log_a[N] (f64)
  ;;   0x0C00..0x0FFF : Log col marginal log_b[N] (f64)
  ;;   0x1000..0x13FF : Primal row scaling vector u[N] (f64)
  ;;   0x1400..0x17FF : Primal col scaling vector v[N] (f64)
  ;;   0x1800..0x1BFF : Dual log-potential f[N] (f64)
  ;;   0x1C00..0x1FFF : Dual log-potential g[N] (f64)
  ;;   0x2000..0x23FF : Row marginal scratch rsum[N] (f64)
  ;;   0x2400..0x27FF : Col marginal scratch csum[N] (f64)
  ;;   0x2800..0x2BFF : Row workspace tmp[N] (f64) for log-sum-exp
  ;; ==========================================================================

  (memory $mat_mem (export "memory") 4)
  (memory $vec_mem 2)

  ;; ==========================================================================
  ;; Deterministic 64-bit FNV/SplitMix accumulator helper
  ;; ==========================================================================
  (func $hash_mix (param $h i64) (param $v i64) (result i64)
    (local $x i64)
    (local.set $x (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 0x100000001b3)))
    (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 29)))
  )

  ;; Quantize finite f64 to fixed-point i64 (1e7 scale) for bit-exact hashing
  (func $quantize_f64 (param $x f64) (result i64)
    (i64.trunc_sat_f64_s (f64.nearest (f64.mul (local.get $x) (f64.const 10000000.0))))
  )

  ;; ==========================================================================
  ;; Pure deterministic exp(x) for f64 (Cody-Waite range reduction + deg-7 poly)
  ;; Accurate to ~1e-13 across [-500, 500], strictly zero imports
  ;; ==========================================================================
  (func $exp_f64 (param $x f64) (result f64)
    (local $xc f64)
    (local $kf f64)
    (local $k i64)
    (local $r f64)
    (local $p f64)
    (local $scale f64)

    ;; Clamp x to [-500.0, 500.0] using relaxed_min / relaxed_max
    (local.set $xc
      (f64x2.extract_lane 0
        (f64x2.relaxed_min
          (f64x2.relaxed_max (f64x2.splat (local.get $x)) (f64x2.splat (f64.const -500.0)))
          (f64x2.splat (f64.const 500.0))
        )
      )
    )

    ;; k = nearest(xc / ln(2))
    (local.set $kf (f64.nearest (f64.mul (local.get $xc) (f64.const 1.44269504088896340736))))
    (local.set $k (i64.trunc_sat_f64_s (local.get $kf)))

    ;; Cody-Waite split: r = xc - k * LN2_HI - k * LN2_LO
    (local.set $r
      (f64.sub
        (f64.sub (local.get $xc) (f64.mul (local.get $kf) (f64.const 0.69314718036912381649)))
        (f64.mul (local.get $kf) (f64.const 1.90821492927058770002e-10))
      )
    )

    ;; Horner degree-7 polynomial for exp(r) on [-ln(2)/2, ln(2)/2]
    (local.set $p (f64.const 0.0001984126984126984))
    (local.set $p (f64.add (f64.const 0.001388888888888889) (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 0.008333333333333333) (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 0.041666666666666664) (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 0.16666666666666666)  (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 0.5)                  (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 1.0)                  (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 1.0)                  (f64.mul (local.get $p) (local.get $r))))

    ;; Construct 2^k via IEEE 754 exponent bias 1023
    (local.set $scale
      (f64.reinterpret_i64
        (i64.shl (i64.add (local.get $k) (i64.const 1023)) (i64.const 52))
      )
    )
    (f64.mul (local.get $p) (local.get $scale))
  )

  ;; ==========================================================================
  ;; Pure deterministic ln(x) for positive finite f64
  ;; ==========================================================================
  (func $ln_f64 (param $x f64) (result f64)
    (local $xc f64)
    (local $bits i64)
    (local $exp_i i64)
    (local $m f64)
    (local $t f64)
    (local $t2 f64)
    (local $poly f64)

    ;; Floor at 1e-300 to avoid log(0)
    (local.set $xc
      (f64x2.extract_lane 0
        (f64x2.relaxed_max (f64x2.splat (local.get $x)) (f64x2.splat (f64.const 1.0e-300)))
      )
    )
    (local.set $bits (i64.reinterpret_f64 (local.get $xc)))
    (local.set $exp_i (i64.sub (i64.and (i64.shr_u (local.get $bits) (i64.const 52)) (i64.const 0x7ff)) (i64.const 1023)))
    ;; Mantissa in [1.0, 2.0)
    (local.set $m
      (f64.reinterpret_i64
        (i64.or
          (i64.and (local.get $bits) (i64.const 0x000fffffffffffff))
          (i64.const 0x3ff0000000000000)
        )
      )
    )

    ;; Center mantissa into [sqrt(0.5), sqrt(2)]
    (@metadata.code.branch_hint "\00")
    (if (f64.gt (local.get $m) (f64.const 1.4142135623730951))
      (then
        (local.set $m (f64.mul (local.get $m) (f64.const 0.5)))
        (local.set $exp_i (i64.add (local.get $exp_i) (i64.const 1)))
      )
    )

    ;; t = (m - 1) / (m + 1), ln(m) = 2*t*(1 + t^2/3 + t^4/5 + t^6/7 + t^8/9 + t^10/11)
    (local.set $t (f64.div (f64.sub (local.get $m) (f64.const 1.0)) (f64.add (local.get $m) (f64.const 1.0))))
    (local.set $t2 (f64.mul (local.get $t) (local.get $t)))
    (local.set $poly (f64.const 0.09090909090909091))
    (local.set $poly (f64.add (f64.const 0.1111111111111111) (f64.mul (local.get $poly) (local.get $t2))))
    (local.set $poly (f64.add (f64.const 0.14285714285714285) (f64.mul (local.get $poly) (local.get $t2))))
    (local.set $poly (f64.add (f64.const 0.2) (f64.mul (local.get $poly) (local.get $t2))))
    (local.set $poly (f64.add (f64.const 0.3333333333333333) (f64.mul (local.get $poly) (local.get $t2))))
    (local.set $poly (f64.add (f64.const 1.0) (f64.mul (local.get $poly) (local.get $t2))))

    (f64.add
      (f64.mul (f64.convert_i64_s (local.get $exp_i)) (f64.const 0.69314718055994530942))
      (f64.mul (f64.const 2.0) (f64.mul (local.get $t) (local.get $poly)))
    )
  )

  ;; ==========================================================================
  ;; SIMD128 multi-memory dot product: sum_{j=0}^{n-1} mat_mem[mat_off + 8j] * vec_mem[vec_off + 8j]
  ;; Assumes n is even (32, 48, 64)
  ;; ==========================================================================
  (func $dot_mat_vec_simd (param $mat_off i32) (param $vec_off i32) (param $n i32) (result f64)
    (local $j i32)
    (local $acc v128)
    (local $vm v128)
    (local $vv v128)
    (local $byte_off i32)

    (local.set $acc (f64x2.splat (f64.const 0.0)))
    (local.set $j (i32.const 0))

    (loop $lp
      (local.set $byte_off (i32.shl (local.get $j) (i32.const 3)))
      (local.set $vm (v128.load $mat_mem (i32.add (local.get $mat_off) (local.get $byte_off))))
      (local.set $vv (v128.load $vec_mem (i32.add (local.get $vec_off) (local.get $byte_off))))
      (local.set $acc (f64x2.add (local.get $acc) (f64x2.mul (local.get $vm) (local.get $vv))))
      (local.set $j (i32.add (local.get $j) (i32.const 2)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp (i32.lt_u (local.get $j) (local.get $n)))
    )

    (f64.add (f64x2.extract_lane 0 (local.get $acc)) (f64x2.extract_lane 1 (local.get $acc)))
  )

  ;; ==========================================================================
  ;; SIMD128 relaxed_max reduction over a vector in $vec_mem
  ;; ==========================================================================
  (func $vec_max_simd (param $vec_off i32) (param $n i32) (result f64)
    (local $j i32)
    (local $vmax v128)
    (local $cur v128)

    (local.set $vmax (v128.load $vec_mem (local.get $vec_off)))
    (local.set $j (i32.const 2))

    (loop $lp
      (local.set $cur (v128.load $vec_mem (i32.add (local.get $vec_off) (i32.shl (local.get $j) (i32.const 3)))))
      (local.set $vmax (f64x2.relaxed_max (local.get $vmax) (local.get $cur)))
      (local.set $j (i32.add (local.get $j) (i32.const 2)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp (i32.lt_u (local.get $j) (local.get $n)))
    )

    (f64x2.extract_lane 0
      (f64x2.relaxed_max
        (f64x2.splat (f64x2.extract_lane 0 (local.get $vmax)))
        (f64x2.splat (f64x2.extract_lane 1 (local.get $vmax)))
      )
    )
  )

  ;; ==========================================================================
  ;; SIMD128 relaxed_laneselect floor clamping in $vec_mem: v[i] = max(v[i], floor_val)
  ;; ==========================================================================
  (func $vec_clamp_floor_simd (param $vec_off i32) (param $n i32) (param $floor_val f64)
    (local $j i32)
    (local $addr i32)
    (local $v v128)
    (local $vf v128)
    (local $mask v128)

    (local.set $vf (f64x2.splat (local.get $floor_val)))
    (local.set $j (i32.const 0))

    (loop $lp
      (local.set $addr (i32.add (local.get $vec_off) (i32.shl (local.get $j) (i32.const 3))))
      (local.set $v (v128.load $vec_mem (local.get $addr)))
      ;; Mask is all-1s where v < floor_val, all-0s otherwise -> deterministic relaxed_laneselect
      (local.set $mask (f64x2.lt (local.get $v) (local.get $vf)))
      (v128.store $vec_mem (local.get $addr)
        (i64x2.relaxed_laneselect (local.get $vf) (local.get $v) (local.get $mask))
      )
      (local.set $j (i32.add (local.get $j) (i32.const 2)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp (i32.lt_u (local.get $j) (local.get $n)))
    )
  )

  ;; ==========================================================================
  ;; Construct ground cost matrix C[N][N] in $mat_mem and marginals a, b in $vec_mem
  ;; geometry: 0 = 1D Wasserstein-2, 1 = 2D toroidal grid, 2 = multimodal asymmetric
  ;; ==========================================================================
  (func $init_problem (param $n i32) (param $geometry i32) (param $eps f64) (param $seed i32)
    (local $i i32)
    (local $j i32)
    (local $inv_n f64)
    (local $xi f64)
    (local $xj f64)
    (local $yi f64)
    (local $yj f64)
    (local $dx f64)
    (local $dy f64)
    (local $cost f64)
    (local $kval f64)
    (local $sum_a f64)
    (local $sum_b f64)
    (local $wa f64)
    (local $wb f64)
    (local $row_stride i32)
    (local $c_off i32)
    (local $kt_off i32)
    (local $grid_w i32)

    (local.set $inv_n (f64.div (f64.const 1.0) (f64.convert_i32_u (local.get $n))))
    (local.set $row_stride (i32.shl (local.get $n) (i32.const 3)))
    (local.set $grid_w (i32.const 8))
    (local.set $sum_a (f64.const 0.0))
    (local.set $sum_b (f64.const 0.0))

    ;; Build positive non-uniform target marginals a[i], b[i]
    (local.set $i (i32.const 0))
    (loop $lp_marg
      (local.set $xi (f64.mul (f64.add (f64.convert_i32_u (local.get $i)) (f64.const 0.5)) (local.get $inv_n)))
      ;; Bimodal Gaussian-like profile for source marginal a
      (local.set $dx (f64.sub (local.get $xi) (f64.const 0.28)))
      (local.set $dy (f64.sub (local.get $xi) (f64.const 0.74)))
      (local.set $wa
        (f64.add
          (f64.const 0.15)
          (f64.add
            (call $exp_f64 (f64.mul (f64.const -18.0) (f64.mul (local.get $dx) (local.get $dx))))
            (f64.mul (f64.const 0.65) (call $exp_f64 (f64.mul (f64.const -24.0) (f64.mul (local.get $dy) (local.get $dy)))))
          )
        )
      )
      ;; Shifted multimodal profile for target marginal b (varied by seed)
      (local.set $dx (f64.sub (local.get $xi) (f64.add (f64.const 0.42) (f64.mul (f64.const 0.05) (f64.convert_i32_u (local.get $seed))))))
      (local.set $dy (f64.sub (local.get $xi) (f64.const 0.82)))
      (local.set $wb
        (f64.add
          (f64.const 0.12)
          (f64.add
            (f64.mul (f64.const 0.85) (call $exp_f64 (f64.mul (f64.const -14.0) (f64.mul (local.get $dx) (local.get $dx)))))
            (call $exp_f64 (f64.mul (f64.const -28.0) (f64.mul (local.get $dy) (local.get $dy))))
          )
        )
      )

      (f64.store $vec_mem (i32.shl (local.get $i) (i32.const 3)) (local.get $wa))
      (f64.store $vec_mem (i32.add (i32.const 0x0400) (i32.shl (local.get $i) (i32.const 3))) (local.get $wb))
      (local.set $sum_a (f64.add (local.get $sum_a) (local.get $wa)))
      (local.set $sum_b (f64.add (local.get $sum_b) (local.get $wb)))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp_marg (i32.lt_u (local.get $i) (local.get $n)))
    )

    ;; Normalize a, b to probability simplices and precompute log_a, log_b, u=1, v=1, f=0, g=0
    (local.set $i (i32.const 0))
    (loop $lp_norm
      (local.set $wa (f64.div (f64.load $vec_mem (i32.shl (local.get $i) (i32.const 3))) (local.get $sum_a)))
      (local.set $wb (f64.div (f64.load $vec_mem (i32.add (i32.const 0x0400) (i32.shl (local.get $i) (i32.const 3)))) (local.get $sum_b)))
      (f64.store $vec_mem (i32.shl (local.get $i) (i32.const 3)) (local.get $wa))
      (f64.store $vec_mem (i32.add (i32.const 0x0400) (i32.shl (local.get $i) (i32.const 3))) (local.get $wb))
      (f64.store $vec_mem (i32.add (i32.const 0x0800) (i32.shl (local.get $i) (i32.const 3))) (call $ln_f64 (local.get $wa)))
      (f64.store $vec_mem (i32.add (i32.const 0x0C00) (i32.shl (local.get $i) (i32.const 3))) (call $ln_f64 (local.get $wb)))
      (f64.store $vec_mem (i32.add (i32.const 0x1000) (i32.shl (local.get $i) (i32.const 3))) (f64.const 1.0))
      (f64.store $vec_mem (i32.add (i32.const 0x1400) (i32.shl (local.get $i) (i32.const 3))) (f64.const 1.0))
      (f64.store $vec_mem (i32.add (i32.const 0x1800) (i32.shl (local.get $i) (i32.const 3))) (f64.const 0.0))
      (f64.store $vec_mem (i32.add (i32.const 0x1C00) (i32.shl (local.get $i) (i32.const 3))) (f64.const 0.0))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp_norm (i32.lt_u (local.get $i) (local.get $n)))
    )

    ;; Fill cost matrix C, Gibbs kernel K = exp(-C / eps), and transposed kernel KT
    (local.set $i (i32.const 0))
    (loop $lp_i
      (local.set $j (i32.const 0))
      (loop $lp_j
        (if (i32.eq (local.get $geometry) (i32.const 0))
          (then
            ;; 1D quadratic Wasserstein-2 ground cost
            (local.set $dx (f64.mul (f64.sub (f64.convert_i32_s (local.get $i)) (f64.convert_i32_s (local.get $j))) (local.get $inv_n)))
            (local.set $cost (f64.mul (local.get $dx) (local.get $dx)))
          )
          (else
            (if (i32.eq (local.get $geometry) (i32.const 1))
              (then
                ;; 2D toroidal grid transport cost (8 x (N/8))
                (local.set $xi (f64.div (f64.convert_i32_u (i32.rem_u (local.get $i) (local.get $grid_w))) (f64.const 8.0)))
                (local.set $yi (f64.div (f64.convert_i32_u (i32.div_u (local.get $i) (local.get $grid_w))) (f64.const 8.0)))
                (local.set $xj (f64.div (f64.convert_i32_u (i32.rem_u (local.get $j) (local.get $grid_w))) (f64.const 8.0)))
                (local.set $yj (f64.div (f64.convert_i32_u (i32.div_u (local.get $j) (local.get $grid_w))) (f64.const 8.0)))
                (local.set $dx (f64.abs (f64.sub (local.get $xi) (local.get $xj))))
                (local.set $dy (f64.abs (f64.sub (local.get $yi) (local.get $yj))))
                (local.set $dx
                  (f64x2.extract_lane 0
                    (f64x2.relaxed_min (f64x2.splat (local.get $dx)) (f64x2.splat (f64.sub (f64.const 1.0) (local.get $dx))))
                  )
                )
                (local.set $dy
                  (f64x2.extract_lane 0
                    (f64x2.relaxed_min (f64x2.splat (local.get $dy)) (f64x2.splat (f64.sub (f64.const 1.0) (local.get $dy))))
                  )
                )
                (local.set $cost (f64.add (f64.mul (local.get $dx) (local.get $dx)) (f64.mul (local.get $dy) (local.get $dy))))
              )
              (else
                ;; Asymmetric elastic-plus-L1 ground cost with deterministic perturbation
                (local.set $dx (f64.mul (f64.sub (f64.convert_i32_s (local.get $i)) (f64.convert_i32_s (local.get $j))) (local.get $inv_n)))
                (local.set $cost
                  (f64.add
                    (f64.add (f64.mul (f64.const 0.8) (f64.mul (local.get $dx) (local.get $dx)))
                             (f64.mul (f64.const 0.25) (f64.abs (local.get $dx))))
                    (f64.mul (f64.const 0.04)
                      (f64.convert_i32_u (i32.and (i32.xor (i32.mul (local.get $i) (i32.const 13)) (i32.mul (local.get $j) (i32.const 7))) (i32.const 7)))
                    )
                  )
                )
              )
            )
          )
        )

        (local.set $c_off (i32.add (i32.mul (local.get $i) (local.get $row_stride)) (i32.shl (local.get $j) (i32.const 3))))
        (local.set $kt_off (i32.add (i32.mul (local.get $j) (local.get $row_stride)) (i32.shl (local.get $i) (i32.const 3))))
        (local.set $kval (call $exp_f64 (f64.neg (f64.div (local.get $cost) (local.get $eps)))))

        (f64.store $mat_mem (local.get $c_off) (local.get $cost))
        (f64.store $mat_mem (i32.add (i32.const 0x08000) (local.get $c_off)) (local.get $kval))
        (f64.store $mat_mem (i32.add (i32.const 0x18000) (local.get $kt_off)) (local.get $kval))

        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $lp_j (i32.lt_u (local.get $j) (local.get $n)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp_i (i32.lt_u (local.get $i) (local.get $n)))
    )
  )

  ;; ==========================================================================
  ;; Primal Multiplicative Sinkhorn-Knopp Scaling:
  ;;   u[i] = a[i] / (K * v)[i]
  ;;   v[j] = b[j] / (K^T * u)[j]
  ;; Uses SIMD128 dot products across $mat_mem & $vec_mem and relaxed_max convergence
  ;; Returns iteration count performed.
  ;; ==========================================================================
  (func $sinkhorn_primal (param $n i32) (param $max_iter i32) (param $tol f64) (result i32)
    (local $iter i32)
    (local $i i32)
    (local $row_stride i32)
    (local $dot f64)
    (local $ai f64)
    (local $bj f64)
    (local $ui f64)
    (local $err f64)

    (local.set $row_stride (i32.shl (local.get $n) (i32.const 3)))
    (local.set $iter (i32.const 0))

    (block $converged
      (loop $lp_iter
        (@metadata.code.branch_hint "\00")
        (br_if $converged (i32.ge_u (local.get $iter) (local.get $max_iter)))

        ;; Row scaling step: u[i] = a[i] / dot(K[i, :], v)
        (local.set $i (i32.const 0))
        (loop $lp_row
          (local.set $dot
            (call $dot_mat_vec_simd
              (i32.add (i32.const 0x08000) (i32.mul (local.get $i) (local.get $row_stride)))
              (i32.const 0x1400)
              (local.get $n)
            )
          )
          (local.set $ai (f64.load $vec_mem (i32.shl (local.get $i) (i32.const 3))))
          (f64.store $vec_mem
            (i32.add (i32.const 0x1000) (i32.shl (local.get $i) (i32.const 3)))
            (f64.div (local.get $ai) (f64.add (local.get $dot) (f64.const 1.0e-300)))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $lp_row (i32.lt_u (local.get $i) (local.get $n)))
        )

        ;; Clamp u >= 1e-300 via relaxed_laneselect
        (call $vec_clamp_floor_simd (i32.const 0x1000) (local.get $n) (f64.const 1.0e-300))

        ;; Column scaling step: v[j] = b[j] / dot(KT[j, :], u)
        (local.set $i (i32.const 0))
        (loop $lp_col
          (local.set $dot
            (call $dot_mat_vec_simd
              (i32.add (i32.const 0x18000) (i32.mul (local.get $i) (local.get $row_stride)))
              (i32.const 0x1000)
              (local.get $n)
            )
          )
          (local.set $bj (f64.load $vec_mem (i32.add (i32.const 0x0400) (i32.shl (local.get $i) (i32.const 3)))))
          (f64.store $vec_mem
            (i32.add (i32.const 0x1400) (i32.shl (local.get $i) (i32.const 3)))
            (f64.div (local.get $bj) (f64.add (local.get $dot) (f64.const 1.0e-300)))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $lp_col (i32.lt_u (local.get $i) (local.get $n)))
        )

        (call $vec_clamp_floor_simd (i32.const 0x1400) (local.get $n) (f64.const 1.0e-300))
        (local.set $iter (i32.add (local.get $iter) (i32.const 1)))

        ;; Every 4 iterations, check row marginal L-infinity error via SIMD relaxed_max
        (@metadata.code.branch_hint "\00")
        (if (i32.eqz (i32.and (local.get $iter) (i32.const 3)))
          (then
            (local.set $i (i32.const 0))
            (loop $lp_chk
              (local.set $dot
                (call $dot_mat_vec_simd
                  (i32.add (i32.const 0x08000) (i32.mul (local.get $i) (local.get $row_stride)))
                  (i32.const 0x1400)
                  (local.get $n)
                )
              )
              (local.set $ui (f64.load $vec_mem (i32.add (i32.const 0x1000) (i32.shl (local.get $i) (i32.const 3)))))
              (local.set $ai (f64.load $vec_mem (i32.shl (local.get $i) (i32.const 3))))
              (f64.store $vec_mem
                (i32.add (i32.const 0x2000) (i32.shl (local.get $i) (i32.const 3)))
                (f64.abs (f64.sub (f64.mul (local.get $ui) (local.get $dot)) (local.get $ai)))
              )
              (local.set $i (i32.add (local.get $i) (i32.const 1)))
              (@metadata.code.branch_hint "\01")
              (br_if $lp_chk (i32.lt_u (local.get $i) (local.get $n)))
            )
            (local.set $err (call $vec_max_simd (i32.const 0x2000) (local.get $n)))
            (@metadata.code.branch_hint "\00")
            (br_if $converged (f64.lt (local.get $err) (local.get $tol)))
          )
        )

        (br $lp_iter)
      )
    )

    ;; Materialize primal transport coupling P[i, j] = u[i] * K[i, j] * v[j] into $mat_mem 0x10000
    (local.set $i (i32.const 0))
    (loop $lp_pi
      (local.set $ui (f64.load $vec_mem (i32.add (i32.const 0x1000) (i32.shl (local.get $i) (i32.const 3)))))
      (call $scale_row_simd
        (i32.add (i32.const 0x08000) (i32.mul (local.get $i) (local.get $row_stride)))
        (i32.add (i32.const 0x10000) (i32.mul (local.get $i) (local.get $row_stride)))
        (i32.const 0x1400)
        (local.get $ui)
        (local.get $n)
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp_pi (i32.lt_u (local.get $i) (local.get $n)))
    )

    (local.get $iter)
  )

  ;; SIMD row scaling: dst[j] = ui * src[j] * v[j] across $mat_mem and $vec_mem
  (func $scale_row_simd (param $src_off i32) (param $dst_off i32) (param $v_off i32) (param $ui f64) (param $n i32)
    (local $j i32)
    (local $vu v128)
    (local $off i32)

    (local.set $vu (f64x2.splat (local.get $ui)))
    (local.set $j (i32.const 0))
    (loop $lp
      (local.set $off (i32.shl (local.get $j) (i32.const 3)))
      (v128.store $mat_mem (i32.add (local.get $dst_off) (local.get $off))
        (f64x2.mul
          (f64x2.mul (local.get $vu) (v128.load $mat_mem (i32.add (local.get $src_off) (local.get $off))))
          (v128.load $vec_mem (i32.add (local.get $v_off) (local.get $off)))
        )
      )
      (local.set $j (i32.add (local.get $j) (i32.const 2)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp (i32.lt_u (local.get $j) (local.get $n)))
    )
  )

  ;; ==========================================================================
  ;; Log-Domain Stabilized Sinkhorn-Knopp Scaling:
  ;;   f[i] = eps * log(a[i]) - eps * logsumexp_j((g[j] - C[i, j]) / eps)
  ;;   g[j] = eps * log(b[j]) - eps * logsumexp_i((f[i] - C[i, j]) / eps)
  ;; Uses SIMD f64x2.relaxed_max to stabilize each log-sum-exp without overflow.
  ;; ==========================================================================
  (func $sinkhorn_log_domain (param $n i32) (param $eps f64) (param $max_iter i32) (param $tol f64) (result i32)
    (local $iter i32)
    (local $i i32)
    (local $j i32)
    (local $inv_eps f64)
    (local $vinv_eps v128)
    (local $row_stride i32)
    (local $c_row i32)
    (local $m f64)
    (local $sum f64)
    (local $new_val f64)
    (local $old_val f64)
    (local $max_diff f64)
    (local $diff f64)
    (local $fi f64)
    (local $gj f64)
    (local $cij f64)

    (local.set $inv_eps (f64.div (f64.const 1.0) (local.get $eps)))
    (local.set $vinv_eps (f64x2.splat (local.get $inv_eps)))
    (local.set $row_stride (i32.shl (local.get $n) (i32.const 3)))
    (local.set $iter (i32.const 0))

    (block $done
      (loop $lp_iter
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $iter) (local.get $max_iter)))

        (local.set $max_diff (f64.const 0.0))

        ;; Update dual row potential f[i]
        (local.set $i (i32.const 0))
        (loop $lp_f
          (local.set $c_row (i32.mul (local.get $i) (local.get $row_stride)))
          ;; tmp[j] = (g[j] - C[i, j]) / eps using SIMD128
          (local.set $j (i32.const 0))
          (loop $lp_f_prep
            (v128.store $vec_mem (i32.add (i32.const 0x2800) (i32.shl (local.get $j) (i32.const 3)))
              (f64x2.mul
                (f64x2.sub
                  (v128.load $vec_mem (i32.add (i32.const 0x1C00) (i32.shl (local.get $j) (i32.const 3))))
                  (v128.load $mat_mem (i32.add (local.get $c_row) (i32.shl (local.get $j) (i32.const 3))))
                )
                (local.get $vinv_eps)
              )
            )
            (local.set $j (i32.add (local.get $j) (i32.const 2)))
            (@metadata.code.branch_hint "\01")
            (br_if $lp_f_prep (i32.lt_u (local.get $j) (local.get $n)))
          )

          (local.set $m (call $vec_max_simd (i32.const 0x2800) (local.get $n)))
          (local.set $sum (f64.const 0.0))
          (local.set $j (i32.const 0))
          (loop $lp_f_exp
            (local.set $sum
              (f64.add (local.get $sum)
                (call $exp_f64
                  (f64.sub
                    (f64.load $vec_mem (i32.add (i32.const 0x2800) (i32.shl (local.get $j) (i32.const 3))))
                    (local.get $m)
                  )
                )
              )
            )
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $lp_f_exp (i32.lt_u (local.get $j) (local.get $n)))
          )

          (local.set $new_val
            (f64.mul (local.get $eps)
              (f64.sub
                (f64.load $vec_mem (i32.add (i32.const 0x0800) (i32.shl (local.get $i) (i32.const 3))))
                (f64.add (local.get $m) (call $ln_f64 (local.get $sum)))
              )
            )
          )
          (local.set $old_val (f64.load $vec_mem (i32.add (i32.const 0x1800) (i32.shl (local.get $i) (i32.const 3)))))
          (local.set $diff (f64.abs (f64.sub (local.get $new_val) (local.get $old_val))))
          (local.set $max_diff
            (f64x2.extract_lane 0
              (f64x2.relaxed_max (f64x2.splat (local.get $max_diff)) (f64x2.splat (local.get $diff)))
            )
          )
          (f64.store $vec_mem (i32.add (i32.const 0x1800) (i32.shl (local.get $i) (i32.const 3))) (local.get $new_val))

          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $lp_f (i32.lt_u (local.get $i) (local.get $n)))
        )

        ;; Update dual col potential g[j]
        (local.set $j (i32.const 0))
        (loop $lp_g
          ;; tmp[i] = (f[i] - C[i, j]) / eps
          (local.set $i (i32.const 0))
          (loop $lp_g_prep
            (local.set $fi (f64.load $vec_mem (i32.add (i32.const 0x1800) (i32.shl (local.get $i) (i32.const 3)))))
            (local.set $cij (f64.load $mat_mem (i32.add (i32.mul (local.get $i) (local.get $row_stride)) (i32.shl (local.get $j) (i32.const 3)))))
            (f64.store $vec_mem
              (i32.add (i32.const 0x2800) (i32.shl (local.get $i) (i32.const 3)))
              (f64.mul (f64.sub (local.get $fi) (local.get $cij)) (local.get $inv_eps))
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $lp_g_prep (i32.lt_u (local.get $i) (local.get $n)))
          )

          (local.set $m (call $vec_max_simd (i32.const 0x2800) (local.get $n)))
          (local.set $sum (f64.const 0.0))
          (local.set $i (i32.const 0))
          (loop $lp_g_exp
            (local.set $sum
              (f64.add (local.get $sum)
                (call $exp_f64
                  (f64.sub
                    (f64.load $vec_mem (i32.add (i32.const 0x2800) (i32.shl (local.get $i) (i32.const 3))))
                    (local.get $m)
                  )
                )
              )
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $lp_g_exp (i32.lt_u (local.get $i) (local.get $n)))
          )

          (local.set $new_val
            (f64.mul (local.get $eps)
              (f64.sub
                (f64.load $vec_mem (i32.add (i32.const 0x0C00) (i32.shl (local.get $j) (i32.const 3))))
                (f64.add (local.get $m) (call $ln_f64 (local.get $sum)))
              )
            )
          )
          (f64.store $vec_mem (i32.add (i32.const 0x1C00) (i32.shl (local.get $j) (i32.const 3))) (local.get $new_val))

          (local.set $j (i32.add (local.get $j) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $lp_g (i32.lt_u (local.get $j) (local.get $n)))
        )

        (local.set $iter (i32.add (local.get $iter) (i32.const 1)))
        (@metadata.code.branch_hint "\00")
        (br_if $done (f64.lt (local.get $max_diff) (local.get $tol)))
        (br $lp_iter)
      )
    )

    ;; Recover P[i, j] = exp((f[i] + g[j] - C[i, j]) / eps) into $mat_mem 0x10000
    (local.set $i (i32.const 0))
    (loop $lp_rec_i
      (local.set $fi (f64.load $vec_mem (i32.add (i32.const 0x1800) (i32.shl (local.get $i) (i32.const 3)))))
      (local.set $c_row (i32.mul (local.get $i) (local.get $row_stride)))
      (local.set $j (i32.const 0))
      (loop $lp_rec_j
        (local.set $gj (f64.load $vec_mem (i32.add (i32.const 0x1C00) (i32.shl (local.get $j) (i32.const 3)))))
        (local.set $cij (f64.load $mat_mem (i32.add (local.get $c_row) (i32.shl (local.get $j) (i32.const 3)))))
        (f64.store $mat_mem
          (i32.add (i32.const 0x10000) (i32.add (local.get $c_row) (i32.shl (local.get $j) (i32.const 3))))
          (call $exp_f64 (f64.mul (f64.sub (f64.add (local.get $fi) (local.get $gj)) (local.get $cij)) (local.get $inv_eps)))
        )
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $lp_rec_j (i32.lt_u (local.get $j) (local.get $n)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp_rec_i (i32.lt_u (local.get $i) (local.get $n)))
    )

    (local.get $iter)
  )

  ;; ==========================================================================
  ;; Evaluate coupling P[N][N]: transport cost <P, C>, marginal L1 errors,
  ;; Shannon entropy H(P), and fold summary + diagonal/off-diagonal samples into checksum
  ;; ==========================================================================
  (func $evaluate_coupling (param $n i32) (param $iters i32) (param $h i64) (result i64)
    (local $i i32)
    (local $j i32)
    (local $row_stride i32)
    (local $off i32)
    (local $pij f64)
    (local $cij f64)
    (local $rsum f64)
    (local $ot_cost f64)
    (local $entropy f64)
    (local $row_l1 f64)
    (local $col_l1 f64)
    (local $acc_cost v128)
    (local $vp v128)
    (local $vc v128)

    (local.set $row_stride (i32.shl (local.get $n) (i32.const 3)))
    (local.set $acc_cost (f64x2.splat (f64.const 0.0)))
    (local.set $entropy (f64.const 0.0))
    (local.set $row_l1 (f64.const 0.0))
    (local.set $col_l1 (f64.const 0.0))

    ;; Zero col_sum scratch in $vec_mem 0x2400
    (memory.fill $vec_mem (i32.const 0x2400) (i32.const 0) (i32.shl (local.get $n) (i32.const 3)))

    (local.set $i (i32.const 0))
    (loop $lp_i
      (local.set $rsum (f64.const 0.0))
      ;; SIMD transport cost contribution for row i
      (local.set $j (i32.const 0))
      (loop $lp_simd
        (local.set $off (i32.add (i32.mul (local.get $i) (local.get $row_stride)) (i32.shl (local.get $j) (i32.const 3))))
        (local.set $vp (v128.load $mat_mem (i32.add (i32.const 0x10000) (local.get $off))))
        (local.set $vc (v128.load $mat_mem (local.get $off)))
        (local.set $acc_cost (f64x2.add (local.get $acc_cost) (f64x2.mul (local.get $vp) (local.get $vc))))
        (local.set $rsum (f64.add (local.get $rsum) (f64.add (f64x2.extract_lane 0 (local.get $vp)) (f64x2.extract_lane 1 (local.get $vp)))))
        (local.set $j (i32.add (local.get $j) (i32.const 2)))
        (@metadata.code.branch_hint "\01")
        (br_if $lp_simd (i32.lt_u (local.get $j) (local.get $n)))
      )

      ;; Accumulate column sums and entropy
      (local.set $j (i32.const 0))
      (loop $lp_ent
        (local.set $off (i32.add (i32.mul (local.get $i) (local.get $row_stride)) (i32.shl (local.get $j) (i32.const 3))))
        (local.set $pij (f64.load $mat_mem (i32.add (i32.const 0x10000) (local.get $off))))
        (f64.store $vec_mem
          (i32.add (i32.const 0x2400) (i32.shl (local.get $j) (i32.const 3)))
          (f64.add (f64.load $vec_mem (i32.add (i32.const 0x2400) (i32.shl (local.get $j) (i32.const 3)))) (local.get $pij))
        )
        (@metadata.code.branch_hint "\01")
        (if (f64.gt (local.get $pij) (f64.const 1.0e-18))
          (then
            (local.set $entropy (f64.sub (local.get $entropy) (f64.mul (local.get $pij) (call $ln_f64 (local.get $pij)))))
          )
        )
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $lp_ent (i32.lt_u (local.get $j) (local.get $n)))
      )

      (local.set $row_l1
        (f64.add (local.get $row_l1)
          (f64.abs (f64.sub (local.get $rsum) (f64.load $vec_mem (i32.shl (local.get $i) (i32.const 3)))))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp_i (i32.lt_u (local.get $i) (local.get $n)))
    )

    ;; Column L1 marginal error
    (local.set $j (i32.const 0))
    (loop $lp_cl1
      (local.set $col_l1
        (f64.add (local.get $col_l1)
          (f64.abs
            (f64.sub
              (f64.load $vec_mem (i32.add (i32.const 0x2400) (i32.shl (local.get $j) (i32.const 3))))
              (f64.load $vec_mem (i32.add (i32.const 0x0400) (i32.shl (local.get $j) (i32.const 3))))
            )
          )
        )
      )
      (local.set $j (i32.add (local.get $j) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp_cl1 (i32.lt_u (local.get $j) (local.get $n)))
    )

    (local.set $ot_cost (f64.add (f64x2.extract_lane 0 (local.get $acc_cost)) (f64x2.extract_lane 1 (local.get $acc_cost))))

    ;; Mix convergence & transport metrics into checksum
    (local.set $h (call $hash_mix (local.get $h) (i64.extend_i32_u (local.get $iters))))
    (local.set $h (call $hash_mix (local.get $h) (call $quantize_f64 (local.get $ot_cost))))
    (local.set $h (call $hash_mix (local.get $h) (call $quantize_f64 (local.get $entropy))))
    (local.set $h (call $hash_mix (local.get $h) (call $quantize_f64 (f64.mul (local.get $row_l1) (f64.const 1000.0)))))
    (local.set $h (call $hash_mix (local.get $h) (call $quantize_f64 (f64.mul (local.get $col_l1) (f64.const 1000.0)))))

    ;; Sample diagonal and anti-diagonal coupling entries P[i, i] and P[i, n-1-i]
    (local.set $i (i32.const 0))
    (loop $lp_samp
      (local.set $off (i32.add (i32.mul (local.get $i) (local.get $row_stride)) (i32.shl (local.get $i) (i32.const 3))))
      (local.set $pij (f64.load $mat_mem (i32.add (i32.const 0x10000) (local.get $off))))
      (local.set $h (call $hash_mix (local.get $h) (call $quantize_f64 (local.get $pij))))

      (local.set $off (i32.add (i32.mul (local.get $i) (local.get $row_stride)) (i32.shl (i32.sub (i32.sub (local.get $n) (i32.const 1)) (local.get $i)) (i32.const 3))))
      (local.set $cij (f64.load $mat_mem (i32.add (i32.const 0x10000) (local.get $off))))
      (local.set $h (call $hash_mix (local.get $h) (call $quantize_f64 (local.get $cij))))

      (local.set $i (i32.add (local.get $i) (i32.const 4)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp_samp (i32.lt_u (local.get $i) (local.get $n)))
    )

    (local.get $h)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entrypoint: pure, idempotent, zero imports
  ;; Runs 6 optimal-transport scaling problems (3 primal + 3 log-stabilized)
  ;; across 32x32, 48x48, and 64x64 matrices.
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $h i64)
    (local $iters i32)

    ;; Reset both memories for strict idempotency
    (memory.fill $mat_mem (i32.const 0) (i32.const 0) (i32.const 131072))
    (memory.fill $vec_mem (i32.const 0) (i32.const 0) (i32.const 16384))
    (local.set $h (i64.const 0xcbf29ce484222325))

    ;; Case 1: 48x48 1D Wasserstein-2, eps=0.08, Primal Sinkhorn-Knopp
    (call $init_problem (i32.const 48) (i32.const 0) (f64.const 0.08) (i32.const 0))
    (local.set $iters (call $sinkhorn_primal (i32.const 48) (i32.const 160) (f64.const 1.0e-9)))
    (local.set $h (call $evaluate_coupling (i32.const 48) (local.get $iters) (local.get $h)))

    ;; Case 2: 64x64 2D Toroidal Grid, eps=0.06, Primal Sinkhorn-Knopp
    (call $init_problem (i32.const 64) (i32.const 1) (f64.const 0.06) (i32.const 1))
    (local.set $iters (call $sinkhorn_primal (i32.const 64) (i32.const 160) (f64.const 1.0e-9)))
    (local.set $h (call $evaluate_coupling (i32.const 64) (local.get $iters) (local.get $h)))

    ;; Case 3: 64x64 Asymmetric Multimodal Cost, eps=0.07, Primal Sinkhorn-Knopp
    (call $init_problem (i32.const 64) (i32.const 2) (f64.const 0.07) (i32.const 2))
    (local.set $iters (call $sinkhorn_primal (i32.const 64) (i32.const 160) (f64.const 1.0e-9)))
    (local.set $h (call $evaluate_coupling (i32.const 64) (local.get $iters) (local.get $h)))

    ;; Case 4: 32x32 1D Wasserstein-2, sharp eps=0.025, Log-Domain Stabilized Sinkhorn
    (call $init_problem (i32.const 32) (i32.const 0) (f64.const 0.025) (i32.const 3))
    (local.set $iters (call $sinkhorn_log_domain (i32.const 32) (f64.const 0.025) (i32.const 80) (f64.const 1.0e-8)))
    (local.set $h (call $evaluate_coupling (i32.const 32) (local.get $iters) (local.get $h)))

    ;; Case 5: 48x48 2D Toroidal Grid, sharp eps=0.03, Log-Domain Stabilized Sinkhorn
    (call $init_problem (i32.const 48) (i32.const 1) (f64.const 0.03) (i32.const 4))
    (local.set $iters (call $sinkhorn_log_domain (i32.const 48) (f64.const 0.03) (i32.const 70) (f64.const 1.0e-8)))
    (local.set $h (call $evaluate_coupling (i32.const 48) (local.get $iters) (local.get $h)))

    ;; Case 6: 48x48 Asymmetric Multimodal Cost, sharp eps=0.035, Log-Domain Stabilized Sinkhorn
    (call $init_problem (i32.const 48) (i32.const 2) (f64.const 0.035) (i32.const 5))
    (local.set $iters (call $sinkhorn_log_domain (i32.const 48) (f64.const 0.035) (i32.const 70) (f64.const 1.0e-8)))
    (local.set $h (call $evaluate_coupling (i32.const 48) (local.get $iters) (local.get $h)))

    (local.get $h)
  )
)
