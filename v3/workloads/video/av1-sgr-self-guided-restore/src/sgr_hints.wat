(module
  ;; Wasm 3.0 branch-hinting (@metadata.code.branch_hint) & tail-call variance gate helper
  (import "env" "memory" (memory $m0 1))

  ;; Fast variance gate: flat-to-moderate regions are the common hot path (hint \00 on edge jump)
  (func (export "sgr_gate_variance_hinted") (param $v i64) (param $thresh i64) (result i32)
    (i64.gt_s (local.get $v) (local.get $thresh))
    (@metadata.code.branch_hint "\00")
    (if (result i32)
      (then (i32.const 1))
      (else (i32.const 0))
    )
  )

  ;; Tail-recursive FNV-1a mix over restored frame scanlines
  (func $hash_rows_tail (param $ptr i32) (param $y i32) (param $h i32) (param $w i32) (param $acc i64) (result i64)
    (local $x i32)
    (local $row_ptr i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_s (local.get $y) (local.get $h))
      (then (return (local.get $acc)))
    )
    (local.set $row_ptr (i32.add (local.get $ptr) (i32.mul (local.get $y) (local.get $w))))
    (local.set $x (i32.const 0))
    (block $done
      (loop $lp
        (local.set $acc
          (i64.mul
            (i64.xor (local.get $acc) (i64.load8_u (i32.add (local.get $row_ptr) (local.get $x))))
            (i64.const 1099511628211)))
        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (i32.lt_s (local.get $x) (local.get $w))
        (@metadata.code.branch_hint "\01")
        (br_if $lp)
      )
    )
    (return_call $hash_rows_tail
      (local.get $ptr)
      (i32.add (local.get $y) (i32.const 1))
      (local.get $h)
      (local.get $w)
      (local.get $acc))
  )

  (func (export "sgr_hash_frame_tail") (param $ptr i32) (param $w i32) (param $h i32) (result i64)
    (return_call $hash_rows_tail
      (local.get $ptr)
      (i32.const 0)
      (local.get $h)
      (local.get $w)
      (i64.const 14695981039346656037))
  )
)
