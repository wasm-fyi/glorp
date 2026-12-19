(module
  (import "env" "memory" (memory $mem 1))

  ;; Wasm 3.0 extended-const magic signature
  (global $solver_tag i32 (i32.add (i32.mul (i32.const 0x4C44) (i32.const 65536)) (i32.const 0x4C54)))

  ;; Branch-hinted LDL^T diagonal pivot safeguard.
  ;; Fast path (likely): |d| >= eps; Cold path (unlikely): clamp with signed regularization.
  (func (export "pivot_guard_hinted") (param $d f64) (param $eps f64) (result f64)
    (local $abs_d f64)
    (local.set $abs_d (f64.abs (local.get $d)))
    (@metadata.code.branch_hint "\01")
    (if (f64.ge (local.get $abs_d) (local.get $eps))
      (then (return (local.get $d)))
    )
    (if (result f64) (f64.ge (local.get $d) (f64.const 0.0))
      (then (local.get $eps))
      (else (f64.neg (local.get $eps)))
    )
  )

  ;; Tail-recursive skyline forward substitution L * y = rhs using Wasm 3.0 `return_call`.
  ;; Processes rows j in [row, n) where column skyline height is stored in col_top[j],
  ;; column offsets in col_off[j], and lower-triangular entries in band_ptr.
  (func $tail_forward_rec
    (param $col_top_ptr i32)
    (param $col_off_ptr i32)
    (param $band_ptr i32)
    (param $rhs_ptr i32)
    (param $j i32)
    (param $n i32)
    (param $acc_reg_ops i32)
    (result i32)

    (local $top i32)
    (local $off i32)
    (local $k i32)
    (local $sum f64)
    (local $l_jk f64)
    (local $y_k f64)
    (local $rhs_j_addr i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.ge_s (local.get $j) (local.get $n))
      (then
        (return (i32.xor (local.get $acc_reg_ops) (global.get $solver_tag)))
      )
    )

    (local.set $top (i32.load (i32.add (local.get $col_top_ptr) (i32.shl (local.get $j) (i32.const 2)))))
    (local.set $off (i32.load (i32.add (local.get $col_off_ptr) (i32.shl (local.get $j) (i32.const 2)))))
    (local.set $rhs_j_addr (i32.add (local.get $rhs_ptr) (i32.shl (local.get $j) (i32.const 3))))
    (local.set $sum (f64.load (local.get $rhs_j_addr)))
    (local.set $k (local.get $top))

    (block $done_row
      (loop $row_loop
        (br_if $done_row (i32.ge_s (local.get $k) (local.get $j)))
        ;; L[j, k] is stored at band_ptr + (off + (k - top)) * 8
        (local.set $l_jk
          (f64.load
            (i32.add
              (local.get $band_ptr)
              (i32.shl (i32.add (local.get $off) (i32.sub (local.get $k) (local.get $top))) (i32.const 3)))))
        (local.set $y_k
          (f64.load (i32.add (local.get $rhs_ptr) (i32.shl (local.get $k) (i32.const 3)))))
        (local.set $sum (f64.sub (local.get $sum) (f64.mul (local.get $l_jk) (local.get $y_k))))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (local.set $acc_reg_ops (i32.add (local.get $acc_reg_ops) (i32.const 1)))
        (br $row_loop)
      )
    )
    (f64.store (local.get $rhs_j_addr) (local.get $sum))

    (return_call $tail_forward_rec
      (local.get $col_top_ptr)
      (local.get $col_off_ptr)
      (local.get $band_ptr)
      (local.get $rhs_ptr)
      (i32.add (local.get $j) (i32.const 1))
      (local.get $n)
      (local.get $acc_reg_ops))
  )

  (func (export "tail_forward_solve")
    (param $col_top_ptr i32)
    (param $col_off_ptr i32)
    (param $band_ptr i32)
    (param $rhs_ptr i32)
    (param $n i32)
    (result i32)
    (return_call $tail_forward_rec
      (local.get $col_top_ptr)
      (local.get $col_off_ptr)
      (local.get $band_ptr)
      (local.get $rhs_ptr)
      (i32.const 0)
      (local.get $n)
      (i32.const 0))
  )
)
