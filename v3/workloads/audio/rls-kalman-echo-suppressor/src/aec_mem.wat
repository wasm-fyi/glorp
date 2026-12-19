(module
  (import "main" "memory" (memory $m0 i64 32))

  ;; Dedicated memory64 secondary memory storing:
  ;;   0x00000..0x08000: P=8 MDF far-end FDL spectral blocks (each 512 f32 re + 512 f32 im = 4096 B)
  ;;   0x08000..0x10000: P=8 adaptive Kalman filter weights W_p (each 4096 B)
  ;;   0x10000..0x14000: P=8 diagonal Kalman error covariance P_p (each 512 f32 = 2048 B)
  (memory $fdl_mem (export "fdl_mem") i64 8 16)

  (global $SPEC_BYTES i64 (i64.const 4096))
  (global $HALF_BYTES i64 (i64.const 2048))
  (global $W_BASE i64 (i64.const 32768))
  (global $COV_BASE i64 (i64.const 65536))

  ;; Zero-initialize secondary MDF memory for idempotent benchmark re-execution
  (func (export "aec_mem_reset") (param $init_cov f32)
    (local $off i64)
    (local $vc v128)
    (memory.fill $fdl_mem (i64.const 0) (i32.const 0) (i64.const 81920))
    (local.set $vc (f32x4.splat (local.get $init_cov)))
    (local.set $off (i64.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $off) (i64.const 16384)))
        (v128.store $fdl_mem (i64.add (global.get $COV_BASE) (local.get $off)) (local.get $vc))
        (local.set $off (i64.add (local.get $off) (i64.const 16)))
        (br $lp)
      )
    )
  )

  ;; Store 512-bin complex far-end FFT spectrum from $m0 into FDL ring slot [0..7] in $fdl_mem
  (func (export "aec_mem_store_fdl") (param $slot i64) (param $re_ptr i64) (param $im_ptr i64)
    (local $dst_re i64)
    (local $dst_im i64)
    (local.set $dst_re (i64.mul (local.get $slot) (global.get $SPEC_BYTES)))
    (local.set $dst_im (i64.add (local.get $dst_re) (global.get $HALF_BYTES)))
    (memory.copy $fdl_mem $m0 (local.get $dst_re) (local.get $re_ptr) (global.get $HALF_BYTES))
    (memory.copy $fdl_mem $m0 (local.get $dst_im) (local.get $im_ptr) (global.get $HALF_BYTES))
  )

  ;; Compute partitioned MDF complex convolution Y_hat = sum_{p=0..P-1} W_p * X_{slot(p)}
  ;; using Wasm 3.0 f32x4.relaxed_madd and f32x4.relaxed_nmadd.
  (func (export "aec_mem_predict_echo")
    (param $head_slot i64)
    (param $num_parts i64)
    (param $out_re i64)
    (param $out_im i64)
    (local $p i64)
    (local $slot i64)
    (local $x_re i64)
    (local $x_im i64)
    (local $w_re i64)
    (local $w_im i64)
    (local $off i64)
    (local $xr v128)
    (local $xi v128)
    (local $wr v128)
    (local $wi v128)
    (local $ar v128)
    (local $ai v128)

    (memory.fill $m0 (local.get $out_re) (i32.const 0) (global.get $HALF_BYTES))
    (memory.fill $m0 (local.get $out_im) (i32.const 0) (global.get $HALF_BYTES))

    (local.set $p (i64.const 0))
    (block $pdone
      (loop $plp
        (br_if $pdone (i64.ge_u (local.get $p) (local.get $num_parts)))
        ;; slot = (head_slot + num_parts - p) % num_parts
        (local.set $slot
          (i64.rem_u
            (i64.sub (i64.add (local.get $head_slot) (local.get $num_parts)) (local.get $p))
            (local.get $num_parts)))
        (local.set $x_re (i64.mul (local.get $slot) (global.get $SPEC_BYTES)))
        (local.set $x_im (i64.add (local.get $x_re) (global.get $HALF_BYTES)))
        (local.set $w_re (i64.add (global.get $W_BASE) (i64.mul (local.get $p) (global.get $SPEC_BYTES))))
        (local.set $w_im (i64.add (local.get $w_re) (global.get $HALF_BYTES)))

        (local.set $off (i64.const 0))
        (block $bdone
          (loop $blp
            (br_if $bdone (i64.ge_u (local.get $off) (global.get $HALF_BYTES)))
            (local.set $xr (v128.load $fdl_mem (i64.add (local.get $x_re) (local.get $off))))
            (local.set $xi (v128.load $fdl_mem (i64.add (local.get $x_im) (local.get $off))))
            (local.set $wr (v128.load $fdl_mem (i64.add (local.get $w_re) (local.get $off))))
            (local.set $wi (v128.load $fdl_mem (i64.add (local.get $w_im) (local.get $off))))
            (local.set $ar (v128.load $m0 (i64.add (local.get $out_re) (local.get $off))))
            (local.set $ai (v128.load $m0 (i64.add (local.get $out_im) (local.get $off))))

            (local.set $ar
              (f32x4.relaxed_nmadd
                (local.get $xi) (local.get $wi)
                (f32x4.relaxed_madd (local.get $xr) (local.get $wr) (local.get $ar))))
            (local.set $ai
              (f32x4.relaxed_madd
                (local.get $xi) (local.get $wr)
                (f32x4.relaxed_madd (local.get $xr) (local.get $wi) (local.get $ai))))

            (v128.store $m0 (i64.add (local.get $out_re) (local.get $off)) (local.get $ar))
            (v128.store $m0 (i64.add (local.get $out_im) (local.get $off)) (local.get $ai))

            (local.set $off (i64.add (local.get $off) (i64.const 16)))
            (br $blp)
          )
        )

        (local.set $p (i64.add (local.get $p) (i64.const 1)))
        (br $plp)
      )
    )
  )

  ;; Compute total prior-weighted far-end power denom[k] = sum_p P_p(k) * |X_{slot(p)}(k)|^2 + meas_r[k]
  (func (export "aec_mem_kalman_denom")
    (param $head_slot i64)
    (param $num_parts i64)
    (param $meas_r_ptr i64)
    (param $denom_out_ptr i64)
    (local $p i64)
    (local $slot i64)
    (local $x_re i64)
    (local $x_im i64)
    (local $cov_p i64)
    (local $off i64)
    (local $xr v128)
    (local $xi v128)
    (local $pp v128)
    (local $px2 v128)
    (local $cur v128)

    (memory.copy $m0 $m0 (local.get $denom_out_ptr) (local.get $meas_r_ptr) (global.get $HALF_BYTES))

    (local.set $p (i64.const 0))
    (block $pdone
      (loop $plp
        (br_if $pdone (i64.ge_u (local.get $p) (local.get $num_parts)))
        (local.set $slot
          (i64.rem_u
            (i64.sub (i64.add (local.get $head_slot) (local.get $num_parts)) (local.get $p))
            (local.get $num_parts)))
        (local.set $x_re (i64.mul (local.get $slot) (global.get $SPEC_BYTES)))
        (local.set $x_im (i64.add (local.get $x_re) (global.get $HALF_BYTES)))
        (local.set $cov_p (i64.add (global.get $COV_BASE) (i64.mul (local.get $p) (global.get $HALF_BYTES))))

        (local.set $off (i64.const 0))
        (block $bdone
          (loop $blp
            (br_if $bdone (i64.ge_u (local.get $off) (global.get $HALF_BYTES)))
            (local.set $xr (v128.load $fdl_mem (i64.add (local.get $x_re) (local.get $off))))
            (local.set $xi (v128.load $fdl_mem (i64.add (local.get $x_im) (local.get $off))))
            (local.set $pp (v128.load $fdl_mem (i64.add (local.get $cov_p) (local.get $off))))
            (local.set $cur (v128.load $m0 (i64.add (local.get $denom_out_ptr) (local.get $off))))

            (local.set $px2
              (f32x4.relaxed_madd (local.get $xi) (local.get $xi)
                (f32x4.mul (local.get $xr) (local.get $xr))))
            (local.set $cur (f32x4.relaxed_madd (local.get $pp) (local.get $px2) (local.get $cur)))

            (v128.store $m0 (i64.add (local.get $denom_out_ptr) (local.get $off)) (local.get $cur))
            (local.set $off (i64.add (local.get $off) (i64.const 16)))
            (br $blp)
          )
        )

        (local.set $p (i64.add (local.get $p) (i64.const 1)))
        (br $plp)
      )
    )
  )

  ;; Compute unconstrained gradient step dW_p = mu_p * conj(X_{slot(p)}) * E and update P_p
  ;; Writes gradient for partition `p` to $m0 ($grad_re, $grad_im) so Zig applies MDF overlap-save projection,
  ;; then commits the projected weights back via aec_mem_commit_weight.
  (func (export "aec_mem_kalman_grad")
    (param $p i64)
    (param $slot i64)
    (param $err_re i64)
    (param $err_im i64)
    (param $denom_ptr i64)
    (param $proc_q f32)
    (param $a2 f32)
    (param $grad_re i64)
    (param $grad_im i64)
    (local $x_re i64)
    (local $x_im i64)
    (local $cov_p i64)
    (local $off i64)
    (local $xr v128)
    (local $xi v128)
    (local $er v128)
    (local $ei v128)
    (local $pp v128)
    (local $den v128)
    (local $mu v128)
    (local $px2 v128)
    (local $gr v128)
    (local $gi v128)
    (local $vq v128)
    (local $va2 v128)
    (local $vone v128)

    (local.set $x_re (i64.mul (local.get $slot) (global.get $SPEC_BYTES)))
    (local.set $x_im (i64.add (local.get $x_re) (global.get $HALF_BYTES)))
    (local.set $cov_p (i64.add (global.get $COV_BASE) (i64.mul (local.get $p) (global.get $HALF_BYTES))))
    (local.set $vq (f32x4.splat (local.get $proc_q)))
    (local.set $va2 (f32x4.splat (local.get $a2)))
    (local.set $vone (f32x4.splat (f32.const 1.0)))

    (local.set $off (i64.const 0))
    (block $bdone
      (loop $blp
        (br_if $bdone (i64.ge_u (local.get $off) (global.get $HALF_BYTES)))
        (local.set $xr (v128.load $fdl_mem (i64.add (local.get $x_re) (local.get $off))))
        (local.set $xi (v128.load $fdl_mem (i64.add (local.get $x_im) (local.get $off))))
        (local.set $er (v128.load $m0 (i64.add (local.get $err_re) (local.get $off))))
        (local.set $ei (v128.load $m0 (i64.add (local.get $err_im) (local.get $off))))
        (local.set $pp (v128.load $fdl_mem (i64.add (local.get $cov_p) (local.get $off))))
        (local.set $den (v128.load $m0 (i64.add (local.get $denom_ptr) (local.get $off))))

        ;; Kalman gain mu = pp / den
        (local.set $mu (f32x4.div (local.get $pp) (local.get $den)))

        ;; conj(X) * E = (xr*er + xi*ei) + j*(xr*ei - xi*er)
        (local.set $gr
          (f32x4.mul (local.get $mu)
            (f32x4.relaxed_madd (local.get $xi) (local.get $ei)
              (f32x4.mul (local.get $xr) (local.get $er)))))
        (local.set $gi
          (f32x4.mul (local.get $mu)
            (f32x4.relaxed_nmadd (local.get $xi) (local.get $er)
              (f32x4.mul (local.get $xr) (local.get $ei)))))

        (v128.store $m0 (i64.add (local.get $grad_re) (local.get $off)) (local.get $gr))
        (v128.store $m0 (i64.add (local.get $grad_im) (local.get $off)) (local.get $gi))

        ;; Update covariance: P_next = a2 * (1 - 0.5 * mu * |X|^2) * P + Q
        (local.set $px2
          (f32x4.relaxed_madd (local.get $xi) (local.get $xi)
            (f32x4.mul (local.get $xr) (local.get $xr))))
        (local.set $pp
          (f32x4.relaxed_madd
            (f32x4.mul (local.get $va2) (local.get $pp))
            (f32x4.relaxed_nmadd (f32x4.mul (local.get $mu) (f32x4.splat (f32.const 0.5))) (local.get $px2) (local.get $vone))
            (local.get $vq)))
        (local.set $pp (f32x4.relaxed_max (local.get $pp) (f32x4.splat (f32.const 1.0e-6))))
        (v128.store $fdl_mem (i64.add (local.get $cov_p) (local.get $off)) (local.get $pp))

        (local.set $off (i64.add (local.get $off) (i64.const 16)))
        (br $blp)
      )
    )
  )

  ;; Commit constrained gradient update W_p = A * W_p + grad_p into $fdl_mem
  (func (export "aec_mem_commit_weight")
    (param $p i64)
    (param $a_trans f32)
    (param $grad_re i64)
    (param $grad_im i64)
    (local $w_re i64)
    (local $w_im i64)
    (local $off i64)
    (local $va v128)
    (local $wr v128)
    (local $wi v128)
    (local $gr v128)
    (local $gi v128)

    (local.set $w_re (i64.add (global.get $W_BASE) (i64.mul (local.get $p) (global.get $SPEC_BYTES))))
    (local.set $w_im (i64.add (local.get $w_re) (global.get $HALF_BYTES)))
    (local.set $va (f32x4.splat (local.get $a_trans)))

    (local.set $off (i64.const 0))
    (block $bdone
      (loop $blp
        (br_if $bdone (i64.ge_u (local.get $off) (global.get $HALF_BYTES)))
        (local.set $wr (v128.load $fdl_mem (i64.add (local.get $w_re) (local.get $off))))
        (local.set $wi (v128.load $fdl_mem (i64.add (local.get $w_im) (local.get $off))))
        (local.set $gr (v128.load $m0 (i64.add (local.get $grad_re) (local.get $off))))
        (local.set $gi (v128.load $m0 (i64.add (local.get $grad_im) (local.get $off))))

        (local.set $wr (f32x4.relaxed_madd (local.get $wr) (local.get $va) (local.get $gr)))
        (local.set $wi (f32x4.relaxed_madd (local.get $wi) (local.get $va) (local.get $gi)))

        (v128.store $fdl_mem (i64.add (local.get $w_re) (local.get $off)) (local.get $wr))
        (v128.store $fdl_mem (i64.add (local.get $w_im) (local.get $off)) (local.get $wi))

        (local.set $off (i64.add (local.get $off) (i64.const 16)))
        (br $blp)
      )
    )
  )
)
