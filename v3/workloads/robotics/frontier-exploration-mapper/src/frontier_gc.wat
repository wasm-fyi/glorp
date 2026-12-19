(module
  (import "env" "memory" (memory $mem0 1))

  (rec
    ;; Typed function reference for frontier utility scoring
    ;; Params: (size, sum_dist, info_gain, min_cluster_size) -> score f64
    (type $score_fn (func (param i32 i32 i32 i32) (result f64)))

    ;; GC queue entry for Wavefront Frontier Detection BFS
    (type $q_entry (struct
      (field $cell i32)
      (field $dist i32)
    ))

    (type $q_arr (array (mut (ref null $q_entry))))
    (type $i_arr (array (mut i32)))

    ;; GC linked list node for detected frontier clusters
    (type $cluster_node (struct
      (field $cid i32)
      (field $size i32)
      (field $sum_dist i32)
      (field $info_gain i32)
      (field $rep_cell i32)
      (field $next (ref null $cluster_node))
    ))
  )

  (elem declare func $frontier_utility_score)

  (global $mapq (mut (ref null $q_arr)) (ref.null $q_arr))
  (global $mapq_head (mut i32) (i32.const 0))
  (global $mapq_tail (mut i32) (i32.const 0))
  (global $mapq_cap (mut i32) (i32.const 0))

  (global $fq (mut (ref null $i_arr)) (ref.null $i_arr))
  (global $fq_head (mut i32) (i32.const 0))
  (global $fq_tail (mut i32) (i32.const 0))
  (global $fq_cap (mut i32) (i32.const 0))

  (global $clusters (mut (ref null $cluster_node)) (ref.null $cluster_node))
  (global $score_cb (mut (ref null $score_fn)) (ref.null $score_fn))
  (global $total_clusters (mut i64) (i64.const 0))
  (global $total_frontier_cells (mut i64) (i64.const 0))

  ;; Frontier cluster utility: balances expected unknown area gain vs travel cost
  (func $frontier_utility_score (type $score_fn)
    (param $size i32) (param $sum_dist i32) (param $info_gain i32) (param $min_sz i32) (result f64)
    (local $avg_dist f64)
    (local $gain f64)
    (if (i32.lt_s (local.get $size) (local.get $min_sz))
      (then (return (f64.const -1.0))))
    (local.set $avg_dist (f64.div (f64.convert_i32_s (local.get $sum_dist)) (f64.convert_i32_s (local.get $size))))
    (local.set $gain (f64.mul (f64.convert_i32_s (local.get $info_gain)) (f64.sqrt (f64.convert_i32_s (local.get $size)))))
    (f64.div (local.get $gain) (f64.add (local.get $avg_dist) (f64.const 3.5)))
  )

  (func (export "gc_frontier_reset") (param $cap i32)
    (global.set $mapq (array.new_default $q_arr (local.get $cap)))
    (global.set $mapq_head (i32.const 0))
    (global.set $mapq_tail (i32.const 0))
    (global.set $mapq_cap (local.get $cap))
    (global.set $fq (array.new_default $i_arr (local.get $cap)))
    (global.set $fq_head (i32.const 0))
    (global.set $fq_tail (i32.const 0))
    (global.set $fq_cap (local.get $cap))
    (global.set $clusters (ref.null $cluster_node))
    (global.set $score_cb (ref.func $frontier_utility_score))
    (global.set $total_clusters (i64.const 0))
    (global.set $total_frontier_cells (i64.const 0))
  )

  (func (export "gc_step_clear_clusters")
    (global.set $mapq_head (i32.const 0))
    (global.set $mapq_tail (i32.const 0))
    (global.set $fq_head (i32.const 0))
    (global.set $fq_tail (i32.const 0))
    (global.set $clusters (ref.null $cluster_node))
  )

  (func (export "gc_mapq_push") (param $cell i32) (param $dist i32)
    (local $t i32)
    (local.set $t (global.get $mapq_tail))
    (if (i32.ge_s (local.get $t) (global.get $mapq_cap)) (then (return)))
    (array.set $q_arr (ref.as_non_null (global.get $mapq)) (local.get $t)
      (struct.new $q_entry (local.get $cell) (local.get $dist)))
    (global.set $mapq_tail (i32.add (local.get $t) (i32.const 1)))
  )

  (func (export "gc_mapq_pop") (param $dist_ptr i32) (result i32)
    (local $h i32)
    (local $e (ref $q_entry))
    (local.set $h (global.get $mapq_head))
    (if (i32.ge_s (local.get $h) (global.get $mapq_tail)) (then (return (i32.const -1))))
    (local.set $e (ref.as_non_null (array.get $q_arr (ref.as_non_null (global.get $mapq)) (local.get $h))))
    (array.set $q_arr (ref.as_non_null (global.get $mapq)) (local.get $h) (ref.null $q_entry))
    (global.set $mapq_head (i32.add (local.get $h) (i32.const 1)))
    (i32.store $mem0 (local.get $dist_ptr) (struct.get $q_entry $dist (local.get $e)))
    (struct.get $q_entry $cell (local.get $e))
  )

  (func (export "gc_mapq_empty") (result i32)
    (i32.ge_s (global.get $mapq_head) (global.get $mapq_tail))
  )

  (func (export "gc_fq_push") (param $cell i32)
    (local $t i32)
    (local.set $t (global.get $fq_tail))
    (if (i32.ge_s (local.get $t) (global.get $fq_cap)) (then (return)))
    (array.set $i_arr (ref.as_non_null (global.get $fq)) (local.get $t) (local.get $cell))
    (global.set $fq_tail (i32.add (local.get $t) (i32.const 1)))
  )

  (func (export "gc_fq_pop") (result i32)
    (local $h i32)
    (local $v i32)
    (local.set $h (global.get $fq_head))
    (if (i32.ge_s (local.get $h) (global.get $fq_tail)) (then (return (i32.const -1))))
    (local.set $v (array.get $i_arr (ref.as_non_null (global.get $fq)) (local.get $h)))
    (global.set $fq_head (i32.add (local.get $h) (i32.const 1)))
    (local.get $v)
  )

  (func (export "gc_fq_empty") (result i32)
    (i32.ge_s (global.get $fq_head) (global.get $fq_tail))
  )

  (func (export "gc_cluster_add") (param $cid i32) (param $size i32) (param $sum_dist i32) (param $info_gain i32) (param $rep_cell i32)
    (global.set $clusters
      (struct.new $cluster_node
        (local.get $cid) (local.get $size) (local.get $sum_dist) (local.get $info_gain) (local.get $rep_cell)
        (global.get $clusters)))
    (global.set $total_clusters (i64.add (global.get $total_clusters) (i64.const 1)))
    (global.set $total_frontier_cells (i64.add (global.get $total_frontier_cells) (i64.extend_i32_s (local.get $size))))
  )

  ;; Tail-recursive cluster evaluation using typed function reference
  (func $select_best_loop (param $cur (ref null $cluster_node)) (param $best_cell i32) (param $best_score f64) (result i32)
    (local $c (ref $cluster_node))
    (local $s f64)
    (if (ref.is_null (local.get $cur)) (then (return (local.get $best_cell))))
    (local.set $c (ref.as_non_null (local.get $cur)))
    (local.set $s
      (call_ref $score_fn
        (struct.get $cluster_node $size (local.get $c))
        (struct.get $cluster_node $sum_dist (local.get $c))
        (struct.get $cluster_node $info_gain (local.get $c))
        (i32.const 2)
        (ref.as_non_null (global.get $score_cb))))
    (if (f64.gt (local.get $s) (local.get $best_score))
      (then
        (local.set $best_score (local.get $s))
        (local.set $best_cell (struct.get $cluster_node $rep_cell (local.get $c)))
      )
    )
    (return_call $select_best_loop
      (struct.get $cluster_node $next (local.get $c))
      (local.get $best_cell)
      (local.get $best_score))
  )

  (func (export "gc_cluster_select_best") (result i32)
    (return_call $select_best_loop (global.get $clusters) (i32.const -1) (f64.const -1.0))
  )

  (func $digest_clusters (param $cur (ref null $cluster_node)) (param $h i64) (result i64)
    (local $c (ref $cluster_node))
    (if (ref.is_null (local.get $cur)) (then (return (local.get $h))))
    (local.set $c (ref.as_non_null (local.get $cur)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (struct.get $cluster_node $cid (local.get $c)))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (struct.get $cluster_node $size (local.get $c)))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (struct.get $cluster_node $info_gain (local.get $c)))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (struct.get $cluster_node $rep_cell (local.get $c)))) (i64.const 1099511628211)))
    (return_call $digest_clusters (struct.get $cluster_node $next (local.get $c)) (local.get $h))
  )

  (func (export "gc_frontier_digest") (result i64)
    (local $h i64)
    (local.set $h (i64.const -3750763034362895579))
    (local.set $h (i64.mul (i64.xor (local.get $h) (global.get $total_clusters)) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (global.get $total_frontier_cells)) (i64.const 1099511628211)))
    (return_call $digest_clusters (global.get $clusters) (local.get $h))
  )
)
