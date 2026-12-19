(module
  (import "env" "memory" (memory $m0 1))

  ;; WasmGC Undirected k-Nearest Visibility Roadmap Graph
  (rec
    (type $edge_node (struct
      (field $to_id i32)
      (field $cost f32)
      (field $next (ref null $edge_node))
    ))

    (type $milestone (struct
      (field $id i32)
      (field $q0 f32)
      (field $q1 f32)
      (field $q2 f32)
      (field $q3 f32)
      (field $q4 f32)
      (field $q5 f32)
      (field $adj (mut (ref null $edge_node)))
      (field $deg (mut i32))
    ))

    (type $node_arr (array (mut (ref null $milestone))))
    (type $metric_fn (func (param (ref $milestone)) (param (ref $milestone)) (param i32) (result f32)))
    (type $adj_walk_fn (func (param (ref null $edge_node)) (param i64) (result i64)))
  )

  (table $metric_tbl 1 (ref null $metric_fn))
  (table $walk_tbl 1 (ref null $adj_walk_fn))

  (global $nodes (mut (ref null $node_arr)) (ref.null $node_arr))
  (global $n_nodes (mut i32) (i32.const 0))

  ;; Typed function reference: weighted C-space distance between two WasmGC milestone nodes
  (func $weighted_cspace_dist (type $metric_fn)
    (param $a (ref $milestone)) (param $b (ref $milestone)) (param $w_ptr i32) (result f32)
    (local $d0 f32) (local $d1 f32) (local $d2 f32)
    (local $d3 f32) (local $d4 f32) (local $d5 f32)
    (local $sum f32)

    (local.set $d0 (f32.sub (struct.get $milestone $q0 (local.get $a)) (struct.get $milestone $q0 (local.get $b))))
    (local.set $d1 (f32.sub (struct.get $milestone $q1 (local.get $a)) (struct.get $milestone $q1 (local.get $b))))
    (local.set $d2 (f32.sub (struct.get $milestone $q2 (local.get $a)) (struct.get $milestone $q2 (local.get $b))))
    (local.set $d3 (f32.sub (struct.get $milestone $q3 (local.get $a)) (struct.get $milestone $q3 (local.get $b))))
    (local.set $d4 (f32.sub (struct.get $milestone $q4 (local.get $a)) (struct.get $milestone $q4 (local.get $b))))
    (local.set $d5 (f32.sub (struct.get $milestone $q5 (local.get $a)) (struct.get $milestone $q5 (local.get $b))))

    (local.set $sum
      (f32.add
        (f32.add
          (f32.mul (f32.mul (local.get $d0) (local.get $d0)) (f32.load $m0 (local.get $w_ptr)))
          (f32.mul (f32.mul (local.get $d1) (local.get $d1)) (f32.load $m0 (i32.add (local.get $w_ptr) (i32.const 4)))))
        (f32.add
          (f32.mul (f32.mul (local.get $d2) (local.get $d2)) (f32.load $m0 (i32.add (local.get $w_ptr) (i32.const 8))))
          (f32.mul (f32.mul (local.get $d3) (local.get $d3)) (f32.load $m0 (i32.add (local.get $w_ptr) (i32.const 12)))))))
    (local.set $sum
      (f32.add
        (local.get $sum)
        (f32.add
          (f32.mul (f32.mul (local.get $d4) (local.get $d4)) (f32.load $m0 (i32.add (local.get $w_ptr) (i32.const 16))))
          (f32.mul (f32.mul (local.get $d5) (local.get $d5)) (f32.load $m0 (i32.add (local.get $w_ptr) (i32.const 20)))))))
    (f32.sqrt (local.get $sum))
  )

  ;; Tail-recursive adjacency-list walk over WasmGC $edge_node chain via return_call_ref
  (func $walk_adj_list (type $adj_walk_fn) (param $e (ref null $edge_node)) (param $acc i64) (result i64)
    (local $en (ref $edge_node))
    (local $next_acc i64)
    (local $fn (ref $adj_walk_fn))
    (if (ref.is_null (local.get $e))
      (then (return (local.get $acc)))
    )
    (local.set $en (ref.as_non_null (local.get $e)))
    (local.set $next_acc
      (i64.mul
        (i64.xor
          (local.get $acc)
          (i64.add
            (i64.extend_i32_u (struct.get $edge_node $to_id (local.get $en)))
            (i64.trunc_sat_f32_u (f32.mul (struct.get $edge_node $cost (local.get $en)) (f32.const 1000.0)))))
        (i64.const 1099511628211)))
    (local.set $fn (ref.as_non_null (table.get $walk_tbl (i32.const 0))))
    (return_call_ref $adj_walk_fn
      (struct.get $edge_node $next (local.get $en))
      (local.get $next_acc)
      (local.get $fn))
  )

  (elem (table $metric_tbl) (i32.const 0) (ref $metric_fn) (ref.func $weighted_cspace_dist))
  (elem (table $walk_tbl) (i32.const 0) (ref $adj_walk_fn) (ref.func $walk_adj_list))

  (func (export "gc_prm_reset")
    (global.set $nodes (ref.null $node_arr))
    (global.set $n_nodes (i32.const 0))
  )

  ;; Config stride = 32 bytes (8 * f32)
  (func (export "gc_prm_upload_nodes") (param $cfg_ptr i32) (param $n i32)
    (local $arr (ref $node_arr))
    (local $i i32)
    (local $off i32)
    (local.set $arr (array.new $node_arr (ref.null $milestone) (local.get $n)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $off (i32.add (local.get $cfg_ptr) (i32.shl (local.get $i) (i32.const 5))))
        (array.set $node_arr (local.get $arr) (local.get $i)
          (struct.new $milestone
            (local.get $i)
            (f32.load $m0 (local.get $off))
            (f32.load $m0 (i32.add (local.get $off) (i32.const 4)))
            (f32.load $m0 (i32.add (local.get $off) (i32.const 8)))
            (f32.load $m0 (i32.add (local.get $off) (i32.const 12)))
            (f32.load $m0 (i32.add (local.get $off) (i32.const 16)))
            (f32.load $m0 (i32.add (local.get $off) (i32.const 20)))
            (ref.null $edge_node)
            (i32.const 0)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (global.set $nodes (local.get $arr))
    (global.set $n_nodes (local.get $n))
  )

  (func (export "gc_prm_add_edge") (param $u i32) (param $v i32) (param $cost f32)
    (local $arr (ref $node_arr))
    (local $mu (ref $milestone))
    (local $mv (ref $milestone))
    (local.set $arr (ref.as_non_null (global.get $nodes)))
    (local.set $mu (ref.as_non_null (array.get $node_arr (local.get $arr) (local.get $u))))
    (local.set $mv (ref.as_non_null (array.get $node_arr (local.get $arr) (local.get $v))))
    (struct.set $milestone $adj (local.get $mu)
      (struct.new $edge_node (local.get $v) (local.get $cost) (struct.get $milestone $adj (local.get $mu))))
    (struct.set $milestone $deg (local.get $mu) (i32.add (struct.get $milestone $deg (local.get $mu)) (i32.const 1)))
    (struct.set $milestone $adj (local.get $mv)
      (struct.new $edge_node (local.get $u) (local.get $cost) (struct.get $milestone $adj (local.get $mv))))
    (struct.set $milestone $deg (local.get $mv) (i32.add (struct.get $milestone $deg (local.get $mv)) (i32.const 1)))
  )

  (func (export "gc_prm_validate_and_score") (param $w_ptr i32) (param $nq i32) (param $q_ptr i32) (result i64)
    (local $arr (ref $node_arr))
    (local $n i32)
    (local $i i32)
    (local $acc i64)
    (local $m (ref $milestone))
    (local $m2 (ref $milestone))
    (local $walk (ref $adj_walk_fn))
    (local $mfn (ref $metric_fn))
    (local $u i32)
    (local $v i32)
    (local $dist f32)

    (local.set $arr (ref.as_non_null (global.get $nodes)))
    (local.set $n (global.get $n_nodes))
    (local.set $walk (ref.as_non_null (table.get $walk_tbl (i32.const 0))))
    (local.set $mfn (ref.as_non_null (table.get $metric_tbl (i32.const 0))))
    (local.set $acc (i64.const 14695981039346656037))

    (local.set $i (i32.const 0))
    (block $n_done
      (loop $n_lp
        (br_if $n_done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $m (ref.as_non_null (array.get $node_arr (local.get $arr) (local.get $i))))
        (local.set $acc
          (call_ref $adj_walk_fn
            (struct.get $milestone $adj (local.get $m))
            (i64.xor (local.get $acc) (i64.extend_i32_u (struct.get $milestone $deg (local.get $m))))
            (local.get $walk)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $n_lp)
      )
    )

    (local.set $i (i32.const 0))
    (block $q_done
      (loop $q_lp
        (br_if $q_done (i32.ge_u (local.get $i) (local.get $nq)))
        (local.set $u (i32.load $m0 (i32.add (local.get $q_ptr) (i32.shl (local.get $i) (i32.const 3)))))
        (local.set $v (i32.load $m0 (i32.add (local.get $q_ptr) (i32.add (i32.shl (local.get $i) (i32.const 3)) (i32.const 4)))))
        (local.set $m (ref.as_non_null (array.get $node_arr (local.get $arr) (local.get $u))))
        (local.set $m2 (ref.as_non_null (array.get $node_arr (local.get $arr) (local.get $v))))
        (local.set $dist (call_ref $metric_fn (local.get $m) (local.get $m2) (local.get $w_ptr) (local.get $mfn)))
        (local.set $acc
          (i64.mul
            (i64.xor (local.get $acc) (i64.trunc_sat_f32_u (f32.mul (local.get $dist) (f32.const 1000.0))))
            (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $q_lp)
      )
    )
    (local.get $acc)
  )
)
