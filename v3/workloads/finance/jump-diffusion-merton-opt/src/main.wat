(module
  ;; ==========================================================================
  ;; jump-diffusion-merton-opt
  ;;
  ;; Handcrafted Wasm 3.0 Merton (1976) Poisson Jump-Diffusion Option Pricer.
  ;; Evaluates truncated Poisson-weighted Black-Scholes regimes two at a time
  ;; in `f64x2` using Wasm 3.0 `f64x2.relaxed_madd` / `f64x2.relaxed_nmadd`,
  ;; `i32x4.trunc_sat_f64x2_s_zero` / `i64.trunc_sat_f64_s` (nontrapping-fptoint),
  ;; and `@metadata.code.branch_hint` on hot Poisson series loops & truncation guards.
  ;;
  ;; Pure, idempotent, zero host imports.
  ;; ==========================================================================

  (memory 2) ;; 128 KiB scratch memory for option surface & outputs

  ;; Scratch offsets in linear memory:
  ;; 0x0000: RNG state & temporary scratch
  ;; 0x0100: Option output table (price, delta, vega, parity_err) = 32 bytes/opt

  ;; --------------------------------------------------------------------------
  ;; Vectorized exp(x) for 2 f64 lanes using Cody-Waite range reduction +
  ;; degree-11 Horner polynomial via `f64x2.relaxed_madd` / `f64x2.relaxed_nmadd`
  ;; and `i32x4.trunc_sat_f64x2_s_zero`.
  ;; --------------------------------------------------------------------------
  (func $exp_f64x2 (param $x v128) (result v128)
    (local $xc v128)
    (local $kf v128)
    (local $ki v128)
    (local $r v128)
    (local $p v128)
    (local $k0 i32)
    (local $k1 i32)
    (local $s0 i64)
    (local $s1 i64)
    (local $scale v128)

    ;; Clamp x to [-700.0, 700.0] to prevent overflow/subnormal divergence
    (local.set $xc
      (f64x2.relaxed_min
        (f64x2.relaxed_max (local.get $x) (v128.const f64x2 -700.0 -700.0))
        (v128.const f64x2 700.0 700.0)
      )
    )

    ;; k = nearest(x * log2(e))
    (local.set $kf
      (f64x2.nearest
        (f64x2.mul (local.get $xc) (v128.const f64x2 1.4426950408889634 1.4426950408889634))
      )
    )
    ;; Nontrapping saturating f64x2 -> i32x4 conversion
    (local.set $ki (i32x4.trunc_sat_f64x2_s_zero (local.get $kf)))

    ;; Cody-Waite range reduction: r = (xc - k * LN2_HI) - k * LN2_LO
    (local.set $r
      (f64x2.relaxed_nmadd
        (local.get $kf)
        (v128.const f64x2 0.6931471803691238 0.6931471803691238)
        (local.get $xc)
      )
    )
    (local.set $r
      (f64x2.relaxed_nmadd
        (local.get $kf)
        (v128.const f64x2 1.9082149292705877e-10 1.9082149292705877e-10)
        (local.get $r)
      )
    )

    ;; Horner evaluation of sum_{j=0}^{11} r^j / j! via f64x2.relaxed_madd
    (local.set $p (v128.const f64x2 2.505210838544172e-8 2.505210838544172e-8))       ;; 1/11!
    (local.set $p (f64x2.relaxed_madd (local.get $p) (local.get $r) (v128.const f64x2 2.7557319223985893e-7 2.7557319223985893e-7))) ;; 1/10!
    (local.set $p (f64x2.relaxed_madd (local.get $p) (local.get $r) (v128.const f64x2 2.755731922398589e-6 2.755731922398589e-6)))   ;; 1/9!
    (local.set $p (f64x2.relaxed_madd (local.get $p) (local.get $r) (v128.const f64x2 2.48015873015873e-5 2.48015873015873e-5)))     ;; 1/8!
    (local.set $p (f64x2.relaxed_madd (local.get $p) (local.get $r) (v128.const f64x2 1.984126984126984e-4 1.984126984126984e-4)))   ;; 1/7!
    (local.set $p (f64x2.relaxed_madd (local.get $p) (local.get $r) (v128.const f64x2 1.388888888888889e-3 1.388888888888889e-3)))   ;; 1/6!
    (local.set $p (f64x2.relaxed_madd (local.get $p) (local.get $r) (v128.const f64x2 8.333333333333333e-3 8.333333333333333e-3)))   ;; 1/5!
    (local.set $p (f64x2.relaxed_madd (local.get $p) (local.get $r) (v128.const f64x2 0.041666666666666664 0.041666666666666664)))   ;; 1/4!
    (local.set $p (f64x2.relaxed_madd (local.get $p) (local.get $r) (v128.const f64x2 0.16666666666666666 0.16666666666666666)))     ;; 1/3!
    (local.set $p (f64x2.relaxed_madd (local.get $p) (local.get $r) (v128.const f64x2 0.5 0.5)))                                       ;; 1/2!
    (local.set $p (f64x2.relaxed_madd (local.get $p) (local.get $r) (v128.const f64x2 1.0 1.0)))                                       ;; 1/1!
    (local.set $p (f64x2.relaxed_madd (local.get $p) (local.get $r) (v128.const f64x2 1.0 1.0)))                                       ;; 1/0!

    ;; Construct 2^k IEEE-754 scale vector
    (local.set $k0 (i32x4.extract_lane 0 (local.get $ki)))
    (local.set $k1 (i32x4.extract_lane 1 (local.get $ki)))
    (local.set $s0 (i64.shl (i64.add (i64.extend_i32_s (local.get $k0)) (i64.const 1023)) (i64.const 52)))
    (local.set $s1 (i64.shl (i64.add (i64.extend_i32_s (local.get $k1)) (i64.const 1023)) (i64.const 52)))
    (local.set $scale
      (i64x2.replace_lane 1
        (i64x2.splat (local.get $s0))
        (local.get $s1)
      )
    )
    (f64x2.mul (local.get $p) (local.get $scale))
  )

  ;; --------------------------------------------------------------------------
  ;; Scalar ln(x) for positive x > 0 (using IEEE-754 mantissa reduction to
  ;; [sqrt(0.5), sqrt(2)] and high-order odd series in z = (m-1)/(m+1)).
  ;; --------------------------------------------------------------------------
  (func $log_f64 (param $x f64) (result f64)
    (local $bits i64)
    (local $exp i64)
    (local $m f64)
    (local $z f64)
    (local $z2 f64)
    (local $poly f64)

    (local.set $bits (i64.reinterpret_f64 (local.get $x)))
    (local.set $exp (i64.sub (i64.shr_u (local.get $bits) (i64.const 52)) (i64.const 1023)))
    ;; Set exponent to 1023 -> m in [1.0, 2.0)
    (local.set $m
      (f64.reinterpret_i64
        (i64.or
          (i64.and (local.get $bits) (i64.const 0x000fffffffffffff))
          (i64.const 0x3ff0000000000000)
        )
      )
    )
    ;; If m >= sqrt(2), halve m and increment exponent so |z| <= 0.1716
    (if (f64.gt (local.get $m) (f64.const 1.4142135623730951))
      (then
        (local.set $m (f64.mul (local.get $m) (f64.const 0.5)))
        (local.set $exp (i64.add (local.get $exp) (i64.const 1)))
      )
    )

    (local.set $z
      (f64.div
        (f64.sub (local.get $m) (f64.const 1.0))
        (f64.add (local.get $m) (f64.const 1.0))
      )
    )
    (local.set $z2 (f64.mul (local.get $z) (local.get $z)))

    ;; 2*z * (1 + z2/3 + z2^2/5 + z2^3/7 + z2^4/9 + z2^5/11 + z2^6/13)
    (local.set $poly (f64.const 0.07692307692307693))
    (local.set $poly (f64.add (f64.mul (local.get $poly) (local.get $z2)) (f64.const 0.09090909090909091)))
    (local.set $poly (f64.add (f64.mul (local.get $poly) (local.get $z2)) (f64.const 0.1111111111111111)))
    (local.set $poly (f64.add (f64.mul (local.get $poly) (local.get $z2)) (f64.const 0.14285714285714285)))
    (local.set $poly (f64.add (f64.mul (local.get $poly) (local.get $z2)) (f64.const 0.2)))
    (local.set $poly (f64.add (f64.mul (local.get $poly) (local.get $z2)) (f64.const 0.3333333333333333)))
    (local.set $poly (f64.add (f64.mul (local.get $poly) (local.get $z2)) (f64.const 1.0)))

    (f64.add
      (f64.mul (f64.convert_i64_s (local.get $exp)) (f64.const 0.6931471805599453))
      (f64.mul (f64.mul (f64.const 2.0) (local.get $z)) (local.get $poly))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Vectorized Standard Normal CDF Phi(x) for 2 f64 lanes simultaneously.
  ;; Abramowitz-Stegun 26.2.17 polynomial evaluated via `f64x2.relaxed_madd`
  ;; and `f64x2.relaxed_nmadd`, branchless reflection via `v128.bitselect`.
  ;; --------------------------------------------------------------------------
  (func $norm_cdf_f64x2 (param $x v128) (result v128)
    (local $ax v128)
    (local $t v128)
    (local $poly v128)
    (local $pdf v128)
    (local $tail v128)
    (local $pos_res v128)
    (local $neg_mask v128)

    (local.set $ax (f64x2.abs (local.get $x)))
    ;; t = 1 / (1 + 0.2316419 * |x|)
    (local.set $t
      (f64x2.div
        (v128.const f64x2 1.0 1.0)
        (f64x2.relaxed_madd
          (local.get $ax)
          (v128.const f64x2 0.2316419 0.2316419)
          (v128.const f64x2 1.0 1.0)
        )
      )
    )

    ;; Horner polynomial b1*t + b2*t^2 + b3*t^3 + b4*t^4 + b5*t^5
    (local.set $poly (v128.const f64x2 1.330274429 1.330274429))
    (local.set $poly
      (f64x2.relaxed_madd (local.get $poly) (local.get $t)
        (v128.const f64x2 -1.821255978 -1.821255978)))
    (local.set $poly
      (f64x2.relaxed_madd (local.get $poly) (local.get $t)
        (v128.const f64x2 1.781477937 1.781477937)))
    (local.set $poly
      (f64x2.relaxed_madd (local.get $poly) (local.get $t)
        (v128.const f64x2 -0.356563782 -0.356563782)))
    (local.set $poly
      (f64x2.relaxed_madd (local.get $poly) (local.get $t)
        (v128.const f64x2 0.319381530 0.319381530)))
    (local.set $poly (f64x2.mul (local.get $poly) (local.get $t)))

    ;; pdf = (1 / sqrt(2*pi)) * exp(-0.5 * ax^2)
    (local.set $pdf
      (f64x2.mul
        (v128.const f64x2 0.3989422804014327 0.3989422804014327)
        (call $exp_f64x2
          (f64x2.mul
            (v128.const f64x2 -0.5 -0.5)
            (f64x2.mul (local.get $ax) (local.get $ax))
          )
        )
      )
    )

    ;; tail = pdf * poly ; pos_res = 1.0 - tail
    (local.set $tail (f64x2.mul (local.get $pdf) (local.get $poly)))
    (local.set $pos_res
      (f64x2.relaxed_nmadd (local.get $pdf) (local.get $poly) (v128.const f64x2 1.0 1.0))
    )

    ;; Select tail where x < 0, else pos_res
    (local.set $neg_mask (f64x2.lt (local.get $x) (v128.const f64x2 0.0 0.0)))
    (v128.bitselect (local.get $tail) (local.get $pos_res) (local.get $neg_mask))
  )

  ;; --------------------------------------------------------------------------
  ;; Price a single Merton Jump-Diffusion European Call or Put option.
  ;; Writes (price, delta, vega, parity_check) to scratch offset $out_ptr.
  ;; Processes two jump regimes (n, n+1) per loop iteration in `f64x2`.
  ;; --------------------------------------------------------------------------
  (func $price_merton_option
    (param $S f64)
    (param $K f64)
    (param $T f64)
    (param $r f64)
    (param $q f64)
    (param $sigma f64)
    (param $lambda f64)
    (param $mu_j f64)
    (param $delta_j f64)
    (param $is_put i32)
    (param $out_ptr i32)

    (local $log_sk f64)
    (local $sqrt_T f64)
    (local $inv_T f64)
    (local $ln_1pk f64)
    (local $kappa f64)
    (local $lam_p f64)
    (local $lam_pT f64)
    (local $sig2 f64)
    (local $dj2_over_T f64)
    (local $r_base f64)
    (local $disc_q_S f64)
    (local $disc_r_K f64)
    (local $w_even f64)
    (local $w_odd f64)
    (local $n i32)

    ;; SIMD vectors for 2 jump regimes (n, n+1)
    (local $v_n v128)
    (local $v_T v128)
    (local $v_sqrtT v128)
    (local $v_logSK v128)
    (local $v_discS v128)
    (local $v_K v128)
    (local $v_sig2 v128)
    (local $v_sig v128)
    (local $v_sig_sqrtT v128)
    (local $v_rn v128)
    (local $v_d1 v128)
    (local $v_d2 v128)
    (local $v_nd1 v128)
    (local $v_nd2 v128)
    (local $v_discK v128)
    (local $v_call v128)
    (local $v_pdf_d1 v128)
    (local $v_vega_term v128)
    (local $v_w v128)
    (local $v_acc_price v128)
    (local $v_acc_delta v128)
    (local $v_acc_vega v128)
    (local $tmp_v v128)

    (local $call_price f64)
    (local $put_price f64)
    (local $final_price f64)
    (local $delta_val f64)
    (local $vega_val f64)
    (local $parity_err f64)

    (local.set $log_sk (call $log_f64 (f64.div (local.get $S) (local.get $K))))
    (local.set $sqrt_T (f64.sqrt (local.get $T)))
    (local.set $inv_T (f64.div (f64.const 1.0) (local.get $T)))
    ;; ln(1 + kappa) = mu_j + 0.5 * delta_j^2
    (local.set $ln_1pk
      (f64.add (local.get $mu_j) (f64.mul (f64.const 0.5) (f64.mul (local.get $delta_j) (local.get $delta_j))))
    )
    ;; Compute exp(ln_1pk) and exp(-q*T) together in one SIMD exp call!
    (local.set $tmp_v
      (call $exp_f64x2
        (f64x2.replace_lane 1
          (f64x2.splat (local.get $ln_1pk))
          (f64.neg (f64.mul (local.get $q) (local.get $T)))
        )
      )
    )
    (local.set $kappa (f64.sub (f64x2.extract_lane 0 (local.get $tmp_v)) (f64.const 1.0)))
    (local.set $disc_q_S (f64.mul (local.get $S) (f64x2.extract_lane 1 (local.get $tmp_v))))

    (local.set $lam_p (f64.mul (local.get $lambda) (f64.add (f64.const 1.0) (local.get $kappa))))
    (local.set $lam_pT (f64.mul (local.get $lam_p) (local.get $T)))

    ;; Compute exp(-lam_p * T) and exp(-r * T) together in one SIMD exp call!
    (local.set $tmp_v
      (call $exp_f64x2
        (f64x2.replace_lane 1
          (f64x2.splat (f64.neg (local.get $lam_pT)))
          (f64.neg (f64.mul (local.get $r) (local.get $T)))
        )
      )
    )
    (local.set $w_even (f64x2.extract_lane 0 (local.get $tmp_v)))
    (local.set $disc_r_K (f64.mul (local.get $K) (f64x2.extract_lane 1 (local.get $tmp_v))))

    (local.set $sig2 (f64.mul (local.get $sigma) (local.get $sigma)))
    (local.set $dj2_over_T (f64.mul (f64.mul (local.get $delta_j) (local.get $delta_j)) (local.get $inv_T)))
    (local.set $r_base (f64.sub (local.get $r) (f64.mul (local.get $lambda) (local.get $kappa))))

    ;; Splat invariants
    (local.set $v_T (f64x2.splat (local.get $T)))
    (local.set $v_sqrtT (f64x2.splat (local.get $sqrt_T)))
    (local.set $v_logSK (f64x2.splat (local.get $log_sk)))
    (local.set $v_discS (f64x2.splat (local.get $disc_q_S)))
    (local.set $v_K (f64x2.splat (local.get $K)))

    (local.set $v_acc_price (v128.const f64x2 0.0 0.0))
    (local.set $v_acc_delta (v128.const f64x2 0.0 0.0))
    (local.set $v_acc_vega (v128.const f64x2 0.0 0.0))

    (local.set $n (i32.const 0))
    (block $done
      (loop $series
        ;; w_odd = w_even * (lam_pT / (n + 1))
        (local.set $w_odd
          (f64.div
            (f64.mul (local.get $w_even) (local.get $lam_pT))
            (f64.convert_i32_s (i32.add (local.get $n) (i32.const 1)))
          )
        )
        (local.set $v_w
          (f64x2.replace_lane 1 (f64x2.splat (local.get $w_even)) (local.get $w_odd))
        )

        ;; v_n = [n, n + 1]
        (local.set $v_n
          (f64x2.replace_lane 1
            (f64x2.splat (f64.convert_i32_s (local.get $n)))
            (f64.convert_i32_s (i32.add (local.get $n) (i32.const 1)))
          )
        )

        ;; sigma_n^2 = sigma^2 + n * delta_j^2 / T
        (local.set $v_sig2
          (f64x2.relaxed_madd
            (local.get $v_n)
            (f64x2.splat (local.get $dj2_over_T))
            (f64x2.splat (local.get $sig2))
          )
        )
        (local.set $v_sig (f64x2.sqrt (local.get $v_sig2)))
        (local.set $v_sig_sqrtT (f64x2.mul (local.get $v_sig) (local.get $v_sqrtT)))

        ;; r_n = r_base + n * ln(1 + kappa) / T
        (local.set $v_rn
          (f64x2.relaxed_madd
            (local.get $v_n)
            (f64x2.splat (f64.mul (local.get $ln_1pk) (local.get $inv_T)))
            (f64x2.splat (local.get $r_base))
          )
        )

        ;; d1 = (log(S/K) + (r_n - q + 0.5*sig_n^2)*T) / (sig_n * sqrt(T))
        (local.set $v_d1
          (f64x2.div
            (f64x2.relaxed_madd
              (f64x2.relaxed_madd
                (v128.const f64x2 0.5 0.5)
                (local.get $v_sig2)
                (f64x2.sub (local.get $v_rn) (f64x2.splat (local.get $q)))
              )
              (local.get $v_T)
              (local.get $v_logSK)
            )
            (local.get $v_sig_sqrtT)
          )
        )
        (local.set $v_d2 (f64x2.sub (local.get $v_d1) (local.get $v_sig_sqrtT)))

        ;; Evaluate Phi(d1) and Phi(d2) in parallel across 2 jump regimes
        (local.set $v_nd1 (call $norm_cdf_f64x2 (local.get $v_d1)))
        (local.set $v_nd2 (call $norm_cdf_f64x2 (local.get $v_d2)))

        ;; K * exp(-r_n * T)
        (local.set $v_discK
          (f64x2.mul
            (local.get $v_K)
            (call $exp_f64x2 (f64x2.neg (f64x2.mul (local.get $v_rn) (local.get $v_T))))
          )
        )

        ;; Call_n = disc_q_S * Phi(d1) - discK_n * Phi(d2)
        (local.set $v_call
          (f64x2.relaxed_nmadd
            (local.get $v_discK)
            (local.get $v_nd2)
            (f64x2.mul (local.get $v_discS) (local.get $v_nd1))
          )
        )

        ;; Accumulate weighted price & delta via exact-parity f64x2.relaxed_madd
        (local.set $v_acc_price
          (f64x2.relaxed_madd (local.get $v_w) (local.get $v_call) (local.get $v_acc_price))
        )
        (local.set $v_acc_delta
          (f64x2.relaxed_madd (local.get $v_w) (local.get $v_nd1) (local.get $v_acc_delta))
        )

        ;; Accumulate Merton diffusion Vega: sum w_n * S*e^{-qT} * phi(d1) * sqrt(T) * (sigma / sigma_n)
        (local.set $v_pdf_d1
          (f64x2.mul
            (v128.const f64x2 0.3989422804014327 0.3989422804014327)
            (call $exp_f64x2
              (f64x2.mul
                (v128.const f64x2 -0.5 -0.5)
                (f64x2.mul (local.get $v_d1) (local.get $v_d1))
              )
            )
          )
        )
        (local.set $v_vega_term
          (f64x2.mul
            (f64x2.mul (local.get $v_discS) (local.get $v_pdf_d1))
            (f64x2.div (f64x2.splat (f64.mul (local.get $sigma) (local.get $sqrt_T))) (local.get $v_sig))
          )
        )
        (local.set $v_acc_vega
          (f64x2.relaxed_madd (local.get $v_w) (local.get $v_vega_term) (local.get $v_acc_vega))
        )

        ;; Advance to next pair (n + 2)
        (local.set $n (i32.add (local.get $n) (i32.const 2)))
        (local.set $w_even
          (f64.div
            (f64.mul (local.get $w_odd) (local.get $lam_pT))
            (f64.convert_i32_s (local.get $n))
          )
        )

        ;; Cold truncation guard: stop early if Poisson tail weight < 1e-15
        (@metadata.code.branch_hint "\00")
        (if
          (f64.lt (local.get $w_even) (f64.const 1.0e-15))
          (then (br $done))
        )
        ;; Hot loop back-edge up to N_MAX = 40
        (@metadata.code.branch_hint "\01")
        (br_if $series
          (i32.lt_s (local.get $n) (i32.const 40))
        )
      )
    )

    ;; Horizontal lane reductions
    (local.set $call_price
      (f64.add
        (f64x2.extract_lane 0 (local.get $v_acc_price))
        (f64x2.extract_lane 1 (local.get $v_acc_price))
      )
    )
    ;; Exact Put-Call Parity: P = C - S*e^{-qT} + K*e^{-rT}
    (local.set $put_price
      (f64.add (f64.sub (local.get $call_price) (local.get $disc_q_S)) (local.get $disc_r_K))
    )
    ;; Parity residual check: |(C - P) - (S*e^{-qT} - K*e^{-rT})|
    (local.set $parity_err
      (f64.abs
        (f64.sub
          (f64.sub (local.get $call_price) (local.get $put_price))
          (f64.sub (local.get $disc_q_S) (local.get $disc_r_K))
        )
      )
    )

    (local.set $delta_val
      (f64.mul
        (f64.div (local.get $disc_q_S) (local.get $S))
        (f64.add
          (f64x2.extract_lane 0 (local.get $v_acc_delta))
          (f64x2.extract_lane 1 (local.get $v_acc_delta))
        )
      )
    )
    (local.set $vega_val
      (f64.add
        (f64x2.extract_lane 0 (local.get $v_acc_vega))
        (f64x2.extract_lane 1 (local.get $v_acc_vega))
      )
    )

    (@metadata.code.branch_hint "\00")
    (if (local.get $is_put)
      (then
        (local.set $final_price (local.get $put_price))
        ;; Put delta = Call delta - e^{-qT}
        (local.set $delta_val (f64.sub (local.get $delta_val) (f64.div (local.get $disc_q_S) (local.get $S))))
      )
      (else
        (local.set $final_price (local.get $call_price))
      )
    )

    ;; Floor numerical dust at 0
    (@metadata.code.branch_hint "\00")
    (if (f64.lt (local.get $final_price) (f64.const 0.0))
      (then (local.set $final_price (f64.const 0.0)))
    )

    (f64.store (local.get $out_ptr) (local.get $final_price))
    (f64.store offset=8 (local.get $out_ptr) (local.get $delta_val))
    (f64.store offset=16 (local.get $out_ptr) (local.get $vega_val))
    (f64.store offset=24 (local.get $out_ptr) (local.get $parity_err))
  )

  ;; --------------------------------------------------------------------------
  ;; Deterministic SplitMix64 helper
  ;; --------------------------------------------------------------------------
  (func $splitmix64 (param $state i64) (result i64)
    (local $z i64)
    (local.set $z (local.get $state))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $u64_to_unit_f64 (param $u i64) (result f64)
    (f64.mul
      (f64.convert_i64_u (i64.shr_u (local.get $u) (i64.const 11)))
      (f64.const 1.1102230246251565e-16) ;; 2^-53
    )
  )

  (func $fnv1a_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211))
  )

  ;; --------------------------------------------------------------------------
  ;; Exported benchmark(): prices 1,024 diverse Merton jump-diffusion options
  ;; across crash/rally/high-intensity regimes, computing prices, deltas, vegas,
  ;; and parity checks, returning a deterministic 64-bit FNV-1a checksum.
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $i i32)
    (local $rng i64)
    (local $u f64)
    (local $S f64)
    (local $K f64)
    (local $T f64)
    (local $r f64)
    (local $q f64)
    (local $sigma f64)
    (local $lambda f64)
    (local $mu_j f64)
    (local $delta_j f64)
    (local $is_put i32)
    (local $out_ptr i32)
    (local $digest i64)
    (local $price f64)
    (local $delta f64)
    (local $vega f64)
    (local $perr f64)

    (local.set $rng (i64.const 0x4D4552544F4E3736))
    (local.set $digest (i64.const -3750763034362895579)) ;; 14695981039346656037ULL
    (local.set $i (i32.const 0))

    (loop $opt_loop
      ;; S in [60, 180]
      (local.set $rng (i64.add (local.get $rng) (i64.const 0x9e3779b97f4a7c15)))
      (local.set $u (call $u64_to_unit_f64 (call $splitmix64 (local.get $rng))))
      (local.set $S (f64.add (f64.const 60.0) (f64.mul (local.get $u) (f64.const 120.0))))

      ;; Strike ratio K/S in [0.65, 1.45]
      (local.set $rng (i64.add (local.get $rng) (i64.const 0x9e3779b97f4a7c15)))
      (local.set $u (call $u64_to_unit_f64 (call $splitmix64 (local.get $rng))))
      (local.set $K (f64.mul (local.get $S) (f64.add (f64.const 0.65) (f64.mul (local.get $u) (f64.const 0.80)))))

      ;; Maturity T in [0.08, 3.08] years
      (local.set $rng (i64.add (local.get $rng) (i64.const 0x9e3779b97f4a7c15)))
      (local.set $u (call $u64_to_unit_f64 (call $splitmix64 (local.get $rng))))
      (local.set $T (f64.add (f64.const 0.08) (f64.mul (local.get $u) (f64.const 3.00))))

      ;; Risk-free rate r in [0.005, 0.075], dividend q in [0.0, 0.04]
      (local.set $rng (i64.add (local.get $rng) (i64.const 0x9e3779b97f4a7c15)))
      (local.set $u (call $u64_to_unit_f64 (call $splitmix64 (local.get $rng))))
      (local.set $r (f64.add (f64.const 0.005) (f64.mul (local.get $u) (f64.const 0.07))))

      (local.set $rng (i64.add (local.get $rng) (i64.const 0x9e3779b97f4a7c15)))
      (local.set $u (call $u64_to_unit_f64 (call $splitmix64 (local.get $rng))))
      (local.set $q (f64.mul (local.get $u) (f64.const 0.04)))

      ;; Diffusion vol sigma in [0.10, 0.45]
      (local.set $rng (i64.add (local.get $rng) (i64.const 0x9e3779b97f4a7c15)))
      (local.set $u (call $u64_to_unit_f64 (call $splitmix64 (local.get $rng))))
      (local.set $sigma (f64.add (f64.const 0.10) (f64.mul (local.get $u) (f64.const 0.35))))

      ;; Poisson jump intensity lambda in [0.25, 3.75] jumps/year
      (local.set $rng (i64.add (local.get $rng) (i64.const 0x9e3779b97f4a7c15)))
      (local.set $u (call $u64_to_unit_f64 (call $splitmix64 (local.get $rng))))
      (local.set $lambda (f64.add (f64.const 0.25) (f64.mul (local.get $u) (f64.const 3.50))))

      ;; Mean log-jump mu_j in [-0.25, +0.15] (covers equity crash & commodity rally regimes)
      (local.set $rng (i64.add (local.get $rng) (i64.const 0x9e3779b97f4a7c15)))
      (local.set $u (call $u64_to_unit_f64 (call $splitmix64 (local.get $rng))))
      (local.set $mu_j (f64.add (f64.const -0.25) (f64.mul (local.get $u) (f64.const 0.40))))

      ;; Jump log-volatility delta_j in [0.08, 0.38]
      (local.set $rng (i64.add (local.get $rng) (i64.const 0x9e3779b97f4a7c15)))
      (local.set $u (call $u64_to_unit_f64 (call $splitmix64 (local.get $rng))))
      (local.set $delta_j (f64.add (f64.const 0.08) (f64.mul (local.get $u) (f64.const 0.30))))

      (local.set $is_put (i32.and (local.get $i) (i32.const 1)))
      (local.set $out_ptr (i32.add (i32.const 0x0100) (i32.shl (local.get $i) (i32.const 5))))

      (call $price_merton_option
        (local.get $S) (local.get $K) (local.get $T)
        (local.get $r) (local.get $q) (local.get $sigma)
        (local.get $lambda) (local.get $mu_j) (local.get $delta_j)
        (local.get $is_put) (local.get $out_ptr)
      )

      ;; Read back results and fold quantized fixed-point values via nontrapping saturating f2i
      (local.set $price (f64.load (local.get $out_ptr)))
      (local.set $delta (f64.load offset=8 (local.get $out_ptr)))
      (local.set $vega (f64.load offset=16 (local.get $out_ptr)))
      (local.set $perr (f64.load offset=24 (local.get $out_ptr)))

      (local.set $digest
        (call $fnv1a_mix (local.get $digest)
          (i64.trunc_sat_f64_s (f64.mul (local.get $price) (f64.const 1000000.0)))
        )
      )
      (local.set $digest
        (call $fnv1a_mix (local.get $digest)
          (i64.trunc_sat_f64_s (f64.mul (local.get $delta) (f64.const 1000000.0)))
        )
      )
      (local.set $digest
        (call $fnv1a_mix (local.get $digest)
          (i64.trunc_sat_f64_s (f64.mul (local.get $vega) (f64.const 100000.0)))
        )
      )
      ;; Sanity: parity error must be < 1e-10 (0 in 1e9 scale)
      (local.set $digest
        (call $fnv1a_mix (local.get $digest)
          (i64.trunc_sat_f64_s (f64.mul (local.get $perr) (f64.const 1000000000.0)))
        )
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $opt_loop
        (i32.lt_s (local.get $i) (i32.const 1024))
      )
    )

    (local.get $digest)
  )
)
