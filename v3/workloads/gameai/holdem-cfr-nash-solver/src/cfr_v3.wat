(module
  (import "env" "memory" (memory $m0 1))

  ;; Wasm 3.0 extended-const global initializer
  (global $MAX_ACTIONS i32 (i32.add (i32.const 2) (i32.mul (i32.const 1) (i32.const 2))))

  ;; Wasm 3.0 bulk-memory clear helper for InfoSet scratch/trailing lanes
  (func $zero_trailing (param $out_ptr i32) (param $n i32)
    (if (i32.lt_u (local.get $n) (i32.const 4))
      (then
        (memory.fill $m0
          (i32.add (local.get $out_ptr) (i32.shl (local.get $n) (i32.const 2)))
          (i32.const 0)
          (i32.shl (i32.sub (i32.const 4) (local.get $n)) (i32.const 2)))
      )
    )
  )

  ;; Wasm 3.0 exception tags for degenerate probability simplexes during Regret Matching+
  (tag $tag_zero_regret_mass (param i32))
  (tag $tag_bad_action_count (param i32))

  ;; Tail-recursive L1 normalization over `n` positive regret weights into `out_ptr`
  (func $norm_tail
    (param $in_ptr i32)
    (param $out_ptr i32)
    (param $idx i32)
    (param $n i32)
    (param $inv_sum f32)
    (local $v f32)
    (if (i32.ge_u (local.get $idx) (local.get $n))
      (then (return))
    )
    (local.set $v (f32.load $m0 (i32.add (local.get $in_ptr) (i32.shl (local.get $idx) (i32.const 2)))))
    (if (f32.lt (local.get $v) (f32.const 0.0))
      (then (local.set $v (f32.const 0.0)))
    )
    (f32.store $m0
      (i32.add (local.get $out_ptr) (i32.shl (local.get $idx) (i32.const 2)))
      (f32.mul (local.get $v) (local.get $inv_sum)))
    (return_call $norm_tail
      (local.get $in_ptr)
      (local.get $out_ptr)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $n)
      (local.get $inv_sum))
  )

  ;; Tail-recursive uniform fallback fill for zero-regret simplex recovery
  (func $uniform_tail
    (param $out_ptr i32)
    (param $idx i32)
    (param $n i32)
    (param $u f32)
    (if (i32.ge_u (local.get $idx) (local.get $n))
      (then (return))
    )
    (f32.store $m0
      (i32.add (local.get $out_ptr) (i32.shl (local.get $idx) (i32.const 2)))
      (local.get $u))
    (return_call $uniform_tail
      (local.get $out_ptr)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $n)
      (local.get $u))
  )

  ;; Inner checked simplex projection that throws Wasm 3.0 exceptions when mass <= eps
  (func $project_checked (param $in_ptr i32) (param $out_ptr i32) (param $n i32)
    (local $i i32)
    (local $sum f32)
    (local $v f32)
    (if (i32.or (i32.le_s (local.get $n) (i32.const 0)) (i32.gt_s (local.get $n) (global.get $MAX_ACTIONS)))
      (then (throw $tag_bad_action_count (local.get $n)))
    )
    (local.set $sum (f32.const 0.0))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $v (f32.load $m0 (i32.add (local.get $in_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (if (f32.gt (local.get $v) (f32.const 0.0))
          (then (local.set $sum (f32.add (local.get $sum) (local.get $v))))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (if (f32.le (local.get $sum) (f32.const 1.0e-12))
      (then (throw $tag_zero_regret_mass (local.get $n)))
    )
    ;; Zero unused trailing lanes up to 4 via bulk-memory memory.fill
    (call $zero_trailing (local.get $out_ptr) (local.get $n))
    (return_call $norm_tail
      (local.get $in_ptr)
      (local.get $out_ptr)
      (i32.const 0)
      (local.get $n)
      (f32.div (f32.const 1.0) (local.get $sum)))
  )

  ;; Exported: project positive regrets onto probability simplex with try_table recovery.
  ;; Returns 0 on normal regret-matched normalization, 1 on uniform zero-mass fallback, 2 on bad count.
  (func (export "cfr_v3_project_simplex") (param $in_ptr i32) (param $out_ptr i32) (param $n i32) (result i32)
    (local $caught_n i32)
    (local $i i32)
    (block $on_bad (result i32)
      (block $on_zero (result i32)
        (try_table
          (catch $tag_zero_regret_mass $on_zero)
          (catch $tag_bad_action_count $on_bad)
          (call $project_checked (local.get $in_ptr) (local.get $out_ptr) (local.get $n))
        )
        (return (i32.const 0))
      )
      ;; Caught zero-regret mass: uniform strategy over legal actions + zero padding via memory.fill
      (local.set $caught_n)
      (call $zero_trailing (local.get $out_ptr) (local.get $caught_n))
      (call $uniform_tail
        (local.get $out_ptr)
        (i32.const 0)
        (local.get $caught_n)
        (f32.div (f32.const 1.0) (f32.convert_i32_s (local.get $caught_n))))
      (return (i32.const 1))
    )
    (drop)
    (i32.const 2)
  )
)
