(module
  (import "main" "memory" (memory $m0 1))

  ;; WasmGC graded octree & T-junction symmetric stencil type hierarchy
  (rec
    (type $oct_node (sub (struct
      (field $level i32)
    )))
    (type $child_arr (array (mut (ref null $oct_node))))
    (type $oct_internal (sub final $oct_node (struct
      (field $level i32)
      (field $children (ref $child_arr))
    )))
    (type $edge_link (struct
      (field $nbr (ref $oct_leaf))
      (field $weight f32)
      (field $is_tj i32)
      (field $next (ref null $edge_link))
    ))
    (type $oct_leaf (sub final $oct_node (struct
      (field $level i32)
      (field $leaf_id i32)
      (field $phi f32)
      (field $pressure (mut f32))
      (field $rhs f32)
      (field $diag f32)
      (field $edges (mut (ref null $edge_link)))
    )))
    (type $node_arr (array (mut (ref null $oct_node))))
    (type $leaf_arr (array (mut (ref null $oct_leaf))))

    ;; Typed function references for GC stencil relaxation & tail-recursive octree descent
    (type $relax_fn (func (param (ref $oct_leaf)) (param f32) (result f32)))
    (type $descend_fn (func
      (param (ref $oct_node))
      (param f32) (param f32) (param f32)
      (param f32) (param f32) (param f32)
      (param f32)
      (result i32)
    ))
  )

  ;; Live WasmGC octree root (rebuilt cleanly on each build_and_smooth call)
  (global $g_root (mut (ref null $oct_node)) (ref.null $oct_node))

  ;; Typed function tables for call_ref / return_call_ref dispatch
  (table $relax_tbl 2 (ref null $relax_fn))
  (table $descend_tbl 1 (ref null $descend_fn))

  ;; Tail-recursive sum over a leaf's WasmGC linked list of T-junction / equal stencil edges
  (func $sum_nbr_flux
    (param $cur (ref null $edge_link))
    (param $acc f32)
    (result f32)
    (local $e (ref $edge_link))
    (local $next_acc f32)
    (block $done
      (local.set $e (br_on_null $done (local.get $cur)))
      (local.set $next_acc
        (f32.add
          (local.get $acc)
          (f32.mul
            (struct.get $edge_link $weight (local.get $e))
            (struct.get $oct_leaf $pressure (struct.get $edge_link $nbr (local.get $e)))
          )
        )
      )
      (return_call $sum_nbr_flux
        (struct.get $edge_link $next (local.get $e))
        (local.get $next_acc)
      )
    )
    (local.get $acc)
  )

  ;; Relax kernel 0: standard damped Gauss-Seidel update on liquid octree leaf
  (func $relax_regular (type $relax_fn) (param $leaf (ref $oct_leaf)) (param $omega f32) (result f32)
    (local $diag f32)
    (local $old_p f32)
    (local $nbr_sum f32)
    (local $gs_p f32)
    (local $new_p f32)

    (local.set $diag (struct.get $oct_leaf $diag (local.get $leaf)))
    (if (f32.le (local.get $diag) (f32.const 1e-12))
      (then (return (f32.const 0.0)))
    )
    (local.set $old_p (struct.get $oct_leaf $pressure (local.get $leaf)))
    (local.set $nbr_sum
      (call $sum_nbr_flux (struct.get $oct_leaf $edges (local.get $leaf)) (f32.const 0.0))
    )
    ;; A_ii * p_i - sum_j g_ij * p_j = rhs_i  =>  p_i = (rhs_i + sum_j g_ij * p_j) / A_ii
    (local.set $gs_p
      (f32.div
        (f32.add (struct.get $oct_leaf $rhs (local.get $leaf)) (local.get $nbr_sum))
        (local.get $diag)
      )
    )
    (local.set $new_p
      (f32.add
        (local.get $old_p)
        (f32.mul (local.get $omega) (f32.sub (local.get $gs_p) (local.get $old_p)))
      )
    )
    (struct.set $oct_leaf $pressure (local.get $leaf) (local.get $new_p))
    (f32.abs (f32.sub (local.get $new_p) (local.get $old_p)))
  )

  ;; Relax kernel 1: conservative T-junction damped relaxation (extra under-relaxation for 2:1 faces)
  (func $relax_tjunction (type $relax_fn) (param $leaf (ref $oct_leaf)) (param $omega f32) (result f32)
    (return_call $relax_regular (local.get $leaf) (f32.mul (local.get $omega) (f32.const 0.85)))
  )

  ;; Tail-recursive WasmGC octree point-location via br_on_cast + return_call_ref
  (func $descend_octree (type $descend_fn)
    (param $node (ref $oct_node))
    (param $x f32) (param $y f32) (param $z f32)
    (param $bx f32) (param $by f32) (param $bz f32)
    (param $half f32)
    (result i32)
    (local $leaf (ref $oct_leaf))
    (local $intr (ref $oct_internal))
    (local $mx f32) (local $my f32) (local $mz f32)
    (local $oct i32)
    (local $child (ref null $oct_node))
    (local $next_node (ref $oct_node))
    (local $nbx f32) (local $nby f32) (local $nbz f32)

    ;; Check if current node is an $oct_leaf via WasmGC subtype cast
    (block $not_leaf
      (block $is_leaf (result (ref $oct_leaf))
        (drop (br_on_cast $is_leaf (ref $oct_node) (ref $oct_leaf) (local.get $node)))
        (br $not_leaf)
      )
      (local.set $leaf)
      (return (struct.get $oct_leaf $leaf_id (local.get $leaf)))
    )

    ;; Otherwise cast to $oct_internal and tail-recurse into child octant
    (block $not_intr
      (block $is_intr (result (ref $oct_internal))
        (drop (br_on_cast $is_intr (ref $oct_node) (ref $oct_internal) (local.get $node)))
        (br $not_intr)
      )
      (local.set $intr)
      (local.set $mx (f32.add (local.get $bx) (local.get $half)))
      (local.set $my (f32.add (local.get $by) (local.get $half)))
      (local.set $mz (f32.add (local.get $bz) (local.get $half)))

      (local.set $oct (i32.const 0))
      (local.set $nbx (local.get $bx))
      (local.set $nby (local.get $by))
      (local.set $nbz (local.get $bz))

      (if (f32.ge (local.get $x) (local.get $mx))
        (then
          (local.set $oct (i32.or (local.get $oct) (i32.const 1)))
          (local.set $nbx (local.get $mx))
        )
      )
      (if (f32.ge (local.get $y) (local.get $my))
        (then
          (local.set $oct (i32.or (local.get $oct) (i32.const 2)))
          (local.set $nby (local.get $my))
        )
      )
      (if (f32.ge (local.get $z) (local.get $mz))
        (then
          (local.set $oct (i32.or (local.get $oct) (i32.const 4)))
          (local.set $nbz (local.get $mz))
        )
      )

      (local.set $child
        (array.get $child_arr (struct.get $oct_internal $children (local.get $intr)) (local.get $oct))
      )
      (block $null_child
        (local.set $next_node (br_on_null $null_child (local.get $child)))
        (return_call_ref $descend_fn
          (local.get $next_node)
          (local.get $x) (local.get $y) (local.get $z)
          (local.get $nbx) (local.get $nby) (local.get $nbz)
          (f32.mul (local.get $half) (f32.const 0.5))
          (ref.as_non_null (table.get $descend_tbl (i32.const 0)))
        )
      )
    )
    (i32.const -1)
  )

  (elem (table $relax_tbl) (i32.const 0) (ref $relax_fn)
    (ref.func $relax_regular)
    (ref.func $relax_tjunction)
  )
  (elem (table $descend_tbl) (i32.const 0) (ref $descend_fn)
    (ref.func $descend_octree)
  )

  ;; Export 1: Build WasmGC graded octree + T-junction stencil, run GC pre-smoothing, return hash
  (func (export "build_and_smooth")
    (param $nodes_ptr i32) (param $node_count i32)
    (param $edges_ptr i32) (param $edge_count i32)
    (param $pressure_io i32) (param $leaf_count i32)
    (param $smooth_iters i32) (param $seed i32)
    (result i64)

    (local $node_objs (ref $node_arr))
    (local $leaf_objs (ref $leaf_arr))
    (local $i i32)
    (local $off i32)
    (local $parent_idx i32)
    (local $leaf_idx i32)
    (local $level i32)
    (local $octant i32)
    (local $phi f32)
    (local $pres f32)
    (local $div f32)
    (local $diag f32)
    (local $leaf_ref (ref $oct_leaf))
    (local $intr_ref (ref $oct_internal))
    (local $parent_node (ref null $oct_node))
    (local $parent_intr (ref $oct_internal))
    (local $ea i32) (local $eb i32) (local $ew f32) (local $ef i32)
    (local $la (ref $oct_leaf)) (local $lb (ref $oct_leaf))
    (local $iter i32)
    (local $fn_idx i32)
    (local $delta f32)
    (local $acc i64)

    (local.set $node_objs (array.new_default $node_arr (local.get $node_count)))
    (local.set $leaf_objs (array.new_default $leaf_arr (local.get $leaf_count)))

    ;; Pass 1: Allocate all WasmGC internal & leaf nodes and link to parent's $child_arr
    ;; GcNodeDesc layout (32 bytes):
    ;;   +0: parent (i32), +4: leaf_idx (i32), +8: level (u32), +12: octant (u32)
    ;;   +16: phi (f32), +20: pressure (f32), +24: div (f32), +28: diag (f32)
    (local.set $i (i32.const 0))
    (loop $L_nodes
      (if (i32.lt_u (local.get $i) (local.get $node_count))
        (then
          (local.set $off (i32.add (local.get $nodes_ptr) (i32.shl (local.get $i) (i32.const 5))))
          (local.set $parent_idx (i32.load (local.get $off)))
          (local.set $leaf_idx   (i32.load (i32.add (local.get $off) (i32.const 4))))
          (local.set $level      (i32.load (i32.add (local.get $off) (i32.const 8))))
          (local.set $octant     (i32.load (i32.add (local.get $off) (i32.const 12))))

          (if (i32.ge_s (local.get $leaf_idx) (i32.const 0))
            (then
              (local.set $phi  (f32.load (i32.add (local.get $off) (i32.const 16))))
              (local.set $pres (f32.load (i32.add (local.get $off) (i32.const 20))))
              (local.set $div  (f32.load (i32.add (local.get $off) (i32.const 24))))
              (local.set $diag (f32.load (i32.add (local.get $off) (i32.const 28))))
              (local.set $leaf_ref
                (struct.new $oct_leaf
                  (local.get $level)
                  (local.get $leaf_idx)
                  (local.get $phi)
                  (local.get $pres)
                  (f32.neg (local.get $div))
                  (local.get $diag)
                  (ref.null $edge_link)
                )
              )
              (array.set $node_arr (local.get $node_objs) (local.get $i) (local.get $leaf_ref))
              (array.set $leaf_arr (local.get $leaf_objs) (local.get $leaf_idx) (local.get $leaf_ref))
            )
            (else
              (local.set $intr_ref
                (struct.new $oct_internal
                  (local.get $level)
                  (array.new_default $child_arr (i32.const 8))
                )
              )
              (array.set $node_arr (local.get $node_objs) (local.get $i) (local.get $intr_ref))
            )
          )

          ;; Attach to parent's GC child array
          (if (i32.ge_s (local.get $parent_idx) (i32.const 0))
            (then
              (local.set $parent_node (array.get $node_arr (local.get $node_objs) (local.get $parent_idx)))
              (block $skip_attach
                (block $got_parent (result (ref $oct_internal))
                  (drop
                    (br_on_cast $got_parent (ref null $oct_node) (ref $oct_internal) (local.get $parent_node))
                  )
                  (br $skip_attach)
                )
                (local.set $parent_intr)
                (array.set $child_arr
                  (struct.get $oct_internal $children (local.get $parent_intr))
                  (i32.and (local.get $octant) (i32.const 7))
                  (array.get $node_arr (local.get $node_objs) (local.get $i))
                )
              )
            )
          )

          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $L_nodes)
        )
      )
    )

    ;; Save root node for subsequent locate_batch queries
    (if (i32.gt_u (local.get $node_count) (i32.const 0))
      (then
        (global.set $g_root (array.get $node_arr (local.get $node_objs) (i32.const 0)))
      )
      (else
        (global.set $g_root (ref.null $oct_node))
      )
    )

    ;; Pass 2: Attach symmetric T-junction & equal-level stencil edges onto WasmGC leaves
    ;; GcEdgeDesc layout (16 bytes): +0: a (i32), +4: b (i32), +8: weight (f32), +12: flags (u32)
    (local.set $i (i32.const 0))
    (loop $L_edges
      (if (i32.lt_u (local.get $i) (local.get $edge_count))
        (then
          (local.set $off (i32.add (local.get $edges_ptr) (i32.shl (local.get $i) (i32.const 4))))
          (local.set $ea (i32.load (local.get $off)))
          (local.set $eb (i32.load (i32.add (local.get $off) (i32.const 4))))
          (local.set $ew (f32.load (i32.add (local.get $off) (i32.const 8))))
          (local.set $ef (i32.load (i32.add (local.get $off) (i32.const 12))))

          (block $skip_edge
            (local.set $la (br_on_null $skip_edge (array.get $leaf_arr (local.get $leaf_objs) (local.get $ea))))
            (local.set $lb (br_on_null $skip_edge (array.get $leaf_arr (local.get $leaf_objs) (local.get $eb))))
            (struct.set $oct_leaf $edges (local.get $la)
              (struct.new $edge_link
                (local.get $lb)
                (local.get $ew)
                (local.get $ef)
                (struct.get $oct_leaf $edges (local.get $la))
              )
            )
            (struct.set $oct_leaf $edges (local.get $lb)
              (struct.new $edge_link
                (local.get $la)
                (local.get $ew)
                (local.get $ef)
                (struct.get $oct_leaf $edges (local.get $lb))
              )
            )
          )

          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $L_edges)
        )
      )
    )

    ;; Pass 3: WasmGC damped Gauss-Seidel pre-smoothing via call_ref ($relax_fn)
    (local.set $iter (i32.const 0))
    (loop $L_smooth
      (if (i32.lt_u (local.get $iter) (local.get $smooth_iters))
        (then
          (local.set $i (i32.const 0))
          (loop $L_leaves
            (if (i32.lt_u (local.get $i) (local.get $leaf_count))
              (then
                (block $skip_leaf
                  (local.set $leaf_ref (br_on_null $skip_leaf (array.get $leaf_arr (local.get $leaf_objs) (local.get $i))))
                  ;; Choose T-junction smoother if leaf has high refinement level (>= 4)
                  (local.set $fn_idx
                    (select (i32.const 1) (i32.const 0)
                      (i32.ge_u (struct.get $oct_leaf $level (local.get $leaf_ref)) (i32.const 4))
                    )
                  )
                  (local.set $delta
                    (call_ref $relax_fn
                      (local.get $leaf_ref)
                      (f32.const 0.72)
                      (ref.as_non_null (table.get $relax_tbl (local.get $fn_idx)))
                    )
                  )
                  (drop (local.get $delta))
                )
                (local.set $i (i32.add (local.get $i) (i32.const 1)))
                (br $L_leaves)
              )
            )
          )
          (local.set $iter (i32.add (local.get $iter) (i32.const 1)))
          (br $L_smooth)
        )
      )
    )

    ;; Pass 4: Write smoothed pressures back to linear memory and compute WasmGC tree hash
    (local.set $acc (i64.xor (i64.const 14695981039346656037) (i64.extend_i32_u (local.get $seed))))
    (local.set $i (i32.const 0))
    (loop $L_out
      (if (i32.lt_u (local.get $i) (local.get $leaf_count))
        (then
          (block $skip_out
            (local.set $leaf_ref (br_on_null $skip_out (array.get $leaf_arr (local.get $leaf_objs) (local.get $i))))
            (local.set $pres (struct.get $oct_leaf $pressure (local.get $leaf_ref)))
            (f32.store (i32.add (local.get $pressure_io) (i32.shl (local.get $i) (i32.const 2))) (local.get $pres))
            ;; Hash quantized pressure + octree level
            (local.set $acc
              (i64.mul
                (i64.xor
                  (local.get $acc)
                  (i64.extend_i32_u
                    (i32.xor
                      (i32.trunc_sat_f32_s (f32.mul (local.get $pres) (f32.const 4096.0)))
                      (i32.shl (struct.get $oct_leaf $level (local.get $leaf_ref)) (i32.const 24))
                    )
                  )
                )
                (i64.const 1099511628211)
              )
            )
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $L_out)
        )
      )
    )
    (local.get $acc)
  )

  ;; Export 2: Batch point-location through live WasmGC octree using return_call_ref descent
  (func (export "locate_batch")
    (param $query_xyz i32) (param $query_count i32) (param $out_leaf_ids i32)
    (result i32)
    (local $root (ref $oct_node))
    (local $i i32)
    (local $off i32)
    (local $qx f32) (local $qy f32) (local $qz f32)
    (local $lid i32)
    (local $hits i32)
    (local $desc_fn (ref $descend_fn))

    (block $no_root
      (local.set $root (br_on_null $no_root (global.get $g_root)))
      (local.set $desc_fn (ref.as_non_null (table.get $descend_tbl (i32.const 0))))
      (local.set $i (i32.const 0))
      (local.set $hits (i32.const 0))
      (loop $L_q
        (if (i32.lt_u (local.get $i) (local.get $query_count))
          (then
            ;; query_xyz stride = 12 bytes (3 * f32)
            (local.set $off (i32.add (local.get $query_xyz) (i32.mul (local.get $i) (i32.const 12))))
            (local.set $qx (f32.load (local.get $off)))
            (local.set $qy (f32.load (i32.add (local.get $off) (i32.const 4))))
            (local.set $qz (f32.load (i32.add (local.get $off) (i32.const 8))))

            (local.set $lid
              (call_ref $descend_fn
                (local.get $root)
                (local.get $qx) (local.get $qy) (local.get $qz)
                (f32.const 0.0) (f32.const 0.0) (f32.const 0.0)
                (f32.const 0.5)
                (local.get $desc_fn)
              )
            )
            (i32.store (i32.add (local.get $out_leaf_ids) (i32.shl (local.get $i) (i32.const 2))) (local.get $lid))
            (if (i32.ge_s (local.get $lid) (i32.const 0))
              (then (local.set $hits (i32.add (local.get $hits) (i32.const 1))))
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $L_q)
          )
        )
      )
      (return (local.get $hits))
    )
    (i32.const 0)
  )
)
