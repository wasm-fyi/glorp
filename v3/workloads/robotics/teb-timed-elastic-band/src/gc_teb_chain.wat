(module
  ;; Wasm 3.0 Memory64 + WasmGC Variable-Time SE(2) Pose Chain
  (import "env" "memory" (memory $m0 i64 1))

  (rec
    (type $teb_pose (struct
      (field $idx i32)
      (field $x f64)
      (field $y f64)
      (field $theta f64)
      (field $dt f64)
      (field $next (mut (ref null $teb_pose)))
    ))

    (type $chain_fn (func (param (ref null $teb_pose)) (param f64) (param i64) (param i32) (param f64) (param i64) (result i64)))
    (type $edge_fn (func (param (ref $teb_pose)) (param (ref $teb_pose)) (result f64)))
  )

  (table $chain_tbl 1 (ref null $chain_fn))
  (table $edge_tbl 1 (ref null $edge_fn))

  (global $head (mut (ref null $teb_pose)) (ref.null $teb_pose))
  (global $n_poses (mut i32) (i32.const 0))

  ;; Typed-function-reference nonholonomic arc residual between consecutive GC poses
  (func $kin_arc_err (type $edge_fn) (param $a (ref $teb_pose)) (param $b (ref $teb_pose)) (result f64)
    (local $dx f64)
    (local $dy f64)
    (local $dt f64)
    (local.set $dx (f64.sub (struct.get $teb_pose $x (local.get $b)) (struct.get $teb_pose $x (local.get $a))))
    (local.set $dy (f64.sub (struct.get $teb_pose $y (local.get $b)) (struct.get $teb_pose $y (local.get $a))))
    (local.set $dt (struct.get $teb_pose $dt (local.get $a)))
    (f64.div
      (f64.sqrt (f64.add (f64.mul (local.get $dx) (local.get $dx)) (f64.mul (local.get $dy) (local.get $dy))))
      (f64.max (local.get $dt) (f64.const 0.02)))
  )

  ;; Tail-recursive time-cumulating obstacle-clearance chain walk over wasm64 memory
  (func $walk_teb_chain (type $chain_fn)
    (param $cur (ref null $teb_pose)) (param $t_cum f64)
    (param $obs_ptr i64) (param $n_obs i32) (param $min_d f64) (param $acc i64) (result i64)
    (local $p (ref $teb_pose))
    (local $nxt (ref null $teb_pose))
    (local $o i32)
    (local $op i64)
    (local $ox f64)
    (local $oy f64)
    (local $dx f64)
    (local $dy f64)
    (local $clr f64)
    (local $vel f64)
    (local $efn (ref $edge_fn))
    (local $cfn (ref $chain_fn))

    (if (ref.is_null (local.get $cur))
      (then (return (local.get $acc)))
    )
    (local.set $p (ref.as_non_null (local.get $cur)))
    (local.set $nxt (struct.get $teb_pose $next (local.get $p)))
    (local.set $vel (f64.const 0.0))
    (if (i32.eqz (ref.is_null (local.get $nxt)))
      (then
        (local.set $efn (ref.as_non_null (table.get $edge_tbl (i32.const 0))))
        (local.set $vel (call_ref $edge_fn (local.get $p) (ref.as_non_null (local.get $nxt)) (local.get $efn)))
      )
    )

    ;; Check moving obstacle clearance at timestamp t_cum
    (local.set $o (i32.const 0))
    (block $o_done
      (loop $o_lp
        (br_if $o_done (i32.ge_u (local.get $o) (local.get $n_obs)))
        ;; DynObstacle stride = 40 bytes (x0, y0, vx, vy, radius)
        (local.set $op (i64.add (local.get $obs_ptr) (i64.mul (i64.extend_i32_u (local.get $o)) (i64.const 40))))
        (local.set $ox (f64.add (f64.load $m0 (local.get $op)) (f64.mul (f64.load $m0 (i64.add (local.get $op) (i64.const 16))) (local.get $t_cum))))
        (local.set $oy (f64.add (f64.load $m0 (i64.add (local.get $op) (i64.const 8))) (f64.mul (f64.load $m0 (i64.add (local.get $op) (i64.const 24))) (local.get $t_cum))))
        (local.set $dx (f64.sub (struct.get $teb_pose $x (local.get $p)) (local.get $ox)))
        (local.set $dy (f64.sub (struct.get $teb_pose $y (local.get $p)) (local.get $oy)))
        (local.set $clr (f64.sub (f64.sqrt (f64.add (f64.mul (local.get $dx) (local.get $dx)) (f64.mul (local.get $dy) (local.get $dy))))
                                 (f64.load $m0 (i64.add (local.get $op) (i64.const 32)))))
        (local.set $acc
          (i64.mul
            (i64.xor (local.get $acc) (i64.trunc_sat_f64_u (f64.mul (f64.max (local.get $clr) (f64.const 0.0)) (f64.const 100.0))))
            (i64.const 1099511628211)))
        (local.set $o (i32.add (local.get $o) (i32.const 1)))
        (br $o_lp)
      )
    )

    (local.set $acc
      (i64.mul
        (i64.xor (local.get $acc) (i64.trunc_sat_f64_u (f64.mul (local.get $vel) (f64.const 1000.0))))
        (i64.const 1099511628211)))

    (local.set $cfn (ref.as_non_null (table.get $chain_tbl (i32.const 0))))
    (return_call_ref $chain_fn
      (local.get $nxt)
      (f64.add (local.get $t_cum) (struct.get $teb_pose $dt (local.get $p)))
      (local.get $obs_ptr)
      (local.get $n_obs)
      (local.get $min_d)
      (local.get $acc)
      (local.get $cfn))
  )

  (elem (table $edge_tbl) (i32.const 0) (ref $edge_fn) (ref.func $kin_arc_err))
  (elem (table $chain_tbl) (i32.const 0) (ref $chain_fn) (ref.func $walk_teb_chain))

  (func (export "gc_teb_reset")
    (global.set $head (ref.null $teb_pose))
    (global.set $n_poses (i32.const 0))
  )

  ;; Build linked WasmGC pose chain from wasm64 memory
  (func (export "gc_teb_load_band") (param $poses_ptr i64) (param $dts_ptr i64) (param $n i32)
    (local $i i32)
    (local $poff i64)
    (local $dt_val f64)
    (local $tail (ref null $teb_pose))
    (local $node (ref $teb_pose))

    (local.set $tail (ref.null $teb_pose))
    (local.set $i (i32.sub (local.get $n) (i32.const 1)))
    (block $done
      (loop $lp
        (br_if $done (i32.lt_s (local.get $i) (i32.const 0)))
        (local.set $poff (i64.add (local.get $poses_ptr) (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 24))))
        (local.set $dt_val
          (if (result f64) (i32.lt_s (local.get $i) (i32.sub (local.get $n) (i32.const 1)))
            (then (f64.load $m0 (i64.add (local.get $dts_ptr) (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 8)))))
            (else (f64.const 0.0))
          )
        )
        (local.set $node
          (struct.new $teb_pose
            (local.get $i)
            (f64.load $m0 (local.get $poff))
            (f64.load $m0 (i64.add (local.get $poff) (i64.const 8)))
            (f64.load $m0 (i64.add (local.get $poff) (i64.const 16)))
            (local.get $dt_val)
            (local.get $tail)))
        (local.set $tail (local.get $node))
        (local.set $i (i32.sub (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (global.set $head (local.get $tail))
    (global.set $n_poses (local.get $n))
  )

  (func (export "gc_teb_eval_chain") (param $obs_ptr i64) (param $n_obs i32) (param $min_dist f64) (result i64)
    (local $cfn (ref $chain_fn))
    (local.set $cfn (ref.as_non_null (table.get $chain_tbl (i32.const 0))))
    (return_call_ref $chain_fn
      (global.get $head)
      (f64.const 0.0)
      (local.get $obs_ptr)
      (local.get $n_obs)
      (local.get $min_dist)
      (i64.const 14695981039346656037)
      (local.get $cfn))
  )
)
