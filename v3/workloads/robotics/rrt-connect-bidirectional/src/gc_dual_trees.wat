(module
  (import "env" "memory" (memory $m0 1))

  ;; WasmGC Dual C-Space Trees & Typed Steer/Trace Evaluators
  (rec
    (type $tree_node (struct
      (field $id i32)
      (field $parent (mut (ref null $tree_node)))
      (field $q0 f32)
      (field $q1 f32)
      (field $q2 f32)
      (field $q3 f32)
      (field $q4 f32)
      (field $q5 f32)
      (field $q6 f32)
      (field $cost f32)
    ))

    (type $node_arr (array (mut (ref null $tree_node))))
    (type $steer_fn (func (param (ref $tree_node)) (param (ref $tree_node)) (param i32) (result f32)))
    (type $trace_fn (func (param (ref null $tree_node)) (param i64) (result i64)))
  )

  (table $steer_tbl 1 (ref null $steer_fn))
  (table $trace_tbl 1 (ref null $trace_fn))

  (global $tree_a (mut (ref null $node_arr)) (ref.null $node_arr))
  (global $tree_b (mut (ref null $node_arr)) (ref.null $node_arr))
  (global $len_a (mut i32) (i32.const 0))
  (global $len_b (mut i32) (i32.const 0))

  ;; Typed-function-reference 7-DOF weighted joint steer metric
  (func $steer_dist7 (type $steer_fn) (param $a (ref $tree_node)) (param $b (ref $tree_node)) (param $w_ptr i32) (result f32)
    (local $sum f32)
    (local $d f32)

    (local.set $d (f32.sub (struct.get $tree_node $q0 (local.get $a)) (struct.get $tree_node $q0 (local.get $b))))
    (local.set $sum (f32.mul (f32.mul (local.get $d) (local.get $d)) (f32.load $m0 (local.get $w_ptr))))

    (local.set $d (f32.sub (struct.get $tree_node $q1 (local.get $a)) (struct.get $tree_node $q1 (local.get $b))))
    (local.set $sum (f32.add (local.get $sum) (f32.mul (f32.mul (local.get $d) (local.get $d)) (f32.load $m0 (i32.add (local.get $w_ptr) (i32.const 4))))))

    (local.set $d (f32.sub (struct.get $tree_node $q2 (local.get $a)) (struct.get $tree_node $q2 (local.get $b))))
    (local.set $sum (f32.add (local.get $sum) (f32.mul (f32.mul (local.get $d) (local.get $d)) (f32.load $m0 (i32.add (local.get $w_ptr) (i32.const 8))))))

    (local.set $d (f32.sub (struct.get $tree_node $q3 (local.get $a)) (struct.get $tree_node $q3 (local.get $b))))
    (local.set $sum (f32.add (local.get $sum) (f32.mul (f32.mul (local.get $d) (local.get $d)) (f32.load $m0 (i32.add (local.get $w_ptr) (i32.const 12))))))

    (local.set $d (f32.sub (struct.get $tree_node $q4 (local.get $a)) (struct.get $tree_node $q4 (local.get $b))))
    (local.set $sum (f32.add (local.get $sum) (f32.mul (f32.mul (local.get $d) (local.get $d)) (f32.load $m0 (i32.add (local.get $w_ptr) (i32.const 16))))))

    (local.set $d (f32.sub (struct.get $tree_node $q5 (local.get $a)) (struct.get $tree_node $q5 (local.get $b))))
    (local.set $sum (f32.add (local.get $sum) (f32.mul (f32.mul (local.get $d) (local.get $d)) (f32.load $m0 (i32.add (local.get $w_ptr) (i32.const 20))))))

    (local.set $d (f32.sub (struct.get $tree_node $q6 (local.get $a)) (struct.get $tree_node $q6 (local.get $b))))
    (local.set $sum (f32.add (local.get $sum) (f32.mul (f32.mul (local.get $d) (local.get $d)) (f32.load $m0 (i32.add (local.get $w_ptr) (i32.const 24))))))

    (f32.sqrt (local.get $sum))
  )

  ;; Tail-recursive ancestor path trace via return_call_ref
  (func $trace_ancestors (type $trace_fn) (param $cur (ref null $tree_node)) (param $acc i64) (result i64)
    (local $n (ref $tree_node))
    (local $next_acc i64)
    (local $fn (ref $trace_fn))
    (if (ref.is_null (local.get $cur))
      (then (return (local.get $acc)))
    )
    (local.set $n (ref.as_non_null (local.get $cur)))
    (local.set $next_acc
      (i64.mul
        (i64.xor
          (local.get $acc)
          (i64.add
            (i64.extend_i32_u (struct.get $tree_node $id (local.get $n)))
            (i64.trunc_sat_f32_u (f32.mul (struct.get $tree_node $cost (local.get $n)) (f32.const 100.0)))))
        (i64.const 1099511628211)))
    (local.set $fn (ref.as_non_null (table.get $trace_tbl (i32.const 0))))
    (return_call_ref $trace_fn
      (struct.get $tree_node $parent (local.get $n))
      (local.get $next_acc)
      (local.get $fn))
  )

  (elem (table $steer_tbl) (i32.const 0) (ref $steer_fn) (ref.func $steer_dist7))
  (elem (table $trace_tbl) (i32.const 0) (ref $trace_fn) (ref.func $trace_ancestors))

  (func (export "gc_rrt_reset")
    (global.set $tree_a (ref.null $node_arr))
    (global.set $tree_b (ref.null $node_arr))
    (global.set $len_a (i32.const 0))
    (global.set $len_b (i32.const 0))
  )

  ;; RrtNode stride = 40 bytes: Config7 (32) + parent (4) + cost (4)
  (func (export "gc_rrt_load_tree") (param $tree_id i32) (param $ptr i32) (param $count i32)
    (local $arr (ref $node_arr))
    (local $i i32)
    (local $off i32)
    (local $p_idx i32)
    (local $node (ref $tree_node))

    (local.set $arr (array.new $node_arr (ref.null $tree_node) (local.get $count)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $off (i32.add (local.get $ptr) (i32.mul (local.get $i) (i32.const 40))))
        (local.set $node
          (struct.new $tree_node
            (local.get $i)
            (ref.null $tree_node)
            (f32.load $m0 (local.get $off))
            (f32.load $m0 (i32.add (local.get $off) (i32.const 4)))
            (f32.load $m0 (i32.add (local.get $off) (i32.const 8)))
            (f32.load $m0 (i32.add (local.get $off) (i32.const 12)))
            (f32.load $m0 (i32.add (local.get $off) (i32.const 16)))
            (f32.load $m0 (i32.add (local.get $off) (i32.const 20)))
            (f32.load $m0 (i32.add (local.get $off) (i32.const 24)))
            (f32.load $m0 (i32.add (local.get $off) (i32.const 36)))))
        (local.set $p_idx (i32.load $m0 (i32.add (local.get $off) (i32.const 32))))
        (if (i32.ge_s (local.get $p_idx) (i32.const 0))
          (then
            (struct.set $tree_node $parent (local.get $node)
              (array.get $node_arr (local.get $arr) (local.get $p_idx)))
          )
        )
        (array.set $node_arr (local.get $arr) (local.get $i) (local.get $node))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )

    (if (i32.eq (local.get $tree_id) (i32.const 0))
      (then
        (global.set $tree_a (local.get $arr))
        (global.set $len_a (local.get $count))
      )
      (else
        (global.set $tree_b (local.get $arr))
        (global.set $len_b (local.get $count))
      )
    )
  )

  (func (export "gc_rrt_trace_and_verify") (param $conn_a i32) (param $conn_b i32) (param $w_ptr i32) (result i64)
    (local $ta (ref $node_arr))
    (local $tb (ref $node_arr))
    (local $na (ref $tree_node))
    (local $nb (ref $tree_node))
    (local $tfn (ref $trace_fn))
    (local $sfn (ref $steer_fn))
    (local $h i64)
    (local $gap f32)

    (local.set $ta (ref.as_non_null (global.get $tree_a)))
    (local.set $tb (ref.as_non_null (global.get $tree_b)))
    (local.set $na (ref.as_non_null (array.get $node_arr (local.get $ta) (local.get $conn_a))))
    (local.set $nb (ref.as_non_null (array.get $node_arr (local.get $tb) (local.get $conn_b))))
    (local.set $tfn (ref.as_non_null (table.get $trace_tbl (i32.const 0))))
    (local.set $sfn (ref.as_non_null (table.get $steer_tbl (i32.const 0))))

    (local.set $h (call_ref $trace_fn (local.get $na) (i64.const 14695981039346656037) (local.get $tfn)))
    (local.set $h (call_ref $trace_fn (local.get $nb) (local.get $h) (local.get $tfn)))
    (local.set $gap (call_ref $steer_fn (local.get $na) (local.get $nb) (local.get $w_ptr) (local.get $sfn)))
    (i64.xor (local.get $h) (i64.trunc_sat_f32_u (f32.mul (local.get $gap) (f32.const 10000.0))))
  )
)
