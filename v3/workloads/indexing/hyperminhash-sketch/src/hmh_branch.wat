(module
  (import "env" "memory" (memory $mem0 1))

  ;; Scan two 16-bit HyperMinHash bucket arrays in $mem0 using Wasm 3.0 branch-hinting
  ;; Returns packed (union_nonzero << 32) | exact_matches
  (func (export "hmh_count_collisions_hint")
    (param $a_ptr i32)
    (param $b_ptr i32)
    (param $num_regs i32)
    (result i64)
    (local $i i32)
    (local $va i32)
    (local $vb i32)
    (local $matches i32)
    (local $unions i32)

    (local.set $i (i32.const 0))
    (local.set $matches (i32.const 0))
    (local.set $unions (i32.const 0))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $num_regs)))
        (local.set $va (i32.load16_u $mem0 (i32.add (local.get $a_ptr) (i32.shl (local.get $i) (i32.const 1)))))
        (local.set $vb (i32.load16_u $mem0 (i32.add (local.get $b_ptr) (i32.shl (local.get $i) (i32.const 1)))))

        (@metadata.code.branch_hint "\01")
        (if (i32.ne (i32.or (local.get $va) (local.get $vb)) (i32.const 0))
          (then
            (local.set $unions (i32.add (local.get $unions) (i32.const 1)))
            (@metadata.code.branch_hint "\00")
            (if (i32.eq (local.get $va) (local.get $vb))
              (then
                (local.set $matches (i32.add (local.get $matches) (i32.const 1)))
              )
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )

    (i64.or
      (i64.shl (i64.extend_i32_u (local.get $unions)) (i64.const 32))
      (i64.extend_i32_u (local.get $matches)))
  )
)
