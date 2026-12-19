(module
  (import "env" "memory" (memory $mem0 1))

  ;; ==========================================================================
  ;; WasmGC Recursive Type Hierarchy for Algebraic Effect & Rémy Row Unification
  ;; ==========================================================================
  (rec
    ;; Open base type node
    (type $ty (sub (struct (field $id i32))))

    ;; Primitive types: 0=Unit, 1=Int, 2=Bool, 3=Str
    (type $ty_prim (sub final $ty (struct
      (field $id i32)
      (field $kind i32)
    )))

    ;; Union-find type variable with mutable parent link and generalization level
    (type $ty_var (sub final $ty (struct
      (field $id i32)
      (field $level (mut i32))
      (field $parent (mut (ref null $ty)))
    )))

    ;; Function type: param -> res ! eff_row
    (type $ty_arrow (sub final $ty (struct
      (field $id i32)
      (field $param (ref $ty))
      (field $res (ref $ty))
      (field $eff (ref $row))
    )))

    ;; Open base effect-row node
    (type $row (sub (struct (field $id i32))))

    ;; Empty effect row <>
    (type $row_empty (sub final $row (struct
      (field $id i32)
    )))

    ;; Extensible row variable | e (union-find node)
    (type $row_var (sub final $row (struct
      (field $id i32)
      (field $level (mut i32))
      (field $parent (mut (ref null $row)))
    )))

    ;; Row extension <label : payload | tail>
    (type $row_ext (sub final $row (struct
      (field $id i32)
      (field $label i32)
      (field $payload (ref $ty))
      (field $tail (mut (ref $row)))
    )))

    ;; WasmGC handle tables mapping integer IDs <-> GC references
    (type $ty_arr (array (mut (ref null $ty))))
    (type $row_arr (array (mut (ref null $row))))

    ;; Typed function references for unification & traversal callbacks
    (type $unify_ty_fn (func (param (ref $ty)) (param (ref $ty)) (result i32)))
    (type $unify_row_fn (func (param (ref $row)) (param (ref $row)) (result i32)))
    (type $hash_ty_fn (func (param (ref $ty)) (param i32) (result i32)))
  )

  (global $CAP i32 (i32.const 8192))
  (global $ty_tbl (mut (ref null $ty_arr)) (ref.null $ty_arr))
  (global $row_tbl (mut (ref null $row_arr)) (ref.null $row_arr))
  (global $ty_count (mut i32) (i32.const 0))
  (global $row_count (mut i32) (i32.const 0))
  (global $steps (mut i32) (i32.const 0))

  (elem declare func $unify_ty_gc $unify_row_gc $hash_ty_gc)

  (func (export "gc_reset")
    (global.set $ty_tbl (array.new $ty_arr (ref.null $ty) (global.get $CAP)))
    (global.set $row_tbl (array.new $row_arr (ref.null $row) (global.get $CAP)))
    (global.set $ty_count (i32.const 0))
    (global.set $row_count (i32.const 0))
    (global.set $steps (i32.const 0))
  )

  (func $reg_ty (param $t (ref $ty)) (result i32)
    (local $idx i32)
    (local.set $idx (global.get $ty_count))
    (if (i32.ge_u (local.get $idx) (global.get $CAP))
      (then (return (i32.const -1)))
    )
    (array.set $ty_arr (ref.as_non_null (global.get $ty_tbl)) (local.get $idx) (local.get $t))
    (global.set $ty_count (i32.add (local.get $idx) (i32.const 1)))
    (local.get $idx)
  )

  (func $reg_row (param $r (ref $row)) (result i32)
    (local $idx i32)
    (local.set $idx (global.get $row_count))
    (if (i32.ge_u (local.get $idx) (global.get $CAP))
      (then (return (i32.const -1)))
    )
    (array.set $row_arr (ref.as_non_null (global.get $row_tbl)) (local.get $idx) (local.get $r))
    (global.set $row_count (i32.add (local.get $idx) (i32.const 1)))
    (local.get $idx)
  )

  (func $get_ty (param $id i32) (result (ref $ty))
    (ref.as_non_null (array.get $ty_arr (ref.as_non_null (global.get $ty_tbl)) (local.get $id)))
  )

  (func $get_row (param $id i32) (result (ref $row))
    (ref.as_non_null (array.get $row_arr (ref.as_non_null (global.get $row_tbl)) (local.get $id)))
  )

  (func (export "gc_ty_prim") (param $kind i32) (result i32)
    (call $reg_ty (struct.new $ty_prim (global.get $ty_count) (local.get $kind)))
  )

  (func (export "gc_ty_var") (param $level i32) (result i32)
    (call $reg_ty (struct.new $ty_var (global.get $ty_count) (local.get $level) (ref.null $ty)))
  )

  (func (export "gc_ty_arrow") (param $param_id i32) (param $res_id i32) (param $eff_id i32) (result i32)
    (call $reg_ty
      (struct.new $ty_arrow
        (global.get $ty_count)
        (call $get_ty (local.get $param_id))
        (call $get_ty (local.get $res_id))
        (call $get_row (local.get $eff_id))))
  )

  (func (export "gc_row_empty") (result i32)
    (call $reg_row (struct.new $row_empty (global.get $row_count)))
  )

  (func (export "gc_row_var") (param $level i32) (result i32)
    (call $reg_row (struct.new $row_var (global.get $row_count) (local.get $level) (ref.null $row)))
  )

  (func (export "gc_row_ext") (param $label i32) (param $payload_id i32) (param $tail_id i32) (result i32)
    (call $reg_row
      (struct.new $row_ext
        (global.get $row_count)
        (local.get $label)
        (call $get_ty (local.get $payload_id))
        (call $get_row (local.get $tail_id))))
  )

  ;; Union-find find with path compression for types
  (func $find_ty (param $t (ref $ty)) (result (ref $ty))
    (local $v (ref $ty_var))
    (local $p (ref null $ty))
    (local $root (ref $ty))
    (block $not_var (result (ref $ty))
      (local.set $v (br_on_cast_fail $not_var (ref $ty) (ref $ty_var) (local.get $t)))
      (local.set $p (struct.get $ty_var $parent (local.get $v)))
      (block $null_p
        (local.set $root (call $find_ty (br_on_null $null_p (local.get $p))))
        (struct.set $ty_var $parent (local.get $v) (local.get $root))
        (return (local.get $root))
      )
      (return (local.get $v))
    )
  )

  ;; Union-find find with path compression for rows
  (func $find_row (param $r (ref $row)) (result (ref $row))
    (local $v (ref $row_var))
    (local $p (ref null $row))
    (local $root (ref $row))
    (block $not_var (result (ref $row))
      (local.set $v (br_on_cast_fail $not_var (ref $row) (ref $row_var) (local.get $r)))
      (local.set $p (struct.get $row_var $parent (local.get $v)))
      (block $null_p
        (local.set $root (call $find_row (br_on_null $null_p (local.get $p))))
        (struct.set $row_var $parent (local.get $v) (local.get $root))
        (return (local.get $root))
      )
      (return (local.get $v))
    )
  )

  ;; Occurs check in type and row graphs
  (func $occurs_ty_in_row (param $var (ref $ty_var)) (param $r_in (ref $row)) (param $depth i32) (result i32)
    (local $r (ref $row))
    (local $ext (ref $row_ext))
    (if (i32.gt_s (local.get $depth) (i32.const 64)) (then (return (i32.const 0))))
    (local.set $r (call $find_row (local.get $r_in)))
    (block $not_ext
      (block $is_ext (result (ref $row_ext))
        (drop (br_on_cast $is_ext (ref $row) (ref $row_ext) (local.get $r)))
        (br $not_ext)
      )
      (local.set $ext)
      (if (call $occurs_ty (local.get $var) (struct.get $row_ext $payload (local.get $ext)) (i32.add (local.get $depth) (i32.const 1)))
        (then (return (i32.const 1)))
      )
      (return (call $occurs_ty_in_row (local.get $var) (struct.get $row_ext $tail (local.get $ext)) (i32.add (local.get $depth) (i32.const 1))))
    )
    (i32.const 0)
  )

  (func $occurs_ty (param $var (ref $ty_var)) (param $t_in (ref $ty)) (param $depth i32) (result i32)
    (local $t (ref $ty))
    (local $arr (ref $ty_arrow))
    (if (i32.gt_s (local.get $depth) (i32.const 64)) (then (return (i32.const 0))))
    (local.set $t (call $find_ty (local.get $t_in)))
    (if (ref.eq (local.get $t) (local.get $var))
      (then (return (i32.const 1)))
    )
    (block $not_arr
      (block $is_arr (result (ref $ty_arrow))
        (drop (br_on_cast $is_arr (ref $ty) (ref $ty_arrow) (local.get $t)))
        (br $not_arr)
      )
      (local.set $arr)
      (if (call $occurs_ty (local.get $var) (struct.get $ty_arrow $param (local.get $arr)) (i32.add (local.get $depth) (i32.const 1)))
        (then (return (i32.const 1)))
      )
      (if (call $occurs_ty (local.get $var) (struct.get $ty_arrow $res (local.get $arr)) (i32.add (local.get $depth) (i32.const 1)))
        (then (return (i32.const 1)))
      )
      (return (call $occurs_ty_in_row (local.get $var) (struct.get $ty_arrow $eff (local.get $arr)) (i32.add (local.get $depth) (i32.const 1))))
    )
    (i32.const 0)
  )

  (func $occurs_row_in_ty (param $rv (ref $row_var)) (param $t_in (ref $ty)) (param $depth i32) (result i32)
    (local $t (ref $ty))
    (local $arr (ref $ty_arrow))
    (if (i32.gt_s (local.get $depth) (i32.const 64)) (then (return (i32.const 0))))
    (local.set $t (call $find_ty (local.get $t_in)))
    (block $not_arr
      (block $is_arr (result (ref $ty_arrow))
        (drop (br_on_cast $is_arr (ref $ty) (ref $ty_arrow) (local.get $t)))
        (br $not_arr)
      )
      (local.set $arr)
      (if (call $occurs_row_in_ty (local.get $rv) (struct.get $ty_arrow $param (local.get $arr)) (i32.add (local.get $depth) (i32.const 1)))
        (then (return (i32.const 1)))
      )
      (if (call $occurs_row_in_ty (local.get $rv) (struct.get $ty_arrow $res (local.get $arr)) (i32.add (local.get $depth) (i32.const 1)))
        (then (return (i32.const 1)))
      )
      (return (call $occurs_row (local.get $rv) (struct.get $ty_arrow $eff (local.get $arr)) (i32.add (local.get $depth) (i32.const 1))))
    )
    (i32.const 0)
  )

  (func $occurs_row (param $rv (ref $row_var)) (param $r_in (ref $row)) (param $depth i32) (result i32)
    (local $r (ref $row))
    (local $ext (ref $row_ext))
    (if (i32.gt_s (local.get $depth) (i32.const 64)) (then (return (i32.const 0))))
    (local.set $r (call $find_row (local.get $r_in)))
    (if (ref.eq (local.get $r) (local.get $rv))
      (then (return (i32.const 1)))
    )
    (block $not_ext
      (block $is_ext (result (ref $row_ext))
        (drop (br_on_cast $is_ext (ref $row) (ref $row_ext) (local.get $r)))
        (br $not_ext)
      )
      (local.set $ext)
      (if (call $occurs_row_in_ty (local.get $rv) (struct.get $row_ext $payload (local.get $ext)) (i32.add (local.get $depth) (i32.const 1)))
        (then (return (i32.const 1)))
      )
      (return (call $occurs_row (local.get $rv) (struct.get $row_ext $tail (local.get $ext)) (i32.add (local.get $depth) (i32.const 1))))
    )
    (i32.const 0)
  )

  ;; Rémy row rewriting: extract (payload_ty, rest_row) matching $target_label from $r_in.
  ;; Returns 1 on success, 0 on failure; writes found payload+tail into a temporary $row_ext shell or binds row_var.
  ;; Returns a $row_ext whose payload is the unified/extracted payload and whose tail is the residual row, or null on mismatch.
  (func $rewrite_row (param $r_in (ref $row)) (param $target_label i32) (param $target_payload (ref $ty)) (param $depth i32) (result (ref null $row_ext))
    (local $r (ref $row))
    (local $ext (ref $row_ext))
    (local $rv (ref $row_var))
    (local $fresh_tail (ref $row_var))
    (local $new_ext (ref $row_ext))
    (local $sub_res (ref null $row_ext))
    (local $sub_nonnull (ref $row_ext))

    (if (i32.gt_s (local.get $depth) (i32.const 64)) (then (return (ref.null $row_ext))))
    (local.set $r (call $find_row (local.get $r_in)))

    ;; Case 1: $row_empty cannot contain $target_label
    (if (ref.test (ref $row_empty) (local.get $r))
      (then (return (ref.null $row_ext)))
    )

    ;; Case 2: $row_var -> instantiate r := <target_label : target_payload | fresh_tail>
    (block $not_rv
      (block $is_rv (result (ref $row_var))
        (drop (br_on_cast $is_rv (ref $row) (ref $row_var) (local.get $r)))
        (br $not_rv)
      )
      (local.set $rv)
      (local.set $fresh_tail
        (struct.new $row_var (global.get $row_count) (struct.get $row_var $level (local.get $rv)) (ref.null $row)))
      (drop (call $reg_row (local.get $fresh_tail)))
      (local.set $new_ext
        (struct.new $row_ext (global.get $row_count) (local.get $target_label) (local.get $target_payload) (local.get $fresh_tail)))
      (drop (call $reg_row (local.get $new_ext)))
      (struct.set $row_var $parent (local.get $rv) (local.get $new_ext))
      (return (local.get $new_ext))
    )

    ;; Case 3: $row_ext
    (local.set $ext (ref.cast (ref $row_ext) (local.get $r)))
    (if (i32.eq (struct.get $row_ext $label (local.get $ext)) (local.get $target_label))
      (then
        (if (i32.eqz (call_ref $unify_ty_fn (local.get $target_payload) (struct.get $row_ext $payload (local.get $ext)) (ref.func $unify_ty_gc)))
          (then (return (ref.null $row_ext)))
        )
        (return (local.get $ext))
      )
    )

    ;; Different label: recurse on tail and commute labels
    (local.set $sub_res
      (call $rewrite_row
        (struct.get $row_ext $tail (local.get $ext))
        (local.get $target_label)
        (local.get $target_payload)
        (i32.add (local.get $depth) (i32.const 1))))
    (block $fail
      (local.set $sub_nonnull (br_on_null $fail (local.get $sub_res)))
      (local.set $new_ext
        (struct.new $row_ext
          (global.get $row_count)
          (struct.get $row_ext $label (local.get $ext))
          (struct.get $row_ext $payload (local.get $ext))
          (call $find_row (struct.get $row_ext $tail (local.get $sub_nonnull)))))
      (drop (call $reg_row (local.get $new_ext)))
      (return (struct.new $row_ext
        (struct.get $row_ext $id (local.get $sub_nonnull))
        (local.get $target_label)
        (struct.get $row_ext $payload (local.get $sub_nonnull))
        (local.get $new_ext)))
    )
    (ref.null $row_ext)
  )

  ;; Unify two WasmGC effect rows
  (func $unify_row_gc (type $unify_row_fn) (param $r1_in (ref $row)) (param $r2_in (ref $row)) (result i32)
    (local $r1 (ref $row))
    (local $r2 (ref $row))
    (local $rv1 (ref $row_var))
    (local $rv2 (ref $row_var))
    (local $e1 (ref $row_ext))
    (local $e2 (ref $row_ext))
    (local $rew (ref null $row_ext))
    (local $rew_nn (ref $row_ext))
    (local $tail1 (ref $row))
    (local $tail2 (ref $row))

    (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
    (local.set $r1 (call $find_row (local.get $r1_in)))
    (local.set $r2 (call $find_row (local.get $r2_in)))

    (if (ref.eq (local.get $r1) (local.get $r2))
      (then (return (i32.const 1)))
    )

    ;; Bind row_var on left
    (block $not_rv1
      (block $is_rv1 (result (ref $row_var))
        (drop (br_on_cast $is_rv1 (ref $row) (ref $row_var) (local.get $r1)))
        (br $not_rv1)
      )
      (local.set $rv1)
      (if (call $occurs_row (local.get $rv1) (local.get $r2) (i32.const 0))
        (then (return (i32.const 0)))
      )
      (struct.set $row_var $parent (local.get $rv1) (local.get $r2))
      (return (i32.const 1))
    )

    ;; Bind row_var on right
    (block $not_rv2
      (block $is_rv2 (result (ref $row_var))
        (drop (br_on_cast $is_rv2 (ref $row) (ref $row_var) (local.get $r2)))
        (br $not_rv2)
      )
      (local.set $rv2)
      (if (call $occurs_row (local.get $rv2) (local.get $r1) (i32.const 0))
        (then (return (i32.const 0)))
      )
      (struct.set $row_var $parent (local.get $rv2) (local.get $r1))
      (return (i32.const 1))
    )

    ;; Both $row_empty
    (if (i32.and (ref.test (ref $row_empty) (local.get $r1)) (ref.test (ref $row_empty) (local.get $r2)))
      (then (return (i32.const 1)))
    )

    ;; Both must be $row_ext now
    (if (i32.or (i32.eqz (ref.test (ref $row_ext) (local.get $r1))) (i32.eqz (ref.test (ref $row_ext) (local.get $r2))))
      (then (return (i32.const 0)))
    )
    (local.set $e1 (ref.cast (ref $row_ext) (local.get $r1)))
    (local.set $e2 (ref.cast (ref $row_ext) (local.get $r2)))

    ;; Fast path: matching head label
    (if (i32.eq (struct.get $row_ext $label (local.get $e1)) (struct.get $row_ext $label (local.get $e2)))
      (then
        (if (i32.eqz (call_ref $unify_ty_fn
              (struct.get $row_ext $payload (local.get $e1))
              (struct.get $row_ext $payload (local.get $e2))
              (ref.func $unify_ty_gc)))
          (then (return (i32.const 0)))
        )
        (return_call_ref $unify_row_fn
          (struct.get $row_ext $tail (local.get $e1))
          (struct.get $row_ext $tail (local.get $e2))
          (ref.func $unify_row_gc))
      )
    )

    ;; Rémy row commutation: rewrite r2 to expose e1.label
    (local.set $rew
      (call $rewrite_row
        (local.get $r2)
        (struct.get $row_ext $label (local.get $e1))
        (struct.get $row_ext $payload (local.get $e1))
        (i32.const 0)))
    (block $rew_fail
      (local.set $rew_nn (br_on_null $rew_fail (local.get $rew)))
      (local.set $tail1 (struct.get $row_ext $tail (local.get $e1)))
      (local.set $tail2 (struct.get $row_ext $tail (local.get $rew_nn)))
      (return_call_ref $unify_row_fn (local.get $tail1) (local.get $tail2) (ref.func $unify_row_gc))
    )
    (i32.const 0)
  )

  ;; Unify two WasmGC types
  (func $unify_ty_gc (type $unify_ty_fn) (param $t1_in (ref $ty)) (param $t2_in (ref $ty)) (result i32)
    (local $t1 (ref $ty))
    (local $t2 (ref $ty))
    (local $v1 (ref $ty_var))
    (local $v2 (ref $ty_var))
    (local $p1 (ref $ty_prim))
    (local $p2 (ref $ty_prim))
    (local $a1 (ref $ty_arrow))
    (local $a2 (ref $ty_arrow))

    (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
    (local.set $t1 (call $find_ty (local.get $t1_in)))
    (local.set $t2 (call $find_ty (local.get $t2_in)))

    (if (ref.eq (local.get $t1) (local.get $t2))
      (then (return (i32.const 1)))
    )

    ;; Bind ty_var on left
    (block $not_v1
      (block $is_v1 (result (ref $ty_var))
        (drop (br_on_cast $is_v1 (ref $ty) (ref $ty_var) (local.get $t1)))
        (br $not_v1)
      )
      (local.set $v1)
      (if (call $occurs_ty (local.get $v1) (local.get $t2) (i32.const 0))
        (then (return (i32.const 0)))
      )
      (struct.set $ty_var $parent (local.get $v1) (local.get $t2))
      (return (i32.const 1))
    )

    ;; Bind ty_var on right
    (block $not_v2
      (block $is_v2 (result (ref $ty_var))
        (drop (br_on_cast $is_v2 (ref $ty) (ref $ty_var) (local.get $t2)))
        (br $not_v2)
      )
      (local.set $v2)
      (if (call $occurs_ty (local.get $v2) (local.get $t1) (i32.const 0))
        (then (return (i32.const 0)))
      )
      (struct.set $ty_var $parent (local.get $v2) (local.get $t1))
      (return (i32.const 1))
    )

    ;; Primitives
    (if (i32.and (ref.test (ref $ty_prim) (local.get $t1)) (ref.test (ref $ty_prim) (local.get $t2)))
      (then
        (local.set $p1 (ref.cast (ref $ty_prim) (local.get $t1)))
        (local.set $p2 (ref.cast (ref $ty_prim) (local.get $t2)))
        (return (i32.eq (struct.get $ty_prim $kind (local.get $p1)) (struct.get $ty_prim $kind (local.get $p2))))
      )
    )

    ;; Arrows: (param -> res ! eff)
    (if (i32.and (ref.test (ref $ty_arrow) (local.get $t1)) (ref.test (ref $ty_arrow) (local.get $t2)))
      (then
        (local.set $a1 (ref.cast (ref $ty_arrow) (local.get $t1)))
        (local.set $a2 (ref.cast (ref $ty_arrow) (local.get $t2)))
        (if (i32.eqz (call_ref $unify_ty_fn
              (struct.get $ty_arrow $param (local.get $a1))
              (struct.get $ty_arrow $param (local.get $a2))
              (ref.func $unify_ty_gc)))
          (then (return (i32.const 0)))
        )
        (if (i32.eqz (call_ref $unify_ty_fn
              (struct.get $ty_arrow $res (local.get $a1))
              (struct.get $ty_arrow $res (local.get $a2))
              (ref.func $unify_ty_gc)))
          (then (return (i32.const 0)))
        )
        (return_call_ref $unify_row_fn
          (struct.get $ty_arrow $eff (local.get $a1))
          (struct.get $ty_arrow $eff (local.get $a2))
          (ref.func $unify_row_gc))
      )
    )
    (i32.const 0)
  )

  (func (export "gc_unify_ty") (param $id1 i32) (param $id2 i32) (result i32)
    (call_ref $unify_ty_fn (call $get_ty (local.get $id1)) (call $get_ty (local.get $id2)) (ref.func $unify_ty_gc))
  )

  (func (export "gc_unify_row") (param $id1 i32) (param $id2 i32) (result i32)
    (call_ref $unify_row_fn (call $get_row (local.get $id1)) (call $get_row (local.get $id2)) (ref.func $unify_row_gc))
  )

  (func (export "gc_row_contains") (param $row_id i32) (param $label i32) (result i32)
    (local $r (ref $row))
    (local $ext (ref $row_ext))
    (local $steps_left i32)
    (local.set $r (call $find_row (call $get_row (local.get $row_id))))
    (local.set $steps_left (i32.const 64))
    (block $done
      (loop $lp
        (br_if $done (i32.le_s (local.get $steps_left) (i32.const 0)))
        (local.set $steps_left (i32.sub (local.get $steps_left) (i32.const 1)))
        (block $not_ext
          (block $is_ext (result (ref $row_ext))
            (drop (br_on_cast $is_ext (ref $row) (ref $row_ext) (local.get $r)))
            (br $not_ext)
          )
          (local.set $ext)
          (if (i32.eq (struct.get $row_ext $label (local.get $ext)) (local.get $label))
            (then (return (i32.const 1)))
          )
          (local.set $r (call $find_row (struct.get $row_ext $tail (local.get $ext))))
          (br $lp)
        )
        (br $done)
      )
    )
    (i32.const 0)
  )

  (func $hash_row_gc (param $r_in (ref $row)) (param $depth i32) (result i32)
    (local $r (ref $row))
    (local $ext (ref $row_ext))
    (local $h i32)
    (if (i32.gt_s (local.get $depth) (i32.const 48)) (then (return (i32.const 131))))
    (local.set $r (call $find_row (local.get $r_in)))
    (if (ref.test (ref $row_empty) (local.get $r))
      (then (return (i32.const 0x51a7)))
    )
    (if (ref.test (ref $row_var) (local.get $r))
      (then (return (i32.const 0x9e37)))
    )
    (local.set $ext (ref.cast (ref $row_ext) (local.get $r)))
    (local.set $h (i32.mul (i32.xor (i32.const 0x811c9dc5) (struct.get $row_ext $label (local.get $ext))) (i32.const 16777619)))
    (local.set $h (i32.xor (local.get $h) (call_ref $hash_ty_fn (struct.get $row_ext $payload (local.get $ext)) (i32.add (local.get $depth) (i32.const 1)) (ref.func $hash_ty_gc))))
    (local.set $h (i32.mul (i32.xor (local.get $h) (call $hash_row_gc (struct.get $row_ext $tail (local.get $ext)) (i32.add (local.get $depth) (i32.const 1)))) (i32.const 16777619)))
    (local.get $h)
  )

  (func $hash_ty_gc (type $hash_ty_fn) (param $t_in (ref $ty)) (param $depth i32) (result i32)
    (local $t (ref $ty))
    (local $p (ref $ty_prim))
    (local $v (ref $ty_var))
    (local $a (ref $ty_arrow))
    (local $h i32)
    (if (i32.gt_s (local.get $depth) (i32.const 48)) (then (return (i32.const 257))))
    (local.set $t (call $find_ty (local.get $t_in)))
    (block $not_prim
      (block $is_prim (result (ref $ty_prim))
        (drop (br_on_cast $is_prim (ref $ty) (ref $ty_prim) (local.get $t)))
        (br $not_prim)
      )
      (local.set $p)
      (return (i32.mul (i32.add (i32.const 101) (struct.get $ty_prim $kind (local.get $p))) (i32.const 16777619)))
    )
    (block $not_var
      (block $is_var (result (ref $ty_var))
        (drop (br_on_cast $is_var (ref $ty) (ref $ty_var) (local.get $t)))
        (br $not_var)
      )
      (local.set $v)
      (return (i32.mul (i32.add (i32.const 701) (struct.get $ty_var $level (local.get $v))) (i32.const 16777619)))
    )
    (local.set $a (ref.cast (ref $ty_arrow) (local.get $t)))
    (local.set $h (call_ref $hash_ty_fn (struct.get $ty_arrow $param (local.get $a)) (i32.add (local.get $depth) (i32.const 1)) (ref.func $hash_ty_gc)))
    (local.set $h (i32.mul (i32.xor (local.get $h) (call_ref $hash_ty_fn (struct.get $ty_arrow $res (local.get $a)) (i32.add (local.get $depth) (i32.const 1)) (ref.func $hash_ty_gc))) (i32.const 16777619)))
    (i32.xor (local.get $h) (call $hash_row_gc (struct.get $ty_arrow $eff (local.get $a)) (i32.add (local.get $depth) (i32.const 1))))
  )

  (func (export "gc_hash_ty") (param $id i32) (result i32)
    (call_ref $hash_ty_fn (call $get_ty (local.get $id)) (i32.const 0) (ref.func $hash_ty_gc))
  )

  (func (export "gc_hash_row") (param $id i32) (result i32)
    (call $hash_row_gc (call $get_row (local.get $id)) (i32.const 0))
  )

  (func (export "gc_node_count") (result i32)
    (i32.add (global.get $ty_count) (global.get $row_count))
  )

  (func (export "gc_unify_steps") (result i32)
    (global.get $steps)
  )

  ;; Serialize normalized type structure bytes into C linear memory $mem0
  (func $ser_ty (param $t_in (ref $ty)) (param $ptr i32) (param $pos i32) (param $cap i32) (param $depth i32) (result i32)
    (local $t (ref $ty))
    (local $p (ref $ty_prim))
    (local $a (ref $ty_arrow))
    (if (i32.or (i32.ge_s (local.get $pos) (local.get $cap)) (i32.gt_s (local.get $depth) (i32.const 32)))
      (then (return (local.get $pos)))
    )
    (local.set $t (call $find_ty (local.get $t_in)))
    (block $not_prim
      (block $is_prim (result (ref $ty_prim))
        (drop (br_on_cast $is_prim (ref $ty) (ref $ty_prim) (local.get $t)))
        (br $not_prim)
      )
      (local.set $p)
      (i32.store8 $mem0 (i32.add (local.get $ptr) (local.get $pos))
        (i32.add (i32.const 65) (struct.get $ty_prim $kind (local.get $p))))
      (return (i32.add (local.get $pos) (i32.const 1)))
    )
    (block $not_var
      (if (ref.test (ref $ty_var) (local.get $t))
        (then
          (i32.store8 $mem0 (i32.add (local.get $ptr) (local.get $pos)) (i32.const 86)) ;; 'V'
          (return (i32.add (local.get $pos) (i32.const 1)))
        )
      )
    )
    (local.set $a (ref.cast (ref $ty_arrow) (local.get $t)))
    (i32.store8 $mem0 (i32.add (local.get $ptr) (local.get $pos)) (i32.const 40)) ;; '('
    (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
    (local.set $pos (call $ser_ty (struct.get $ty_arrow $param (local.get $a)) (local.get $ptr) (local.get $pos) (local.get $cap) (i32.add (local.get $depth) (i32.const 1))))
    (if (i32.lt_s (local.get $pos) (local.get $cap))
      (then
        (i32.store8 $mem0 (i32.add (local.get $ptr) (local.get $pos)) (i32.const 62)) ;; '>'
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
      )
    )
    (local.set $pos (call $ser_ty (struct.get $ty_arrow $res (local.get $a)) (local.get $ptr) (local.get $pos) (local.get $cap) (i32.add (local.get $depth) (i32.const 1))))
    (if (i32.lt_s (local.get $pos) (local.get $cap))
      (then
        (i32.store8 $mem0 (i32.add (local.get $ptr) (local.get $pos)) (i32.const 41)) ;; ')'
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
      )
    )
    (local.get $pos)
  )

  (func (export "gc_serialize_ty") (param $ty_id i32) (param $out_buf i32) (param $cap i32) (result i32)
    (call $ser_ty (call $get_ty (local.get $ty_id)) (local.get $out_buf) (i32.const 0) (local.get $cap) (i32.const 0))
  )
)
