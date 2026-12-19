(module
  (import "env" "memory" (memory $mem0 1))

  (rec
    (type $i32_arr (array (mut i32)))
    (type $f64_arr (array (mut f64)))

    ;; Clique node in the Kaess iSAM2 Bayes Tree
    (type $clique (struct
      (field $id i32)
      (field $parent (mut (ref null $clique)))
      (field $first_child (mut (ref null $clique)))
      (field $next_sibling (mut (ref null $clique)))
      (field $frontal (ref $i32_arr))
      (field $sep (ref $i32_arr))
      (field $r_mat (ref $f64_arr))
      (field $s_mat (ref $f64_arr))
      (field $rhs (ref $f64_arr))
      (field $cached_dx (ref $f64_arr))
      (field $f_dim i32)
      (field $s_dim i32)
      (field $affected (mut i32))
      (field $solve_cb (ref $backsub_fn))
    ))

    ;; Typed function reference for conditional Gaussian back-substitution R * dx_F = d - S * dx_S
    (type $backsub_fn (func (param (ref $clique) i32 i32) (result f64)))

    (type $clique_arr (array (mut (ref null $clique))))
  )

  (elem declare func $clique_solve_cond)

  (global $root (mut (ref null $clique)) (ref.null $clique))
  (global $cliques (mut (ref null $clique_arr)) (ref.null $clique_arr))
  (global $var_owner (mut (ref null $clique_arr)) (ref.null $clique_arr))
  (global $next_cid (mut i32) (i32.const 0))
  (global $max_cliques (mut i32) (i32.const 0))
  (global $max_vars (mut i32) (i32.const 0))

  ;; Incremental statistics folded into final verification digest
  (global $stat_created (mut i64) (i64.const 0))
  (global $stat_orphans (mut i64) (i64.const 0))
  (global $stat_backsub_solved (mut i64) (i64.const 0))
  (global $stat_backsub_skipped (mut i64) (i64.const 0))

  ;; Copy helpers between linear memory and GC arrays
  (func $copy_i32_from_mem (param $ptr i32) (param $n i32) (result (ref $i32_arr))
    (local $arr (ref $i32_arr))
    (local $i i32)
    (local.set $arr (array.new_default $i32_arr (local.get $n)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (array.set $i32_arr (local.get $arr) (local.get $i)
          (i32.load $mem0 (i32.add (local.get $ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $arr)
  )

  (func $copy_f64_from_mem (param $ptr i32) (param $n i32) (result (ref $f64_arr))
    (local $arr (ref $f64_arr))
    (local $i i32)
    (local.set $arr (array.new_default $f64_arr (local.get $n)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (array.set $f64_arr (local.get $arr) (local.get $i)
          (f64.load $mem0 (i32.add (local.get $ptr) (i32.shl (local.get $i) (i32.const 3)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $arr)
  )

  ;; Conditional Gaussian upper-triangular back-substitution via typed function reference:
  ;; Solves R * dx_F = rhs - S * dx_S, updates delta_buf and clique.$cached_dx,
  ;; returns max_i |dx_new[i] - dx_old[i]| for partial back-substitution stopping.
  (func $clique_solve_cond (type $backsub_fn)
    (param $c (ref $clique)) (param $delta_ptr i32) (param $var_off_ptr i32) (result f64)
    (local $f_dim i32)
    (local $s_dim i32)
    (local $r_arr (ref $f64_arr))
    (local $s_arr (ref $f64_arr))
    (local $rhs_arr (ref $f64_arr))
    (local $cdx_arr (ref $f64_arr))
    (local $f_vars (ref $i32_arr))
    (local $s_vars (ref $i32_arr))
    (local $sep_vals (ref $f64_arr))
    (local $new_dx (ref $f64_arr))
    (local $i i32)
    (local $j i32)
    (local $k i32)
    (local $vid i32)
    (local $voff i32)
    (local $vdof i32)
    (local $pos i32)
    (local $sum f64)
    (local $diag f64)
    (local $val f64)
    (local $diff f64)
    (local $max_diff f64)

    (local.set $f_dim (struct.get $clique $f_dim (local.get $c)))
    (local.set $s_dim (struct.get $clique $s_dim (local.get $c)))
    (local.set $r_arr (struct.get $clique $r_mat (local.get $c)))
    (local.set $s_arr (struct.get $clique $s_mat (local.get $c)))
    (local.set $rhs_arr (struct.get $clique $rhs (local.get $c)))
    (local.set $cdx_arr (struct.get $clique $cached_dx (local.get $c)))
    (local.set $f_vars (struct.get $clique $frontal (local.get $c)))
    (local.set $s_vars (struct.get $clique $sep (local.get $c)))

    ;; Gather separator deltas from linear memory delta_buf using var_off_ptr table
    ;; var_off_ptr[2*vid] = scalar offset, var_off_ptr[2*vid+1] = scalar dof (2 or 3)
    (local.set $sep_vals (array.new_default $f64_arr (local.get $s_dim)))
    (local.set $pos (i32.const 0))
    (local.set $i (i32.const 0))
    (block $sdone
      (loop $slp
        (br_if $sdone (i32.ge_s (local.get $i) (array.len (local.get $s_vars))))
        (local.set $vid (array.get $i32_arr (local.get $s_vars) (local.get $i)))
        (local.set $voff (i32.load $mem0 (i32.add (local.get $var_off_ptr) (i32.shl (local.get $vid) (i32.const 3)))))
        (local.set $vdof (i32.load $mem0 (i32.add (local.get $var_off_ptr) (i32.add (i32.shl (local.get $vid) (i32.const 3)) (i32.const 4)))))
        (local.set $k (i32.const 0))
        (block $skdone
          (loop $sklp
            (br_if $skdone (i32.ge_s (local.get $k) (local.get $vdof)))
            (array.set $f64_arr (local.get $sep_vals) (local.get $pos)
              (f64.load $mem0 (i32.add (local.get $delta_ptr) (i32.shl (i32.add (local.get $voff) (local.get $k)) (i32.const 3)))))
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $sklp)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $slp)
      )
    )

    ;; Back-substitute upper-triangular R: row i = f_dim - 1 down to 0
    (local.set $new_dx (array.new_default $f64_arr (local.get $f_dim)))
    (local.set $max_diff (f64.const 0.0))
    (local.set $i (i32.sub (local.get $f_dim) (i32.const 1)))
    (block $bdone
      (loop $blp
        (br_if $bdone (i32.lt_s (local.get $i) (i32.const 0)))
        (local.set $sum (array.get $f64_arr (local.get $rhs_arr) (local.get $i)))

        ;; Subtract S[i, j] * sep_vals[j]
        (local.set $j (i32.const 0))
        (block $sjd
          (loop $sjl
            (br_if $sjd (i32.ge_s (local.get $j) (local.get $s_dim)))
            (local.set $sum
              (f64.sub (local.get $sum)
                (f64.mul
                  (array.get $f64_arr (local.get $s_arr)
                    (i32.add (i32.mul (local.get $i) (local.get $s_dim)) (local.get $j)))
                  (array.get $f64_arr (local.get $sep_vals) (local.get $j)))))
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $sjl)
          )
        )

        ;; Subtract R[i, j] * new_dx[j] for j > i
        (local.set $j (i32.add (local.get $i) (i32.const 1)))
        (block $rjd
          (loop $rjl
            (br_if $rjd (i32.ge_s (local.get $j) (local.get $f_dim)))
            (local.set $sum
              (f64.sub (local.get $sum)
                (f64.mul
                  (array.get $f64_arr (local.get $r_arr)
                    (i32.add (i32.mul (local.get $i) (local.get $f_dim)) (local.get $j)))
                  (array.get $f64_arr (local.get $new_dx) (local.get $j)))))
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $rjl)
          )
        )

        (local.set $diag
          (array.get $f64_arr (local.get $r_arr)
            (i32.add (i32.mul (local.get $i) (local.get $f_dim)) (local.get $i))))
        (if (f64.gt (f64.abs (local.get $diag)) (f64.const 1e-11))
          (then (local.set $val (f64.div (local.get $sum) (local.get $diag))))
          (else (local.set $val (f64.const 0.0))))

        ;; Clamp delta step to preserve numerical stability under large loop closures
        (if (f64.gt (local.get $val) (f64.const 5.0)) (then (local.set $val (f64.const 5.0))))
        (if (f64.lt (local.get $val) (f64.const -5.0)) (then (local.set $val (f64.const -5.0))))

        (array.set $f64_arr (local.get $new_dx) (local.get $i) (local.get $val))
        (local.set $diff
          (f64.abs (f64.sub (local.get $val) (array.get $f64_arr (local.get $cdx_arr) (local.get $i)))))
        (if (f64.gt (local.get $diff) (local.get $max_diff))
          (then (local.set $max_diff (local.get $diff))))
        (array.set $f64_arr (local.get $cdx_arr) (local.get $i) (local.get $val))

        (local.set $i (i32.sub (local.get $i) (i32.const 1)))
        (br $blp)
      )
    )

    ;; Scatter solved frontal deltas back into delta_buf
    (local.set $pos (i32.const 0))
    (local.set $i (i32.const 0))
    (block $fdone
      (loop $flp
        (br_if $fdone (i32.ge_s (local.get $i) (array.len (local.get $f_vars))))
        (local.set $vid (array.get $i32_arr (local.get $f_vars) (local.get $i)))
        (local.set $voff (i32.load $mem0 (i32.add (local.get $var_off_ptr) (i32.shl (local.get $vid) (i32.const 3)))))
        (local.set $vdof (i32.load $mem0 (i32.add (local.get $var_off_ptr) (i32.add (i32.shl (local.get $vid) (i32.const 3)) (i32.const 4)))))
        (local.set $k (i32.const 0))
        (block $fkdone
          (loop $fklp
            (br_if $fkdone (i32.ge_s (local.get $k) (local.get $vdof)))
            (f64.store $mem0
              (i32.add (local.get $delta_ptr) (i32.shl (i32.add (local.get $voff) (local.get $k)) (i32.const 3)))
              (array.get $f64_arr (local.get $new_dx) (local.get $pos)))
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $fklp)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $flp)
      )
    )

    (local.get $max_diff)
  )

  (func (export "gc_bt_reset") (param $max_c i32) (param $max_v i32)
    (global.set $root (ref.null $clique))
    (global.set $cliques (array.new_default $clique_arr (local.get $max_c)))
    (global.set $var_owner (array.new_default $clique_arr (local.get $max_v)))
    (global.set $next_cid (i32.const 0))
    (global.set $max_cliques (local.get $max_c))
    (global.set $max_vars (local.get $max_v))
    (global.set $stat_created (i64.const 0))
    (global.set $stat_orphans (i64.const 0))
    (global.set $stat_backsub_solved (i64.const 0))
    (global.set $stat_backsub_skipped (i64.const 0))
  )

  ;; Tail-call recursive climb from clique to root marking affected ancestors
  (func $mark_up (param $cur (ref null $clique)) (param $cnt i32) (result i32)
    (local $node (ref $clique))
    (if (ref.is_null (local.get $cur)) (then (return (local.get $cnt))))
    (local.set $node (ref.as_non_null (local.get $cur)))
    (if (i32.ne (struct.get $clique $affected (local.get $node)) (i32.const 0))
      (then (return (local.get $cnt))))
    (struct.set $clique $affected (local.get $node) (i32.const 1))
    (return_call $mark_up (struct.get $clique $parent (local.get $node)) (i32.add (local.get $cnt) (i32.const 1)))
  )

  (func (export "gc_bt_mark_var_affected") (param $var_id i32) (result i32)
    (local $owners (ref $clique_arr))
    (local $c (ref null $clique))
    (if (i32.ge_u (local.get $var_id) (global.get $max_vars)) (then (return (i32.const 0))))
    (local.set $owners (ref.as_non_null (global.get $var_owner)))
    (local.set $c (array.get $clique_arr (local.get $owners) (local.get $var_id)))
    (call $mark_up (local.get $c) (i32.const 0))
  )

  ;; Collect affected top-of-tree frontal variables & detach unaffected orphan subtrees
  (func $detach_walk
    (param $cur (ref null $clique))
    (param $aff_vars_ptr i32)
    (param $orphans_ptr i32)
    (param $counts_ptr i32)
    (local $node (ref $clique))
    (local $f_arr (ref $i32_arr))
    (local $i i32)
    (local $n_aff i32)
    (local $n_orp i32)
    (local $ch (ref null $clique))
    (local $next (ref null $clique))

    (if (ref.is_null (local.get $cur)) (then (return)))
    (local.set $node (ref.as_non_null (local.get $cur)))

    (if (i32.eq (struct.get $clique $affected (local.get $node)) (i32.const 0))
      (then
        ;; Unaffected child of an affected parent -> orphan subtree!
        (struct.set $clique $parent (local.get $node) (ref.null $clique))
        (struct.set $clique $next_sibling (local.get $node) (ref.null $clique))
        (local.set $n_orp (i32.load $mem0 (i32.add (local.get $counts_ptr) (i32.const 4))))
        (i32.store $mem0
          (i32.add (local.get $orphans_ptr) (i32.shl (local.get $n_orp) (i32.const 2)))
          (struct.get $clique $id (local.get $node)))
        (i32.store $mem0 (i32.add (local.get $counts_ptr) (i32.const 4))
          (i32.add (local.get $n_orp) (i32.const 1)))
        (global.set $stat_orphans (i64.add (global.get $stat_orphans) (i64.const 1)))
        (return)
      )
    )

    ;; Record all frontal variables of this affected clique
    (local.set $f_arr (struct.get $clique $frontal (local.get $node)))
    (local.set $i (i32.const 0))
    (block $fd
      (loop $fl
        (br_if $fd (i32.ge_s (local.get $i) (array.len (local.get $f_arr))))
        (local.set $n_aff (i32.load $mem0 (local.get $counts_ptr)))
        (i32.store $mem0
          (i32.add (local.get $aff_vars_ptr) (i32.shl (local.get $n_aff) (i32.const 2)))
          (array.get $i32_arr (local.get $f_arr) (local.get $i)))
        (i32.store $mem0 (local.get $counts_ptr) (i32.add (local.get $n_aff) (i32.const 1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $fl)
      )
    )

    ;; Traverse children
    (local.set $ch (struct.get $clique $first_child (local.get $node)))
    (block $cd
      (loop $cl
        (br_if $cd (ref.is_null (local.get $ch)))
        (local.set $next (struct.get $clique $next_sibling (ref.as_non_null (local.get $ch))))
        (call $detach_walk (local.get $ch) (local.get $aff_vars_ptr) (local.get $orphans_ptr) (local.get $counts_ptr))
        (local.set $ch (local.get $next))
        (br $cl)
      )
    )

    ;; Clear links on detached affected clique
    (struct.set $clique $parent (local.get $node) (ref.null $clique))
    (struct.set $clique $first_child (local.get $node) (ref.null $clique))
    (struct.set $clique $next_sibling (local.get $node) (ref.null $clique))
  )

  (func (export "gc_bt_detach_affected")
    (param $aff_vars_ptr i32) (param $orphans_ptr i32) (param $counts_ptr i32)
    (i32.store $mem0 (local.get $counts_ptr) (i32.const 0))
    (i32.store $mem0 (i32.add (local.get $counts_ptr) (i32.const 4)) (i32.const 0))
    (if (ref.is_null (global.get $root)) (then (return)))
    (if (i32.ne (struct.get $clique $affected (ref.as_non_null (global.get $root))) (i32.const 0))
      (then
        (call $detach_walk (global.get $root) (local.get $aff_vars_ptr) (local.get $orphans_ptr) (local.get $counts_ptr))
        (global.set $root (ref.null $clique))
      )
    )
  )

  (func (export "gc_bt_get_clique_sep") (param $cid i32) (param $out_ptr i32) (result i32)
    (local $tbl (ref $clique_arr))
    (local $c (ref $clique))
    (local $sep (ref $i32_arr))
    (local $i i32)
    (local $n i32)
    (local.set $tbl (ref.as_non_null (global.get $cliques)))
    (local.set $c (ref.as_non_null (array.get $clique_arr (local.get $tbl) (local.get $cid))))
    (local.set $sep (struct.get $clique $sep (local.get $c)))
    (local.set $n (array.len (local.get $sep)))
    (local.set $i (i32.const 0))
    (block $d
      (loop $l
        (br_if $d (i32.ge_s (local.get $i) (local.get $n)))
        (i32.store $mem0
          (i32.add (local.get $out_ptr) (i32.shl (local.get $i) (i32.const 2)))
          (array.get $i32_arr (local.get $sep) (local.get $i)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l)
      )
    )
    (local.get $n)
  )

  (func (export "gc_bt_create_clique")
    (param $parent_id i32)
    (param $f_ptr i32) (param $n_f i32)
    (param $s_ptr i32) (param $n_s i32)
    (param $r_ptr i32) (param $s_mat_ptr i32) (param $rhs_ptr i32)
    (param $f_dim i32) (param $s_dim i32)
    (result i32)
    (local $cid i32)
    (local $f_arr (ref $i32_arr))
    (local $s_arr (ref $i32_arr))
    (local $r_arr (ref $f64_arr))
    (local $sm_arr (ref $f64_arr))
    (local $rhs_arr (ref $f64_arr))
    (local $cdx_arr (ref $f64_arr))
    (local $node (ref $clique))
    (local $tbl (ref $clique_arr))
    (local $owners (ref $clique_arr))
    (local $par (ref $clique))
    (local $i i32)
    (local $vid i32)

    (local.set $cid (global.get $next_cid))
    (if (i32.ge_s (local.get $cid) (global.get $max_cliques))
      (then (return (i32.const -1))))
    (global.set $next_cid (i32.add (local.get $cid) (i32.const 1)))

    (local.set $f_arr (call $copy_i32_from_mem (local.get $f_ptr) (local.get $n_f)))
    (local.set $s_arr (call $copy_i32_from_mem (local.get $s_ptr) (local.get $n_s)))
    (local.set $r_arr (call $copy_f64_from_mem (local.get $r_ptr) (i32.mul (local.get $f_dim) (local.get $f_dim))))
    (local.set $sm_arr (call $copy_f64_from_mem (local.get $s_mat_ptr) (i32.mul (local.get $f_dim) (local.get $s_dim))))
    (local.set $rhs_arr (call $copy_f64_from_mem (local.get $rhs_ptr) (local.get $f_dim)))
    (local.set $cdx_arr (array.new_default $f64_arr (local.get $f_dim)))

    (local.set $node
      (struct.new $clique
        (local.get $cid)
        (ref.null $clique)
        (ref.null $clique)
        (ref.null $clique)
        (local.get $f_arr)
        (local.get $s_arr)
        (local.get $r_arr)
        (local.get $sm_arr)
        (local.get $rhs_arr)
        (local.get $cdx_arr)
        (local.get $f_dim)
        (local.get $s_dim)
        (i32.const 1) ;; newly created clique needs backsub on this step
        (ref.func $clique_solve_cond)))

    (local.set $tbl (ref.as_non_null (global.get $cliques)))
    (array.set $clique_arr (local.get $tbl) (local.get $cid) (local.get $node))

    (if (i32.lt_s (local.get $parent_id) (i32.const 0))
      (then
        (global.set $root (local.get $node))
      )
      (else
        (local.set $par (ref.as_non_null (array.get $clique_arr (local.get $tbl) (local.get $parent_id))))
        (struct.set $clique $parent (local.get $node) (local.get $par))
        (struct.set $clique $next_sibling (local.get $node) (struct.get $clique $first_child (local.get $par)))
        (struct.set $clique $first_child (local.get $par) (local.get $node))
      )
    )

    ;; Register frontal variables -> owning clique
    (local.set $owners (ref.as_non_null (global.get $var_owner)))
    (local.set $i (i32.const 0))
    (block $od
      (loop $ol
        (br_if $od (i32.ge_s (local.get $i) (local.get $n_f)))
        (local.set $vid (array.get $i32_arr (local.get $f_arr) (local.get $i)))
        (if (i32.lt_u (local.get $vid) (global.get $max_vars))
          (then (array.set $clique_arr (local.get $owners) (local.get $vid) (local.get $node))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $ol)
      )
    )

    (global.set $stat_created (i64.add (global.get $stat_created) (i64.const 1)))
    (local.get $cid)
  )

  (func (export "gc_bt_reattach_orphan") (param $orphan_cid i32) (param $parent_cid i32)
    (local $tbl (ref $clique_arr))
    (local $orp (ref $clique))
    (local $par (ref $clique))
    (local.set $tbl (ref.as_non_null (global.get $cliques)))
    (local.set $orp (ref.as_non_null (array.get $clique_arr (local.get $tbl) (local.get $orphan_cid))))
    (if (i32.lt_s (local.get $parent_cid) (i32.const 0))
      (then
        (struct.set $clique $parent (local.get $orp) (ref.null $clique))
        (struct.set $clique $next_sibling (local.get $orp) (ref.null $clique))
        (global.set $root (local.get $orp))
      )
      (else
        (local.set $par (ref.as_non_null (array.get $clique_arr (local.get $tbl) (local.get $parent_cid))))
        (struct.set $clique $parent (local.get $orp) (local.get $par))
        (struct.set $clique $next_sibling (local.get $orp) (struct.get $clique $first_child (local.get $par)))
        (struct.set $clique $first_child (local.get $par) (local.get $orp))
      )
    )
  )

  ;; Top-down partial back-substitution over GC Bayes Tree using call_ref + tail-call sibling walk
  (func $backsub_node
    (param $cur (ref null $clique))
    (param $delta_ptr i32) (param $var_off_ptr i32) (param $beta f64)
    (local $node (ref $clique))
    (local $was_aff i32)
    (local $diff f64)
    (local $cb (ref $backsub_fn))
    (if (ref.is_null (local.get $cur)) (then (return)))
    (local.set $node (ref.as_non_null (local.get $cur)))
    (local.set $was_aff (struct.get $clique $affected (local.get $node)))
    (struct.set $clique $affected (local.get $node) (i32.const 0))

    (local.set $cb (struct.get $clique $solve_cb (local.get $node)))
    (local.set $diff (call_ref $backsub_fn (local.get $node) (local.get $delta_ptr) (local.get $var_off_ptr) (local.get $cb)))
    (global.set $stat_backsub_solved (i64.add (global.get $stat_backsub_solved) (i64.const 1)))

    ;; Recurse into children ONLY if this clique was affected OR delta changed >= beta
    (if (i32.or (i32.ne (local.get $was_aff) (i32.const 0)) (f64.ge (local.get $diff) (local.get $beta)))
      (then
        (call $backsub_node (struct.get $clique $first_child (local.get $node))
          (local.get $delta_ptr) (local.get $var_off_ptr) (local.get $beta))
      )
      (else
        (if (i32.eqz (ref.is_null (struct.get $clique $first_child (local.get $node))))
          (then
            (global.set $stat_backsub_skipped (i64.add (global.get $stat_backsub_skipped) (i64.const 1)))
          )
        )
      )
    )

    ;; Tail-call to next sibling
    (return_call $backsub_node (struct.get $clique $next_sibling (local.get $node))
      (local.get $delta_ptr) (local.get $var_off_ptr) (local.get $beta))
  )

  (func (export "gc_bt_partial_backsub") (param $delta_ptr i32) (param $var_off_ptr i32) (param $beta f64)
    (call $backsub_node (global.get $root) (local.get $delta_ptr) (local.get $var_off_ptr) (local.get $beta))
  )

  ;; Tail-call recursive digest over the live GC Bayes Tree
  (func $digest_tree (param $cur (ref null $clique)) (param $h i64) (result i64)
    (local $node (ref $clique))
    (local $r_arr (ref $f64_arr))
    (local $f_dim i32)
    (local $i i32)
    (local $q i64)
    (if (ref.is_null (local.get $cur)) (then (return (local.get $h))))
    (local.set $node (ref.as_non_null (local.get $cur)))
    (local.set $f_dim (struct.get $clique $f_dim (local.get $node)))
    (local.set $r_arr (struct.get $clique $r_mat (local.get $node)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $f_dim))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (struct.get $clique $s_dim (local.get $node)))) (i64.const 1099511628211)))
    (local.set $i (i32.const 0))
    (block $rd
      (loop $rl
        (br_if $rd (i32.ge_s (local.get $i) (local.get $f_dim)))
        (local.set $q
          (i64.trunc_sat_f64_s
            (f64.mul
              (array.get $f64_arr (local.get $r_arr) (i32.add (i32.mul (local.get $i) (local.get $f_dim)) (local.get $i)))
              (f64.const 1000.0))))
        (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $q)) (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $rl)
      )
    )
    (local.set $h (call $digest_tree (struct.get $clique $first_child (local.get $node)) (local.get $h)))
    (return_call $digest_tree (struct.get $clique $next_sibling (local.get $node)) (local.get $h))
  )

  (func (export "gc_bt_digest") (result i64)
    (local $h i64)
    (local.set $h (i64.const -3750763034362895579))
    (local.set $h (i64.mul (i64.xor (local.get $h) (global.get $stat_created)) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (global.get $stat_orphans)) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (global.get $stat_backsub_solved)) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (global.get $stat_backsub_skipped)) (i64.const 1099511628211)))
    (return_call $digest_tree (global.get $root) (local.get $h))
  )
)
