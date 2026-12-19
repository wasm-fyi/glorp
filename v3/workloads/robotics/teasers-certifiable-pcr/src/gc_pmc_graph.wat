(module
  (import "env" "memory" (memory $m0 1))

  ;; WasmGC PMC Consistency Graph & Tail-Recursive Clique Verifier
  (rec
    (type $nbr_node (struct
      (field $to i32)
      (field $next (ref null $nbr_node))
    ))

    (type $pmc_vertex (struct
      (field $id i32)
      (field $core i32)
      (field $in_clique (mut i32))
      (field $adj (mut (ref null $nbr_node)))
    ))

    (type $vert_arr (array (mut (ref null $pmc_vertex))))
    (type $clique_arr (array (mut (ref null $pmc_vertex))))
    (type $verify_fn (func (param (ref $pmc_vertex)) (param i32) (param i64) (result i64)))
    (type $nbr_walk_fn (func (param (ref null $nbr_node)) (param i32) (result i32)))
  )

  (table $verify_tbl 1 (ref null $verify_fn))
  (table $nbr_tbl 1 (ref null $nbr_walk_fn))

  (global $verts (mut (ref null $vert_arr)) (ref.null $vert_arr))
  (global $clique (mut (ref null $clique_arr)) (ref.null $clique_arr))
  (global $n_verts (mut i32) (i32.const 0))
  (global $k_clique (mut i32) (i32.const 0))

  ;; Tail-recursive neighbor-list clique-membership counter via return_call_ref
  (func $count_clique_nbrs (type $nbr_walk_fn) (param $nb (ref null $nbr_node)) (param $cnt i32) (result i32)
    (local $node (ref $nbr_node))
    (local $varr (ref $vert_arr))
    (local $v (ref $pmc_vertex))
    (local $inc i32)
    (local $fn (ref $nbr_walk_fn))
    (if (ref.is_null (local.get $nb))
      (then (return (local.get $cnt)))
    )
    (local.set $node (ref.as_non_null (local.get $nb)))
    (local.set $varr (ref.as_non_null (global.get $verts)))
    (local.set $v (ref.as_non_null (array.get $vert_arr (local.get $varr) (struct.get $nbr_node $to (local.get $node)))))
    (local.set $inc (struct.get $pmc_vertex $in_clique (local.get $v)))
    (local.set $fn (ref.as_non_null (table.get $nbr_tbl (i32.const 0))))
    (return_call_ref $nbr_walk_fn
      (struct.get $nbr_node $next (local.get $node))
      (i32.add (local.get $cnt) (local.get $inc))
      (local.get $fn))
  )

  ;; Typed-function-reference vertex verifier checking clique connectedness & core bound
  (func $verify_clique_vertex (type $verify_fn) (param $v (ref $pmc_vertex)) (param $k i32) (param $acc i64) (result i64)
    (local $nfn (ref $nbr_walk_fn))
    (local $c_nbrs i32)
    (local $ok i32)
    (local.set $nfn (ref.as_non_null (table.get $nbr_tbl (i32.const 0))))
    (local.set $c_nbrs (call_ref $nbr_walk_fn (struct.get $pmc_vertex $adj (local.get $v)) (i32.const 0) (local.get $nfn)))
    (local.set $ok (i32.eq (local.get $c_nbrs) (i32.sub (local.get $k) (i32.const 1))))
    (i64.mul
      (i64.xor
        (local.get $acc)
        (i64.add
          (i64.shl (i64.extend_i32_u (local.get $ok)) (i64.const 32))
          (i64.add
            (i64.extend_i32_u (struct.get $pmc_vertex $id (local.get $v)))
            (i64.shl (i64.extend_i32_u (struct.get $pmc_vertex $core (local.get $v))) (i64.const 16)))))
      (i64.const 1099511628211))
  )

  (elem (table $nbr_tbl) (i32.const 0) (ref $nbr_walk_fn) (ref.func $count_clique_nbrs))
  (elem (table $verify_tbl) (i32.const 0) (ref $verify_fn) (ref.func $verify_clique_vertex))

  (func (export "gc_pmc_reset")
    (global.set $verts (ref.null $vert_arr))
    (global.set $clique (ref.null $clique_arr))
    (global.set $n_verts (i32.const 0))
    (global.set $k_clique (i32.const 0))
  )

  (func (export "gc_pmc_load_graph") (param $n i32) (param $adj_ptr i32) (param $cores_ptr i32) (param $cliq_ptr i32) (param $k i32)
    (local $varr (ref $vert_arr))
    (local $carr (ref $clique_arr))
    (local $i i32)
    (local $j i32)
    (local $vi (ref $pmc_vertex))
    (local $cid i32)

    (local.set $varr (array.new $vert_arr (ref.null $pmc_vertex) (local.get $n)))
    (local.set $carr (array.new $clique_arr (ref.null $pmc_vertex) (local.get $k)))

    (local.set $i (i32.const 0))
    (block $v_done
      (loop $v_lp
        (br_if $v_done (i32.ge_u (local.get $i) (local.get $n)))
        (array.set $vert_arr (local.get $varr) (local.get $i)
          (struct.new $pmc_vertex
            (local.get $i)
            (i32.load $m0 (i32.add (local.get $cores_ptr) (i32.shl (local.get $i) (i32.const 2))))
            (i32.const 0)
            (ref.null $nbr_node)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $v_lp)
      )
    )

    ;; Build WasmGC adjacency linked lists
    (local.set $i (i32.const 0))
    (block $a_done
      (loop $a_lp
        (br_if $a_done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $vi (ref.as_non_null (array.get $vert_arr (local.get $varr) (local.get $i))))
        (local.set $j (i32.const 0))
        (block $j_done
          (loop $j_lp
            (br_if $j_done (i32.ge_u (local.get $j) (local.get $n)))
            (if (i32.load8_u $m0 (i32.add (local.get $adj_ptr) (i32.add (i32.mul (local.get $i) (local.get $n)) (local.get $j))))
              (then
                (struct.set $pmc_vertex $adj (local.get $vi)
                  (struct.new $nbr_node (local.get $j) (struct.get $pmc_vertex $adj (local.get $vi))))
              )
            )
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $j_lp)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $a_lp)
      )
    )

    ;; Mark clique members
    (local.set $i (i32.const 0))
    (block $c_done
      (loop $c_lp
        (br_if $c_done (i32.ge_u (local.get $i) (local.get $k)))
        (local.set $cid (i32.load $m0 (i32.add (local.get $cliq_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $vi (ref.as_non_null (array.get $vert_arr (local.get $varr) (local.get $cid))))
        (struct.set $pmc_vertex $in_clique (local.get $vi) (i32.const 1))
        (array.set $clique_arr (local.get $carr) (local.get $i) (local.get $vi))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $c_lp)
      )
    )

    (global.set $verts (local.get $varr))
    (global.set $clique (local.get $carr))
    (global.set $n_verts (local.get $n))
    (global.set $k_clique (local.get $k))
  )

  (func (export "gc_pmc_verify_clique") (result i64)
    (local $carr (ref $clique_arr))
    (local $k i32)
    (local $i i32)
    (local $acc i64)
    (local $vfn (ref $verify_fn))
    (local $v (ref $pmc_vertex))

    (local.set $carr (ref.as_non_null (global.get $clique)))
    (local.set $k (global.get $k_clique))
    (local.set $vfn (ref.as_non_null (table.get $verify_tbl (i32.const 0))))
    (local.set $acc (i64.const 14695981039346656037))

    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $k)))
        (local.set $v (ref.as_non_null (array.get $clique_arr (local.get $carr) (local.get $i))))
        (local.set $acc (call_ref $verify_fn (local.get $v) (local.get $k) (local.get $acc) (local.get $vfn)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)
