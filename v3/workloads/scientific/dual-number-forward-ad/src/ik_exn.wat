(module
  (import "main" "memory" (memory $m0 1))

  (tag $tag_indef_hessian (param i32 f64))

  ;; Attempts in-place 6x6 Cholesky factorization of H_reg = H + lambda * I.
  ;; Throws $tag_indef_hessian if any diagonal pivot <= 1e-9 (saddle / kinematic singularity).
  (func $try_chol_6x6 (param $H_ptr i32) (param $L_ptr i32) (param $lambda f64)
    (local $i i32)
    (local $j i32)
    (local $k i32)
    (local $sum f64)
    (local $diag f64)
    (local $lik f64)
    (local $ljk f64)

    ;; Zero L (36 * 8 = 288 bytes)
    (memory.fill $m0 (local.get $L_ptr) (i32.const 0) (i32.const 288))

    (local.set $i (i32.const 0))
    (block $i_done
      (loop $i_lp
        (br_if $i_done (i32.ge_s (local.get $i) (i32.const 6)))

        (local.set $j (i32.const 0))
        (block $j_done
          (loop $j_lp
            (br_if $j_done (i32.gt_s (local.get $j) (local.get $i)))
            (local.set $sum
              (f64.load $m0 (i32.add (local.get $H_ptr)
                (i32.shl (i32.add (i32.mul (local.get $i) (i32.const 6)) (local.get $j)) (i32.const 3)))))
            (if (i32.eq (local.get $i) (local.get $j))
              (then (local.set $sum (f64.add (local.get $sum) (local.get $lambda))))
            )

            (local.set $k (i32.const 0))
            (block $k_done
              (loop $k_lp
                (br_if $k_done (i32.ge_s (local.get $k) (local.get $j)))
                (local.set $lik
                  (f64.load $m0 (i32.add (local.get $L_ptr)
                    (i32.shl (i32.add (i32.mul (local.get $i) (i32.const 6)) (local.get $k)) (i32.const 3)))))
                (local.set $ljk
                  (f64.load $m0 (i32.add (local.get $L_ptr)
                    (i32.shl (i32.add (i32.mul (local.get $j) (i32.const 6)) (local.get $k)) (i32.const 3)))))
                (local.set $sum (f64.sub (local.get $sum) (f64.mul (local.get $lik) (local.get $ljk))))
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $k_lp)
              )
            )

            (if (i32.eq (local.get $i) (local.get $j))
              (then
                (if (f64.le (local.get $sum) (f64.const 1.0e-9))
                  (then (throw $tag_indef_hessian (local.get $i) (local.get $sum)))
                )
                (local.set $diag (f64.sqrt (local.get $sum)))
                (f64.store $m0
                  (i32.add (local.get $L_ptr)
                    (i32.shl (i32.add (i32.mul (local.get $i) (i32.const 6)) (local.get $i)) (i32.const 3)))
                  (local.get $diag))
              )
              (else
                (local.set $diag
                  (f64.load $m0 (i32.add (local.get $L_ptr)
                    (i32.shl (i32.add (i32.mul (local.get $j) (i32.const 6)) (local.get $j)) (i32.const 3)))))
                (f64.store $m0
                  (i32.add (local.get $L_ptr)
                    (i32.shl (i32.add (i32.mul (local.get $i) (i32.const 6)) (local.get $j)) (i32.const 3)))
                  (f64.div (local.get $sum) (local.get $diag)))
              )
            )

            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $j_lp)
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $i_lp)
      )
    )
  )

  ;; Guarded Cholesky factorization using Wasm 3.0 try_table exception handling.
  ;; Returns 1 on SPD success, 0 if $tag_indef_hessian was thrown & caught.
  (func (export "ik_chol_6x6_guarded") (param $H_ptr i32) (param $L_ptr i32) (param $lambda f64) (result i32)
    (block $on_indef (result i32 f64)
      (try_table (catch $tag_indef_hessian $on_indef)
        (call $try_chol_6x6 (local.get $H_ptr) (local.get $L_ptr) (local.get $lambda))
      )
      (return (i32.const 1))
    )
    (drop) ;; drop f64 pivot value
    (drop) ;; drop i32 row index
    (i32.const 0)
  )
)
