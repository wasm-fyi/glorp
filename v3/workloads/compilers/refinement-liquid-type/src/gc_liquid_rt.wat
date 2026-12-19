(module
  (import "main" "memory" (memory $m0 1))

  ;; WasmGC Refinement Predicate & Horn-Clause Qualifier Domain
  (rec
    (type $pred (sub (struct (field $kind i32))))
    ;; Linear comparison: a * v + b * ref_var + c <= 0
    (type $pred_le (sub final $pred (struct
      (field $kind i32)
      (field $a i32)
      (field $v_slot i32)
      (field $b i32)
      (field $ref_slot i32)
      (field $c i32)
    )))
    ;; Conjunction node
    (type $pred_and (sub final $pred (struct
      (field $kind i32)
      (field $lhs (ref $pred))
      (field $rhs (ref $pred))
    )))
    ;; Typed function ref for qualifier evaluation over environment array
    (type $env_arr (array (mut i32)))
    (type $qual_fn (func (param (ref $pred)) (param (ref $env_arr)) (result i32)))
    ;; Horn clause: body_conj => head_kappa_id
    (type $horn_clause (struct
      (field $head_kappa i32)
      (field $guard (ref $pred))
      (field $eval_fn (ref $qual_fn))
    )))

  (elem declare func $eval_pred_rec)

  ;; Recursive WasmGC predicate evaluator using br_on_cast + call_ref
  (func $eval_pred_rec (type $qual_fn) (param $p (ref $pred)) (param $env (ref $env_arr)) (result i32)
    (local $le (ref $pred_le))
    (local $andp (ref $pred_and))
    (local $va i32)
    (local $vb i32)
    (local $sum i32)

    (block $not_le
      (block $is_le (result (ref $pred_le))
        (drop (br_on_cast $is_le (ref $pred) (ref $pred_le) (local.get $p)))
        (br $not_le)
      )
      (local.set $le)
      (local.set $va (array.get $env_arr (local.get $env) (struct.get $pred_le $v_slot (local.get $le))))
      (local.set $vb (array.get $env_arr (local.get $env) (struct.get $pred_le $ref_slot (local.get $le))))
      (local.set $sum
        (i32.add
          (i32.add
            (i32.mul (struct.get $pred_le $a (local.get $le)) (local.get $va))
            (i32.mul (struct.get $pred_le $b (local.get $le)) (local.get $vb))
          )
          (struct.get $pred_le $c (local.get $le))
        )
      )
      (return (i32.le_s (local.get $sum) (i32.const 0)))
    )

    (local.set $andp (ref.cast (ref $pred_and) (local.get $p)))
    (if (i32.eqz (call_ref $qual_fn
          (struct.get $pred_and $lhs (local.get $andp))
          (local.get $env)
          (ref.func $eval_pred_rec)))
      (then (return (i32.const 0)))
    )
    (call_ref $qual_fn
      (struct.get $pred_and $rhs (local.get $andp))
      (local.get $env)
      (ref.func $eval_pred_rec)
    )
  )

  ;; Build WasmGC Horn-clause predicate ASTs from flat qualifier records (24 bytes each)
  ;; Record: a(i32), v_slot(i32), b(i32), ref_slot(i32), c(i32), kappa_id(i32)
  (func (export "check_gc_qualifiers") (param $recs_ptr i32) (param $count i32) (param $env_ptr i32) (param $env_len i32) (result i32)
    (local $i i32)
    (local $ptr i32)
    (local $env (ref $env_arr))
    (local $p (ref $pred))
    (local $acc_pred (ref null $pred))
    (local $hc (ref $horn_clause))
    (local $sat_count i32)

    (local.set $env (array.new_default $env_arr (local.get $env_len)))
    (local.set $i (i32.const 0))
    (block $e_done
      (loop $e_lp
        (br_if $e_done (i32.ge_u (local.get $i) (local.get $env_len)))
        (array.set $env_arr (local.get $env) (local.get $i)
          (i32.load (i32.add (local.get $env_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $e_lp)
      )
    )

    (local.set $sat_count (i32.const 0))
    (local.set $acc_pred (ref.null $pred))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $ptr (i32.add (local.get $recs_ptr) (i32.mul (local.get $i) (i32.const 24))))
        (local.set $p (struct.new $pred_le
          (i32.const 1)
          (i32.load (local.get $ptr))
          (i32.load (i32.add (local.get $ptr) (i32.const 4)))
          (i32.load (i32.add (local.get $ptr) (i32.const 8)))
          (i32.load (i32.add (local.get $ptr) (i32.const 12)))
          (i32.load (i32.add (local.get $ptr) (i32.const 16)))
        ))
        (if (ref.is_null (local.get $acc_pred))
          (then (local.set $acc_pred (local.get $p)))
          (else (local.set $acc_pred (struct.new $pred_and (i32.const 2) (ref.as_non_null (local.get $acc_pred)) (local.get $p))))
        )
        (local.set $hc (struct.new $horn_clause
          (i32.load (i32.add (local.get $ptr) (i32.const 20)))
          (ref.as_non_null (local.get $acc_pred))
          (ref.func $eval_pred_rec)
        ))
        (if (call_ref $qual_fn
              (struct.get $horn_clause $guard (local.get $hc))
              (local.get $env)
              (struct.get $horn_clause $eval_fn (local.get $hc)))
          (then (local.set $sat_count (i32.add (local.get $sat_count) (i32.const 1))))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $sat_count)
  )
)
