(module
  (import "env" "memory" (memory $mem0 1))

  ;; Walk chained bucket list in $mem0 using Wasm 3.0 branch-hinting:
  ;;   - fast-skip empty buckets (head < 0)
  ;;   - mark signature match as unlikely vs chain-continue
  ;; Writes matching vector IDs (node_id % N) into out_ids[0..max_out), returns count.
  (func (export "e2lsh_probe_chain")
    (param $head i32)
    (param $sig i64)
    (param $sig_arr i32)
    (param $next_arr i32)
    (param $vec_arr i32)
    (param $out_ids i32)
    (param $max_out i32)
    (result i32)
    (local $cur i32)
    (local $cnt i32)
    (local $node_sig i64)
    (local $vid i32)

    (local.set $cur (local.get $head))
    (local.set $cnt (i32.const 0))

    (@metadata.code.branch_hint "\00")
    (if (i32.lt_s (local.get $cur) (i32.const 0))
      (then (return (i32.const 0)))
    )

    (block $done
      (loop $lp
        (br_if $done (i32.lt_s (local.get $cur) (i32.const 0)))
        (local.set $node_sig
          (i64.load $mem0
            (i32.add (local.get $sig_arr) (i32.shl (local.get $cur) (i32.const 3)))))
        (@metadata.code.branch_hint "\00")
        (if (i64.eq (local.get $node_sig) (local.get $sig))
          (then
            (@metadata.code.branch_hint "\01")
            (if (i32.lt_s (local.get $cnt) (local.get $max_out))
              (then
                (local.set $vid
                  (i32.load $mem0
                    (i32.add (local.get $vec_arr) (i32.shl (local.get $cur) (i32.const 2)))))
                (i32.store $mem0
                  (i32.add (local.get $out_ids) (i32.shl (local.get $cnt) (i32.const 2)))
                  (local.get $vid))
                (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
              )
            )
          )
        )
        (local.set $cur
          (i32.load $mem0
            (i32.add (local.get $next_arr) (i32.shl (local.get $cur) (i32.const 2)))))
        (br $lp)
      )
    )
    (local.get $cnt)
  )
)
