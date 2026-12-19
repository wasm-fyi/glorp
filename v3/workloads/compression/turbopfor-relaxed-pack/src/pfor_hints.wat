(module
  (import "env" "memory" (memory $mem0 1))

  ;; Branch-hinted TurboPFor-128 block classifier:
  ;;   Returns 0 if all 128 integers are zero (constant zero fast path)
  ;;   Returns 1 if all 128 integers equal vals[0] != 0 (constant nonzero)
  ;;   Returns 2 if general variable-bitwidth / exception block
  (func (export "pfor_classify_block_hinted") (param $ptr i32) (param $n i32) (result i32)
    (local $first i32)
    (local $or_acc i32)
    (local $diff_acc i32)
    (local $i i32)
    (local $v i32)

    (local.set $first (i32.load $mem0 (local.get $ptr)))
    (local.set $or_acc (local.get $first))
    (local.set $diff_acc (i32.const 0))
    (local.set $i (i32.const 1))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $v (i32.load $mem0 (i32.add (local.get $ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $or_acc (i32.or (local.get $or_acc) (local.get $v)))
        (local.set $diff_acc (i32.or (local.get $diff_acc) (i32.xor (local.get $v) (local.get $first))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (if (i32.lt_u (local.get $i) (local.get $n))
          (then (br $lp))
        )
      )
    )

    ;; Hint that all-zero constant block fast-path is taken on sparse zero blocks
    (@metadata.code.branch_hint "\01")
    (if (i32.eqz (local.get $or_acc))
      (then (return (i32.const 0)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $diff_acc))
      (then (return (i32.const 1)))
    )
    (i32.const 2)
  )
)
