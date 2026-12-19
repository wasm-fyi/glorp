(module
  ;; ===========================================================================
  ;; Barber-Dobkin-Huhdanpaa (1996) 3D QuickHull Convex Polytope Builder
  ;; Pure Wasm 3.0 implementation exercising:
  ;;   - WasmGC recursive struct/array half-edge polytope & conflict lists
  ;;   - Exact 64-bit integer orient3d geometric predicates (zero overflow)
  ;;   - Tail-call (`return_call`) QuickHull driver, horizon ridge walker,
  ;;     orphan conflict redistributor, and global convexity verifier
  ;;   - Branch hinting (`@metadata.code.branch_hint`) on hot geometric branches
  ;; ===========================================================================

  (rec
    (type $Point (struct
      (field $id i32)
      (field $x i32)
      (field $y i32)
      (field $z i32)
    ))
    (type $PointArr (array (mut (ref null $Point))))
    (type $I32Arr (array (mut i32)))
    (type $ConflictNode (struct
      (field $pt (ref $Point))
      (field $dist f64)
      (field $next (mut (ref null $ConflictNode)))
    ))
    (type $HalfEdge (struct
      (field $origin (ref $Point))
      (field $twin (mut (ref null $HalfEdge)))
      (field $next (mut (ref null $HalfEdge)))
      (field $face (mut (ref null $Face)))
    ))
    (type $Face (struct
      (field $id i32)
      (field $edge (mut (ref null $HalfEdge)))
      (field $v0 (ref $Point))
      (field $v1 (ref $Point))
      (field $v2 (ref $Point))
      (field $nx i64)
      (field $ny i64)
      (field $nz i64)
      (field $d i64)
      (field $inv_norm f64)
      (field $state (mut i32))          ;; 0 = ACTIVE, 1 = VISIBLE, 2 = DELETED
      (field $conflicts (mut (ref null $ConflictNode)))
      (field $farthest_pt (mut (ref null $Point)))
      (field $farthest_dist (mut f64))
      (field $next_face (mut (ref null $Face)))
    ))
    (type $EdgeArr (array (mut (ref null $HalfEdge))))
    (type $FaceArr (array (mut (ref null $Face))))
    (type $HullState (struct
      (field $faces_head (mut (ref null $Face)))
      (field $next_face_id (mut i32))
      (field $active_face_cnt (mut i32))
      (field $cx4 (mut i64))
      (field $cy4 (mut i64))
      (field $cz4 (mut i64))
      (field $vis_stack (ref $FaceArr))
      (field $horizon (ref $EdgeArr))
      (field $new_faces (ref $FaceArr))
      (field $iterations (mut i32))
      (field $total_reassigned (mut i64))
      (field $total_horizon_edges (mut i64))
    ))
  )

  ;; ===========================================================================
  ;; SplitMix64 mixing & deterministic PRNG helpers
  ;; ===========================================================================

  (func $mix64 (param $z i64) (result i64)
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $hash_fold (param $acc i64) (param $val i64) (result i64)
    (call $mix64 (i64.xor (local.get $acc) (i64.add (local.get $val) (i64.const 0x9e3779b97f4a7c15))))
  )

  ;; Deterministic signed integer in [-bound, +bound] from PRNG seed
  (func $rand_range (param $seed i64) (param $bound i32) (result i32)
    (local $r i32)
    (local $span i32)
    (local.set $span (i32.add (i32.shl (local.get $bound) (i32.const 1)) (i32.const 1)))
    (local.set $r (i32.wrap_i64 (call $mix64 (local.get $seed))))
    (i32.sub (i32.rem_u (local.get $r) (local.get $span)) (local.get $bound))
  )

  ;; ===========================================================================
  ;; Exact 64-bit integer geometric predicates
  ;; Coordinates are in [-1500, +1500] so orient3d fits well within signed i64.
  ;; ===========================================================================

  (func $dist_sq (param $a (ref $Point)) (param $b (ref $Point)) (result i64)
    (local $dx i64)
    (local $dy i64)
    (local $dz i64)
    (local.set $dx (i64.extend_i32_s (i32.sub (struct.get $Point $x (local.get $b)) (struct.get $Point $x (local.get $a)))))
    (local.set $dy (i64.extend_i32_s (i32.sub (struct.get $Point $y (local.get $b)) (struct.get $Point $y (local.get $a)))))
    (local.set $dz (i64.extend_i32_s (i32.sub (struct.get $Point $z (local.get $b)) (struct.get $Point $z (local.get $a)))))
    (i64.add
      (i64.add (i64.mul (local.get $dx) (local.get $dx)) (i64.mul (local.get $dy) (local.get $dy)))
      (i64.mul (local.get $dz) (local.get $dz)))
  )

  ;; Squared norm of (b - a) x (p - a)
  (func $line_cross_sq (param $a (ref $Point)) (param $b (ref $Point)) (param $p (ref $Point)) (result i64)
    (local $ux i64) (local $uy i64) (local $uz i64)
    (local $vx i64) (local $vy i64) (local $vz i64)
    (local $cx i64) (local $cy i64) (local $cz i64)
    (local.set $ux (i64.extend_i32_s (i32.sub (struct.get $Point $x (local.get $b)) (struct.get $Point $x (local.get $a)))))
    (local.set $uy (i64.extend_i32_s (i32.sub (struct.get $Point $y (local.get $b)) (struct.get $Point $y (local.get $a)))))
    (local.set $uz (i64.extend_i32_s (i32.sub (struct.get $Point $z (local.get $b)) (struct.get $Point $z (local.get $a)))))
    (local.set $vx (i64.extend_i32_s (i32.sub (struct.get $Point $x (local.get $p)) (struct.get $Point $x (local.get $a)))))
    (local.set $vy (i64.extend_i32_s (i32.sub (struct.get $Point $y (local.get $p)) (struct.get $Point $y (local.get $a)))))
    (local.set $vz (i64.extend_i32_s (i32.sub (struct.get $Point $z (local.get $p)) (struct.get $Point $z (local.get $a)))))
    (local.set $cx (i64.sub (i64.mul (local.get $uy) (local.get $vz)) (i64.mul (local.get $uz) (local.get $vy))))
    (local.set $cy (i64.sub (i64.mul (local.get $uz) (local.get $vx)) (i64.mul (local.get $ux) (local.get $vz))))
    (local.set $cz (i64.sub (i64.mul (local.get $ux) (local.get $vy)) (i64.mul (local.get $uy) (local.get $vx))))
    (i64.add
      (i64.add (i64.mul (local.get $cx) (local.get $cx)) (i64.mul (local.get $cy) (local.get $cy)))
      (i64.mul (local.get $cz) (local.get $cz)))
  )

  ;; Exact signed determinant ((b - a) x (c - a)) . (p - a)
  (func $orient_pts (param $a (ref $Point)) (param $b (ref $Point)) (param $c (ref $Point)) (param $p (ref $Point)) (result i64)
    (local $ux i64) (local $uy i64) (local $uz i64)
    (local $vx i64) (local $vy i64) (local $vz i64)
    (local $wx i64) (local $wy i64) (local $wz i64)
    (local $nx i64) (local $ny i64) (local $nz i64)
    (local.set $ux (i64.extend_i32_s (i32.sub (struct.get $Point $x (local.get $b)) (struct.get $Point $x (local.get $a)))))
    (local.set $uy (i64.extend_i32_s (i32.sub (struct.get $Point $y (local.get $b)) (struct.get $Point $y (local.get $a)))))
    (local.set $uz (i64.extend_i32_s (i32.sub (struct.get $Point $z (local.get $b)) (struct.get $Point $z (local.get $a)))))
    (local.set $vx (i64.extend_i32_s (i32.sub (struct.get $Point $x (local.get $c)) (struct.get $Point $x (local.get $a)))))
    (local.set $vy (i64.extend_i32_s (i32.sub (struct.get $Point $y (local.get $c)) (struct.get $Point $y (local.get $a)))))
    (local.set $vz (i64.extend_i32_s (i32.sub (struct.get $Point $z (local.get $c)) (struct.get $Point $z (local.get $a)))))
    (local.set $wx (i64.extend_i32_s (i32.sub (struct.get $Point $x (local.get $p)) (struct.get $Point $x (local.get $a)))))
    (local.set $wy (i64.extend_i32_s (i32.sub (struct.get $Point $y (local.get $p)) (struct.get $Point $y (local.get $a)))))
    (local.set $wz (i64.extend_i32_s (i32.sub (struct.get $Point $z (local.get $p)) (struct.get $Point $z (local.get $a)))))
    (local.set $nx (i64.sub (i64.mul (local.get $uy) (local.get $vz)) (i64.mul (local.get $uz) (local.get $vy))))
    (local.set $ny (i64.sub (i64.mul (local.get $uz) (local.get $vx)) (i64.mul (local.get $ux) (local.get $vz))))
    (local.set $nz (i64.sub (i64.mul (local.get $ux) (local.get $vy)) (i64.mul (local.get $uy) (local.get $vx))))
    (i64.add
      (i64.add (i64.mul (local.get $nx) (local.get $wx)) (i64.mul (local.get $ny) (local.get $wy)))
      (i64.mul (local.get $nz) (local.get $wz)))
  )

  ;; Exact signed plane evaluation: n . p - d (> 0 strictly outside/visible)
  (func $orient_face (param $f (ref $Face)) (param $p (ref $Point)) (result i64)
    (i64.sub
      (i64.add
        (i64.add
          (i64.mul (struct.get $Face $nx (local.get $f)) (i64.extend_i32_s (struct.get $Point $x (local.get $p))))
          (i64.mul (struct.get $Face $ny (local.get $f)) (i64.extend_i32_s (struct.get $Point $y (local.get $p)))))
        (i64.mul (struct.get $Face $nz (local.get $f)) (i64.extend_i32_s (struct.get $Point $z (local.get $p)))))
      (struct.get $Face $d (local.get $f)))
  )

  ;; ===========================================================================
  ;; GC Half-Edge Face Construction & Conflict Attachment
  ;; ===========================================================================

  (func $link_twins (param $a (ref $HalfEdge)) (param $b (ref $HalfEdge))
    (struct.set $HalfEdge $twin (local.get $a) (local.get $b))
    (struct.set $HalfEdge $twin (local.get $b) (local.get $a))
  )

  (func $make_face
    (param $hs (ref $HullState))
    (param $v0 (ref $Point))
    (param $v1 (ref $Point))
    (param $v2 (ref $Point))
    (result (ref $Face))
    (local $ux i64) (local $uy i64) (local $uz i64)
    (local $vx i64) (local $vy i64) (local $vz i64)
    (local $nx i64) (local $ny i64) (local $nz i64)
    (local $d i64)
    (local $norm_sq f64)
    (local $inv_norm f64)
    (local $fid i32)
    (local $e0 (ref $HalfEdge))
    (local $e1 (ref $HalfEdge))
    (local $e2 (ref $HalfEdge))
    (local $f (ref $Face))

    (local.set $ux (i64.extend_i32_s (i32.sub (struct.get $Point $x (local.get $v1)) (struct.get $Point $x (local.get $v0)))))
    (local.set $uy (i64.extend_i32_s (i32.sub (struct.get $Point $y (local.get $v1)) (struct.get $Point $y (local.get $v0)))))
    (local.set $uz (i64.extend_i32_s (i32.sub (struct.get $Point $z (local.get $v1)) (struct.get $Point $z (local.get $v0)))))
    (local.set $vx (i64.extend_i32_s (i32.sub (struct.get $Point $x (local.get $v2)) (struct.get $Point $x (local.get $v0)))))
    (local.set $vy (i64.extend_i32_s (i32.sub (struct.get $Point $y (local.get $v2)) (struct.get $Point $y (local.get $v0)))))
    (local.set $vz (i64.extend_i32_s (i32.sub (struct.get $Point $z (local.get $v2)) (struct.get $Point $z (local.get $v0)))))

    (local.set $nx (i64.sub (i64.mul (local.get $uy) (local.get $vz)) (i64.mul (local.get $uz) (local.get $vy))))
    (local.set $ny (i64.sub (i64.mul (local.get $uz) (local.get $vx)) (i64.mul (local.get $ux) (local.get $vz))))
    (local.set $nz (i64.sub (i64.mul (local.get $ux) (local.get $vy)) (i64.mul (local.get $uy) (local.get $vx))))

    (local.set $d
      (i64.add
        (i64.add
          (i64.mul (local.get $nx) (i64.extend_i32_s (struct.get $Point $x (local.get $v0))))
          (i64.mul (local.get $ny) (i64.extend_i32_s (struct.get $Point $y (local.get $v0)))))
        (i64.mul (local.get $nz) (i64.extend_i32_s (struct.get $Point $z (local.get $v0))))))

    (local.set $norm_sq
      (f64.add
        (f64.add
          (f64.mul (f64.convert_i64_s (local.get $nx)) (f64.convert_i64_s (local.get $nx)))
          (f64.mul (f64.convert_i64_s (local.get $ny)) (f64.convert_i64_s (local.get $ny))))
        (f64.mul (f64.convert_i64_s (local.get $nz)) (f64.convert_i64_s (local.get $nz)))))

    (local.set $inv_norm
      (if (result f64) (f64.gt (local.get $norm_sq) (f64.const 0.0))
        (then (f64.div (f64.const 1.0) (f64.sqrt (local.get $norm_sq))))
        (else (f64.const 1.0))
      )
    )

    (local.set $fid (struct.get $HullState $next_face_id (local.get $hs)))
    (struct.set $HullState $next_face_id (local.get $hs) (i32.add (local.get $fid) (i32.const 1)))

    (local.set $e0 (struct.new $HalfEdge (local.get $v0) (ref.null $HalfEdge) (ref.null $HalfEdge) (ref.null $Face)))
    (local.set $e1 (struct.new $HalfEdge (local.get $v1) (ref.null $HalfEdge) (ref.null $HalfEdge) (ref.null $Face)))
    (local.set $e2 (struct.new $HalfEdge (local.get $v2) (ref.null $HalfEdge) (ref.null $HalfEdge) (ref.null $Face)))

    (struct.set $HalfEdge $next (local.get $e0) (local.get $e1))
    (struct.set $HalfEdge $next (local.get $e1) (local.get $e2))
    (struct.set $HalfEdge $next (local.get $e2) (local.get $e0))

    (local.set $f
      (struct.new $Face
        (local.get $fid)
        (local.get $e0)
        (local.get $v0)
        (local.get $v1)
        (local.get $v2)
        (local.get $nx)
        (local.get $ny)
        (local.get $nz)
        (local.get $d)
        (local.get $inv_norm)
        (i32.const 0)
        (ref.null $ConflictNode)
        (ref.null $Point)
        (f64.const 0.0)
        (struct.get $HullState $faces_head (local.get $hs))
      )
    )

    (struct.set $HalfEdge $face (local.get $e0) (local.get $f))
    (struct.set $HalfEdge $face (local.get $e1) (local.get $f))
    (struct.set $HalfEdge $face (local.get $e2) (local.get $f))

    (struct.set $HullState $faces_head (local.get $hs) (local.get $f))
    (struct.set $HullState $active_face_cnt (local.get $hs)
      (i32.add (struct.get $HullState $active_face_cnt (local.get $hs)) (i32.const 1)))

    (local.get $f)
  )

  ;; Attach an outside point to a face's GC conflict list and update farthest point tracker
  (func $add_conflict (param $f (ref $Face)) (param $pt (ref $Point)) (param $dist f64)
    (local $node (ref $ConflictNode))
    (local.set $node
      (struct.new $ConflictNode
        (local.get $pt)
        (local.get $dist)
        (struct.get $Face $conflicts (local.get $f))
      )
    )
    (struct.set $Face $conflicts (local.get $f) (local.get $node))
    (if (f64.gt (local.get $dist) (struct.get $Face $farthest_dist (local.get $f)))
      (then
        (struct.set $Face $farthest_dist (local.get $f) (local.get $dist))
        (struct.set $Face $farthest_pt (local.get $f) (local.get $pt))
      )
    )
  )

  ;; ===========================================================================
  ;; Tail-Recursive Horizon Ridge Walker
  ;; Walks CCW around the visible cavity boundary via half-edge twin pivots.
  ;; ===========================================================================

  (func $walk_horizon_rec
    (param $hs (ref $HullState))
    (param $start_edge (ref $HalfEdge))
    (param $cur_edge (ref $HalfEdge))
    (param $hlen i32)
    (result i32)
    (local $next_e (ref $HalfEdge))
    (local $twin_e (ref $HalfEdge))
    (local $nbr_face (ref $Face))
    (local $horizon (ref $EdgeArr))
    (local $guard i32)

    (local.set $horizon (struct.get $HullState $horizon (local.get $hs)))
    (array.set $EdgeArr (local.get $horizon) (local.get $hlen) (local.get $cur_edge))
    (local.set $hlen (i32.add (local.get $hlen) (i32.const 1)))

    ;; Advance around destination vertex v = cur_edge.next.origin:
    ;; Start at cur_edge.next (inside visible face) and pivot across visible twins
    ;; until we hit a half-edge whose twin face is NOT visible (state == 0).
    (local.set $next_e (ref.as_non_null (struct.get $HalfEdge $next (local.get $cur_edge))))
    (block $found
      (loop $pivot
        (local.set $twin_e (ref.as_non_null (struct.get $HalfEdge $twin (local.get $next_e))))
        (local.set $nbr_face (ref.as_non_null (struct.get $HalfEdge $face (local.get $twin_e))))
        (i32.ne (struct.get $Face $state (local.get $nbr_face)) (i32.const 1))
        (@metadata.code.branch_hint "\00")
        (br_if $found)

        (local.set $next_e (ref.as_non_null (struct.get $HalfEdge $next (local.get $twin_e))))
        (local.set $guard (i32.add (local.get $guard) (i32.const 1)))
        (i32.lt_u (local.get $guard) (i32.const 1024))
        (@metadata.code.branch_hint "\01")
        (br_if $pivot)
        (return (i32.const -1))
      )
    )

    ;; Closed the horizon cycle?
    (ref.eq (local.get $next_e) (local.get $start_edge))
    (@metadata.code.branch_hint "\00")
    (if
      (then (return (local.get $hlen)))
    )

    ;; Safety bound on horizon array capacity
    (i32.ge_u (local.get $hlen) (i32.const 1024))
    (@metadata.code.branch_hint "\00")
    (if
      (then (return (i32.const -1)))
    )

    (return_call $walk_horizon_rec
      (local.get $hs)
      (local.get $start_edge)
      (local.get $next_e)
      (local.get $hlen)
    )
  )

  ;; ===========================================================================
  ;; Tail-Recursive Orphan Conflict List Reassignment
  ;; ===========================================================================

  (func $redistribute_conflicts_rec
    (param $hs (ref $HullState))
    (param $node (ref null $ConflictNode))
    (param $eye_id i32)
    (param $n_new i32)
    (local $cn (ref $ConflictNode))
    (local $pt (ref $Point))
    (local $next (ref null $ConflictNode))
    (local $new_faces (ref $FaceArr))
    (local $i i32)
    (local $nf (ref $Face))
    (local $o i64)
    (local $dist f64)
    (local $best_f (ref null $Face))
    (local $best_dist f64)

    (ref.is_null (local.get $node))
    (@metadata.code.branch_hint "\00")
    (if (then (return)))

    (local.set $cn (ref.as_non_null (local.get $node)))
    (local.set $pt (struct.get $ConflictNode $pt (local.get $cn)))
    (local.set $next (struct.get $ConflictNode $next (local.get $cn)))

    (if (i32.ne (struct.get $Point $id (local.get $pt)) (local.get $eye_id))
      (then
        (local.set $new_faces (struct.get $HullState $new_faces (local.get $hs)))
        (local.set $best_f (ref.null $Face))
        (local.set $best_dist (f64.const 0.0))
        (local.set $i (i32.const 0))
        (block $scan_done
          (loop $scan_new
            (i32.ge_u (local.get $i) (local.get $n_new))
            (@metadata.code.branch_hint "\00")
            (br_if $scan_done)

            (local.set $nf (ref.as_non_null (array.get $FaceArr (local.get $new_faces) (local.get $i))))
            (local.set $o (call $orient_face (local.get $nf) (local.get $pt)))
            (i64.gt_s (local.get $o) (i64.const 0))
            (@metadata.code.branch_hint "\00")
            (if
              (then
                (local.set $dist (f64.mul (f64.convert_i64_s (local.get $o)) (struct.get $Face $inv_norm (local.get $nf))))
                (if (f64.gt (local.get $dist) (local.get $best_dist))
                  (then
                    (local.set $best_dist (local.get $dist))
                    (local.set $best_f (local.get $nf))
                  )
                )
              )
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $scan_new)
          )
        )

        (if (i32.eqz (ref.is_null (local.get $best_f)))
          (then
            (call $add_conflict (ref.as_non_null (local.get $best_f)) (local.get $pt) (local.get $best_dist))
            (struct.set $HullState $total_reassigned (local.get $hs)
              (i64.add (struct.get $HullState $total_reassigned (local.get $hs)) (i64.const 1)))
          )
        )
      )
    )

    (return_call $redistribute_conflicts_rec
      (local.get $hs)
      (local.get $next)
      (local.get $eye_id)
      (local.get $n_new)
    )
  )

  ;; ===========================================================================
  ;; Tail-Recursive QuickHull Main Iteration Loop
  ;; ===========================================================================

  (func $quickhull_loop (param $hs (ref $HullState)) (result i32)
    (local $cur_f (ref null $Face))
    (local $f (ref $Face))
    (local $best_f (ref null $Face))
    (local $best_dist f64)
    (local $seed (ref $Face))
    (local $eye (ref $Point))
    (local $eye_id i32)

    ;; Visible cavity DFS locals
    (local $vis_stack (ref $FaceArr))
    (local $vis_cnt i32)
    (local $sp i32)
    (local $vf (ref $Face))
    (local $e (ref $HalfEdge))
    (local $k i32)
    (local $nbr (ref $Face))

    ;; Horizon & cone locals
    (local $start_he (ref null $HalfEdge))
    (local $hlen i32)
    (local $horizon (ref $EdgeArr))
    (local $new_faces (ref $FaceArr))
    (local $i i32)
    (local $he (ref $HalfEdge))
    (local $he_next (ref $HalfEdge))
    (local $twin_out (ref $HalfEdge))
    (local $nf (ref $Face))
    (local $nf_next (ref $Face))
    (local $e_right (ref $HalfEdge))
    (local $e_left (ref $HalfEdge))
    (local $next_i i32)
    (local $orphans (ref null $ConflictNode))

    ;; 1. Select active face with maximum farthest-outside-point distance
    (local.set $cur_f (struct.get $HullState $faces_head (local.get $hs)))
    (local.set $best_f (ref.null $Face))
    (local.set $best_dist (f64.const 0.0))

    (block $find_done
      (loop $find_face
        (ref.is_null (local.get $cur_f))
        (@metadata.code.branch_hint "\00")
        (br_if $find_done)
        (local.set $f (ref.as_non_null (local.get $cur_f)))
        (i32.eqz (struct.get $Face $state (local.get $f)))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (if (i32.eqz (ref.is_null (struct.get $Face $farthest_pt (local.get $f))))
              (then
                (if (f64.gt (struct.get $Face $farthest_dist (local.get $f)) (local.get $best_dist))
                  (then
                    (local.set $best_dist (struct.get $Face $farthest_dist (local.get $f)))
                    (local.set $best_f (local.get $f))
                  )
                )
              )
            )
          )
        )
        (local.set $cur_f (struct.get $Face $next_face (local.get $f)))
        (br $find_face)
      )
    )

    ;; Termination: no active face has any outside conflict points!
    (ref.is_null (local.get $best_f))
    (@metadata.code.branch_hint "\00")
    (if (then (return (i32.const 0))))

    (local.set $seed (ref.as_non_null (local.get $best_f)))
    (local.set $eye (ref.as_non_null (struct.get $Face $farthest_pt (local.get $seed))))
    (local.set $eye_id (struct.get $Point $id (local.get $eye)))

    ;; 2. Visible cavity BFS/DFS expansion across half-edge twins
    (local.set $vis_stack (struct.get $HullState $vis_stack (local.get $hs)))
    (struct.set $Face $state (local.get $seed) (i32.const 1))
    (array.set $FaceArr (local.get $vis_stack) (i32.const 0) (local.get $seed))
    (local.set $vis_cnt (i32.const 1))
    (local.set $sp (i32.const 0))

    (block $dfs_done
      (loop $dfs_loop
        (i32.ge_u (local.get $sp) (local.get $vis_cnt))
        (@metadata.code.branch_hint "\00")
        (br_if $dfs_done)

        (local.set $vf (ref.as_non_null (array.get $FaceArr (local.get $vis_stack) (local.get $sp))))
        (local.set $sp (i32.add (local.get $sp) (i32.const 1)))

        (local.set $e (ref.as_non_null (struct.get $Face $edge (local.get $vf))))
        (local.set $k (i32.const 0))
        (loop $edge_loop
          (local.set $nbr
            (ref.as_non_null
              (struct.get $HalfEdge $face
                (ref.as_non_null (struct.get $HalfEdge $twin (local.get $e))))))
          (i32.eqz (struct.get $Face $state (local.get $nbr)))
          (@metadata.code.branch_hint "\01")
          (if
            (then
              (i64.gt_s (call $orient_face (local.get $nbr) (local.get $eye)) (i64.const 0))
              (@metadata.code.branch_hint "\00")
              (if
                (then
                  (struct.set $Face $state (local.get $nbr) (i32.const 1))
                  (array.set $FaceArr (local.get $vis_stack) (local.get $vis_cnt) (local.get $nbr))
                  (local.set $vis_cnt (i32.add (local.get $vis_cnt) (i32.const 1)))
                )
              )
            )
          )
          (local.set $e (ref.as_non_null (struct.get $HalfEdge $next (local.get $e))))
          (local.set $k (i32.add (local.get $k) (i32.const 1)))
          (br_if $edge_loop (i32.lt_u (local.get $k) (i32.const 3)))
        )
        (br $dfs_loop)
      )
    )

    ;; 3. Locate first boundary (horizon) half-edge: visible face -> invisible twin face
    (local.set $start_he (ref.null $HalfEdge))
    (local.set $i (i32.const 0))
    (block $found_start
      (loop $find_start
        (br_if $found_start (i32.ge_u (local.get $i) (local.get $vis_cnt)))
        (local.set $vf (ref.as_non_null (array.get $FaceArr (local.get $vis_stack) (local.get $i))))
        (local.set $e (ref.as_non_null (struct.get $Face $edge (local.get $vf))))
        (local.set $k (i32.const 0))
        (loop $e3
          (local.set $nbr
            (ref.as_non_null
              (struct.get $HalfEdge $face
                (ref.as_non_null (struct.get $HalfEdge $twin (local.get $e))))))
          (if (i32.eqz (struct.get $Face $state (local.get $nbr)))
            (then
              (local.set $start_he (local.get $e))
              (br $found_start)
            )
          )
          (local.set $e (ref.as_non_null (struct.get $HalfEdge $next (local.get $e))))
          (local.set $k (i32.add (local.get $k) (i32.const 1)))
          (br_if $e3 (i32.lt_u (local.get $k) (i32.const 3)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $find_start)
      )
    )

    (ref.is_null (local.get $start_he))
    (@metadata.code.branch_hint "\00")
    (if (then (return (i32.const 1))))

    ;; 4. Walk closed CCW horizon ridge cycle using tail-call walker
    (local.set $hlen
      (call $walk_horizon_rec
        (local.get $hs)
        (ref.as_non_null (local.get $start_he))
        (ref.as_non_null (local.get $start_he))
        (i32.const 0)
      )
    )
    (i32.lt_s (local.get $hlen) (i32.const 3))
    (@metadata.code.branch_hint "\00")
    (if (then (return (i32.const 2))))

    (struct.set $HullState $total_horizon_edges (local.get $hs)
      (i64.add (struct.get $HullState $total_horizon_edges (local.get $hs)) (i64.extend_i32_u (local.get $hlen))))

    ;; 5. Construct cone of new faces attached to horizon ridges
    (local.set $horizon (struct.get $HullState $horizon (local.get $hs)))
    (local.set $new_faces (struct.get $HullState $new_faces (local.get $hs)))
    (local.set $i (i32.const 0))
    (loop $cone_build
      (local.set $he (ref.as_non_null (array.get $EdgeArr (local.get $horizon) (local.get $i))))
      (local.set $he_next (ref.as_non_null (struct.get $HalfEdge $next (local.get $he))))
      (local.set $twin_out (ref.as_non_null (struct.get $HalfEdge $twin (local.get $he))))

      (local.set $nf
        (call $make_face
          (local.get $hs)
          (struct.get $HalfEdge $origin (local.get $he))
          (struct.get $HalfEdge $origin (local.get $he_next))
          (local.get $eye)
        )
      )
      ;; Stitch cone base edge (u -> v) to outside horizon twin (v -> u)
      (call $link_twins (ref.as_non_null (struct.get $Face $edge (local.get $nf))) (local.get $twin_out))
      (array.set $FaceArr (local.get $new_faces) (local.get $i) (local.get $nf))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $cone_build (i32.lt_u (local.get $i) (local.get $hlen)))
    )

    ;; Stitch lateral edges between consecutive cone faces:
    ;; cone[i].e1 (v_i -> eye) <-> cone[(i+1)%hlen].e2 (eye -> u_{i+1} == v_i)
    (local.set $i (i32.const 0))
    (loop $cone_stitch
      (local.set $next_i (i32.add (local.get $i) (i32.const 1)))
      (if (i32.eq (local.get $next_i) (local.get $hlen))
        (then (local.set $next_i (i32.const 0)))
      )
      (local.set $nf (ref.as_non_null (array.get $FaceArr (local.get $new_faces) (local.get $i))))
      (local.set $nf_next (ref.as_non_null (array.get $FaceArr (local.get $new_faces) (local.get $next_i))))

      (local.set $e_right
        (ref.as_non_null (struct.get $HalfEdge $next (ref.as_non_null (struct.get $Face $edge (local.get $nf))))))
      (local.set $e_left
        (ref.as_non_null (struct.get $HalfEdge $next
          (ref.as_non_null (struct.get $HalfEdge $next (ref.as_non_null (struct.get $Face $edge (local.get $nf_next))))))))
      (call $link_twins (local.get $e_right) (local.get $e_left))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $cone_stitch (i32.lt_u (local.get $i) (local.get $hlen)))
    )

    ;; 6. Retire visible cavity faces and redistribute orphan outside conflict lists
    (local.set $i (i32.const 0))
    (loop $retire_loop
      (local.set $vf (ref.as_non_null (array.get $FaceArr (local.get $vis_stack) (local.get $i))))
      (struct.set $Face $state (local.get $vf) (i32.const 2))
      (struct.set $HullState $active_face_cnt (local.get $hs)
        (i32.sub (struct.get $HullState $active_face_cnt (local.get $hs)) (i32.const 1)))

      (local.set $orphans (struct.get $Face $conflicts (local.get $vf)))
      (struct.set $Face $conflicts (local.get $vf) (ref.null $ConflictNode))
      (struct.set $Face $farthest_pt (local.get $vf) (ref.null $Point))
      (struct.set $Face $farthest_dist (local.get $vf) (f64.const 0.0))

      (call $redistribute_conflicts_rec (local.get $hs) (local.get $orphans) (local.get $eye_id) (local.get $hlen))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $retire_loop (i32.lt_u (local.get $i) (local.get $vis_cnt)))
    )

    (struct.set $HullState $iterations (local.get $hs)
      (i32.add (struct.get $HullState $iterations (local.get $hs)) (i32.const 1)))

    ;; Tail-call next QuickHull expansion step
    (return_call $quickhull_loop (local.get $hs))
  )

  ;; ===========================================================================
  ;; Tail-Recursive Global Convexity Verifier
  ;; Verifies that orient_face(F, p) <= 0 for EVERY active face F and point p.
  ;; ===========================================================================

  (func $verify_points_rec
    (param $face (ref null $Face))
    (param $pts (ref $PointArr))
    (param $n_pts i32)
    (result i32)
    (local $f (ref $Face))
    (local $i i32)
    (local $p (ref $Point))

    (ref.is_null (local.get $face))
    (@metadata.code.branch_hint "\00")
    (if (then (return (i32.const 0))))

    (local.set $f (ref.as_non_null (local.get $face)))
    (if (i32.eqz (struct.get $Face $state (local.get $f)))
      (then
        (local.set $i (i32.const 0))
        (loop $pt_loop
          (local.set $p (ref.as_non_null (array.get $PointArr (local.get $pts) (local.get $i))))
          (i64.gt_s (call $orient_face (local.get $f) (local.get $p)) (i64.const 0))
          (@metadata.code.branch_hint "\00")
          (if (then (return (i32.const 1))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br_if $pt_loop (i32.lt_u (local.get $i) (local.get $n_pts)))
        )
      )
    )

    (return_call $verify_points_rec
      (struct.get $Face $next_face (local.get $f))
      (local.get $pts)
      (local.get $n_pts)
    )
  )

  ;; ===========================================================================
  ;; Build Initial Simplex, Run QuickHull, Verify Euler + Half-Edge + Convexity
  ;; ===========================================================================

  (func $run_quickhull_cloud (param $pts (ref $PointArr)) (param $n_pts i32) (result i64)
    (local $i i32)
    (local $p (ref $Point))
    (local $min_x (ref $Point)) (local $max_x (ref $Point))
    (local $min_y (ref $Point)) (local $max_y (ref $Point))
    (local $min_z (ref $Point)) (local $max_z (ref $Point))
    (local $dx_sq i64) (local $dy_sq i64) (local $dz_sq i64)
    (local $p0 (ref $Point)) (local $p1 (ref $Point)) (local $p2 (ref $Point)) (local $p3 (ref $Point))
    (local $tmp (ref $Point))
    (local $best_metric i64) (local $m i64)
    (local $o i64)
    (local $hs (ref $HullState))
    (local $f0 (ref $Face)) (local $f1 (ref $Face)) (local $f2 (ref $Face)) (local $f3 (ref $Face))
    (local $e00 (ref $HalfEdge)) (local $e01 (ref $HalfEdge)) (local $e02 (ref $HalfEdge))
    (local $e10 (ref $HalfEdge)) (local $e11 (ref $HalfEdge)) (local $e12 (ref $HalfEdge))
    (local $e20 (ref $HalfEdge)) (local $e21 (ref $HalfEdge)) (local $e22 (ref $HalfEdge))
    (local $e30 (ref $HalfEdge)) (local $e31 (ref $HalfEdge)) (local $e32 (ref $HalfEdge))
    (local $id0 i32) (local $id1 i32) (local $id2 i32) (local $id3 i32) (local $pid i32)
    (local $best_f (ref null $Face)) (local $best_d f64) (local $d f64)
    (local $rc i32)

    ;; Verification & digest locals
    (local $v_seen (ref $I32Arr))
    (local $v_cnt i32) (local $f_cnt i32)
    (local $cur_f (ref null $Face)) (local $f (ref $Face))
    (local $e (ref $HalfEdge)) (local $en (ref $HalfEdge)) (local $et (ref $HalfEdge))
    (local $k i32)
    (local $vol6 i64)
    (local $v0x i64) (local $v0y i64) (local $v0z i64)
    (local $v1x i64) (local $v1y i64) (local $v1z i64)
    (local $v2x i64) (local $v2y i64) (local $v2z i64)
    (local $c12x i64) (local $c12y i64) (local $c12z i64)
    (local $cx4 i64) (local $cy4 i64) (local $cz4 i64)
    (local $geom_hash i64)
    (local $h i64)

    ;; 1. Find 6 axis extreme points
    (local.set $p (ref.as_non_null (array.get $PointArr (local.get $pts) (i32.const 0))))
    (local.set $min_x (local.get $p)) (local.set $max_x (local.get $p))
    (local.set $min_y (local.get $p)) (local.set $max_y (local.get $p))
    (local.set $min_z (local.get $p)) (local.set $max_z (local.get $p))

    (local.set $i (i32.const 1))
    (loop $ext_loop
      (local.set $p (ref.as_non_null (array.get $PointArr (local.get $pts) (local.get $i))))
      (if (i32.lt_s (struct.get $Point $x (local.get $p)) (struct.get $Point $x (local.get $min_x)))
        (then (local.set $min_x (local.get $p))))
      (if (i32.gt_s (struct.get $Point $x (local.get $p)) (struct.get $Point $x (local.get $max_x)))
        (then (local.set $max_x (local.get $p))))
      (if (i32.lt_s (struct.get $Point $y (local.get $p)) (struct.get $Point $y (local.get $min_y)))
        (then (local.set $min_y (local.get $p))))
      (if (i32.gt_s (struct.get $Point $y (local.get $p)) (struct.get $Point $y (local.get $max_y)))
        (then (local.set $max_y (local.get $p))))
      (if (i32.lt_s (struct.get $Point $z (local.get $p)) (struct.get $Point $z (local.get $min_z)))
        (then (local.set $min_z (local.get $p))))
      (if (i32.gt_s (struct.get $Point $z (local.get $p)) (struct.get $Point $z (local.get $max_z)))
        (then (local.set $max_z (local.get $p))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $ext_loop (i32.lt_u (local.get $i) (local.get $n_pts)))
    )

    ;; Pick farthest extreme pair (p0, p1)
    (local.set $dx_sq (call $dist_sq (local.get $min_x) (local.get $max_x)))
    (local.set $dy_sq (call $dist_sq (local.get $min_y) (local.get $max_y)))
    (local.set $dz_sq (call $dist_sq (local.get $min_z) (local.get $max_z)))
    (local.set $p0 (local.get $min_x))
    (local.set $p1 (local.get $max_x))
    (local.set $best_metric (local.get $dx_sq))
    (if (i64.gt_s (local.get $dy_sq) (local.get $best_metric))
      (then
        (local.set $best_metric (local.get $dy_sq))
        (local.set $p0 (local.get $min_y))
        (local.set $p1 (local.get $max_y))
      )
    )
    (if (i64.gt_s (local.get $dz_sq) (local.get $best_metric))
      (then
        (local.set $p0 (local.get $min_z))
        (local.set $p1 (local.get $max_z))
      )
    )

    ;; Pick p2 maximizing distance to line (p0, p1)
    (local.set $best_metric (i64.const -1))
    (local.set $p2 (local.get $p0))
    (local.set $i (i32.const 0))
    (loop $p2_loop
      (local.set $p (ref.as_non_null (array.get $PointArr (local.get $pts) (local.get $i))))
      (local.set $m (call $line_cross_sq (local.get $p0) (local.get $p1) (local.get $p)))
      (if (i64.gt_s (local.get $m) (local.get $best_metric))
        (then
          (local.set $best_metric (local.get $m))
          (local.set $p2 (local.get $p))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $p2_loop (i32.lt_u (local.get $i) (local.get $n_pts)))
    )
    (if (i64.le_s (local.get $best_metric) (i64.const 0))
      (then (return (i64.const 0xDEAD0001))))

    ;; Pick p3 maximizing |orient_pts(p0, p1, p2, p)|
    (local.set $best_metric (i64.const -1))
    (local.set $p3 (local.get $p0))
    (local.set $i (i32.const 0))
    (loop $p3_loop
      (local.set $p (ref.as_non_null (array.get $PointArr (local.get $pts) (local.get $i))))
      (local.set $o (call $orient_pts (local.get $p0) (local.get $p1) (local.get $p2) (local.get $p)))
      (local.set $m (if (result i64) (i64.lt_s (local.get $o) (i64.const 0))
        (then (i64.sub (i64.const 0) (local.get $o)))
        (else (local.get $o))))
      (if (i64.gt_s (local.get $m) (local.get $best_metric))
        (then
          (local.set $best_metric (local.get $m))
          (local.set $p3 (local.get $p))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $p3_loop (i32.lt_u (local.get $i) (local.get $n_pts)))
    )
    (if (i64.le_s (local.get $best_metric) (i64.const 0))
      (then (return (i64.const 0xDEAD0002))))

    ;; Ensure orient_pts(p0, p1, p2, p3) < 0 so all 4 tetrahedron faces point strictly outward
    (if (i64.gt_s (call $orient_pts (local.get $p0) (local.get $p1) (local.get $p2) (local.get $p3)) (i64.const 0))
      (then
        (local.set $tmp (local.get $p1))
        (local.set $p1 (local.get $p2))
        (local.set $p2 (local.get $tmp))
      )
    )

    ;; 2. Allocate fresh GC HullState & 4-face initial tetrahedron
    (local.set $cx4
      (i64.add
        (i64.add (i64.extend_i32_s (struct.get $Point $x (local.get $p0))) (i64.extend_i32_s (struct.get $Point $x (local.get $p1))))
        (i64.add (i64.extend_i32_s (struct.get $Point $x (local.get $p2))) (i64.extend_i32_s (struct.get $Point $x (local.get $p3))))))
    (local.set $cy4
      (i64.add
        (i64.add (i64.extend_i32_s (struct.get $Point $y (local.get $p0))) (i64.extend_i32_s (struct.get $Point $y (local.get $p1))))
        (i64.add (i64.extend_i32_s (struct.get $Point $y (local.get $p2))) (i64.extend_i32_s (struct.get $Point $y (local.get $p3))))))
    (local.set $cz4
      (i64.add
        (i64.add (i64.extend_i32_s (struct.get $Point $z (local.get $p0))) (i64.extend_i32_s (struct.get $Point $z (local.get $p1))))
        (i64.add (i64.extend_i32_s (struct.get $Point $z (local.get $p2))) (i64.extend_i32_s (struct.get $Point $z (local.get $p3))))))

    (local.set $hs
      (struct.new $HullState
        (ref.null $Face)
        (i32.const 0)
        (i32.const 0)
        (local.get $cx4)
        (local.get $cy4)
        (local.get $cz4)
        (array.new_default $FaceArr (i32.const 2048))
        (array.new_default $EdgeArr (i32.const 1024))
        (array.new_default $FaceArr (i32.const 1024))
        (i32.const 0)
        (i64.const 0)
        (i64.const 0)
      )
    )

    (local.set $f0 (call $make_face (local.get $hs) (local.get $p0) (local.get $p1) (local.get $p2)))
    (local.set $f1 (call $make_face (local.get $hs) (local.get $p0) (local.get $p3) (local.get $p1)))
    (local.set $f2 (call $make_face (local.get $hs) (local.get $p1) (local.get $p3) (local.get $p2)))
    (local.set $f3 (call $make_face (local.get $hs) (local.get $p2) (local.get $p3) (local.get $p0)))

    (local.set $e00 (ref.as_non_null (struct.get $Face $edge (local.get $f0))))
    (local.set $e01 (ref.as_non_null (struct.get $HalfEdge $next (local.get $e00))))
    (local.set $e02 (ref.as_non_null (struct.get $HalfEdge $next (local.get $e01))))

    (local.set $e10 (ref.as_non_null (struct.get $Face $edge (local.get $f1))))
    (local.set $e11 (ref.as_non_null (struct.get $HalfEdge $next (local.get $e10))))
    (local.set $e12 (ref.as_non_null (struct.get $HalfEdge $next (local.get $e11))))

    (local.set $e20 (ref.as_non_null (struct.get $Face $edge (local.get $f2))))
    (local.set $e21 (ref.as_non_null (struct.get $HalfEdge $next (local.get $e20))))
    (local.set $e22 (ref.as_non_null (struct.get $HalfEdge $next (local.get $e21))))

    (local.set $e30 (ref.as_non_null (struct.get $Face $edge (local.get $f3))))
    (local.set $e31 (ref.as_non_null (struct.get $HalfEdge $next (local.get $e30))))
    (local.set $e32 (ref.as_non_null (struct.get $HalfEdge $next (local.get $e31))))

    (call $link_twins (local.get $e00) (local.get $e12))
    (call $link_twins (local.get $e01) (local.get $e22))
    (call $link_twins (local.get $e02) (local.get $e32))
    (call $link_twins (local.get $e10) (local.get $e31))
    (call $link_twins (local.get $e11) (local.get $e20))
    (call $link_twins (local.get $e21) (local.get $e30))

    ;; 3. Partition all remaining points into the 4 initial face conflict lists
    (local.set $id0 (struct.get $Point $id (local.get $p0)))
    (local.set $id1 (struct.get $Point $id (local.get $p1)))
    (local.set $id2 (struct.get $Point $id (local.get $p2)))
    (local.set $id3 (struct.get $Point $id (local.get $p3)))

    (local.set $i (i32.const 0))
    (loop $init_part
      (local.set $p (ref.as_non_null (array.get $PointArr (local.get $pts) (local.get $i))))
      (local.set $pid (struct.get $Point $id (local.get $p)))
      (if
        (i32.and
          (i32.and (i32.ne (local.get $pid) (local.get $id0)) (i32.ne (local.get $pid) (local.get $id1)))
          (i32.and (i32.ne (local.get $pid) (local.get $id2)) (i32.ne (local.get $pid) (local.get $id3))))
        (then
          (local.set $best_f (ref.null $Face))
          (local.set $best_d (f64.const 0.0))

          (local.set $o (call $orient_face (local.get $f0) (local.get $p)))
          (if (i64.gt_s (local.get $o) (i64.const 0))
            (then
              (local.set $d (f64.mul (f64.convert_i64_s (local.get $o)) (struct.get $Face $inv_norm (local.get $f0))))
              (if (f64.gt (local.get $d) (local.get $best_d))
                (then (local.set $best_d (local.get $d)) (local.set $best_f (local.get $f0))))))

          (local.set $o (call $orient_face (local.get $f1) (local.get $p)))
          (if (i64.gt_s (local.get $o) (i64.const 0))
            (then
              (local.set $d (f64.mul (f64.convert_i64_s (local.get $o)) (struct.get $Face $inv_norm (local.get $f1))))
              (if (f64.gt (local.get $d) (local.get $best_d))
                (then (local.set $best_d (local.get $d)) (local.set $best_f (local.get $f1))))))

          (local.set $o (call $orient_face (local.get $f2) (local.get $p)))
          (if (i64.gt_s (local.get $o) (i64.const 0))
            (then
              (local.set $d (f64.mul (f64.convert_i64_s (local.get $o)) (struct.get $Face $inv_norm (local.get $f2))))
              (if (f64.gt (local.get $d) (local.get $best_d))
                (then (local.set $best_d (local.get $d)) (local.set $best_f (local.get $f2))))))

          (local.set $o (call $orient_face (local.get $f3) (local.get $p)))
          (if (i64.gt_s (local.get $o) (i64.const 0))
            (then
              (local.set $d (f64.mul (f64.convert_i64_s (local.get $o)) (struct.get $Face $inv_norm (local.get $f3))))
              (if (f64.gt (local.get $d) (local.get $best_d))
                (then (local.set $best_d (local.get $d)) (local.set $best_f (local.get $f3))))))

          (if (i32.eqz (ref.is_null (local.get $best_f)))
            (then (call $add_conflict (ref.as_non_null (local.get $best_f)) (local.get $p) (local.get $best_d))))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init_part (i32.lt_u (local.get $i) (local.get $n_pts)))
    )

    ;; 4. Execute Barber-Dobkin-Huhdanpaa 3D QuickHull expansion
    (local.set $rc (call $quickhull_loop (local.get $hs)))
    (i32.ne (local.get $rc) (i32.const 0))
    (@metadata.code.branch_hint "\00")
    (if (then (return (i64.add (i64.const 0xDEAD0010) (i64.extend_i32_u (local.get $rc))))))

    ;; 5. Verify half-edge manifold invariants, Euler formula (V - E + F = 2), and exact 6*Volume
    (local.set $v_seen (array.new_default $I32Arr (local.get $n_pts)))
    (local.set $v_cnt (i32.const 0))
    (local.set $f_cnt (i32.const 0))
    (local.set $vol6 (i64.const 0))
    (local.set $geom_hash (i64.const 0x5148_554C_4C33_4400))

    (local.set $cur_f (struct.get $HullState $faces_head (local.get $hs)))
    (block $ver_done
      (loop $ver_face
        (ref.is_null (local.get $cur_f))
        (@metadata.code.branch_hint "\00")
        (br_if $ver_done)
        (local.set $f (ref.as_non_null (local.get $cur_f)))
        (if (i32.eqz (struct.get $Face $state (local.get $f)))
          (then
            (local.set $f_cnt (i32.add (local.get $f_cnt) (i32.const 1)))

            ;; Verify strict outward normal relative to interior tetrahedron centroid (x4)
            (local.set $o
              (i64.sub
                (i64.add
                  (i64.add
                    (i64.mul (struct.get $Face $nx (local.get $f)) (local.get $cx4))
                    (i64.mul (struct.get $Face $ny (local.get $f)) (local.get $cy4)))
                  (i64.mul (struct.get $Face $nz (local.get $f)) (local.get $cz4)))
                (i64.shl (struct.get $Face $d (local.get $f)) (i64.const 2))))
            (i64.ge_s (local.get $o) (i64.const 0))
            (@metadata.code.branch_hint "\00")
            (if (then (return (i64.const 0xDEAD0020))))

            ;; Verify 3 half-edges: twin reciprocity, active twin face, unique vertices
            (local.set $e (ref.as_non_null (struct.get $Face $edge (local.get $f))))
            (local.set $k (i32.const 0))
            (loop $ve_loop
              (local.set $et (ref.as_non_null (struct.get $HalfEdge $twin (local.get $e))))
              (i32.eqz (ref.eq (ref.as_non_null (struct.get $HalfEdge $twin (local.get $et))) (local.get $e)))
              (@metadata.code.branch_hint "\00")
              (if (then (return (i64.const 0xDEAD0021))))

              (i32.ne (struct.get $Face $state (ref.as_non_null (struct.get $HalfEdge $face (local.get $et)))) (i32.const 0))
              (@metadata.code.branch_hint "\00")
              (if (then (return (i64.const 0xDEAD0022))))

              (local.set $pid (struct.get $Point $id (struct.get $HalfEdge $origin (local.get $e))))
              (if (i32.eqz (array.get $I32Arr (local.get $v_seen) (local.get $pid)))
                (then
                  (array.set $I32Arr (local.get $v_seen) (local.get $pid) (i32.const 1))
                  (local.set $v_cnt (i32.add (local.get $v_cnt) (i32.const 1)))
                )
              )
              (local.set $e (ref.as_non_null (struct.get $HalfEdge $next (local.get $e))))
              (local.set $k (i32.add (local.get $k) (i32.const 1)))
              (br_if $ve_loop (i32.lt_u (local.get $k) (i32.const 3)))
            )

            ;; Verify 3-cycle closed
            (i32.eqz (ref.eq (local.get $e) (ref.as_non_null (struct.get $Face $edge (local.get $f)))))
            (@metadata.code.branch_hint "\00")
            (if (then (return (i64.const 0xDEAD0023))))

            ;; Accumulate exact 6*Volume = sum v0 . (v1 x v2)
            (local.set $v0x (i64.extend_i32_s (struct.get $Point $x (struct.get $Face $v0 (local.get $f)))))
            (local.set $v0y (i64.extend_i32_s (struct.get $Point $y (struct.get $Face $v0 (local.get $f)))))
            (local.set $v0z (i64.extend_i32_s (struct.get $Point $z (struct.get $Face $v0 (local.get $f)))))
            (local.set $v1x (i64.extend_i32_s (struct.get $Point $x (struct.get $Face $v1 (local.get $f)))))
            (local.set $v1y (i64.extend_i32_s (struct.get $Point $y (struct.get $Face $v1 (local.get $f)))))
            (local.set $v1z (i64.extend_i32_s (struct.get $Point $z (struct.get $Face $v1 (local.get $f)))))
            (local.set $v2x (i64.extend_i32_s (struct.get $Point $x (struct.get $Face $v2 (local.get $f)))))
            (local.set $v2y (i64.extend_i32_s (struct.get $Point $y (struct.get $Face $v2 (local.get $f)))))
            (local.set $v2z (i64.extend_i32_s (struct.get $Point $z (struct.get $Face $v2 (local.get $f)))))

            (local.set $c12x (i64.sub (i64.mul (local.get $v1y) (local.get $v2z)) (i64.mul (local.get $v1z) (local.get $v2y))))
            (local.set $c12y (i64.sub (i64.mul (local.get $v1z) (local.get $v2x)) (i64.mul (local.get $v1x) (local.get $v2z))))
            (local.set $c12z (i64.sub (i64.mul (local.get $v1x) (local.get $v2y)) (i64.mul (local.get $v1y) (local.get $v2x))))

            (local.set $vol6
              (i64.add (local.get $vol6)
                (i64.add
                  (i64.add (i64.mul (local.get $v0x) (local.get $c12x)) (i64.mul (local.get $v0y) (local.get $c12y)))
                  (i64.mul (local.get $v0z) (local.get $c12z)))))

            ;; Order-independent XOR-sum of face geometry hashes
            (local.set $h (call $mix64 (struct.get $Face $nx (local.get $f))))
            (local.set $h (call $hash_fold (local.get $h) (struct.get $Face $ny (local.get $f))))
            (local.set $h (call $hash_fold (local.get $h) (struct.get $Face $nz (local.get $f))))
            (local.set $h (call $hash_fold (local.get $h) (struct.get $Face $d (local.get $f))))
            (local.set $geom_hash (i64.xor (local.get $geom_hash) (local.get $h)))
          )
        )
        (local.set $cur_f (struct.get $Face $next_face (local.get $f)))
        (br $ver_face)
      )
    )

    ;; Verify active_face_cnt consistency and Euler polyhedron formula: V - E + F = 2 => 2*V - F = 4
    (if (i32.ne (local.get $f_cnt) (struct.get $HullState $active_face_cnt (local.get $hs)))
      (then (return (i64.const 0xDEAD0024))))
    (if (i32.ne (i32.sub (i32.shl (local.get $v_cnt) (i32.const 1)) (local.get $f_cnt)) (i32.const 4))
      (then (return (i64.const 0xDEAD0025))))
    (if (i64.le_s (local.get $vol6) (i64.const 0))
      (then (return (i64.const 0xDEAD0026))))

    ;; 6. Verify global convexity over ALL input points via tail-call verifier
    (if (i32.ne (call $verify_points_rec (struct.get $HullState $faces_head (local.get $hs)) (local.get $pts) (local.get $n_pts)) (i32.const 0))
      (then (return (i64.const 0xDEAD0027))))

    ;; Fold exact topological & geometric invariants into 64-bit digest
    (local.set $h (call $hash_fold (local.get $geom_hash) (i64.extend_i32_u (local.get $v_cnt))))
    (local.set $h (call $hash_fold (local.get $h) (i64.extend_i32_u (local.get $f_cnt))))
    (local.set $h (call $hash_fold (local.get $h) (local.get $vol6)))
    (local.set $h (call $hash_fold (local.get $h) (i64.extend_i32_u (struct.get $HullState $iterations (local.get $hs)))))
    (local.set $h (call $hash_fold (local.get $h) (struct.get $HullState $total_reassigned (local.get $hs))))
    (call $hash_fold (local.get $h) (struct.get $HullState $total_horizon_edges (local.get $hs)))
  )

  ;; ===========================================================================
  ;; Deterministic 3D Point Cloud Generators (4 distinct geometries)
  ;; ===========================================================================

  ;; Cloud 0: Triaxial ellipsoid shell + interior bulk points
  (func $gen_ellipsoid_cloud (param $n i32) (param $seed i64) (result (ref $PointArr))
    (local $arr (ref $PointArr))
    (local $i i32)
    (local $rx f64) (local $ry f64) (local $rz f64) (local $len f64) (local $rad f64)
    (local $px i32) (local $py i32) (local $pz i32)
    (local $s i64)

    (local.set $arr (array.new_default $PointArr (local.get $n)))
    (local.set $s (local.get $seed))
    (local.set $i (i32.const 0))
    (loop $L
      (local.set $s (i64.add (local.get $s) (i64.const 1)))
      (local.set $rx (f64.convert_i32_s (call $rand_range (local.get $s) (i32.const 1000))))
      (local.set $s (i64.add (local.get $s) (i64.const 1)))
      (local.set $ry (f64.convert_i32_s (call $rand_range (local.get $s) (i32.const 1000))))
      (local.set $s (i64.add (local.get $s) (i64.const 1)))
      (local.set $rz (f64.convert_i32_s (call $rand_range (local.get $s) (i32.const 1000))))

      (local.set $len
        (f64.sqrt
          (f64.add
            (f64.add (f64.mul (local.get $rx) (local.get $rx)) (f64.mul (local.get $ry) (local.get $ry)))
            (f64.add (f64.mul (local.get $rz) (local.get $rz)) (f64.const 1.0)))))

      ;; 50% near-surface shell (forces rich high-vertex polytope), 50% interior
      (local.set $rad
        (if (result f64) (i32.eqz (i32.and (local.get $i) (i32.const 1)))
          (then (f64.const 1.0))
          (else (f64.add (f64.const 0.25) (f64.mul (f64.const 0.70) (f64.div (f64.convert_i32_u (i32.and (local.get $i) (i32.const 63))) (f64.const 63.0)))))
        )
      )
      (local.set $px (i32.trunc_f64_s (f64.div (f64.mul (local.get $rx) (f64.mul (f64.const 1450.0) (local.get $rad))) (local.get $len))))
      (local.set $py (i32.trunc_f64_s (f64.div (f64.mul (local.get $ry) (f64.mul (f64.const 1100.0) (local.get $rad))) (local.get $len))))
      (local.set $pz (i32.trunc_f64_s (f64.div (f64.mul (local.get $rz) (f64.mul (f64.const 850.0) (local.get $rad))) (local.get $len))))

      (array.set $PointArr (local.get $arr) (local.get $i)
        (struct.new $Point (local.get $i) (local.get $px) (local.get $py) (local.get $pz)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $i) (local.get $n)))
    )
    (local.get $arr)
  )

  ;; Cloud 1: Multi-lobe clustered 3D cloud (8 clusters with sharp convex bridges)
  (func $gen_cluster_cloud (param $n i32) (param $seed i64) (result (ref $PointArr))
    (local $arr (ref $PointArr))
    (local $i i32)
    (local $cx i32) (local $cy i32) (local $cz i32)
    (local $dx i32) (local $dy i32) (local $dz i32)
    (local $s i64)

    (local.set $arr (array.new_default $PointArr (local.get $n)))
    (local.set $s (local.get $seed))
    (local.set $i (i32.const 0))
    (loop $L
      (local.set $cx (if (result i32) (i32.and (local.get $i) (i32.const 1)) (then (i32.const 820)) (else (i32.const -820))))
      (local.set $cy (if (result i32) (i32.and (local.get $i) (i32.const 2)) (then (i32.const 760)) (else (i32.const -760))))
      (local.set $cz (if (result i32) (i32.and (local.get $i) (i32.const 4)) (then (i32.const 690)) (else (i32.const -690))))

      (local.set $s (i64.add (local.get $s) (i64.const 1)))
      (local.set $dx (call $rand_range (local.get $s) (i32.const 480)))
      (local.set $s (i64.add (local.get $s) (i64.const 1)))
      (local.set $dy (call $rand_range (local.get $s) (i32.const 480)))
      (local.set $s (i64.add (local.get $s) (i64.const 1)))
      (local.set $dz (call $rand_range (local.get $s) (i32.const 480)))

      (array.set $PointArr (local.get $arr) (local.get $i)
        (struct.new $Point
          (local.get $i)
          (i32.add (local.get $cx) (local.get $dx))
          (i32.add (local.get $cy) (local.get $dy))
          (i32.add (local.get $cz) (local.get $dz))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $i) (local.get $n)))
    )
    (local.get $arr)
  )

  ;; Cloud 2: Pure spherical shell (stress-tests large hull vertex & face count!)
  (func $gen_sphere_shell_cloud (param $n i32) (param $seed i64) (result (ref $PointArr))
    (local $arr (ref $PointArr))
    (local $i i32)
    (local $rx f64) (local $ry f64) (local $rz f64) (local $len f64)
    (local $px i32) (local $py i32) (local $pz i32)
    (local $s i64)

    (local.set $arr (array.new_default $PointArr (local.get $n)))
    (local.set $s (local.get $seed))
    (local.set $i (i32.const 0))
    (loop $L
      (local.set $s (i64.add (local.get $s) (i64.const 1)))
      (local.set $rx (f64.convert_i32_s (call $rand_range (local.get $s) (i32.const 1000))))
      (local.set $s (i64.add (local.get $s) (i64.const 1)))
      (local.set $ry (f64.convert_i32_s (call $rand_range (local.get $s) (i32.const 1000))))
      (local.set $s (i64.add (local.get $s) (i64.const 1)))
      (local.set $rz (f64.convert_i32_s (call $rand_range (local.get $s) (i32.const 1000))))

      (local.set $len
        (f64.sqrt
          (f64.add
            (f64.add (f64.mul (local.get $rx) (local.get $rx)) (f64.mul (local.get $ry) (local.get $ry)))
            (f64.add (f64.mul (local.get $rz) (local.get $rz)) (f64.const 1.0)))))

      (local.set $px (i32.trunc_f64_s (f64.div (f64.mul (local.get $rx) (f64.const 1400.0)) (local.get $len))))
      (local.set $py (i32.trunc_f64_s (f64.div (f64.mul (local.get $ry) (f64.const 1400.0)) (local.get $len))))
      (local.set $pz (i32.trunc_f64_s (f64.div (f64.mul (local.get $rz) (f64.const 1400.0)) (local.get $len))))

      (array.set $PointArr (local.get $arr) (local.get $i)
        (struct.new $Point (local.get $i) (local.get $px) (local.get $py) (local.get $pz)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $i) (local.get $n)))
    )
    (local.get $arr)
  )

  ;; Cloud 3: Superquadric crystal with sharp octahedron peaks + bulk cloud
  (func $gen_crystal_cloud (param $n i32) (param $seed i64) (result (ref $PointArr))
    (local $arr (ref $PointArr))
    (local $i i32)
    (local $x i32) (local $y i32) (local $z i32)
    (local $ax i32) (local $ay i32) (local $az i32)
    (local $l1 i32)
    (local $s i64)

    (local.set $arr (array.new_default $PointArr (local.get $n)))
    (local.set $s (local.get $seed))
    (local.set $i (i32.const 0))
    (loop $L
      (local.set $s (i64.add (local.get $s) (i64.const 1)))
      (local.set $x (call $rand_range (local.get $s) (i32.const 1200)))
      (local.set $s (i64.add (local.get $s) (i64.const 1)))
      (local.set $y (call $rand_range (local.get $s) (i32.const 1200)))
      (local.set $s (i64.add (local.get $s) (i64.const 1)))
      (local.set $z (call $rand_range (local.get $s) (i32.const 1200)))

      (local.set $ax (if (result i32) (i32.lt_s (local.get $x) (i32.const 0)) (then (i32.sub (i32.const 0) (local.get $x))) (else (local.get $x))))
      (local.set $ay (if (result i32) (i32.lt_s (local.get $y) (i32.const 0)) (then (i32.sub (i32.const 0) (local.get $y))) (else (local.get $y))))
      (local.set $az (if (result i32) (i32.lt_s (local.get $z) (i32.const 0)) (then (i32.sub (i32.const 0) (local.get $z))) (else (local.get $z))))
      (local.set $l1 (i32.add (i32.add (local.get $ax) (local.get $ay)) (i32.add (local.get $az) (i32.const 1))))

      ;; Project every 3rd point onto an L1-like diamond crystal surface
      (if (i32.eqz (i32.rem_u (local.get $i) (i32.const 3)))
        (then
          (local.set $x (i32.div_s (i32.mul (local.get $x) (i32.const 1450)) (local.get $l1)))
          (local.set $y (i32.div_s (i32.mul (local.get $y) (i32.const 1450)) (local.get $l1)))
          (local.set $z (i32.div_s (i32.mul (local.get $z) (i32.const 1450)) (local.get $l1)))
        )
      )

      (array.set $PointArr (local.get $arr) (local.get $i)
        (struct.new $Point (local.get $i) (local.get $x) (local.get $y) (local.get $z)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $i) (local.get $n)))
    )
    (local.get $arr)
  )

  ;; ===========================================================================
  ;; Exported Benchmark Entry Point (Pure, Zero Imports, 100% Idempotent)
  ;; ===========================================================================

  (func (export "benchmark") (result i64)
    (local $acc i64)
    (local $d0 i64) (local $d1 i64) (local $d2 i64) (local $d3 i64)

    (local.set $d0 (call $run_quickhull_cloud (call $gen_ellipsoid_cloud (i32.const 450) (i64.const 0x1001)) (i32.const 450)))
    (if (i64.eq (i64.shr_u (local.get $d0) (i64.const 16)) (i64.const 0xDEAD))
      (then (return (local.get $d0))))

    (local.set $d1 (call $run_quickhull_cloud (call $gen_cluster_cloud (i32.const 450) (i64.const 0x2002)) (i32.const 450)))
    (if (i64.eq (i64.shr_u (local.get $d1) (i64.const 16)) (i64.const 0xDEAD))
      (then (return (local.get $d1))))

    (local.set $d2 (call $run_quickhull_cloud (call $gen_sphere_shell_cloud (i32.const 280) (i64.const 0x3003)) (i32.const 280)))
    (if (i64.eq (i64.shr_u (local.get $d2) (i64.const 16)) (i64.const 0xDEAD))
      (then (return (local.get $d2))))

    (local.set $d3 (call $run_quickhull_cloud (call $gen_crystal_cloud (i32.const 450) (i64.const 0x4004)) (i32.const 450)))
    (if (i64.eq (i64.shr_u (local.get $d3) (i64.const 16)) (i64.const 0xDEAD))
      (then (return (local.get $d3))))

    (local.set $acc (i64.const 0x3D51_5549_434B_4855))
    (local.set $acc (call $hash_fold (local.get $acc) (local.get $d0)))
    (local.set $acc (call $hash_fold (local.get $acc) (local.get $d1)))
    (local.set $acc (call $hash_fold (local.get $acc) (local.get $d2)))
    (call $hash_fold (local.get $acc) (local.get $d3))
  )
)
