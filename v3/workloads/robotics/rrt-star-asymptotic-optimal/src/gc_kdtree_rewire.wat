(module
  (import "env" "memory" (memory $m0 1))

  ;; WasmGC Spatial k-d-tree Node Pool & Parent-Rewire Tree Links
  (rec
    (type $rrt_node (struct
      (field $id i32)
      (field $parent (mut (ref null $rrt_node)))
      (field $first_child (mut (ref null $rrt_node)))
      (field $next_sibling (mut (ref null $rrt_node)))
      (field $cost (mut f32))
      (field $q0 f32)
      (field $q1 f32)
      (field $q2 f32)
      (field $q3 f32)
    ))

    (type $kd_node (struct
      (field $node_idx i32)
      (field $split_dim i32)
      (field $split_val f32)
      (field $left (mut (ref null $kd_node)))
      (field $right (mut (ref null $kd_node)))
    ))

    (type $rrt_arr (array (mut (ref null $rrt_node))))
    (type $kd_arr (array (mut (ref null $kd_node))))
    (type $prop_fn (func (param (ref null $rrt_node)) (param f32) (result i32)))
    (type $path_fn (func (param (ref null $rrt_node)) (param i64) (result i64)))
  )

  (table $prop_tbl 1 (ref null $prop_fn))
  (table $path_tbl 1 (ref null $path_fn))

  (global $nodes (mut (ref null $rrt_arr)) (ref.null $rrt_arr))
  (global $kd_pool (mut (ref null $kd_arr)) (ref.null $kd_arr))
  (global $n_nodes (mut i32) (i32.const 0))
  (global $kd_root (mut (ref null $kd_node)) (ref.null $kd_node))

  ;; Tail-recursive cost propagation across sibling chain via return_call_ref
  (func $propagate_sibs (type $prop_fn) (param $n (ref null $rrt_node)) (param $delta f32) (result i32)
    (local $cur (ref $rrt_node))
    (local $cnt i32)
    (local $fn (ref $prop_fn))
    (if (ref.is_null (local.get $n))
      (then (return (i32.const 0)))
    )
    (local.set $cur (ref.as_non_null (local.get $n)))
    (struct.set $rrt_node $cost (local.get $cur)
      (f32.add (struct.get $rrt_node $cost (local.get $cur)) (local.get $delta)))
    (local.set $fn (ref.as_non_null (table.get $prop_tbl (i32.const 0))))
    (local.set $cnt (call_ref $prop_fn (struct.get $rrt_node $first_child (local.get $cur)) (local.get $delta) (local.get $fn)))
    (return_call_ref $prop_fn (struct.get $rrt_node $next_sibling (local.get $cur)) (local.get $delta) (local.get $fn))
  )

  ;; Tail-recursive ancestor cost-chain hash via return_call_ref
  (func $trace_path (type $path_fn) (param $n (ref null $rrt_node)) (param $acc i64) (result i64)
    (local $cur (ref $rrt_node))
    (local $next_acc i64)
    (local $fn (ref $path_fn))
    (if (ref.is_null (local.get $n))
      (then (return (local.get $acc)))
    )
    (local.set $cur (ref.as_non_null (local.get $n)))
    (local.set $next_acc
      (i64.mul
        (i64.xor
          (local.get $acc)
          (i64.add
            (i64.extend_i32_u (struct.get $rrt_node $id (local.get $cur)))
            (i64.trunc_sat_f32_u (f32.mul (struct.get $rrt_node $cost (local.get $cur)) (f32.const 1000.0)))))
        (i64.const 1099511628211)))
    (local.set $fn (ref.as_non_null (table.get $path_tbl (i32.const 0))))
    (return_call_ref $path_fn (struct.get $rrt_node $parent (local.get $cur)) (local.get $next_acc) (local.get $fn))
  )

  (elem (table $prop_tbl) (i32.const 0) (ref $prop_fn) (ref.func $propagate_sibs))
  (elem (table $path_tbl) (i32.const 0) (ref $path_fn) (ref.func $trace_path))

  (func (export "gc_rrtstar_reset")
    (global.set $nodes (array.new $rrt_arr (ref.null $rrt_node) (i32.const 1024)))
    (global.set $kd_pool (ref.null $kd_arr))
    (global.set $kd_root (ref.null $kd_node))
    (global.set $n_nodes (i32.const 0))
  )

  (func (export "gc_rrtstar_init_root") (param $q0 f32) (param $q1 f32) (param $q2 f32) (param $q3 f32)
    (local $arr (ref $rrt_arr))
    (local.set $arr (ref.as_non_null (global.get $nodes)))
    (array.set $rrt_arr (local.get $arr) (i32.const 0)
      (struct.new $rrt_node
        (i32.const 0)
        (ref.null $rrt_node)
        (ref.null $rrt_node)
        (ref.null $rrt_node)
        (f32.const 0.0)
        (local.get $q0) (local.get $q1) (local.get $q2) (local.get $q3)))
    (global.set $n_nodes (i32.const 1))
  )

  (func (export "gc_rrtstar_add_node")
    (param $parent_id i32) (param $q0 f32) (param $q1 f32) (param $q2 f32) (param $q3 f32) (param $cost f32) (result i32)
    (local $arr (ref $rrt_arr))
    (local $id i32)
    (local $par (ref $rrt_node))
    (local $node (ref $rrt_node))

    (local.set $arr (ref.as_non_null (global.get $nodes)))
    (local.set $id (global.get $n_nodes))
    (local.set $par (ref.as_non_null (array.get $rrt_arr (local.get $arr) (local.get $parent_id))))
    (local.set $node
      (struct.new $rrt_node
        (local.get $id)
        (local.get $par)
        (ref.null $rrt_node)
        (struct.get $rrt_node $first_child (local.get $par))
        (local.get $cost)
        (local.get $q0) (local.get $q1) (local.get $q2) (local.get $q3)))
    (struct.set $rrt_node $first_child (local.get $par) (local.get $node))
    (array.set $rrt_arr (local.get $arr) (local.get $id) (local.get $node))
    (global.set $n_nodes (i32.add (local.get $id) (i32.const 1)))
    (local.get $id)
  )

  (func (export "gc_rrtstar_rewire") (param $node_id i32) (param $new_parent_id i32) (param $new_cost f32)
    (local $arr (ref $rrt_arr))
    (local $node (ref $rrt_node))
    (local $old_par (ref null $rrt_node))
    (local $new_par (ref $rrt_node))
    (local $cur (ref null $rrt_node))
    (local $prev (ref null $rrt_node))
    (local $delta f32)
    (local $pfn (ref $prop_fn))

    (local.set $arr (ref.as_non_null (global.get $nodes)))
    (local.set $node (ref.as_non_null (array.get $rrt_arr (local.get $arr) (local.get $node_id))))
    (local.set $old_par (struct.get $rrt_node $parent (local.get $node)))
    (local.set $new_par (ref.as_non_null (array.get $rrt_arr (local.get $arr) (local.get $new_parent_id))))

    ;; Detach node from old parent's linked child list
    (if (i32.eqz (ref.is_null (local.get $old_par)))
      (then
        (local.set $cur (struct.get $rrt_node $first_child (ref.as_non_null (local.get $old_par))))
        (local.set $prev (ref.null $rrt_node))
        (block $det_done
          (loop $det_lp
            (br_if $det_done (ref.is_null (local.get $cur)))
            (if (ref.eq (local.get $cur) (local.get $node))
              (then
                (if (ref.is_null (local.get $prev))
                  (then
                    (struct.set $rrt_node $first_child (ref.as_non_null (local.get $old_par))
                      (struct.get $rrt_node $next_sibling (local.get $node)))
                  )
                  (else
                    (struct.set $rrt_node $next_sibling (ref.as_non_null (local.get $prev))
                      (struct.get $rrt_node $next_sibling (local.get $node)))
                  )
                )
                (br $det_done)
              )
            )
            (local.set $prev (local.get $cur))
            (local.set $cur (struct.get $rrt_node $next_sibling (ref.as_non_null (local.get $cur))))
            (br $det_lp)
          )
        )
      )
    )

    ;; Attach to new parent and propagate cost delta across WasmGC subtree
    (local.set $delta (f32.sub (local.get $new_cost) (struct.get $rrt_node $cost (local.get $node))))
    (struct.set $rrt_node $cost (local.get $node) (local.get $new_cost))
    (struct.set $rrt_node $parent (local.get $node) (local.get $new_par))
    (struct.set $rrt_node $next_sibling (local.get $node) (struct.get $rrt_node $first_child (local.get $new_par)))
    (struct.set $rrt_node $first_child (local.get $new_par) (local.get $node))

    (local.set $pfn (ref.as_non_null (table.get $prop_tbl (i32.const 0))))
    (drop (call_ref $prop_fn (struct.get $rrt_node $first_child (local.get $node)) (local.get $delta) (local.get $pfn)))
  )

  ;; KdNode stride = 32 bytes: node_idx(4), split_dim(4), left(4), right(4), pos(16)
  (func (export "gc_rrtstar_build_kd") (param $ptr i32) (param $cnt i32)
    (local $karr (ref $kd_arr))
    (local $i i32)
    (local $off i32)
    (local $sdim i32)
    (local $sval f32)
    (local $kn (ref $kd_node))
    (local $l i32)
    (local $r i32)

    (if (i32.le_s (local.get $cnt) (i32.const 0)) (then (return)))
    (local.set $karr (array.new $kd_arr (ref.null $kd_node) (local.get $cnt)))
    (local.set $i (i32.const 0))
    (block $done1
      (loop $lp1
        (br_if $done1 (i32.ge_u (local.get $i) (local.get $cnt)))
        (local.set $off (i32.add (local.get $ptr) (i32.shl (local.get $i) (i32.const 5))))
        (local.set $sdim (i32.load $m0 (i32.add (local.get $off) (i32.const 4))))
        (local.set $sval (f32.load $m0 (i32.add (i32.add (local.get $off) (i32.const 16)) (i32.shl (local.get $sdim) (i32.const 2)))))
        (array.set $kd_arr (local.get $karr) (local.get $i)
          (struct.new $kd_node
            (i32.load $m0 (local.get $off))
            (local.get $sdim)
            (local.get $sval)
            (ref.null $kd_node)
            (ref.null $kd_node)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp1)
      )
    )

    (local.set $i (i32.const 0))
    (block $done2
      (loop $lp2
        (br_if $done2 (i32.ge_u (local.get $i) (local.get $cnt)))
        (local.set $off (i32.add (local.get $ptr) (i32.shl (local.get $i) (i32.const 5))))
        (local.set $kn (ref.as_non_null (array.get $kd_arr (local.get $karr) (local.get $i))))
        (local.set $l (i32.load $m0 (i32.add (local.get $off) (i32.const 8))))
        (local.set $r (i32.load $m0 (i32.add (local.get $off) (i32.const 12))))
        (if (i32.ge_s (local.get $l) (i32.const 0))
          (then (struct.set $kd_node $left (local.get $kn) (array.get $kd_arr (local.get $karr) (local.get $l))))
        )
        (if (i32.ge_s (local.get $r) (i32.const 0))
          (then (struct.set $kd_node $right (local.get $kn) (array.get $kd_arr (local.get $karr) (local.get $r))))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp2)
      )
    )
    (global.set $kd_pool (local.get $karr))
    (global.set $kd_root (array.get $kd_arr (local.get $karr) (i32.const 0)))
  )

  (func (export "gc_rrtstar_verify_tree") (param $goal_id i32) (result i64)
    (local $arr (ref $rrt_arr))
    (local $g (ref null $rrt_node))
    (local $fn (ref $path_fn))
    (local $acc i64)
    (local $kd (ref null $kd_node))

    (local.set $arr (ref.as_non_null (global.get $nodes)))
    (local.set $g (array.get $rrt_arr (local.get $arr) (local.get $goal_id)))
    (local.set $fn (ref.as_non_null (table.get $path_tbl (i32.const 0))))
    (local.set $acc (i64.const 14695981039346656037))

    (local.set $kd (global.get $kd_root))
    (if (i32.eqz (ref.is_null (local.get $kd)))
      (then
        (local.set $acc (i64.xor (local.get $acc)
          (i64.extend_i32_u (struct.get $kd_node $split_dim (ref.as_non_null (local.get $kd))))))
      )
    )
    (return_call_ref $path_fn (local.get $g) (local.get $acc) (local.get $fn))
  )
)
