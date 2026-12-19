(module
  ;; Wasm 3.0 try_table exception guard + branch-hinting for Tarjan low-link edge validation
  (tag $tag_self_loop (param i32))
  (tag $tag_oob_edge  (param i32))

  (func $validate_edge (param $u i32) (param $v i32) (param $n i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.or
          (i32.or (i32.lt_s (local.get $u) (i32.const 0)) (i32.ge_s (local.get $u) (local.get $n)))
          (i32.or (i32.lt_s (local.get $v) (i32.const 0)) (i32.ge_s (local.get $v) (local.get $n))))
      (then (throw $tag_oob_edge (local.get $u)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.eq (local.get $u) (local.get $v))
      (then (throw $tag_self_loop (local.get $u)))
    )
  )

  ;; Returns 0 if valid non-loop edge, 1 if self-loop, 2 if out-of-bounds
  (func (export "tarjan_guard_edge") (param $u i32) (param $v i32) (param $n i32) (result i32)
    (local $err i32)
    (block $on_loop (result i32)
      (block $on_oob (result i32)
        (try_table
          (catch $tag_self_loop $on_loop)
          (catch $tag_oob_edge  $on_oob)
          (call $validate_edge (local.get $u) (local.get $v) (local.get $n))
          (return (i32.const 0))
        )
        (return (i32.const 0))
      )
      (local.set $err)
      (return (i32.add (i32.const 2) (i32.and (local.get $err) (i32.const 0))))
    )
    (local.set $err)
    (i32.add (i32.const 1) (i32.and (local.get $err) (i32.const 0)))
  )
)
