(module
  (import "env" "memory" (memory $mem0 1))

  ;; Hinted bounded binary search over sorted uint64_t array [lo, hi)
  ;; Uses Wasm 3.0 @metadata.code.branch_hint on fast-path / rare-exit branches.
  (func (export "pgm_hinted_lower_bound")
    (param $keys i32) (param $lo i32) (param $hi i32) (param $target i64) (result i32)
    (local $mid i32)
    (local $val i64)
    (block $done
      (loop $search
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $lo) (local.get $hi)))
        (local.set $mid
          (i32.add
            (local.get $lo)
            (i32.shr_u (i32.sub (local.get $hi) (local.get $lo)) (i32.const 1))
          )
        )
        (local.set $val
          (i64.load $mem0
            (i32.add (local.get $keys) (i32.shl (local.get $mid) (i32.const 3)))
          )
        )
        (@metadata.code.branch_hint "\01")
        (if (i64.lt_u (local.get $val) (local.get $target))
          (then
            (local.set $lo (i32.add (local.get $mid) (i32.const 1)))
          )
          (else
            (@metadata.code.branch_hint "\00")
            (if (i64.eq (local.get $val) (local.get $target))
              (then (return (local.get $mid)))
            )
            (local.set $hi (local.get $mid))
          )
        )
        (br $search)
      )
    )
    (local.get $lo)
  )
)
