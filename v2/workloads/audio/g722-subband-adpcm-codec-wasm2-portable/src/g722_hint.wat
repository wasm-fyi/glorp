(module
  (import "main" "memory" (memory $m0 1))

  ;; Tail-recursive G.722 Q6 quantizer search over sorted threshold table `tbl` (30 * i32).
  ;; Uses Wasm 3.0 branch-hinting (most speech samples fall into inner quantization bins)
  ;; and tail-call (`return_call`) recursion.
  (func $q6_search_tail (param $tbl i32) (param $wd i32) (param $idx i32) (result i32)
    (local $thresh i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_s (local.get $idx) (i32.const 30))
      (then (return (i32.const 30)))
    )
    (local.set $thresh
      (i32.load $m0 (i32.add (local.get $tbl) (i32.shl (local.get $idx) (i32.const 2)))))
    (@metadata.code.branch_hint "\00")
    (if (i32.le_s (local.get $wd) (local.get $thresh))
      (then (return (local.get $idx)))
    )
    (return_call $q6_search_tail
      (local.get $tbl)
      (local.get $wd)
      (i32.add (local.get $idx) (i32.const 1)))
  )

  (func (export "g722_q6_quant_tail") (param $tbl i32) (param $wd i32) (result i32)
    (return_call $q6_search_tail (local.get $tbl) (local.get $wd) (i32.const 1))
  )
)
