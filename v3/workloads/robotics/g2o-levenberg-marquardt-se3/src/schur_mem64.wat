(module
  ;; Wasm 3.0 Memory64 Block-Sparse Schur-Complement Linear Solver
  ;; Memory layout (64-bit byte offsets):
  ;;   0x000000: S matrix (n_dim x n_dim f64, row-major)
  ;;   base_b  : RHS vector b_S (n_dim f64)
  ;;   base_x  : Solution vector dx_c (n_dim f64)
  (memory $schur i64 16 256)

  (global $n_dim (mut i32) (i32.const 0))
  (global $base_b (mut i64) (i64.const 0))
  (global $base_x (mut i64) (i64.const 0))
  (global $solve_count (mut i64) (i64.const 0))

  (func $ensure_bytes (param $need_bytes i64)
    (local $need_pages i64)
    (local $cur_pages i64)
    (local.set $need_pages (i64.shr_u (i64.add (local.get $need_bytes) (i64.const 65535)) (i64.const 16)))
    (local.set $cur_pages (memory.size $schur))
    (if (i64.gt_u (local.get $need_pages) (local.get $cur_pages))
      (then
        (drop (memory.grow $schur (i64.sub (local.get $need_pages) (local.get $cur_pages))))
      )
    )
  )

  (func (export "schur64_init") (param $n i32)
    (local $n64 i64)
    (local $s_bytes i64)
    (local $v_bytes i64)
    (local $total i64)
    (local.set $n64 (i64.extend_i32_u (local.get $n)))
    (local.set $s_bytes (i64.mul (i64.mul (local.get $n64) (local.get $n64)) (i64.const 8)))
    (local.set $v_bytes (i64.mul (local.get $n64) (i64.const 8)))
    (local.set $total (i64.add (i64.add (local.get $s_bytes) (local.get $v_bytes)) (local.get $v_bytes)))
    (call $ensure_bytes (i64.add (local.get $total) (i64.const 64)))
    (global.set $n_dim (local.get $n))
    (global.set $base_b (local.get $s_bytes))
    (global.set $base_x (i64.add (local.get $s_bytes) (local.get $v_bytes)))
    (memory.fill $schur (i64.const 0) (i32.const 0) (local.get $total))
  )

  (func (export "schur64_add_entry") (param $row i32) (param $col i32) (param $val f64)
    (local $off i64)
    (local.set $off
      (i64.mul
        (i64.add
          (i64.mul (i64.extend_i32_u (local.get $row)) (i64.extend_i32_u (global.get $n_dim)))
          (i64.extend_i32_u (local.get $col)))
        (i64.const 8)))
    (f64.store $schur (local.get $off)
      (f64.add (f64.load $schur (local.get $off)) (local.get $val)))
  )

  (func (export "schur64_add_rhs") (param $row i32) (param $val f64)
    (local $off i64)
    (local.set $off (i64.add (global.get $base_b) (i64.mul (i64.extend_i32_u (local.get $row)) (i64.const 8))))
    (f64.store $schur (local.get $off)
      (f64.add (f64.load $schur (local.get $off)) (local.get $val)))
  )

  (func (export "schur64_add_diag") (param $row i32) (param $val f64)
    (local $off i64)
    (local $r64 i64)
    (local.set $r64 (i64.extend_i32_u (local.get $row)))
    (local.set $off
      (i64.mul
        (i64.add (i64.mul (local.get $r64) (i64.extend_i32_u (global.get $n_dim))) (local.get $r64))
        (i64.const 8)))
    (f64.store $schur (local.get $off)
      (f64.add (f64.load $schur (local.get $off)) (local.get $val)))
  )

  (func (export "schur64_get_sol") (param $row i32) (result f64)
    (f64.load $schur
      (i64.add (global.get $base_x) (i64.mul (i64.extend_i32_u (local.get $row)) (i64.const 8))))
  )

  ;; In-place Cholesky factorization S = L * L^T + forward/back solve directly in memory64
  ;; Returns 1 if SPD succeeded, 0 if matrix is not positive definite
  (func (export "schur64_cholesky_solve") (result i32)
    (local $n i32)
    (local $n64 i64)
    (local $i i32)
    (local $j i32)
    (local $k i32)
    (local $sum f64)
    (local $diag f64)
    (local $inv_diag f64)
    (local $row_i i64)
    (local $row_j i64)
    (local $off_ij i64)

    (local.set $n (global.get $n_dim))
    (local.set $n64 (i64.extend_i32_u (local.get $n)))

    ;; Cholesky-Banachiewicz lower-triangular factorization in-place
    (local.set $i (i32.const 0))
    (block $fact_done
      (loop $fact_i
        (br_if $fact_done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $row_i (i64.mul (i64.extend_i32_u (local.get $i)) (local.get $n64)))
        (local.set $j (i32.const 0))
        (block $j_done
          (loop $fact_j
            (br_if $j_done (i32.gt_s (local.get $j) (local.get $i)))
            (local.set $row_j (i64.mul (i64.extend_i32_u (local.get $j)) (local.get $n64)))
            (local.set $off_ij (i64.mul (i64.add (local.get $row_i) (i64.extend_i32_u (local.get $j))) (i64.const 8)))
            (local.set $sum (f64.load $schur (local.get $off_ij)))
            (local.set $k (i32.const 0))
            (block $k_done
              (loop $fact_k
                (br_if $k_done (i32.ge_s (local.get $k) (local.get $j)))
                (local.set $sum
                  (f64.sub
                    (local.get $sum)
                    (f64.mul
                      (f64.load $schur (i64.mul (i64.add (local.get $row_i) (i64.extend_i32_u (local.get $k))) (i64.const 8)))
                      (f64.load $schur (i64.mul (i64.add (local.get $row_j) (i64.extend_i32_u (local.get $k))) (i64.const 8))))))
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $fact_k)
              )
            )
            (if (i32.eq (local.get $i) (local.get $j))
              (then
                (if (f64.le (local.get $sum) (f64.const 1e-12))
                  (then (return (i32.const 0))))
                (f64.store $schur (local.get $off_ij) (f64.sqrt (local.get $sum)))
              )
              (else
                (local.set $diag
                  (f64.load $schur (i64.mul (i64.add (local.get $row_j) (i64.extend_i32_u (local.get $j))) (i64.const 8))))
                (f64.store $schur (local.get $off_ij) (f64.div (local.get $sum) (local.get $diag)))
              )
            )
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $fact_j)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $fact_i)
      )
    )

    ;; Forward substitution: L * y = b_S (stored into x)
    (local.set $i (i32.const 0))
    (block $fwd_done
      (loop $fwd_i
        (br_if $fwd_done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $row_i (i64.mul (i64.extend_i32_u (local.get $i)) (local.get $n64)))
        (local.set $sum
          (f64.load $schur (i64.add (global.get $base_b) (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 8)))))
        (local.set $k (i32.const 0))
        (block $fk_done
          (loop $fwd_k
            (br_if $fk_done (i32.ge_s (local.get $k) (local.get $i)))
            (local.set $sum
              (f64.sub
                (local.get $sum)
                (f64.mul
                  (f64.load $schur (i64.mul (i64.add (local.get $row_i) (i64.extend_i32_u (local.get $k))) (i64.const 8)))
                  (f64.load $schur (i64.add (global.get $base_x) (i64.mul (i64.extend_i32_u (local.get $k)) (i64.const 8)))))))
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $fwd_k)
          )
        )
        (local.set $diag
          (f64.load $schur (i64.mul (i64.add (local.get $row_i) (i64.extend_i32_u (local.get $i))) (i64.const 8))))
        (f64.store $schur
          (i64.add (global.get $base_x) (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 8)))
          (f64.div (local.get $sum) (local.get $diag)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $fwd_i)
      )
    )

    ;; Backward substitution: L^T * x = y
    (local.set $i (i32.sub (local.get $n) (i32.const 1)))
    (block $bwd_done
      (loop $bwd_i
        (br_if $bwd_done (i32.lt_s (local.get $i) (i32.const 0)))
        (local.set $sum
          (f64.load $schur (i64.add (global.get $base_x) (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 8)))))
        (local.set $k (i32.add (local.get $i) (i32.const 1)))
        (block $bk_done
          (loop $bwd_k
            (br_if $bk_done (i32.ge_s (local.get $k) (local.get $n)))
            (local.set $row_j (i64.mul (i64.extend_i32_u (local.get $k)) (local.get $n64)))
            (local.set $sum
              (f64.sub
                (local.get $sum)
                (f64.mul
                  (f64.load $schur (i64.mul (i64.add (local.get $row_j) (i64.extend_i32_u (local.get $i))) (i64.const 8)))
                  (f64.load $schur (i64.add (global.get $base_x) (i64.mul (i64.extend_i32_u (local.get $k)) (i64.const 8)))))))
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $bwd_k)
          )
        )
        (local.set $row_i (i64.mul (i64.extend_i32_u (local.get $i)) (local.get $n64)))
        (local.set $inv_diag
          (f64.div (f64.const 1.0)
            (f64.load $schur (i64.mul (i64.add (local.get $row_i) (i64.extend_i32_u (local.get $i))) (i64.const 8)))))
        (f64.store $schur
          (i64.add (global.get $base_x) (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 8)))
          (f64.mul (local.get $sum) (local.get $inv_diag)))
        (local.set $i (i32.sub (local.get $i) (i32.const 1)))
        (br $bwd_i)
      )
    )

    (global.set $solve_count (i64.add (global.get $solve_count) (i64.const 1)))
    (i32.const 1)
  )

  (func (export "schur64_reset_stats")
    (global.set $solve_count (i64.const 0))
  )

  (func (export "schur64_trace_digest") (result i64)
    (local $n i32)
    (local $n64 i64)
    (local $i i32)
    (local $h i64)
    (local $d f64)
    (local $x f64)
    (local.set $n (global.get $n_dim))
    (local.set $n64 (i64.extend_i32_u (local.get $n)))
    (local.set $h (i64.const -3750763034362895579))
    (local.set $h (i64.mul (i64.xor (local.get $h) (global.get $solve_count)) (i64.const 1099511628211)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $d
          (f64.load $schur
            (i64.mul
              (i64.add (i64.mul (i64.extend_i32_u (local.get $i)) (local.get $n64)) (i64.extend_i32_u (local.get $i)))
              (i64.const 8))))
        (local.set $x
          (f64.load $schur
            (i64.add (global.get $base_x) (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 8)))))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.trunc_sat_f64_s (f64.mul (local.get $d) (f64.const 1000.0))))
            (i64.const 1099511628211)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.trunc_sat_f64_s (f64.mul (local.get $x) (f64.const 10000.0))))
            (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
