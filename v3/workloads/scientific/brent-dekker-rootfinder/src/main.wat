(module
  ;; ==========================================================================
  ;; brent-dekker-rootfinder: Brent-Dekker Hybrid Root Finder (IQI + Secant +
  ;; Bisection) and Brent's 1D Parabolic/Golden-Section Minimizer over
  ;; Transcendental Physics & Engineering Equations.
  ;;
  ;; Uses Wasm 3.0 features:
  ;;   - exceptions (`tag`, `throw`, `try_table` with typed `catch` handlers)
  ;;   - multi-value (tuple returns for `(sin, cos)`, `(root, f_root, iters)`,
  ;;     `(x_min, f_min, iters)`, and `(step, used_iqi)`)
  ;;   - branch-hinting (`@metadata.code.branch_hint` on hot/cold solver paths)
  ;; ==========================================================================

  ;; Wasm 3.0 Exception Tags for Numerical Failure Conditions
  (tag $err_bad_bracket (param f64 f64)) ;; f(a) and f(b) have same sign, or a >= b
  (tag $err_domain      (param i32 f64)) ;; out-of-domain arg (e.g. ln(x <= 0) or overflow)
  (tag $err_max_iter    (param i32 f64)) ;; exceeded iteration budget before tolerance

  ;; Linear memory: 1 page (64 KiB)
  ;;   0x0000 .. 0x00FF : Bracket state record (a, b, c, d, e, fa, fb, fc, step_mode, iters)
  ;;   0x0100 .. 0x01FF : Minimizer 6-point state record (a, b, x, w, v, fx, fw, fv, d, e)
  ;;   0x0200 .. 0x0FFF : Root & minimization solution log (records of 32 bytes)
  (memory 1)

  ;; Memory layout constants
  (global $ROOT_STATE i32 (i32.const 0x0000))
  (global $MIN_STATE  i32 (i32.const 0x0100))
  (global $SOL_LOG    i32 (i32.const 0x0200))

  ;; Mathematical constants (IEEE-754 f64 full precision)
  (global $PI          f64 (f64.const 3.14159265358979323846))
  (global $HALF_PI     f64 (f64.const 1.57079632679489661923))
  (global $INV_HALF_PI f64 (f64.const 0.63661977236758134308))
  ;; Cody-Waite split of PI/2 = HI + LO for high-accuracy range reduction
  (global $HPI_HI      f64 (f64.const 1.57079632673412561417))
  (global $HPI_LO      f64 (f64.const 6.07710050650619224932e-11))
  (global $LN2         f64 (f64.const 0.69314718055994530942))
  (global $INV_LN2     f64 (f64.const 1.44269504088896340736))
  (global $LN2_HI      f64 (f64.const 0.69314718036912381649))
  (global $LN2_LO      f64 (f64.const 1.90821492927058770002e-10))
  ;; Golden ratio step factor (3 - sqrt(5)) / 2
  (global $GOLD_C      f64 (f64.const 0.38196601125010515180))
  ;; Machine epsilon for f64 (2^-52)
  (global $EPS         f64 (f64.const 2.220446049250313e-16))
  ;; Sqrt(machine epsilon) for Brent's minimizer
  (global $SQRT_EPS    f64 (f64.const 1.4901161193847656e-8))

  ;; Per-run statistics (explicitly reset on every benchmark() call)
  (global $iqi_steps   (mut i32) (i32.const 0))
  (global $sec_steps   (mut i32) (i32.const 0))
  (global $bis_steps   (mut i32) (i32.const 0))
  (global $para_steps  (mut i32) (i32.const 0))
  (global $gold_steps  (mut i32) (i32.const 0))
  (global $exn_caught  (mut i32) (i32.const 0))
  (global $log_count   (mut i32) (i32.const 0))

  ;; ==========================================================================
  ;; Pure Deterministic IEEE-754 Transcendental Math Kernel
  ;; ==========================================================================

  ;; Simultaneous (sin(x), cos(x)) via Cody-Waite quadrant reduction + Horner
  ;; Taylor/minimax polynomials (multi-value return: (sin, cos))
  (func $sin_cos_f64 (param $x f64) (result f64 f64)
    (local $k i32)
    (local $kf f64)
    (local $r f64)
    (local $r2 f64)
    (local $s f64)
    (local $c f64)
    (local $q i32)

    ;; Reject NaN / huge overflow inputs via domain exception
    (@metadata.code.branch_hint "\00")
    (if (i32.or (f64.ne (local.get $x) (local.get $x))
                (f64.gt (f64.abs (local.get $x)) (f64.const 1.0e8)))
      (then (throw $err_domain (i32.const 1) (local.get $x)))
    )

    ;; Quadrant index k = nearest(x / (pi/2))
    (local.set $kf (f64.nearest (f64.mul (local.get $x) (global.get $INV_HALF_PI))))
    (local.set $k (i32.trunc_f64_s (local.get $kf)))
    ;; r = (x - k * HPI_HI) - k * HPI_LO, |r| <= pi/4
    (local.set $r
      (f64.sub
        (f64.sub (local.get $x) (f64.mul (local.get $kf) (global.get $HPI_HI)))
        (f64.mul (local.get $kf) (global.get $HPI_LO))
      )
    )
    (local.set $r2 (f64.mul (local.get $r) (local.get $r)))

    ;; sin(r) = r * (1 - r^2/3! + r^4/5! - r^6/7! + r^8/9! - r^10/11! + r^12/13! - r^14/15!)
    (local.set $s (f64.const -7.6471637318198164759e-13)) ;; -1/15!
    (local.set $s (f64.add (f64.const 1.6059043836821614599e-10) (f64.mul (local.get $s) (local.get $r2)))) ;; +1/13!
    (local.set $s (f64.add (f64.const -2.5052108385441718775e-8) (f64.mul (local.get $s) (local.get $r2)))) ;; -1/11!
    (local.set $s (f64.add (f64.const 2.7557319223985890653e-6)  (f64.mul (local.get $s) (local.get $r2)))) ;; +1/9!
    (local.set $s (f64.add (f64.const -1.9841269841269841270e-4) (f64.mul (local.get $s) (local.get $r2)))) ;; -1/7!
    (local.set $s (f64.add (f64.const 8.3333333333333333333e-3)  (f64.mul (local.get $s) (local.get $r2)))) ;; +1/5!
    (local.set $s (f64.add (f64.const -1.6666666666666666667e-1) (f64.mul (local.get $s) (local.get $r2)))) ;; -1/3!
    (local.set $s (f64.mul (local.get $r) (f64.add (f64.const 1.0) (f64.mul (local.get $s) (local.get $r2)))))

    ;; cos(r) = 1 - r^2/2! + r^4/4! - r^6/6! + r^8/8! - r^10/10! + r^12/12! - r^14/14!
    (local.set $c (f64.const -1.1470745597729724714e-11)) ;; -1/14!
    (local.set $c (f64.add (f64.const 2.0876756987868098979e-9)  (f64.mul (local.get $c) (local.get $r2)))) ;; +1/12!
    (local.set $c (f64.add (f64.const -2.7557319223985890653e-7) (f64.mul (local.get $c) (local.get $r2)))) ;; -1/10!
    (local.set $c (f64.add (f64.const 2.4801587301587301587e-5)  (f64.mul (local.get $c) (local.get $r2)))) ;; +1/8!
    (local.set $c (f64.add (f64.const -1.3888888888888888889e-3) (f64.mul (local.get $c) (local.get $r2)))) ;; -1/6!
    (local.set $c (f64.add (f64.const 4.1666666666666666667e-2)  (f64.mul (local.get $c) (local.get $r2)))) ;; +1/4!
    (local.set $c (f64.add (f64.const -0.5)                     (f64.mul (local.get $c) (local.get $r2)))) ;; -1/2!
    (local.set $c (f64.add (f64.const 1.0) (f64.mul (local.get $c) (local.get $r2))))

    ;; Quadrant reconstruction: q = k & 3
    (local.set $q (i32.and (local.get $k) (i32.const 3)))
    (if (i32.eq (local.get $q) (i32.const 0))
      (then (return (local.get $s) (local.get $c)))
    )
    (if (i32.eq (local.get $q) (i32.const 1))
      (then (return (local.get $c) (f64.neg (local.get $s))))
    )
    (if (i32.eq (local.get $q) (i32.const 2))
      (then (return (f64.neg (local.get $s)) (f64.neg (local.get $c))))
    )
    (return (f64.neg (local.get $c)) (local.get $s))
  )

  ;; exp(x) via range reduction x = k*ln(2) + r, |r| <= ln(2)/2
  (func $exp_f64 (param $x f64) (result f64)
    (local $kf f64)
    (local $k i64)
    (local $r f64)
    (local $p f64)
    (local $scale f64)

    (@metadata.code.branch_hint "\00")
    (if (f64.ne (local.get $x) (local.get $x))
      (then (throw $err_domain (i32.const 2) (local.get $x)))
    )
    (@metadata.code.branch_hint "\00")
    (if (f64.gt (local.get $x) (f64.const 700.0))
      (then (throw $err_domain (i32.const 3) (local.get $x)))
    )
    (@metadata.code.branch_hint "\00")
    (if (f64.lt (local.get $x) (f64.const -700.0))
      (then (return (f64.const 0.0)))
    )

    (local.set $kf (f64.nearest (f64.mul (local.get $x) (global.get $INV_LN2))))
    (local.set $k (i64.trunc_f64_s (local.get $kf)))
    (local.set $r
      (f64.sub
        (f64.sub (local.get $x) (f64.mul (local.get $kf) (global.get $LN2_HI)))
        (f64.mul (local.get $kf) (global.get $LN2_LO))
      )
    )

    ;; Degree-11 Taylor polynomial for exp(r), |r| <= 0.347 -> err < 1e-16
    (local.set $p (f64.const 2.5052108385441718775e-8))  ;; 1/11!
    (local.set $p (f64.add (f64.const 2.7557319223985890653e-7) (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 2.7557319223985890653e-6) (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 2.4801587301587301587e-5) (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 1.9841269841269841270e-4) (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 1.3888888888888888889e-3) (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 8.3333333333333333333e-3) (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 4.1666666666666666667e-2) (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 1.6666666666666666667e-1) (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 0.5)                     (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 1.0)                     (f64.mul (local.get $p) (local.get $r))))
    (local.set $p (f64.add (f64.const 1.0)                     (f64.mul (local.get $p) (local.get $r))))

    ;; Construct 2^k via IEEE-754 exponent field
    (local.set $scale
      (f64.reinterpret_i64
        (i64.shl (i64.add (local.get $k) (i64.const 1023)) (i64.const 52))
      )
    )
    (f64.mul (local.get $p) (local.get $scale))
  )

  ;; ln(x) via IEEE-754 exponent/mantissa extraction + atanh series on [sqrt(1/2), sqrt(2)]
  (func $ln_f64 (param $x f64) (result f64)
    (local $bits i64)
    (local $exp i64)
    (local $m f64)
    (local $u f64)
    (local $u2 f64)
    (local $s f64)

    (@metadata.code.branch_hint "\00")
    (if (i32.or (f64.le (local.get $x) (f64.const 0.0))
                (f64.ne (local.get $x) (local.get $x)))
      (then (throw $err_domain (i32.const 4) (local.get $x)))
    )

    (local.set $bits (i64.reinterpret_f64 (local.get $x)))
    (local.set $exp (i64.sub (i64.shr_u (local.get $bits) (i64.const 52)) (i64.const 1023)))
    ;; Mantissa m in [1, 2)
    (local.set $m
      (f64.reinterpret_i64
        (i64.or
          (i64.and (local.get $bits) (i64.const 0x000FFFFFFFFFFFFF))
          (i64.const 0x3FF0000000000000)
        )
      )
    )
    ;; Center around 1: if m > sqrt(2), divide by 2 and increment exponent
    (if (f64.gt (local.get $m) (f64.const 1.4142135623730951))
      (then
        (local.set $m (f64.mul (local.get $m) (f64.const 0.5)))
        (local.set $exp (i64.add (local.get $exp) (i64.const 1)))
      )
    )

    ;; u = (m - 1) / (m + 1), |u| <= 0.17157 -> u^15 < 3e-12, u^19 < 2.5e-15, u^23 < 2e-18
    (local.set $u (f64.div (f64.sub (local.get $m) (f64.const 1.0))
                           (f64.add (local.get $m) (f64.const 1.0))))
    (local.set $u2 (f64.mul (local.get $u) (local.get $u)))

    (local.set $s (f64.const 0.043478260869565216)) ;; 1/23
    (local.set $s (f64.add (f64.const 0.047619047619047616) (f64.mul (local.get $s) (local.get $u2)))) ;; 1/21
    (local.set $s (f64.add (f64.const 0.05263157894736842)  (f64.mul (local.get $s) (local.get $u2)))) ;; 1/19
    (local.set $s (f64.add (f64.const 0.058823529411764705) (f64.mul (local.get $s) (local.get $u2)))) ;; 1/17
    (local.set $s (f64.add (f64.const 0.06666666666666667)  (f64.mul (local.get $s) (local.get $u2)))) ;; 1/15
    (local.set $s (f64.add (f64.const 0.07692307692307693)  (f64.mul (local.get $s) (local.get $u2)))) ;; 1/13
    (local.set $s (f64.add (f64.const 0.09090909090909091)  (f64.mul (local.get $s) (local.get $u2)))) ;; 1/11
    (local.set $s (f64.add (f64.const 0.1111111111111111)   (f64.mul (local.get $s) (local.get $u2)))) ;; 1/9
    (local.set $s (f64.add (f64.const 0.14285714285714285)  (f64.mul (local.get $s) (local.get $u2)))) ;; 1/7
    (local.set $s (f64.add (f64.const 0.2)                  (f64.mul (local.get $s) (local.get $u2)))) ;; 1/5
    (local.set $s (f64.add (f64.const 0.3333333333333333)   (f64.mul (local.get $s) (local.get $u2)))) ;; 1/3
    (local.set $s (f64.add (f64.const 1.0)                  (f64.mul (local.get $s) (local.get $u2)))) ;; 1
    (local.set $s (f64.mul (f64.const 2.0) (f64.mul (local.get $u) (local.get $s))))

    (f64.add (local.get $s) (f64.mul (f64.convert_i64_s (local.get $exp)) (global.get $LN2)))
  )

  ;; ==========================================================================
  ;; Transcendental Physics & Engineering Equation Suite
  ;; ==========================================================================
  ;; Root equations (fn_id 0..7):
  ;;   0: Kepler's orbital equation: E - e*sin(E) - M = 0   (p1=e, p2=M)
  ;;   1: Wien / Planck blackbody: (x - p1)*exp(x) + p1 = 0 (p1=5 for 3D Wien)
  ;;   2: Shockley diode circuit: p1*(exp(x*p2) - 1) + x - 3.3 = 0
  ;;   3: Colebrook-White turbulent pipe friction: 1/sqrt(x) + 2*log10(p1/3.7 + 2.51/(p2*sqrt(x))) = 0
  ;;   4: Damped oscillatory crossing: cos(p1*x) - x*exp(-p2*x) = 0
  ;;   5: Transcendental Sturm-Liouville eigenvalue: sin(x) + p1*x*cos(x) - p2 = 0
  ;;   6: Implicit logistic growth delay: ln(x) + p1*x^2 - p2 = 0
  ;;   7: Wilkinson-style stiff polynomial + exp perturbation: x^3 - p1*x - p2 + 0.1*sin(3*x) = 0
  ;;
  ;; Minimization objectives (fn_id 10..15):
  ;;  10: Morse interatomic potential: D*(1 - exp(-a*(x - r0)))^2 + 0.05*x
  ;;  11: Lennard-Jones 12-6 potential: p1*((p2/x)^12 - 2*(p2/x)^6) + 0.02*x^2
  ;;  12: Log-barrier convex objective: x^2 + p1*x - p2*ln(x)
  ;;  13: Damped multimodal waveguide energy: exp(-p1*x)*(1 - cos(p2*x)) + 0.15*(x - 2.2)^2
  ;;  14: Catena / hyperbolic equilibrium: p1*(exp(x) + exp(-x)) - p2*x + 0.2*sin(x)
  ;;  15: Free energy of Bragg-Williams mean-field spin: -0.5*p1*x^2 + p2*((1+x)*ln(1+x)+(1-x)*ln(1-x))
  (func $eval_fn (param $fn_id i32) (param $x f64) (param $p1 f64) (param $p2 f64) (result f64)
    (local $s f64)
    (local $c f64)
    (local $t f64)
    (local $u f64)
    (local $ex f64)

    ;; fn 0: Kepler E - e*sin(E) - M
    (if (i32.eq (local.get $fn_id) (i32.const 0))
      (then
        (call $sin_cos_f64 (local.get $x))
        (local.set $c)
        (local.set $s)
        (return (f64.sub (f64.sub (local.get $x) (f64.mul (local.get $p1) (local.get $s))) (local.get $p2)))
      )
    )
    ;; fn 1: Wien displacement (x - p1)*exp(x) + p1
    (if (i32.eq (local.get $fn_id) (i32.const 1))
      (then
        (local.set $ex (call $exp_f64 (local.get $x)))
        (return (f64.add (f64.mul (f64.sub (local.get $x) (local.get $p1)) (local.get $ex)) (local.get $p1)))
      )
    )
    ;; fn 2: Shockley diode p1*(exp(x*p2) - 1) + x - 3.3
    (if (i32.eq (local.get $fn_id) (i32.const 2))
      (then
        (local.set $ex (call $exp_f64 (f64.mul (local.get $x) (local.get $p2))))
        (return (f64.sub (f64.add (f64.mul (local.get $p1) (f64.sub (local.get $ex) (f64.const 1.0))) (local.get $x)) (f64.const 3.3)))
      )
    )
    ;; fn 3: Colebrook-White 1/sqrt(x) + (2/ln10)*ln(p1/3.7 + 2.51/(p2*sqrt(x)))
    (if (i32.eq (local.get $fn_id) (i32.const 3))
      (then
        (@metadata.code.branch_hint "\00")
        (if (f64.le (local.get $x) (f64.const 0.0))
          (then (throw $err_domain (i32.const 5) (local.get $x)))
        )
        (local.set $t (f64.sqrt (local.get $x)))
        (local.set $u (f64.add (f64.div (local.get $p1) (f64.const 3.7))
                               (f64.div (f64.const 2.51) (f64.mul (local.get $p2) (local.get $t)))))
        (return (f64.add (f64.div (f64.const 1.0) (local.get $t))
                         (f64.mul (f64.const 0.86858896380650365530) (call $ln_f64 (local.get $u)))))
      )
    )
    ;; fn 4: cos(p1*x) - x*exp(-p2*x)
    (if (i32.eq (local.get $fn_id) (i32.const 4))
      (then
        (call $sin_cos_f64 (f64.mul (local.get $p1) (local.get $x)))
        (local.set $c)
        (local.set $s)
        (local.set $ex (call $exp_f64 (f64.neg (f64.mul (local.get $p2) (local.get $x)))))
        (return (f64.sub (local.get $c) (f64.mul (local.get $x) (local.get $ex))))
      )
    )
    ;; fn 5: Sturm-Liouville sin(x) + p1*x*cos(x) - p2
    (if (i32.eq (local.get $fn_id) (i32.const 5))
      (then
        (call $sin_cos_f64 (local.get $x))
        (local.set $c)
        (local.set $s)
        (return (f64.sub (f64.add (local.get $s) (f64.mul (local.get $p1) (f64.mul (local.get $x) (local.get $c)))) (local.get $p2)))
      )
    )
    ;; fn 6: ln(x) + p1*x^2 - p2
    (if (i32.eq (local.get $fn_id) (i32.const 6))
      (then
        (return (f64.sub (f64.add (call $ln_f64 (local.get $x))
                                  (f64.mul (local.get $p1) (f64.mul (local.get $x) (local.get $x))))
                         (local.get $p2)))
      )
    )
    ;; fn 7: x^3 - p1*x - p2 + 0.1*sin(3*x)
    (if (i32.eq (local.get $fn_id) (i32.const 7))
      (then
        (call $sin_cos_f64 (f64.mul (f64.const 3.0) (local.get $x)))
        (local.set $c)
        (local.set $s)
        (return (f64.add
          (f64.sub (f64.sub (f64.mul (local.get $x) (f64.mul (local.get $x) (local.get $x)))
                            (f64.mul (local.get $p1) (local.get $x)))
                   (local.get $p2))
          (f64.mul (f64.const 0.1) (local.get $s))))
      )
    )
    ;; fn 10: Morse potential: (1 - exp(-p1*(x - p2)))^2 + 0.05*x
    (if (i32.eq (local.get $fn_id) (i32.const 10))
      (then
        (local.set $t (f64.sub (f64.const 1.0)
          (call $exp_f64 (f64.neg (f64.mul (local.get $p1) (f64.sub (local.get $x) (local.get $p2)))))))
        (return (f64.add (f64.mul (local.get $t) (local.get $t)) (f64.mul (f64.const 0.05) (local.get $x))))
      )
    )
    ;; fn 11: Lennard-Jones 12-6: p1*(u^12 - 2*u^6) + 0.02*x^2 where u = p2/x
    (if (i32.eq (local.get $fn_id) (i32.const 11))
      (then
        (@metadata.code.branch_hint "\00")
        (if (f64.le (local.get $x) (f64.const 0.0))
          (then (throw $err_domain (i32.const 6) (local.get $x)))
        )
        (local.set $u (f64.div (local.get $p2) (local.get $x)))
        (local.set $t (f64.mul (local.get $u) (local.get $u)))        ;; u^2
        (local.set $t (f64.mul (local.get $t) (f64.mul (local.get $t) (local.get $t)))) ;; u^6
        (return (f64.add
          (f64.mul (local.get $p1) (f64.sub (f64.mul (local.get $t) (local.get $t)) (f64.mul (f64.const 2.0) (local.get $t))))
          (f64.mul (f64.const 0.02) (f64.mul (local.get $x) (local.get $x)))))
      )
    )
    ;; fn 12: Log-barrier convex: x^2 + p1*x - p2*ln(x)
    (if (i32.eq (local.get $fn_id) (i32.const 12))
      (then
        (return (f64.sub
          (f64.add (f64.mul (local.get $x) (local.get $x)) (f64.mul (local.get $p1) (local.get $x)))
          (f64.mul (local.get $p2) (call $ln_f64 (local.get $x)))))
      )
    )
    ;; fn 13: Damped waveguide energy: exp(-p1*x)*(1 - cos(p2*x)) + 0.15*(x - 2.2)^2
    (if (i32.eq (local.get $fn_id) (i32.const 13))
      (then
        (call $sin_cos_f64 (f64.mul (local.get $p2) (local.get $x)))
        (local.set $c)
        (local.set $s)
        (local.set $ex (call $exp_f64 (f64.neg (f64.mul (local.get $p1) (local.get $x)))))
        (local.set $t (f64.sub (local.get $x) (f64.const 2.2)))
        (return (f64.add (f64.mul (local.get $ex) (f64.sub (f64.const 1.0) (local.get $c)))
                         (f64.mul (f64.const 0.15) (f64.mul (local.get $t) (local.get $t)))))
      )
    )
    ;; fn 14: Hyperbolic catenary equilibrium: p1*(exp(x) + exp(-x)) - p2*x + 0.2*sin(x)
    (if (i32.eq (local.get $fn_id) (i32.const 14))
      (then
        (call $sin_cos_f64 (local.get $x))
        (local.set $c)
        (local.set $s)
        (local.set $ex (f64.add (call $exp_f64 (local.get $x)) (call $exp_f64 (f64.neg (local.get $x)))))
        (return (f64.add (f64.sub (f64.mul (local.get $p1) (local.get $ex)) (f64.mul (local.get $p2) (local.get $x)))
                         (f64.mul (f64.const 0.2) (local.get $s))))
      )
    )
    ;; fn 15: Bragg-Williams mean-field free energy on (-1, 1)
    (if (i32.eq (local.get $fn_id) (i32.const 15))
      (then
        (local.set $t (f64.add (f64.const 1.0) (local.get $x)))
        (local.set $u (f64.sub (f64.const 1.0) (local.get $x)))
        (return (f64.add
          (f64.mul (f64.const -0.5) (f64.mul (local.get $p1) (f64.mul (local.get $x) (local.get $x))))
          (f64.mul (local.get $p2)
            (f64.add (f64.mul (local.get $t) (call $ln_f64 (local.get $t)))
                     (f64.mul (local.get $u) (call $ln_f64 (local.get $u)))))))
      )
    )
    (throw $err_domain (i32.const 99) (local.get $x))
  )

  ;; ==========================================================================
  ;; Inverse Quadratic Interpolation / Secant Step Proposal (Multi-Value)
  ;; Brent (1973) zeroin formulation:
  ;;   b = current best iterate, c = contrapoint (f(b)*f(c) <= 0), a = prev b
  ;; Returns (p: f64, q: f64, mode: i32) where step = p/q, mode=2 (IQI) or 1 (Secant)
  ;; ==========================================================================
  (func $propose_iqi_or_secant
    (param $a f64) (param $b f64) (param $c f64)
    (param $fa f64) (param $fb f64) (param $fc f64)
    (param $xm f64)
    (result f64 f64 i32)
    (local $s f64)
    (local $p f64)
    (local $q f64)
    (local $r f64)

    (local.set $s (f64.div (local.get $fb) (local.get $fa)))

    ;; If a == c, only two distinct points -> linear Secant interpolation
    (@metadata.code.branch_hint "\00")
    (if (f64.eq (local.get $a) (local.get $c))
      (then
        (local.set $p (f64.mul (f64.const 2.0) (f64.mul (local.get $xm) (local.get $s))))
        (local.set $q (f64.sub (f64.const 1.0) (local.get $s)))
        (return (local.get $p) (local.get $q) (i32.const 1))
      )
    )

    ;; Otherwise three distinct points (a, b, c) -> Inverse Quadratic Interpolation
    (local.set $q (f64.div (local.get $fa) (local.get $fc)))
    (local.set $r (f64.div (local.get $fb) (local.get $fc)))
    (local.set $p
      (f64.mul
        (local.get $s)
        (f64.sub
          (f64.mul (f64.const 2.0) (f64.mul (local.get $xm) (f64.mul (local.get $q) (f64.sub (local.get $q) (local.get $r)))))
          (f64.mul (f64.sub (local.get $b) (local.get $a)) (f64.sub (local.get $r) (f64.const 1.0)))
        )
      )
    )
    (local.set $q
      (f64.mul
        (f64.sub (local.get $q) (f64.const 1.0))
        (f64.mul (f64.sub (local.get $r) (f64.const 1.0)) (f64.sub (local.get $s) (f64.const 1.0)))
      )
    )
    (return (local.get $p) (local.get $q) (i32.const 2))
  )

  ;; ==========================================================================
  ;; Brent-Dekker Hybrid Root Finder (Brent 1973, Algorithms for Minimization
  ;; without Derivatives, Ch. 4 `zeroin`)
  ;; Multi-value return: (root: f64, f_root: f64, iters: i32)
  ;; Throws $err_bad_bracket, $err_domain, or $err_max_iter on failure.
  ;; ==========================================================================
  (func $brent_root
    (param $fn_id i32) (param $p1 f64) (param $p2 f64)
    (param $ax f64) (param $bx f64) (param $tol f64) (param $max_iter i32)
    (result f64 f64 i32)

    (local $a f64) (local $b f64) (local $c f64)
    (local $fa f64) (local $fb f64) (local $fc f64)
    (local $d f64) (local $e f64)
    (local $xm f64) (local $tol1 f64)
    (local $p f64) (local $q f64)
    (local $min1 f64) (local $min2 f64)
    (local $mode i32)
    (local $iter i32)
    (local $st i32)

    (local.set $st (global.get $ROOT_STATE))
    (local.set $a (local.get $ax))
    (local.set $b (local.get $bx))
    (local.set $fa (call $eval_fn (local.get $fn_id) (local.get $a) (local.get $p1) (local.get $p2)))
    (local.set $fb (call $eval_fn (local.get $fn_id) (local.get $b) (local.get $p1) (local.get $p2)))

    ;; Exact endpoint hits
    (@metadata.code.branch_hint "\00")
    (if (f64.eq (local.get $fa) (f64.const 0.0))
      (then (return (local.get $a) (local.get $fa) (i32.const 0)))
    )
    (@metadata.code.branch_hint "\00")
    (if (f64.eq (local.get $fb) (f64.const 0.0))
      (then (return (local.get $b) (local.get $fb) (i32.const 0)))
    )

    ;; Verify opposite signs (strict bracket invariant)
    (@metadata.code.branch_hint "\00")
    (if (f64.gt (f64.mul (local.get $fa) (local.get $fb)) (f64.const 0.0))
      (then (throw $err_bad_bracket (local.get $fa) (local.get $fb)))
    )

    ;; Initialize contrapoint c = a, step lengths d = e = b - a
    (local.set $c (local.get $a))
    (local.set $fc (local.get $fa))
    (local.set $d (f64.sub (local.get $b) (local.get $a)))
    (local.set $e (local.get $d))
    (local.set $iter (i32.const 0))

    (block $converged
      (loop $step
        ;; Re-orient so b is best estimate, c is contrapoint, a is previous b
        (if (f64.lt (f64.abs (local.get $fc)) (f64.abs (local.get $fb)))
          (then
            (local.set $a (local.get $b))   (local.set $fa (local.get $fb))
            (local.set $b (local.get $c))   (local.set $fb (local.get $fc))
            (local.set $c (local.get $a))   (local.set $fc (local.get $fa))
          )
        )

        ;; Persist bracket state into linear memory struct
        (f64.store offset=0  (local.get $st) (local.get $a))
        (f64.store offset=8  (local.get $st) (local.get $b))
        (f64.store offset=16 (local.get $st) (local.get $c))
        (f64.store offset=24 (local.get $st) (local.get $d))
        (f64.store offset=32 (local.get $st) (local.get $e))
        (f64.store offset=40 (local.get $st) (local.get $fa))
        (f64.store offset=48 (local.get $st) (local.get $fb))
        (f64.store offset=56 (local.get $st) (local.get $fc))

        (local.set $tol1 (f64.add (f64.mul (f64.const 2.0) (f64.mul (global.get $EPS) (f64.abs (local.get $b))))
                                  (f64.mul (f64.const 0.5) (local.get $tol))))
        (local.set $xm (f64.mul (f64.const 0.5) (f64.sub (local.get $c) (local.get $b))))

        ;; Convergence check: |xm| <= tol1 or f(b) == 0
        (@metadata.code.branch_hint "\00")
        (br_if $converged
          (i32.or (f64.le (f64.abs (local.get $xm)) (local.get $tol1))
                  (f64.eq (local.get $fb) (f64.const 0.0)))
        )

        (@metadata.code.branch_hint "\00")
        (if (i32.ge_u (local.get $iter) (local.get $max_iter))
          (then (throw $err_max_iter (local.get $iter) (f64.abs (f64.sub (local.get $c) (local.get $b)))))
        )

        ;; Try IQI or Secant if previous step was large enough and |f| decreased
        (@metadata.code.branch_hint "\01")
        (if (i32.and (f64.ge (f64.abs (local.get $e)) (local.get $tol1))
                     (f64.gt (f64.abs (local.get $fa)) (f64.abs (local.get $fb))))
          (then
            ;; Multi-value call returns (p, q, mode)
            (call $propose_iqi_or_secant
              (local.get $a) (local.get $b) (local.get $c)
              (local.get $fa) (local.get $fb) (local.get $fc)
              (local.get $xm))
            (local.set $mode)
            (local.set $q)
            (local.set $p)

            ;; Normalize sign so p >= 0
            (if (f64.gt (local.get $p) (f64.const 0.0))
              (then (local.set $q (f64.neg (local.get $q))))
              (else (local.set $p (f64.neg (local.get $p))))
            )

            ;; Brent's acceptance test: 2*p < min(3*xm*q - |tol1*q|, |e*q|)
            (local.set $min1 (f64.sub (f64.mul (f64.const 3.0) (f64.mul (local.get $xm) (local.get $q)))
                                      (f64.abs (f64.mul (local.get $tol1) (local.get $q)))))
            (local.set $min2 (f64.abs (f64.mul (local.get $e) (local.get $q))))

            (@metadata.code.branch_hint "\01")
            (if (f64.lt (f64.mul (f64.const 2.0) (local.get $p))
                        (f64.min (local.get $min1) (local.get $min2)))
              (then
                ;; Accept interpolation step
                (local.set $e (local.get $d))
                (local.set $d (f64.div (local.get $p) (local.get $q)))
                (if (i32.eq (local.get $mode) (i32.const 2))
                  (then (global.set $iqi_steps (i32.add (global.get $iqi_steps) (i32.const 1))))
                  (else (global.set $sec_steps (i32.add (global.get $sec_steps) (i32.const 1))))
                )
              )
              (else
                ;; Interpolation rejected -> bisection
                (local.set $d (local.get $xm))
                (local.set $e (local.get $d))
                (global.set $bis_steps (i32.add (global.get $bis_steps) (i32.const 1)))
              )
            )
          )
          (else
            ;; Bounds decreasing too slowly -> bisection
            (local.set $d (local.get $xm))
            (local.set $e (local.get $d))
            (global.set $bis_steps (i32.add (global.get $bis_steps) (i32.const 1)))
          )
        )

        ;; Move last best guess to a
        (local.set $a (local.get $b))
        (local.set $fa (local.get $fb))

        ;; Evaluate new trial root b
        (if (f64.gt (f64.abs (local.get $d)) (local.get $tol1))
          (then (local.set $b (f64.add (local.get $b) (local.get $d))))
          (else (local.set $b (f64.add (local.get $b) (f64.copysign (local.get $tol1) (local.get $xm)))))
        )
        (local.set $fb (call $eval_fn (local.get $fn_id) (local.get $b) (local.get $p1) (local.get $p2)))

        ;; If f(b) and f(c) now have same sign, reset contrapoint c = a
        (if (f64.gt (f64.mul (local.get $fb) (local.get $fc)) (f64.const 0.0))
          (then
            (local.set $c (local.get $a))
            (local.set $fc (local.get $fa))
            (local.set $d (f64.sub (local.get $b) (local.get $a)))
            (local.set $e (local.get $d))
          )
        )

        (local.set $iter (i32.add (local.get $iter) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $step)
      )
    )

    (return (local.get $b) (local.get $fb) (local.get $iter))
  )

  ;; ==========================================================================
  ;; Brent's 1D Minimization (Parabolic Interpolation + Golden-Section Search)
  ;; Multi-value return: (x_min: f64, f_min: f64, iters: i32)
  ;; ==========================================================================
  (func $brent_minimize
    (param $fn_id i32) (param $p1 f64) (param $p2 f64)
    (param $ax f64) (param $bx f64) (param $tol f64) (param $max_iter i32)
    (result f64 f64 i32)

    (local $a f64) (local $b f64)
    (local $x f64) (local $w f64) (local $v f64)
    (local $fx f64) (local $fw f64) (local $fv f64)
    (local $d f64) (local $e f64)
    (local $xm f64) (local $tol1 f64) (local $tol2 f64)
    (local $r f64) (local $q f64) (local $p f64) (local $etemp f64)
    (local $u f64) (local $fu f64)
    (local $use_golden i32)
    (local $iter i32)
    (local $st i32)

    (@metadata.code.branch_hint "\00")
    (if (f64.ge (local.get $ax) (local.get $bx))
      (then (throw $err_bad_bracket (local.get $ax) (local.get $bx)))
    )

    (local.set $st (global.get $MIN_STATE))
    (local.set $a (local.get $ax))
    (local.set $b (local.get $bx))
    (local.set $x (f64.add (local.get $a) (f64.mul (global.get $GOLD_C) (f64.sub (local.get $b) (local.get $a)))))
    (local.set $w (local.get $x))
    (local.set $v (local.get $x))
    (local.set $fx (call $eval_fn (local.get $fn_id) (local.get $x) (local.get $p1) (local.get $p2)))
    (local.set $fw (local.get $fx))
    (local.set $fv (local.get $fx))
    (local.set $d (f64.const 0.0))
    (local.set $e (f64.const 0.0))
    (local.set $iter (i32.const 0))

    (block $done
      (loop $lp
        ;; Store 6-point state in linear memory
        (f64.store offset=0  (local.get $st) (local.get $a))
        (f64.store offset=8  (local.get $st) (local.get $b))
        (f64.store offset=16 (local.get $st) (local.get $x))
        (f64.store offset=24 (local.get $st) (local.get $w))
        (f64.store offset=32 (local.get $st) (local.get $v))
        (f64.store offset=40 (local.get $st) (local.get $fx))

        (local.set $xm (f64.mul (f64.const 0.5) (f64.add (local.get $a) (local.get $b))))
        (local.set $tol1 (f64.add (f64.mul (local.get $tol) (f64.abs (local.get $x))) (f64.const 1.0e-11)))
        (local.set $tol2 (f64.mul (f64.const 2.0) (local.get $tol1)))

        ;; Termination test: |x - xm| <= tol2 - 0.5*(b - a)
        (@metadata.code.branch_hint "\00")
        (br_if $done
          (f64.le
            (f64.abs (f64.sub (local.get $x) (local.get $xm)))
            (f64.sub (local.get $tol2) (f64.mul (f64.const 0.5) (f64.sub (local.get $b) (local.get $a))))
          )
        )

        (@metadata.code.branch_hint "\00")
        (if (i32.ge_u (local.get $iter) (local.get $max_iter))
          (then (throw $err_max_iter (local.get $iter) (f64.sub (local.get $b) (local.get $a))))
        )

        (local.set $use_golden (i32.const 1))

        ;; Attempt parabolic fit through (v, fv), (w, fw), (x, fx)
        (@metadata.code.branch_hint "\01")
        (if (f64.gt (f64.abs (local.get $e)) (local.get $tol1))
          (then
            (local.set $r (f64.mul (f64.sub (local.get $x) (local.get $w)) (f64.sub (local.get $fx) (local.get $fv))))
            (local.set $q (f64.mul (f64.sub (local.get $x) (local.get $v)) (f64.sub (local.get $fx) (local.get $fw))))
            (local.set $p (f64.sub
              (f64.mul (f64.sub (local.get $x) (local.get $v)) (local.get $q))
              (f64.mul (f64.sub (local.get $x) (local.get $w)) (local.get $r))))
            (local.set $q (f64.mul (f64.const 2.0) (f64.sub (local.get $q) (local.get $r))))
            (if (f64.gt (local.get $q) (f64.const 0.0))
              (then (local.set $p (f64.neg (local.get $p))))
              (else (local.set $q (f64.neg (local.get $q))))
            )
            (local.set $etemp (local.get $e))
            (local.set $e (local.get $d))

            ;; Accept parabolic step if inside (a, b) and strictly smaller than half prior step
            (@metadata.code.branch_hint "\01")
            (if (i32.and
                  (i32.and
                    (f64.lt (f64.abs (local.get $p)) (f64.abs (f64.mul (f64.const 0.5) (f64.mul (local.get $q) (local.get $etemp)))))
                    (f64.gt (local.get $p) (f64.mul (local.get $q) (f64.sub (local.get $a) (local.get $x)))))
                  (f64.lt (local.get $p) (f64.mul (local.get $q) (f64.sub (local.get $b) (local.get $x)))))
              (then
                (local.set $d (f64.div (local.get $p) (local.get $q)))
                (local.set $u (f64.add (local.get $x) (local.get $d)))
                (if (i32.or (f64.lt (f64.sub (local.get $u) (local.get $a)) (local.get $tol2))
                            (f64.lt (f64.sub (local.get $b) (local.get $u)) (local.get $tol2)))
                  (then
                    (local.set $d (f64.copysign (local.get $tol1) (f64.sub (local.get $xm) (local.get $x))))
                  )
                )
                (local.set $use_golden (i32.const 0))
                (global.set $para_steps (i32.add (global.get $para_steps) (i32.const 1)))
              )
            )
          )
        )

        ;; Golden-section fallback when parabolic fit is unsuitable
        (if (local.get $use_golden)
          (then
            (if (f64.ge (local.get $x) (local.get $xm))
              (then (local.set $e (f64.sub (local.get $a) (local.get $x))))
              (else (local.set $e (f64.sub (local.get $b) (local.get $x))))
            )
            (local.set $d (f64.mul (global.get $GOLD_C) (local.get $e)))
            (global.set $gold_steps (i32.add (global.get $gold_steps) (i32.const 1)))
          )
        )

        ;; Ensure evaluation point u is at least tol1 away from x
        (if (f64.ge (f64.abs (local.get $d)) (local.get $tol1))
          (then (local.set $u (f64.add (local.get $x) (local.get $d))))
          (else (local.set $u (f64.add (local.get $x) (f64.copysign (local.get $tol1) (local.get $d)))))
        )

        (local.set $fu (call $eval_fn (local.get $fn_id) (local.get $u) (local.get $p1) (local.get $p2)))

        ;; Update bracket [a, b] and best three points (x, w, v)
        (if (f64.le (local.get $fu) (local.get $fx))
          (then
            (if (f64.ge (local.get $u) (local.get $x))
              (then (local.set $a (local.get $x)))
              (else (local.set $b (local.get $x)))
            )
            (local.set $v (local.get $w))  (local.set $fv (local.get $fw))
            (local.set $w (local.get $x))  (local.set $fw (local.get $fx))
            (local.set $x (local.get $u))  (local.set $fx (local.get $fu))
          )
          (else
            (if (f64.lt (local.get $u) (local.get $x))
              (then (local.set $a (local.get $u)))
              (else (local.set $b (local.get $u)))
            )
            (if (i32.or (f64.le (local.get $fu) (local.get $fw)) (f64.eq (local.get $w) (local.get $x)))
              (then
                (local.set $v (local.get $w)) (local.set $fv (local.get $fw))
                (local.set $w (local.get $u)) (local.set $fw (local.get $fu))
              )
              (else
                (if (i32.or (i32.or (f64.le (local.get $fu) (local.get $fv)) (f64.eq (local.get $v) (local.get $x)))
                            (f64.eq (local.get $v) (local.get $w)))
                  (then
                    (local.set $v (local.get $u)) (local.set $fv (local.get $fu))
                  )
                )
              )
            )
          )
        )

        (local.set $iter (i32.add (local.get $iter) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $lp)
      )
    )

    (return (local.get $x) (local.get $fx) (local.get $iter))
  )

  ;; ==========================================================================
  ;; FNV-1a 64-bit Accumulator Helpers
  ;; ==========================================================================
  (func $mix_i64 (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211))
  )

  ;; Quantize f64 to fixed-point i64 at 1e10 precision for cross-engine exactness
  (func $quant_f64 (param $v f64) (result i64)
    (i64.trunc_f64_s (f64.nearest (f64.mul (local.get $v) (f64.const 1.0e10))))
  )

  ;; ==========================================================================
  ;; Exception-Safe Solver Wrappers using Wasm 3.0 `try_table`
  ;; ==========================================================================
  (func $solve_root_checked
    (param $fn_id i32) (param $p1 f64) (param $p2 f64)
    (param $a f64) (param $b f64) (param $tol f64) (param $max_iter i32)
    (result i64)
    (local $root f64)
    (local $fval f64)
    (local $iters i32)
    (local $e1 f64)
    (local $e2 f64)
    (local $code i32)
    (local $h i64)
    (local $off i32)

    (block $on_max_iter (result i32 f64)
      (block $on_domain (result i32 f64)
        (block $on_bad_bracket (result f64 f64)
          (try_table
            (catch $err_bad_bracket $on_bad_bracket)
            (catch $err_domain      $on_domain)
            (catch $err_max_iter    $on_max_iter)

            (call $brent_root
              (local.get $fn_id) (local.get $p1) (local.get $p2)
              (local.get $a) (local.get $b) (local.get $tol) (local.get $max_iter))
            (local.set $iters)
            (local.set $fval)
            (local.set $root)

            ;; Log solution into linear memory ring buffer (mod 112 entries)
            (local.set $off (i32.add (global.get $SOL_LOG)
              (i32.mul (i32.rem_u (global.get $log_count) (i32.const 112)) (i32.const 32))))
            (f64.store offset=0  (local.get $off) (local.get $root))
            (f64.store offset=8  (local.get $off) (local.get $fval))
            (i32.store offset=16 (local.get $off) (local.get $iters))
            (i32.store offset=20 (local.get $off) (local.get $fn_id))
            (global.set $log_count (i32.add (global.get $log_count) (i32.const 1)))

            ;; Residual verification: |f(root)| must be tiny (< 1e-8)
            (@metadata.code.branch_hint "\00")
            (if (f64.gt (f64.abs (local.get $fval)) (f64.const 1.0e-8))
              (then (return (i64.const 0xDEAD0001)))
            )

            (local.set $h (call $mix_i64 (i64.const 0x1111111111111111) (call $quant_f64 (local.get $root))))
            (local.set $h (call $mix_i64 (local.get $h) (i64.extend_i32_u (local.get $iters))))
            (return (local.get $h))
          )
          (unreachable)
        )
        ;; Caught $err_bad_bracket (fa, fb)
        (local.set $e2) (local.set $e1)
        (global.set $exn_caught (i32.add (global.get $exn_caught) (i32.const 1)))
        (return (call $mix_i64 (i64.const 0xE100000000000001)
          (i64.xor (call $quant_f64 (local.get $e1)) (call $quant_f64 (local.get $e2)))))
      )
      ;; Caught $err_domain (code, x)
      (local.set $e1) (local.set $code)
      (global.set $exn_caught (i32.add (global.get $exn_caught) (i32.const 1)))
      (return (call $mix_i64 (i64.const 0xE200000000000002)
        (i64.xor (i64.extend_i32_u (local.get $code)) (call $quant_f64 (local.get $e1)))))
    )
    ;; Caught $err_max_iter (iters, width)
    (local.set $e1) (local.set $code)
    (global.set $exn_caught (i32.add (global.get $exn_caught) (i32.const 1)))
    (call $mix_i64 (i64.const 0xE300000000000003)
      (i64.xor (i64.extend_i32_u (local.get $code)) (call $quant_f64 (local.get $e1))))
  )

  (func $minimize_checked
    (param $fn_id i32) (param $p1 f64) (param $p2 f64)
    (param $ax f64) (param $bx f64) (param $tol f64) (param $max_iter i32)
    (result i64)
    (local $xmin f64)
    (local $fmin f64)
    (local $iters i32)
    (local $fl f64)
    (local $fr f64)
    (local $e1 f64)
    (local $e2 f64)
    (local $code i32)
    (local $h i64)

    (block $on_max_iter (result i32 f64)
      (block $on_domain (result i32 f64)
        (block $on_bad_bracket (result f64 f64)
          (try_table
            (catch $err_bad_bracket $on_bad_bracket)
            (catch $err_domain      $on_domain)
            (catch $err_max_iter    $on_max_iter)

            (call $brent_minimize
              (local.get $fn_id) (local.get $p1) (local.get $p2)
              (local.get $ax) (local.get $bx) (local.get $tol) (local.get $max_iter))
            (local.set $iters)
            (local.set $fmin)
            (local.set $xmin)

            ;; Local optimality check: f(xmin) <= f(xmin +- 1e-5) + 1e-11
            (local.set $fl (call $eval_fn (local.get $fn_id) (f64.sub (local.get $xmin) (f64.const 1.0e-5)) (local.get $p1) (local.get $p2)))
            (local.set $fr (call $eval_fn (local.get $fn_id) (f64.add (local.get $xmin) (f64.const 1.0e-5)) (local.get $p1) (local.get $p2)))
            (@metadata.code.branch_hint "\00")
            (if (i32.or (f64.gt (local.get $fmin) (f64.add (local.get $fl) (f64.const 1.0e-10)))
                        (f64.gt (local.get $fmin) (f64.add (local.get $fr) (f64.const 1.0e-10))))
              (then (return (i64.const 0xDEAD0002)))
            )

            (local.set $h (call $mix_i64 (i64.const 0x2222222222222222) (call $quant_f64 (local.get $xmin))))
            (local.set $h (call $mix_i64 (local.get $h) (call $quant_f64 (local.get $fmin))))
            (local.set $h (call $mix_i64 (local.get $h) (i64.extend_i32_u (local.get $iters))))
            (return (local.get $h))
          )
          (unreachable)
        )
        ;; Caught $err_bad_bracket
        (local.set $e2) (local.set $e1)
        (global.set $exn_caught (i32.add (global.get $exn_caught) (i32.const 1)))
        (return (call $mix_i64 (i64.const 0xE400000000000004)
          (i64.xor (call $quant_f64 (local.get $e1)) (call $quant_f64 (local.get $e2)))))
      )
      ;; Caught $err_domain
      (local.set $e1) (local.set $code)
      (global.set $exn_caught (i32.add (global.get $exn_caught) (i32.const 1)))
      (return (call $mix_i64 (i64.const 0xE500000000000005)
        (i64.xor (i64.extend_i32_u (local.get $code)) (call $quant_f64 (local.get $e1)))))
    )
    ;; Caught $err_max_iter
    (local.set $e1) (local.set $code)
    (global.set $exn_caught (i32.add (global.get $exn_caught) (i32.const 1)))
    (call $mix_i64 (i64.const 0xE600000000000006)
      (i64.xor (i64.extend_i32_u (local.get $code)) (call $quant_f64 (local.get $e1))))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Zero-Import, Idempotent)
  ;; Solves parameterized families of transcendental root & minimization
  ;; problems plus exception-handling fault-injection cases.
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $acc i64)
    (local $i i32)
    (local $j i32)
    (local $fi f64)
    (local $fj f64)
    (local $e f64)
    (local $m f64)
    (local $r i64)

    ;; Reset all mutable global state for strict idempotency
    (global.set $iqi_steps (i32.const 0))
    (global.set $sec_steps (i32.const 0))
    (global.set $bis_steps (i32.const 0))
    (global.set $para_steps (i32.const 0))
    (global.set $gold_steps (i32.const 0))
    (global.set $exn_caught (i32.const 0))
    (global.set $log_count (i32.const 0))

    (local.set $acc (i64.const 0xcbf29ce484222325))

    ;; ------------------------------------------------------------------------
    ;; 1. Kepler Orbital Equation Sweep: 12 eccentricities x 25 mean anomalies = 300 solves
    ;; ------------------------------------------------------------------------
    (local.set $i (i32.const 0))
    (block $kepler_done
      (loop $kepler_e
        (br_if $kepler_done (i32.ge_u (local.get $i) (i32.const 12)))
        ;; e in [0.08, 0.96]
        (local.set $e (f64.add (f64.const 0.08) (f64.mul (f64.convert_i32_u (local.get $i)) (f64.const 0.08))))
        (local.set $j (i32.const 0))
        (block $kepler_m_done
          (loop $kepler_m
            (br_if $kepler_m_done (i32.ge_u (local.get $j) (i32.const 25)))
            (local.set $m (f64.mul (f64.add (f64.convert_i32_u (local.get $j)) (f64.const 0.5)) (f64.const 0.12)))
            (local.set $r (call $solve_root_checked
              (i32.const 0) (local.get $e) (local.get $m)
              (f64.const 0.0) (global.get $PI) (f64.const 1.0e-13) (i32.const 100)))
            (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br $kepler_m)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $kepler_e)
      )
    )

    ;; ------------------------------------------------------------------------
    ;; 2. Engineering & Physics Transcendental Root Families (7 families x 40 = 280 solves)
    ;; ------------------------------------------------------------------------
    (local.set $i (i32.const 0))
    (block $phys_done
      (loop $phys_lp
        (br_if $phys_done (i32.ge_u (local.get $i) (i32.const 40)))
        (local.set $fi (f64.convert_i32_u (local.get $i)))

        ;; Wien / Planck generalized displacement: p1 in [3.0, 6.9]
        (local.set $r (call $solve_root_checked
          (i32.const 1) (f64.add (f64.const 3.0) (f64.mul (local.get $fi) (f64.const 0.1))) (f64.const 0.0)
          (f64.const 1.0) (f64.const 9.0) (f64.const 1.0e-13) (i32.const 100)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        ;; Shockley diode operating point: Is in [1e-9..4e-8], 1/Vt in [18..25.8]
        (local.set $r (call $solve_root_checked
          (i32.const 2)
          (f64.mul (f64.const 1.0e-9) (f64.add (f64.const 1.0) (local.get $fi)))
          (f64.add (f64.const 18.0) (f64.mul (local.get $fi) (f64.const 0.2)))
          (f64.const 0.1) (f64.const 2.0) (f64.const 1.0e-13) (i32.const 100)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        ;; Colebrook-White pipe friction factor f in [0.005, 0.15]
        (local.set $r (call $solve_root_checked
          (i32.const 3)
          (f64.add (f64.const 1.0e-5) (f64.mul (local.get $fi) (f64.const 2.5e-4)))
          (f64.add (f64.const 4000.0) (f64.mul (local.get $fi) (f64.const 25000.0)))
          (f64.const 0.005) (f64.const 0.15) (f64.const 1.0e-13) (i32.const 100)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        ;; Damped oscillatory crossing cos(p1*x) - x*exp(-p2*x) = 0
        (local.set $r (call $solve_root_checked
          (i32.const 4)
          (f64.add (f64.const 0.8) (f64.mul (local.get $fi) (f64.const 0.02)))
          (f64.add (f64.const 0.1) (f64.mul (local.get $fi) (f64.const 0.015)))
          (f64.const 0.0) (f64.const 1.5) (f64.const 1.0e-13) (i32.const 100)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        ;; Sturm-Liouville eigenvalue sin(x) + p1*x*cos(x) - p2 = 0
        (local.set $r (call $solve_root_checked
          (i32.const 5)
          (f64.add (f64.const 0.4) (f64.mul (local.get $fi) (f64.const 0.05)))
          (f64.mul (local.get $fi) (f64.const 0.01))
          (f64.const 1.6) (f64.const 3.1) (f64.const 1.0e-13) (i32.const 100)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        ;; Implicit log-quadratic ln(x) + p1*x^2 - p2 = 0
        (local.set $r (call $solve_root_checked
          (i32.const 6)
          (f64.add (f64.const 0.25) (f64.mul (local.get $fi) (f64.const 0.05)))
          (f64.add (f64.const 0.5) (f64.mul (local.get $fi) (f64.const 0.1)))
          (f64.const 0.1) (f64.const 10.0) (f64.const 1.0e-13) (i32.const 100)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        ;; Perturbed cubic x^3 - p1*x - p2 + 0.1*sin(3*x) = 0
        (local.set $r (call $solve_root_checked
          (i32.const 7)
          (f64.add (f64.const 1.5) (f64.mul (local.get $fi) (f64.const 0.08)))
          (f64.add (f64.const 2.0) (f64.mul (local.get $fi) (f64.const 0.12)))
          (f64.const 0.5) (f64.const 5.0) (f64.const 1.0e-13) (i32.const 100)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $phys_lp)
      )
    )

    ;; ------------------------------------------------------------------------
    ;; 3. Brent 1D Minimization Families (6 potentials x 40 parameter points = 240 solves)
    ;; ------------------------------------------------------------------------
    (local.set $i (i32.const 0))
    (block $min_done
      (loop $min_lp
        (br_if $min_done (i32.ge_u (local.get $i) (i32.const 40)))
        (local.set $fi (f64.convert_i32_u (local.get $i)))

        ;; Morse interatomic potential
        (local.set $r (call $minimize_checked
          (i32.const 10)
          (f64.add (f64.const 1.2) (f64.mul (local.get $fi) (f64.const 0.04)))
          (f64.add (f64.const 1.5) (f64.mul (local.get $fi) (f64.const 0.03)))
          (f64.const 0.5) (f64.const 5.0) (global.get $SQRT_EPS) (i32.const 120)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        ;; Lennard-Jones 12-6 potential
        (local.set $r (call $minimize_checked
          (i32.const 11)
          (f64.add (f64.const 0.8) (f64.mul (local.get $fi) (f64.const 0.05)))
          (f64.add (f64.const 1.1) (f64.mul (local.get $fi) (f64.const 0.02)))
          (f64.const 0.7) (f64.const 4.0) (global.get $SQRT_EPS) (i32.const 120)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        ;; Log-barrier convex optimization
        (local.set $r (call $minimize_checked
          (i32.const 12)
          (f64.add (f64.const -2.0) (f64.mul (local.get $fi) (f64.const 0.1)))
          (f64.add (f64.const 0.5) (f64.mul (local.get $fi) (f64.const 0.08)))
          (f64.const 0.05) (f64.const 8.0) (global.get $SQRT_EPS) (i32.const 120)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        ;; Damped waveguide energy
        (local.set $r (call $minimize_checked
          (i32.const 13)
          (f64.add (f64.const 0.3) (f64.mul (local.get $fi) (f64.const 0.015)))
          (f64.add (f64.const 2.0) (f64.mul (local.get $fi) (f64.const 0.04)))
          (f64.const 0.8) (f64.const 4.0) (global.get $SQRT_EPS) (i32.const 120)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        ;; Hyperbolic catenary equilibrium
        (local.set $r (call $minimize_checked
          (i32.const 14)
          (f64.add (f64.const 0.5) (f64.mul (local.get $fi) (f64.const 0.02)))
          (f64.add (f64.const 0.4) (f64.mul (local.get $fi) (f64.const 0.06)))
          (f64.const -2.0) (f64.const 3.0) (global.get $SQRT_EPS) (i32.const 120)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        ;; Bragg-Williams mean-field spin free energy (ordered phase J > T)
        (local.set $r (call $minimize_checked
          (i32.const 15)
          (f64.add (f64.const 2.4) (f64.mul (local.get $fi) (f64.const 0.04)))
          (f64.const 1.0)
          (f64.const 0.05) (f64.const 0.995) (global.get $SQRT_EPS) (i32.const 120)))
        (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $min_lp)
      )
    )

    ;; ------------------------------------------------------------------------
    ;; 4. Exception Fault-Injection Cases (verifies Wasm 3.0 try_table paths)
    ;; ------------------------------------------------------------------------
    ;; Case A: Same-sign unbracketed interval -> throws $err_bad_bracket
    (local.set $r (call $solve_root_checked
      (i32.const 1) (f64.const 5.0) (f64.const 0.0)
      (f64.const 6.0) (f64.const 8.0) (f64.const 1.0e-12) (i32.const 50)))
    (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

    ;; Case B: Out-of-domain ln(x <= 0) -> throws $err_domain
    (local.set $r (call $solve_root_checked
      (i32.const 6) (f64.const 1.0) (f64.const 2.0)
      (f64.const -1.0) (f64.const 2.0) (f64.const 1.0e-12) (i32.const 50)))
    (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

    ;; Case C: Tight iteration budget (max_iter = 2) -> throws $err_max_iter
    (local.set $r (call $solve_root_checked
      (i32.const 0) (f64.const 0.95) (f64.const 0.5)
      (f64.const 0.0) (global.get $PI) (f64.const 1.0e-14) (i32.const 2)))
    (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

    ;; Case D: Inverted minimization bracket ax >= bx -> throws $err_bad_bracket
    (local.set $r (call $minimize_checked
      (i32.const 10) (f64.const 1.5) (f64.const 2.0)
      (f64.const 4.0) (f64.const 1.0) (global.get $SQRT_EPS) (i32.const 50)))
    (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

    ;; Case E: Negative x in Lennard-Jones -> throws $err_domain
    (local.set $r (call $minimize_checked
      (i32.const 11) (f64.const 1.0) (f64.const 1.0)
      (f64.const -2.0) (f64.const -0.5) (global.get $SQRT_EPS) (i32.const 50)))
    (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

    ;; Case F: Minimizer max_iter exceeded -> throws $err_max_iter
    (local.set $r (call $minimize_checked
      (i32.const 13) (f64.const 0.4) (f64.const 2.5)
      (f64.const 0.5) (f64.const 4.5) (f64.const 1.0e-12) (i32.const 3)))
    (local.set $acc (call $mix_i64 (local.get $acc) (local.get $r)))

    ;; Verify all 6 fault-injection exceptions fired and superlinear IQI/parabolic steps dominated
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (global.get $exn_caught) (i32.const 6))
      (then (return (i64.const 0xDEAD0003)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.le_u (global.get $iqi_steps) (global.get $bis_steps))
      (then (return (i64.const 0xDEAD0004)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.le_u (global.get $para_steps) (global.get $gold_steps))
      (then (return (i64.const 0xDEAD0005)))
    )

    ;; Fold solver telemetry into final 64-bit checksum
    (local.set $acc (call $mix_i64 (local.get $acc) (i64.extend_i32_u (global.get $iqi_steps))))
    (local.set $acc (call $mix_i64 (local.get $acc) (i64.extend_i32_u (global.get $sec_steps))))
    (local.set $acc (call $mix_i64 (local.get $acc) (i64.extend_i32_u (global.get $bis_steps))))
    (local.set $acc (call $mix_i64 (local.get $acc) (i64.extend_i32_u (global.get $para_steps))))
    (local.set $acc (call $mix_i64 (local.get $acc) (i64.extend_i32_u (global.get $gold_steps))))
    (local.set $acc (call $mix_i64 (local.get $acc) (i64.extend_i32_u (global.get $exn_caught))))
    (local.get $acc)
  )
)
