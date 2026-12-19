(module
  ;; 1 page = 65536 bytes:
  ;;   0x0000..0x1FFF: sub[1024]    (f64, sub-diagonal a_i)
  ;;   0x2000..0x3FFF: main[1024]   (f64, main diagonal b_i)
  ;;   0x4000..0x5FFF: super[1024]  (f64, super-diagonal c_i)
  ;;   0x6000..0x7FFF: rhs[1024]    (f64, right-hand side d_i)
  ;;   0x8000..0x9FFF: sol[1024]    (f64, solution x_i)
  ;;   0xA000..0xBFFF: cp[1024]     (f64, modified super-diagonal c'_i)
  ;;   0xC000..0xDFFF: dp[1024]     (f64, modified RHS d'_i)
  ;;   0xE000..0xFFFF: aux[1024]    (f64, knot spacing h_i / diffusivity r_i)
  (memory 1)

  ;; FNV-1a 64-bit step: hash = (hash ^ val) * 1099511628211
  (func $fnv1a_u64 (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 1099511628211)
    )
  )

  ;; Hash canonical IEEE-754 f64 (+0.0 normalizes -0.0)
  (func $fnv1a_f64 (param $h i64) (param $x f64) (result i64)
    (call $fnv1a_u64
      (local.get $h)
      (i64.reinterpret_f64 (f64.add (local.get $x) (f64.const 0.0)))
    )
  )

  ;; O(n) Thomas TDMA tridiagonal solver without pivoting.
  ;; Solves a[i]*x[i-1] + b[i]*x[i] + c[i]*x[i+1] = d[i] for i = 0..n-1.
  ;; Preserves sub/main/super/rhs intact so exact residual verification can run.
  (func $thomas_solve (param $n i32)
    (local $i i32)
    (local $off i32)
    (local $prev_off i32)
    (local $inv f64)
    (local $a f64)
    (local $denom f64)
    (local $x_next f64)

    ;; Row 0: inv = 1.0 / b[0], cp[0] = c[0] * inv, dp[0] = d[0] * inv
    (local.set $inv (f64.div (f64.const 1.0) (f64.load offset=0x2000 (i32.const 0))))
    (f64.store offset=0xA000 (i32.const 0)
      (f64.mul (f64.load offset=0x4000 (i32.const 0)) (local.get $inv))
    )
    (f64.store offset=0xC000 (i32.const 0)
      (f64.mul (f64.load offset=0x6000 (i32.const 0)) (local.get $inv))
    )

    ;; Forward elimination sweep: i = 1 .. n - 1
    (local.set $i (i32.const 1))
    (block $fwd_done
      (loop $fwd_loop
        (br_if $fwd_done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $off (i32.shl (local.get $i) (i32.const 3)))
        (local.set $prev_off (i32.sub (local.get $off) (i32.const 8)))

        (local.set $a (f64.load offset=0x0000 (local.get $off)))
        (local.set $denom
          (f64.sub
            (f64.load offset=0x2000 (local.get $off))
            (f64.mul (local.get $a) (f64.load offset=0xA000 (local.get $prev_off)))
          )
        )
        (local.set $inv (f64.div (f64.const 1.0) (local.get $denom)))

        (f64.store offset=0xA000 (local.get $off)
          (f64.mul (f64.load offset=0x4000 (local.get $off)) (local.get $inv))
        )
        (f64.store offset=0xC000 (local.get $off)
          (f64.mul
            (f64.sub
              (f64.load offset=0x6000 (local.get $off))
              (f64.mul (local.get $a) (f64.load offset=0xC000 (local.get $prev_off)))
            )
            (local.get $inv)
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $fwd_loop)
      )
    )

    ;; Back substitution: x[n-1] = dp[n-1], then i = n-2 .. 0
    (local.set $i (i32.sub (local.get $n) (i32.const 1)))
    (local.set $off (i32.shl (local.get $i) (i32.const 3)))
    (local.set $x_next (f64.load offset=0xC000 (local.get $off)))
    (f64.store offset=0x8000 (local.get $off) (local.get $x_next))

    (block $bwd_done
      (loop $bwd_loop
        (br_if $bwd_done (i32.eqz (local.get $i)))
        (local.set $i (i32.sub (local.get $i) (i32.const 1)))
        (local.set $off (i32.shl (local.get $i) (i32.const 3)))

        (local.set $x_next
          (f64.sub
            (f64.load offset=0xC000 (local.get $off))
            (f64.mul (f64.load offset=0xA000 (local.get $off)) (local.get $x_next))
          )
        )
        (f64.store offset=0x8000 (local.get $off) (local.get $x_next))
        (br $bwd_loop)
      )
    )
  )

  ;; Verify max infinity-norm residual ||A*x - d||_inf < 1e-10 and hash x[0..n-1]
  (func $verify_and_hash (param $n i32) (param $hash i64) (result i64)
    (local $i i32)
    (local $off i32)
    (local $nm1 i32)
    (local $ax f64)
    (local $res f64)
    (local $max_res f64)

    (local.set $nm1 (i32.sub (local.get $n) (i32.const 1)))
    (local.set $max_res (f64.const 0.0))
    (local.set $i (i32.const 0))

    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $off (i32.shl (local.get $i) (i32.const 3)))

        ;; ax = b[i] * x[i]
        (local.set $ax
          (f64.mul
            (f64.load offset=0x2000 (local.get $off))
            (f64.load offset=0x8000 (local.get $off))
          )
        )
        ;; if i > 0: ax += a[i] * x[i-1]
        (if (i32.gt_u (local.get $i) (i32.const 0))
          (then
            (local.set $ax
              (f64.add (local.get $ax)
                (f64.mul
                  (f64.load offset=0x0000 (local.get $off))
                  (f64.load offset=0x8000 (i32.sub (local.get $off) (i32.const 8)))
                )
              )
            )
          )
        )
        ;; if i < n - 1: ax += c[i] * x[i+1]
        (if (i32.lt_u (local.get $i) (local.get $nm1))
          (then
            (local.set $ax
              (f64.add (local.get $ax)
                (f64.mul
                  (f64.load offset=0x4000 (local.get $off))
                  (f64.load offset=0x8000 (i32.add (local.get $off) (i32.const 8)))
                )
              )
            )
          )
        )

        (local.set $res (f64.abs (f64.sub (local.get $ax) (f64.load offset=0x6000 (local.get $off)))))
        (if (f64.gt (local.get $res) (local.get $max_res))
          (then (local.set $max_res (local.get $res)))
        )

        (local.set $hash (call $fnv1a_f64 (local.get $hash) (f64.load offset=0x8000 (local.get $off))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )

    ;; Fold residual-pass flag (1 if max_res < 1e-10 else 0) into checksum
    (call $fnv1a_u64
      (local.get $hash)
      (i64.extend_i32_u (f64.lt (local.get $max_res) (f64.const 1e-10)))
    )
  )

  ;; Smooth deterministic curve y(i) for cubic spline interpolation
  (func $spline_y (param $i i32) (result f64)
    (local $t f64)
    (local $u f64)
    ;; t in [-1, 1]
    (local.set $t
      (f64.sub
        (f64.mul (f64.convert_i32_u (local.get $i)) (f64.const 0.001953125))
        (f64.const 1.0)
      )
    )
    ;; Smooth rational wave + cubic polynomial: t^3 - 0.6*t + 1.0 / (1.0 + 4.0*t^2)
    (local.set $u (f64.mul (local.get $t) (local.get $t)))
    (f64.add
      (f64.sub
        (f64.mul (local.get $u) (local.get $t))
        (f64.mul (f64.const 0.6) (local.get $t))
      )
      (f64.div (f64.const 1.0) (f64.add (f64.const 1.0) (f64.mul (f64.const 4.0) (local.get $u))))
    )
  )

  ;; Assemble 1024-unknown non-uniform natural cubic spline system
  ;; h[i] stored in aux[0..n-1]; strictly diagonally dominant (b_i = 2*(h_{i-1} + h_i))
  (func $setup_cubic_spline (param $n i32)
    (local $i i32)
    (local $off i32)
    (local $nm1 i32)
    (local $hm f64)
    (local $hp f64)
    (local $ym f64)
    (local $yc f64)
    (local $yp f64)

    (local.set $nm1 (i32.sub (local.get $n) (i32.const 1)))

    ;; Fill non-uniform knot spacings h[i] = 0.75 + 0.5 * ((i*17 + 5) & 31) / 31.0
    (local.set $i (i32.const 0))
    (block $h_done
      (loop $h_loop
        (br_if $h_done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $off (i32.shl (local.get $i) (i32.const 3)))
        (f64.store offset=0xE000 (local.get $off)
          (f64.add
            (f64.const 0.75)
            (f64.mul
              (f64.convert_i32_u
                (i32.and
                  (i32.add (i32.mul (local.get $i) (i32.const 17)) (i32.const 5))
                  (i32.const 31)
                )
              )
              (f64.const 0.016129032258064516) ;; 0.5 / 31.0
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $h_loop)
      )
    )

    ;; Natural boundary row 0: M_0 = 0
    (f64.store offset=0x0000 (i32.const 0) (f64.const 0.0))
    (f64.store offset=0x2000 (i32.const 0) (f64.const 1.0))
    (f64.store offset=0x4000 (i32.const 0) (f64.const 0.0))
    (f64.store offset=0x6000 (i32.const 0) (f64.const 0.0))

    ;; Interior rows i = 1 .. n - 2
    (local.set $i (i32.const 1))
    (block $int_done
      (loop $int_loop
        (br_if $int_done (i32.ge_u (local.get $i) (local.get $nm1)))
        (local.set $off (i32.shl (local.get $i) (i32.const 3)))
        (local.set $hm (f64.load offset=0xE000 (i32.sub (local.get $off) (i32.const 8))))
        (local.set $hp (f64.load offset=0xE000 (local.get $off)))

        (f64.store offset=0x0000 (local.get $off) (local.get $hm))
        (f64.store offset=0x2000 (local.get $off) (f64.mul (f64.const 2.0) (f64.add (local.get $hm) (local.get $hp))))
        (f64.store offset=0x4000 (local.get $off) (local.get $hp))

        (local.set $ym (call $spline_y (i32.sub (local.get $i) (i32.const 1))))
        (local.set $yc (call $spline_y (local.get $i)))
        (local.set $yp (call $spline_y (i32.add (local.get $i) (i32.const 1))))

        (f64.store offset=0x6000 (local.get $off)
          (f64.mul
            (f64.const 6.0)
            (f64.sub
              (f64.div (f64.sub (local.get $yp) (local.get $yc)) (local.get $hp))
              (f64.div (f64.sub (local.get $yc) (local.get $ym)) (local.get $hm))
            )
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $int_loop)
      )
    )

    ;; Natural boundary row n-1: M_{n-1} = 0
    (local.set $off (i32.shl (local.get $nm1) (i32.const 3)))
    (f64.store offset=0x0000 (local.get $off) (f64.const 0.0))
    (f64.store offset=0x2000 (local.get $off) (f64.const 1.0))
    (f64.store offset=0x4000 (local.get $off) (f64.const 0.0))
    (f64.store offset=0x6000 (local.get $off) (f64.const 0.0))
  )

  ;; Run 64 implicit Backward-Euler 1D heat diffusion steps on 1024-point grid
  ;; with spatially varying diffusivity r[i] and radiative cooling term.
  (func $run_implicit_diffusion (param $n i32) (param $steps i32) (param $hash i64) (result i64)
    (local $i i32)
    (local $step i32)
    (local $off i32)
    (local $nm1 i32)
    (local $r f64)
    (local $xi f64)
    (local $dist f64)

    (local.set $nm1 (i32.sub (local.get $n) (i32.const 1)))

    ;; Initialize diffusivity r[i] in aux[], tridiagonal diagonals, and initial temperature u^0 in sol[]
    (local.set $i (i32.const 0))
    (block $init_done
      (loop $init_loop
        (br_if $init_done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $off (i32.shl (local.get $i) (i32.const 3)))

        ;; r[i] = 0.8 + 0.6 * ((i*13 + 7) & 63) / 63.0
        (local.set $r
          (f64.add
            (f64.const 0.8)
            (f64.mul
              (f64.convert_i32_u
                (i32.and
                  (i32.add (i32.mul (local.get $i) (i32.const 13)) (i32.const 7))
                  (i32.const 63)
                )
              )
              (f64.const 0.009523809523809525) ;; 0.6 / 63.0
            )
          )
        )
        (f64.store offset=0xE000 (local.get $off) (local.get $r))

        ;; Diagonally dominant implicit diffusion matrix:
        ;;   row 0 & n-1: Dirichlet boundaries (u_0 = 1.0, u_{n-1} = 0.25)
        ;;   interior: -r*u_{i-1} + (1.02 + 2*r)*u_i - r*u_{i+1} = rhs_i
        (if (i32.or (i32.eqz (local.get $i)) (i32.eq (local.get $i) (local.get $nm1)))
          (then
            (f64.store offset=0x0000 (local.get $off) (f64.const 0.0))
            (f64.store offset=0x2000 (local.get $off) (f64.const 1.0))
            (f64.store offset=0x4000 (local.get $off) (f64.const 0.0))
          )
          (else
            (f64.store offset=0x0000 (local.get $off) (f64.neg (local.get $r)))
            (f64.store offset=0x2000 (local.get $off)
              (f64.add (f64.const 1.02) (f64.mul (f64.const 2.0) (local.get $r)))
            )
            (f64.store offset=0x4000 (local.get $off) (f64.neg (local.get $r)))
          )
        )

        ;; Initial temperature u^0[i]: sharp localized thermal spike near center + linear ramp
        (local.set $xi (f64.mul (f64.convert_i32_u (local.get $i)) (f64.const 0.0009775171065493646))) ;; i / 1023.0
        (local.set $dist (f64.sub (local.get $xi) (f64.const 0.375)))
        (f64.store offset=0x8000 (local.get $off)
          (f64.add
            (f64.sub (f64.const 1.0) (f64.mul (f64.const 0.75) (local.get $xi)))
            (f64.div (f64.const 2.5) (f64.add (f64.const 1.0) (f64.mul (f64.const 64.0) (f64.mul (local.get $dist) (local.get $dist)))))
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $init_loop)
      )
    )

    ;; Step forward in time: 64 tridiagonal solves of size 1024
    (local.set $step (i32.const 0))
    (block $steps_done
      (loop $step_loop
        (br_if $steps_done (i32.ge_u (local.get $step) (local.get $steps)))

        ;; Build RHS from previous u (sol[]) plus localized internal heat source
        (f64.store offset=0x6000 (i32.const 0) (f64.const 1.0))
        (local.set $i (i32.const 1))
        (block $rhs_done
          (loop $rhs_loop
            (br_if $rhs_done (i32.ge_u (local.get $i) (local.get $nm1)))
            (local.set $off (i32.shl (local.get $i) (i32.const 3)))
            ;; source = 0.04 inside heater band [512..639], else 0.0
            (f64.store offset=0x6000 (local.get $off)
              (f64.add
                (f64.load offset=0x8000 (local.get $off))
                (select
                  (f64.const 0.04)
                  (f64.const 0.0)
                  (i32.and
                    (i32.ge_u (local.get $i) (i32.const 512))
                    (i32.lt_u (local.get $i) (i32.const 640))
                  )
                )
              )
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $rhs_loop)
          )
        )
        (f64.store offset=0x6000 (i32.shl (local.get $nm1) (i32.const 3)) (f64.const 0.25))

        (call $thomas_solve (local.get $n))

        ;; Periodically verify exact residual and fold solution state into checksum
        (if (i32.eqz (i32.and (i32.add (local.get $step) (i32.const 1)) (i32.const 15)))
          (then
            (local.set $hash (call $verify_and_hash (local.get $n) (local.get $hash)))
          )
        )

        (local.set $step (i32.add (local.get $step) (i32.const 1)))
        (br $step_loop)
      )
    )

    (local.get $hash)
  )

  ;; Exported pure idempotent benchmark entrypoint
  (func (export "benchmark") (result i64)
    (local $hash i64)
    ;; FNV-1a 64-bit offset basis 14695981039346656037
    (local.set $hash (i64.const -3750763034362895579))

    ;; 1. 1024-unknown non-uniform natural cubic spline system
    (call $setup_cubic_spline (i32.const 1024))
    (call $thomas_solve (i32.const 1024))
    (local.set $hash (call $verify_and_hash (i32.const 1024) (local.get $hash)))

    ;; 2. 64 steps of 1024-unknown implicit 1D heat diffusion
    (local.set $hash (call $run_implicit_diffusion (i32.const 1024) (i32.const 64) (local.get $hash)))

    (local.get $hash)
  )
)
