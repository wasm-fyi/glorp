(module
  (import "env" "memory" (memory $m0 1))

  ;; WasmGC Pose-Graph Factor Graph & LDL^T Elimination-Tree Types
  (rec
    (type $pose_node (struct
      (field $id i32)
      (field $x (mut f64))
      (field $y (mut f64))
      (field $theta (mut f64))
    ))

    (type $factor_base (sub (struct
      (field $kind i32)
      (field $pi (ref $pose_node))
      (field $pj (ref $pose_node))
      (field $mx f64)
      (field $my f64)
      (field $mth f64)
    )))

    (type $odom_factor (sub final $factor_base (struct
      (field $kind i32)
      (field $pi (ref $pose_node))
      (field $pj (ref $pose_node))
      (field $mx f64)
      (field $my f64)
      (field $mth f64)
      (field $ix f64)
      (field $iy f64)
      (field $ith f64)
    )))

    (type $loop_factor (sub final $factor_base (struct
      (field $kind i32)
      (field $pi (ref $pose_node))
      (field $pj (ref $pose_node))
      (field $mx f64)
      (field $my f64)
      (field $mth f64)
      (field $ix f64)
      (field $iy f64)
      (field $ith f64)
      (field $huber f64)
    )))

    (type $elim_node (struct
      (field $dof i32)
      (field $diag f64)
      (field $parent (ref null $elim_node))
    ))

    (type $eval_fn (func (param (ref $factor_base)) (result f64)))
    (type $tree_acc_fn (func (param (ref null $elim_node)) (param i64) (result i64)))
    (type $pose_arr (array (mut (ref null $pose_node))))
    (type $factor_arr (array (mut (ref null $factor_base))))
  )

  (table $eval_tbl 2 (ref null $eval_fn))
  (table $tree_tbl 1 (ref null $tree_acc_fn))

  (global $poses (mut (ref null $pose_arr)) (ref.null $pose_arr))
  (global $factors (mut (ref null $factor_arr)) (ref.null $factor_arr))
  (global $n_poses (mut i32) (i32.const 0))
  (global $n_factors (mut i32) (i32.const 0))

  ;; Typed-function-reference evaluator 0: odometry SE(2) translation+angle squared error proxy
  (func $eval_odom (type $eval_fn) (param $f (ref $factor_base)) (result f64)
    (local $of (ref $odom_factor))
    (local $pi (ref $pose_node))
    (local $pj (ref $pose_node))
    (local $dx f64)
    (local $dy f64)
    (local $d2 f64)
    (local $m2 f64)
    (local $diff f64)
    (block $not_odom
      (block $is_odom (result (ref $odom_factor))
        (drop (br_on_cast $is_odom (ref $factor_base) (ref $odom_factor) (local.get $f)))
        (br $not_odom)
      )
      (local.set $of)
      (local.set $pi (struct.get $odom_factor $pi (local.get $of)))
      (local.set $pj (struct.get $odom_factor $pj (local.get $of)))
      (local.set $dx (f64.sub (struct.get $pose_node $x (local.get $pj)) (struct.get $pose_node $x (local.get $pi))))
      (local.set $dy (f64.sub (struct.get $pose_node $y (local.get $pj)) (struct.get $pose_node $y (local.get $pi))))
      (local.set $d2 (f64.add (f64.mul (local.get $dx) (local.get $dx)) (f64.mul (local.get $dy) (local.get $dy))))
      (local.set $m2 (f64.add
        (f64.mul (struct.get $odom_factor $mx (local.get $of)) (struct.get $odom_factor $mx (local.get $of)))
        (f64.mul (struct.get $odom_factor $my (local.get $of)) (struct.get $odom_factor $my (local.get $of)))))
      (local.set $diff (f64.sub (f64.sqrt (local.get $d2)) (f64.sqrt (local.get $m2))))
      (return (f64.mul (f64.mul (local.get $diff) (local.get $diff)) (struct.get $odom_factor $ix (local.get $of))))
    )
    (f64.const 0.0)
  )

  ;; Typed-function-reference evaluator 1: loop-closure SE(2) Huber-capped distance residual
  (func $eval_loop (type $eval_fn) (param $f (ref $factor_base)) (result f64)
    (local $lf (ref $loop_factor))
    (local $pi (ref $pose_node))
    (local $pj (ref $pose_node))
    (local $dx f64)
    (local $dy f64)
    (local $d2 f64)
    (local $m2 f64)
    (local $diff f64)
    (local $r2 f64)
    (local $h f64)
    (block $not_loop
      (block $is_loop (result (ref $loop_factor))
        (drop (br_on_cast $is_loop (ref $factor_base) (ref $loop_factor) (local.get $f)))
        (br $not_loop)
      )
      (local.set $lf)
      (local.set $pi (struct.get $loop_factor $pi (local.get $lf)))
      (local.set $pj (struct.get $loop_factor $pj (local.get $lf)))
      (local.set $dx (f64.sub (struct.get $pose_node $x (local.get $pj)) (struct.get $pose_node $x (local.get $pi))))
      (local.set $dy (f64.sub (struct.get $pose_node $y (local.get $pj)) (struct.get $pose_node $y (local.get $pi))))
      (local.set $d2 (f64.add (f64.mul (local.get $dx) (local.get $dx)) (f64.mul (local.get $dy) (local.get $dy))))
      (local.set $m2 (f64.add
        (f64.mul (struct.get $loop_factor $mx (local.get $lf)) (struct.get $loop_factor $mx (local.get $lf)))
        (f64.mul (struct.get $loop_factor $my (local.get $lf)) (struct.get $loop_factor $my (local.get $lf)))))
      (local.set $diff (f64.sub (f64.sqrt (local.get $d2)) (f64.sqrt (local.get $m2))))
      (local.set $r2 (f64.mul (f64.mul (local.get $diff) (local.get $diff)) (struct.get $loop_factor $ix (local.get $lf))))
      (local.set $h (struct.get $loop_factor $huber (local.get $lf)))
      (if (f64.gt (local.get $r2) (local.get $h))
        (then (return (local.get $h)))
      )
      (return (local.get $r2))
    )
    (f64.const 0.0)
  )

  ;; Tail-recursive elimination-tree traversal via return_call_ref
  (func $elim_chain_walk (type $tree_acc_fn) (param $node (ref null $elim_node)) (param $acc i64) (result i64)
    (local $n (ref $elim_node))
    (local $next_acc i64)
    (local $fn (ref $tree_acc_fn))
    (if (ref.is_null (local.get $node))
      (then (return (local.get $acc)))
    )
    (local.set $n (ref.as_non_null (local.get $node)))
    (local.set $next_acc
      (i64.mul
        (i64.xor
          (local.get $acc)
          (i64.add
            (i64.extend_i32_u (struct.get $elim_node $dof (local.get $n)))
            (i64.trunc_sat_f64_u (f64.mul (struct.get $elim_node $diag (local.get $n)) (f64.const 100.0)))))
        (i64.const 1099511628211)))
    (local.set $fn (ref.as_non_null (table.get $tree_tbl (i32.const 0))))
    (return_call_ref $tree_acc_fn
      (struct.get $elim_node $parent (local.get $n))
      (local.get $next_acc)
      (local.get $fn))
  )

  (elem (table $eval_tbl) (i32.const 0) (ref $eval_fn) (ref.func $eval_odom) (ref.func $eval_loop))
  (elem (table $tree_tbl) (i32.const 0) (ref $tree_acc_fn) (ref.func $elim_chain_walk))

  (func (export "gc_slam_reset")
    (global.set $poses (ref.null $pose_arr))
    (global.set $factors (ref.null $factor_arr))
    (global.set $n_poses (i32.const 0))
    (global.set $n_factors (i32.const 0))
  )

  ;; GcEdgeDesc stride = 64 bytes (4*4 + 6*8 = 64)
  (func (export "gc_slam_load_graph") (param $poses_ptr i32) (param $np i32) (param $edges_ptr i32) (param $ne i32)
    (local $pa (ref $pose_arr))
    (local $fa (ref $factor_arr))
    (local $i i32)
    (local $off i32)
    (local $kind i32)
    (local $pi (ref $pose_node))
    (local $pj (ref $pose_node))
    (local $fac (ref $factor_base))

    (local.set $pa (array.new $pose_arr (ref.null $pose_node) (local.get $np)))
    (local.set $fa (array.new $factor_arr (ref.null $factor_base) (local.get $ne)))

    (local.set $i (i32.const 0))
    (block $p_done
      (loop $p_lp
        (br_if $p_done (i32.ge_u (local.get $i) (local.get $np)))
        (local.set $off (i32.add (local.get $poses_ptr) (i32.mul (local.get $i) (i32.const 24))))
        (array.set $pose_arr (local.get $pa) (local.get $i)
          (struct.new $pose_node
            (local.get $i)
            (f64.load $m0 (local.get $off))
            (f64.load $m0 (i32.add (local.get $off) (i32.const 8)))
            (f64.load $m0 (i32.add (local.get $off) (i32.const 16)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $p_lp)
      )
    )

    (local.set $i (i32.const 0))
    (block $f_done
      (loop $f_lp
        (br_if $f_done (i32.ge_u (local.get $i) (local.get $ne)))
        (local.set $off (i32.add (local.get $edges_ptr) (i32.mul (local.get $i) (i32.const 64))))
        (local.set $pi (ref.as_non_null (array.get $pose_arr (local.get $pa) (i32.load $m0 (local.get $off)))))
        (local.set $pj (ref.as_non_null (array.get $pose_arr (local.get $pa) (i32.load $m0 (i32.add (local.get $off) (i32.const 4))))))
        (local.set $kind (i32.load $m0 (i32.add (local.get $off) (i32.const 8))))
        (if (i32.eq (local.get $kind) (i32.const 0))
          (then
            (local.set $fac
              (struct.new $odom_factor
                (i32.const 0)
                (local.get $pi)
                (local.get $pj)
                (f64.load $m0 (i32.add (local.get $off) (i32.const 16)))
                (f64.load $m0 (i32.add (local.get $off) (i32.const 24)))
                (f64.load $m0 (i32.add (local.get $off) (i32.const 32)))
                (f64.load $m0 (i32.add (local.get $off) (i32.const 40)))
                (f64.load $m0 (i32.add (local.get $off) (i32.const 48)))
                (f64.load $m0 (i32.add (local.get $off) (i32.const 56)))))
          )
          (else
            (local.set $fac
              (struct.new $loop_factor
                (i32.const 1)
                (local.get $pi)
                (local.get $pj)
                (f64.load $m0 (i32.add (local.get $off) (i32.const 16)))
                (f64.load $m0 (i32.add (local.get $off) (i32.const 24)))
                (f64.load $m0 (i32.add (local.get $off) (i32.const 32)))
                (f64.load $m0 (i32.add (local.get $off) (i32.const 40)))
                (f64.load $m0 (i32.add (local.get $off) (i32.const 48)))
                (f64.load $m0 (i32.add (local.get $off) (i32.const 56)))
                (f64.const 12.25)))
          )
        )
        (array.set $factor_arr (local.get $fa) (local.get $i) (local.get $fac))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $f_lp)
      )
    )

    (global.set $poses (local.get $pa))
    (global.set $factors (local.get $fa))
    (global.set $n_poses (local.get $np))
    (global.set $n_factors (local.get $ne))
  )

  (func (export "gc_slam_eval_residuals") (param $poses_ptr i32) (param $np i32) (result i64)
    (local $pa (ref $pose_arr))
    (local $fa (ref $factor_arr))
    (local $i i32)
    (local $off i32)
    (local $pn (ref $pose_node))
    (local $fac (ref $factor_base))
    (local $kind i32)
    (local $fn (ref $eval_fn))
    (local $acc f64)
    (local $ne i32)

    (local.set $pa (ref.as_non_null (global.get $poses)))
    (local.set $fa (ref.as_non_null (global.get $factors)))
    (local.set $ne (global.get $n_factors))

    ;; Update WasmGC pose structs from optimized poses
    (local.set $i (i32.const 0))
    (block $u_done
      (loop $u_lp
        (br_if $u_done (i32.ge_u (local.get $i) (local.get $np)))
        (local.set $off (i32.add (local.get $poses_ptr) (i32.mul (local.get $i) (i32.const 24))))
        (local.set $pn (ref.as_non_null (array.get $pose_arr (local.get $pa) (local.get $i))))
        (struct.set $pose_node $x (local.get $pn) (f64.load $m0 (local.get $off)))
        (struct.set $pose_node $y (local.get $pn) (f64.load $m0 (i32.add (local.get $off) (i32.const 8))))
        (struct.set $pose_node $theta (local.get $pn) (f64.load $m0 (i32.add (local.get $off) (i32.const 16))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $u_lp)
      )
    )

    ;; Evaluate all WasmGC factor structs via typed call_ref
    (local.set $acc (f64.const 0.0))
    (local.set $i (i32.const 0))
    (block $e_done
      (loop $e_lp
        (br_if $e_done (i32.ge_u (local.get $i) (local.get $ne)))
        (local.set $fac (ref.as_non_null (array.get $factor_arr (local.get $fa) (local.get $i))))
        (local.set $kind (struct.get $factor_base $kind (local.get $fac)))
        (local.set $fn (ref.as_non_null (table.get $eval_tbl (local.get $kind))))
        (local.set $acc (f64.add (local.get $acc) (call_ref $eval_fn (local.get $fac) (local.get $fn))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $e_lp)
      )
    )
    (i64.trunc_sat_f64_u (f64.mul (local.get $acc) (f64.const 1000.0)))
  )

  ;; Build WasmGC elimination tree nodes and walk root paths with tail-recursive return_call_ref
  (func (export "gc_slam_elim_tree_energy") (param $parent_ptr i32) (param $diag_ptr i32) (param $n_dofs i32) (result i64)
    (local $i i32)
    (local $p_idx i32)
    (local $head (ref null $elim_node))
    (local $fn (ref $tree_acc_fn))
    (local $acc i64)

    (local.set $acc (i64.const 14695981039346656037))
    (local.set $head (ref.null $elim_node))
    (local.set $i (i32.const 0))
    (block $b_done
      (loop $b_lp
        (br_if $b_done (i32.ge_u (local.get $i) (local.get $n_dofs)))
        (local.set $p_idx (i32.load $m0 (i32.add (local.get $parent_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $head
          (struct.new $elim_node
            (local.get $i)
            (f64.load $m0 (i32.add (local.get $diag_ptr) (i32.shl (local.get $i) (i32.const 3))))
            (local.get $head)))
        (if (i32.lt_s (local.get $p_idx) (i32.const 0))
          (then
            (local.set $acc (i64.xor (local.get $acc) (i64.extend_i32_u (local.get $i))))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $b_lp)
      )
    )
    (local.set $fn (ref.as_non_null (table.get $tree_tbl (i32.const 0))))
    (return_call_ref $tree_acc_fn (local.get $head) (local.get $acc) (local.get $fn))
  )
)
