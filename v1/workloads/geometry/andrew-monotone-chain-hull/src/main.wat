(module
  ;; ==========================================================================
  ;; Andrew's Monotone Chain 2D Convex Hull (Wasm 1.0 MVP)
  ;;
  ;; Linear memory layout (4 pages = 256 KiB):
  ;;   0x00000 .. 0x0FFFF : Point array PTS_A (i32 x, i32 y; max 8192 pts)
  ;;   0x10000 .. 0x1FFFF : Auxiliary merge-sort scratch TMP_BUF (max 8192 pts)
  ;;   0x20000 .. 0x2FFFF : Output convex hull stack HULL_BUF (max 8192 pts)
  ;;   0x30000 .. 0x3FFFF : Secondary / onion-peeling remaining points REM_BUF
  ;; ==========================================================================
  (memory (export "memory") 4)

  (global $PTS_A i32 (i32.const 0x00000))
  (global $TMP_BUF i32 (i32.const 0x10000))
  (global $HULL_BUF i32 (i32.const 0x20000))
  (global $REM_BUF i32 (i32.const 0x30000))

  ;; --------------------------------------------------------------------------
  ;; Mix64 hash step
  ;; --------------------------------------------------------------------------
  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (local $x i64)
    (local.set $x (i64.xor (local.get $h) (i64.add (local.get $v) (i64.const 0x9e3779b97f4a7c15))))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31)))
  )

  ;; --------------------------------------------------------------------------
  ;; Exact 2D orientation predicate (cross product in i64)
  ;; Returns (b.x - a.x)*(c.y - a.y) - (b.y - a.y)*(c.x - a.x)
  ;;   > 0 : counter-clockwise left turn
  ;;   = 0 : collinear
  ;;   < 0 : clockwise right turn
  ;; --------------------------------------------------------------------------
  (func $cross (param $ax i32) (param $ay i32) (param $bx i32) (param $by i32) (param $cx i32) (param $cy i32) (result i64)
    (local $dx1 i64)
    (local $dy1 i64)
    (local $dx2 i64)
    (local $dy2 i64)
    (local.set $dx1 (i64.sub (i64.extend_i32_s (local.get $bx)) (i64.extend_i32_s (local.get $ax))))
    (local.set $dy1 (i64.sub (i64.extend_i32_s (local.get $by)) (i64.extend_i32_s (local.get $ay))))
    (local.set $dx2 (i64.sub (i64.extend_i32_s (local.get $cx)) (i64.extend_i32_s (local.get $ax))))
    (local.set $dy2 (i64.sub (i64.extend_i32_s (local.get $cy)) (i64.extend_i32_s (local.get $ay))))
    (i64.sub (i64.mul (local.get $dx1) (local.get $dy2)) (i64.mul (local.get $dy1) (local.get $dx2)))
  )

  ;; --------------------------------------------------------------------------
  ;; Lexicographic comparator: (ax < bx) || (ax == bx && ay <= by)
  ;; --------------------------------------------------------------------------
  (func $pt_le (param $ax i32) (param $ay i32) (param $bx i32) (param $by i32) (result i32)
    (if (i32.lt_s (local.get $ax) (local.get $bx))
      (then (return (i32.const 1)))
    )
    (if (i32.gt_s (local.get $ax) (local.get $bx))
      (then (return (i32.const 0)))
    )
    (i32.le_s (local.get $ay) (local.get $by))
  )

  ;; --------------------------------------------------------------------------
  ;; Copy n points (8 bytes each) from src to dst
  ;; --------------------------------------------------------------------------
  (func $copy_pts (param $dst i32) (param $src i32) (param $n i32)
    (local $i i32)
    (local $off i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $off (i32.shl (local.get $i) (i32.const 3)))
        (i64.store (i32.add (local.get $dst) (local.get $off))
                   (i64.load (i32.add (local.get $src) (local.get $off))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Bottom-up iterative merge sort of n (i32 x, i32 y) points in O(n log n)
  ;; --------------------------------------------------------------------------
  (func $sort_points (param $base i32) (param $tmp i32) (param $n i32)
    (local $width i32)
    (local $left i32)
    (local $mid i32)
    (local $right i32)
    (local $i i32)
    (local $j i32)
    (local $k i32)
    (local $src i32)
    (local $dst i32)
    (local $swap i32)
    (local $pi i32)
    (local $pj i32)
    (local $pk i32)

    (if (i32.le_u (local.get $n) (i32.const 1))
      (then (return))
    )

    (local.set $src (local.get $base))
    (local.set $dst (local.get $tmp))
    (local.set $width (i32.const 1))

    (block $pass_done
      (loop $pass_loop
        (br_if $pass_done (i32.ge_u (local.get $width) (local.get $n)))
        (local.set $left (i32.const 0))

        (block $run_done
          (loop $run_loop
            (br_if $run_done (i32.ge_u (local.get $left) (local.get $n)))
            (local.set $mid (i32.add (local.get $left) (local.get $width)))
            (if (i32.gt_u (local.get $mid) (local.get $n))
              (then (local.set $mid (local.get $n)))
            )
            (local.set $right (i32.add (local.get $left) (i32.shl (local.get $width) (i32.const 1))))
            (if (i32.gt_u (local.get $right) (local.get $n))
              (then (local.set $right (local.get $n)))
            )

            (local.set $i (local.get $left))
            (local.set $j (local.get $mid))
            (local.set $k (local.get $left))

            ;; Merge [left..mid) and [mid..right)
            (block $m_done
              (loop $m_loop
                (br_if $m_done (i32.ge_u (local.get $i) (local.get $mid)))
                (br_if $m_done (i32.ge_u (local.get $j) (local.get $right)))
                (local.set $pi (i32.add (local.get $src) (i32.shl (local.get $i) (i32.const 3))))
                (local.set $pj (i32.add (local.get $src) (i32.shl (local.get $j) (i32.const 3))))
                (local.set $pk (i32.add (local.get $dst) (i32.shl (local.get $k) (i32.const 3))))
                (if (call $pt_le (i32.load (local.get $pi)) (i32.load offset=4 (local.get $pi))
                                 (i32.load (local.get $pj)) (i32.load offset=4 (local.get $pj)))
                  (then
                    (i64.store (local.get $pk) (i64.load (local.get $pi)))
                    (local.set $i (i32.add (local.get $i) (i32.const 1)))
                  )
                  (else
                    (i64.store (local.get $pk) (i64.load (local.get $pj)))
                    (local.set $j (i32.add (local.get $j) (i32.const 1)))
                  )
                )
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $m_loop)
              )
            )

            ;; Drain remaining left run
            (block $l_done
              (loop $l_loop
                (br_if $l_done (i32.ge_u (local.get $i) (local.get $mid)))
                (i64.store
                  (i32.add (local.get $dst) (i32.shl (local.get $k) (i32.const 3)))
                  (i64.load (i32.add (local.get $src) (i32.shl (local.get $i) (i32.const 3))))
                )
                (local.set $i (i32.add (local.get $i) (i32.const 1)))
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $l_loop)
              )
            )

            ;; Drain remaining right run
            (block $r_done
              (loop $r_loop
                (br_if $r_done (i32.ge_u (local.get $j) (local.get $right)))
                (i64.store
                  (i32.add (local.get $dst) (i32.shl (local.get $k) (i32.const 3)))
                  (i64.load (i32.add (local.get $src) (i32.shl (local.get $j) (i32.const 3))))
                )
                (local.set $j (i32.add (local.get $j) (i32.const 1)))
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $r_loop)
              )
            )

            (local.set $left (i32.add (local.get $left) (i32.shl (local.get $width) (i32.const 1))))
            (br $run_loop)
          )
        )

        ;; Ping-pong src and dst buffers
        (local.set $swap (local.get $src))
        (local.set $src (local.get $dst))
        (local.set $dst (local.get $swap))
        (local.set $width (i32.shl (local.get $width) (i32.const 1)))
        (br $pass_loop)
      )
    )

    ;; Ensure final sorted result lives in $base
    (if (i32.ne (local.get $src) (local.get $base))
      (then (call $copy_pts (local.get $base) (local.get $src) (local.get $n)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Deduplicate consecutive identical points in sorted array; returns new count
  ;; --------------------------------------------------------------------------
  (func $dedup_points (param $base i32) (param $n i32) (result i32)
    (local $i i32)
    (local $out i32)
    (local $cur i64)
    (local $prev i64)
    (if (i32.le_u (local.get $n) (i32.const 1))
      (then (return (local.get $n)))
    )
    (local.set $prev (i64.load (local.get $base)))
    (local.set $out (i32.const 1))
    (local.set $i (i32.const 1))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $cur (i64.load (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 3)))))
        (if (i64.ne (local.get $cur) (local.get $prev))
          (then
            (i64.store (i32.add (local.get $base) (i32.shl (local.get $out) (i32.const 3))) (local.get $cur))
            (local.set $prev (local.get $cur))
            (local.set $out (i32.add (local.get $out) (i32.const 1)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
    (local.get $out)
  )

  ;; --------------------------------------------------------------------------
  ;; Andrew's Monotone Chain 2D Convex Hull
  ;;   pts: sorted, deduplicated array of n points (i32 x, i32 y)
  ;;   hull: output buffer for CCW convex hull vertices
  ;;   returns: number of hull vertices m
  ;; --------------------------------------------------------------------------
  (func $monotone_chain_hull (param $pts i32) (param $n i32) (param $hull i32) (result i32)
    (local $k i32)
    (local $t i32)
    (local $i i32)
    (local $p_ptr i32)
    (local $px i32)
    (local $py i32)
    (local $h1 i32)
    (local $h2 i32)

    (if (i32.le_u (local.get $n) (i32.const 1))
      (then
        (if (i32.eq (local.get $n) (i32.const 1))
          (then (i64.store (local.get $hull) (i64.load (local.get $pts))))
        )
        (return (local.get $n))
      )
    )

    ;; Phase 1: Lower hull (scan left-to-right i = 0 .. n-1)
    (local.set $k (i32.const 0))
    (local.set $i (i32.const 0))
    (block $low_done
      (loop $low_loop
        (br_if $low_done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $p_ptr (i32.add (local.get $pts) (i32.shl (local.get $i) (i32.const 3))))
        (local.set $px (i32.load (local.get $p_ptr)))
        (local.set $py (i32.load offset=4 (local.get $p_ptr)))

        ;; Pop while k >= 2 and cross(hull[k-2], hull[k-1], pts[i]) <= 0
        (block $pop1_done
          (loop $pop1
            (br_if $pop1_done (i32.lt_u (local.get $k) (i32.const 2)))
            (local.set $h2 (i32.add (local.get $hull) (i32.shl (i32.sub (local.get $k) (i32.const 2)) (i32.const 3))))
            (local.set $h1 (i32.add (local.get $h2) (i32.const 8)))
            (br_if $pop1_done
              (i64.gt_s
                (call $cross
                  (i32.load (local.get $h2)) (i32.load offset=4 (local.get $h2))
                  (i32.load (local.get $h1)) (i32.load offset=4 (local.get $h1))
                  (local.get $px) (local.get $py)
                )
                (i64.const 0)
              )
            )
            (local.set $k (i32.sub (local.get $k) (i32.const 1)))
            (br $pop1)
          )
        )

        ;; Push pts[i] onto lower hull stack
        (local.set $h1 (i32.add (local.get $hull) (i32.shl (local.get $k) (i32.const 3))))
        (i32.store (local.get $h1) (local.get $px))
        (i32.store offset=4 (local.get $h1) (local.get $py))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $low_loop)
      )
    )

    ;; Phase 2: Upper hull (scan right-to-left i = n-2 .. 0)
    (local.set $t (i32.add (local.get $k) (i32.const 1)))
    (local.set $i (i32.sub (local.get $n) (i32.const 2)))
    (block $up_done
      (loop $up_loop
        (br_if $up_done (i32.lt_s (local.get $i) (i32.const 0)))
        (local.set $p_ptr (i32.add (local.get $pts) (i32.shl (local.get $i) (i32.const 3))))
        (local.set $px (i32.load (local.get $p_ptr)))
        (local.set $py (i32.load offset=4 (local.get $p_ptr)))

        ;; Pop while k >= t and cross(hull[k-2], hull[k-1], pts[i]) <= 0
        (block $pop2_done
          (loop $pop2
            (br_if $pop2_done (i32.lt_u (local.get $k) (local.get $t)))
            (local.set $h2 (i32.add (local.get $hull) (i32.shl (i32.sub (local.get $k) (i32.const 2)) (i32.const 3))))
            (local.set $h1 (i32.add (local.get $h2) (i32.const 8)))
            (br_if $pop2_done
              (i64.gt_s
                (call $cross
                  (i32.load (local.get $h2)) (i32.load offset=4 (local.get $h2))
                  (i32.load (local.get $h1)) (i32.load offset=4 (local.get $h1))
                  (local.get $px) (local.get $py)
                )
                (i64.const 0)
              )
            )
            (local.set $k (i32.sub (local.get $k) (i32.const 1)))
            (br $pop2)
          )
        )

        ;; Push pts[i] onto upper hull stack
        (local.set $h1 (i32.add (local.get $hull) (i32.shl (local.get $k) (i32.const 3))))
        (i32.store (local.get $h1) (local.get $px))
        (i32.store offset=4 (local.get $h1) (local.get $py))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))

        (local.set $i (i32.sub (local.get $i) (i32.const 1)))
        (br $up_loop)
      )
    )

    ;; Last point duplicates hull[0]
    (i32.sub (local.get $k) (i32.const 1))
  )

  ;; --------------------------------------------------------------------------
  ;; Verify strict CCW convexity, compute 2*area & perimeter^2, and hash hull
  ;; --------------------------------------------------------------------------
  (func $verify_and_hash_hull (param $hull i32) (param $m i32) (param $acc i64) (result i64)
    (local $i i32)
    (local $j i32)
    (local $k i32)
    (local $pa i32)
    (local $pb i32)
    (local $pc i32)
    (local $ax i32)
    (local $ay i32)
    (local $bx i32)
    (local $by i32)
    (local $cx i32)
    (local $cy i32)
    (local $area2 i64)
    (local $perim2 i64)
    (local $dx i64)
    (local $dy i64)
    (local $convex_ok i64)

    (local.set $area2 (i64.const 0))
    (local.set $perim2 (i64.const 0))
    (local.set $convex_ok (i64.const 1))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $m))))

    (if (i32.lt_u (local.get $m) (i32.const 3))
      (then (return (local.get $acc)))
    )

    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $m)))
        (local.set $j (i32.rem_u (i32.add (local.get $i) (i32.const 1)) (local.get $m)))
        (local.set $k (i32.rem_u (i32.add (local.get $i) (i32.const 2)) (local.get $m)))

        (local.set $pa (i32.add (local.get $hull) (i32.shl (local.get $i) (i32.const 3))))
        (local.set $pb (i32.add (local.get $hull) (i32.shl (local.get $j) (i32.const 3))))
        (local.set $pc (i32.add (local.get $hull) (i32.shl (local.get $k) (i32.const 3))))

        (local.set $ax (i32.load (local.get $pa)))
        (local.set $ay (i32.load offset=4 (local.get $pa)))
        (local.set $bx (i32.load (local.get $pb)))
        (local.set $by (i32.load offset=4 (local.get $pb)))
        (local.set $cx (i32.load (local.get $pc)))
        (local.set $cy (i32.load offset=4 (local.get $pc)))

        ;; Check strict CCW turn
        (if (i64.le_s (call $cross (local.get $ax) (local.get $ay) (local.get $bx) (local.get $by) (local.get $cx) (local.get $cy)) (i64.const 0))
          (then (local.set $convex_ok (i64.const 0)))
        )

        ;; Shoelace 2*area += ax*by - bx*ay
        (local.set $area2
          (i64.add (local.get $area2)
            (i64.sub
              (i64.mul (i64.extend_i32_s (local.get $ax)) (i64.extend_i32_s (local.get $by)))
              (i64.mul (i64.extend_i32_s (local.get $bx)) (i64.extend_i32_s (local.get $ay)))
            )
          )
        )

        ;; Edge squared length
        (local.set $dx (i64.sub (i64.extend_i32_s (local.get $bx)) (i64.extend_i32_s (local.get $ax))))
        (local.set $dy (i64.sub (i64.extend_i32_s (local.get $by)) (i64.extend_i32_s (local.get $ay))))
        (local.set $perim2 (i64.add (local.get $perim2) (i64.add (i64.mul (local.get $dx) (local.get $dx)) (i64.mul (local.get $dy) (local.get $dy)))))

        ;; Fold vertex coordinates into checksum
        (local.set $acc (call $mix64 (local.get $acc) (i64.load (local.get $pa))))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )

    (local.set $acc (call $mix64 (local.get $acc) (local.get $convex_ok)))
    (local.set $acc (call $mix64 (local.get $acc) (local.get $area2)))
    (call $mix64 (local.get $acc) (local.get $perim2))
  )

  ;; --------------------------------------------------------------------------
  ;; Xorshift32 PRNG step
  ;; --------------------------------------------------------------------------
  (func $xorshift32 (param $s i32) (result i32)
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 13))))
    (local.set $s (i32.xor (local.get $s) (i32.shr_u (local.get $s) (i32.const 17))))
    (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 5)))
  )

  ;; --------------------------------------------------------------------------
  ;; Distribution 1: Uniform square point cloud in [-100000, 100000]^2
  ;; --------------------------------------------------------------------------
  (func $gen_uniform_square (param $dst i32) (param $n i32) (param $seed i32)
    (local $i i32)
    (local $s i32)
    (local $p i32)
    (local $x i32)
    (local $y i32)
    (local.set $s (local.get $seed))
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $s (call $xorshift32 (local.get $s)))
        (local.set $x (i32.sub (i32.rem_u (local.get $s) (i32.const 200001)) (i32.const 100000)))
        (local.set $s (call $xorshift32 (local.get $s)))
        (local.set $y (i32.sub (i32.rem_u (local.get $s) (i32.const 200001)) (i32.const 100000)))
        (local.set $p (i32.add (local.get $dst) (i32.shl (local.get $i) (i32.const 3))))
        (i32.store (local.get $p) (local.get $x))
        (i32.store offset=4 (local.get $p) (local.get $y))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Distribution 2: Noisy ring / ellipse via rational stereographic map
  ;; Produces high hull vertex counts stressing stack growth
  ;; --------------------------------------------------------------------------
  (func $gen_noisy_ring (param $dst i32) (param $n i32) (param $seed i32)
    (local $i i32)
    (local $s i32)
    (local $p i32)
    (local $u f64)
    (local $u2 f64)
    (local $denom f64)
    (local $r f64)
    (local $sign f64)
    (local $x i32)
    (local $y i32)
    (local.set $s (local.get $seed))
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $s (call $xorshift32 (local.get $s)))
        ;; u in [-1.0, 1.0]
        (local.set $u
          (f64.sub
            (f64.mul (f64.div (f64.convert_i32_u (i32.and (local.get $s) (i32.const 0xFFFFF))) (f64.const 1048575.0)) (f64.const 2.0))
            (f64.const 1.0)
          )
        )
        (local.set $sign (select (f64.const -1.0) (f64.const 1.0) (i32.and (local.get $s) (i32.const 0x100000))))
        (local.set $s (call $xorshift32 (local.get $s)))
        ;; radius in [99000, 100000]
        (local.set $r (f64.add (f64.const 99000.0) (f64.convert_i32_u (i32.rem_u (local.get $s) (i32.const 1001)))))
        (local.set $u2 (f64.mul (local.get $u) (local.get $u)))
        (local.set $denom (f64.add (f64.const 1.0) (local.get $u2)))
        (local.set $x
          (i32.trunc_f64_s
            (f64.mul (local.get $sign) (f64.div (f64.mul (local.get $r) (f64.sub (f64.const 1.0) (local.get $u2))) (local.get $denom)))
          )
        )
        (local.set $y
          (i32.trunc_f64_s
            (f64.div (f64.mul (f64.mul (local.get $r) (f64.const 1.6)) (local.get $u)) (local.get $denom))
          )
        )
        (local.set $p (i32.add (local.get $dst) (i32.shl (local.get $i) (i32.const 3))))
        (i32.store (local.get $p) (local.get $x))
        (i32.store offset=4 (local.get $p) (local.get $y))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Distribution 3: Integer grid with collinear boundaries + duplicate points
  ;; --------------------------------------------------------------------------
  (func $gen_collinear_grid (param $dst i32) (param $side i32) (param $seed i32) (result i32)
    (local $r i32)
    (local $c i32)
    (local $idx i32)
    (local $s i32)
    (local $p i32)
    (local $dup i32)
    (local.set $s (local.get $seed))
    (local.set $idx (i32.const 0))
    (local.set $r (i32.const 0))
    (block $r_done
      (loop $r_loop
        (br_if $r_done (i32.ge_u (local.get $r) (local.get $side)))
        (local.set $c (i32.const 0))
        (block $c_done
          (loop $c_loop
            (br_if $c_done (i32.ge_u (local.get $c) (local.get $side)))
            (local.set $p (i32.add (local.get $dst) (i32.shl (local.get $idx) (i32.const 3))))
            (i32.store (local.get $p) (i32.mul (i32.sub (local.get $c) (i32.shr_u (local.get $side) (i32.const 1))) (i32.const 250)))
            (i32.store offset=4 (local.get $p) (i32.mul (i32.sub (local.get $r) (i32.shr_u (local.get $side) (i32.const 1))) (i32.const 250)))
            (local.set $idx (i32.add (local.get $idx) (i32.const 1)))
            (local.set $c (i32.add (local.get $c) (i32.const 1)))
            (br $c_loop)
          )
        )
        (local.set $r (i32.add (local.get $r) (i32.const 1)))
        (br $r_loop)
      )
    )
    ;; Append 256 scrambled duplicate points to exercise dedup & sorting stability
    (local.set $dup (i32.const 0))
    (block $d_done
      (loop $d_loop
        (br_if $d_done (i32.ge_u (local.get $dup) (i32.const 256)))
        (local.set $s (call $xorshift32 (local.get $s)))
        (local.set $p (i32.add (local.get $dst) (i32.shl (i32.rem_u (local.get $s) (local.get $idx)) (i32.const 3))))
        (i64.store (i32.add (local.get $dst) (i32.shl (local.get $idx) (i32.const 3))) (i64.load (local.get $p)))
        (local.set $idx (i32.add (local.get $idx) (i32.const 1)))
        (local.set $dup (i32.add (local.get $dup) (i32.const 1)))
        (br $d_loop)
      )
    )
    (local.get $idx)
  )

  ;; --------------------------------------------------------------------------
  ;; Distribution 4: Multi-cluster Irwin-Hall Gaussian-like blobs
  ;; --------------------------------------------------------------------------
  (func $gen_clustered_blobs (param $dst i32) (param $n i32) (param $seed i32)
    (local $i i32)
    (local $s i32)
    (local $k i32)
    (local $sx i32)
    (local $sy i32)
    (local $cx i32)
    (local $cy i32)
    (local $p i32)
    (local.set $s (local.get $seed))
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        ;; Pick one of 5 deterministic cluster centers
        (local.set $k (i32.rem_u (local.get $i) (i32.const 5)))
        (local.set $cx (i32.sub (i32.mul (local.get $k) (i32.const 28000)) (i32.const 56000)))
        (local.set $cy (i32.sub (i32.mul (i32.rem_u (i32.mul (local.get $k) (i32.const 3)) (i32.const 5)) (i32.const 26000)) (i32.const 52000)))
        ;; Sum 4 uniform samples for approximate Gaussian spread
        (local.set $sx (i32.const 0))
        (local.set $sy (i32.const 0))
        (local.set $k (i32.const 0))
        (block $g_done
          (loop $g_loop
            (br_if $g_done (i32.ge_u (local.get $k) (i32.const 4)))
            (local.set $s (call $xorshift32 (local.get $s)))
            (local.set $sx (i32.add (local.get $sx) (i32.sub (i32.rem_u (local.get $s) (i32.const 16001)) (i32.const 8000))))
            (local.set $s (call $xorshift32 (local.get $s)))
            (local.set $sy (i32.add (local.get $sy) (i32.sub (i32.rem_u (local.get $s) (i32.const 16001)) (i32.const 8000))))
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $g_loop)
          )
        )
        (local.set $p (i32.add (local.get $dst) (i32.shl (local.get $i) (i32.const 3))))
        (i32.store (local.get $p) (i32.add (local.get $cx) (local.get $sx)))
        (i32.store offset=4 (local.get $p) (i32.add (local.get $cy) (local.get $sy)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Remove sorted hull points from sorted pts array via linear two-pointer scan
  ;; Writes remaining points to dst and returns remaining count
  ;; --------------------------------------------------------------------------
  (func $filter_out_sorted (param $pts i32) (param $n i32) (param $sorted_hull i32) (param $m i32) (param $dst i32) (result i32)
    (local $i i32)
    (local $j i32)
    (local $out i32)
    (local $pi i32)
    (local $pj i32)
    (local $px i32)
    (local $py i32)
    (local $hx i32)
    (local $hy i32)

    (local.set $i (i32.const 0))
    (local.set $j (i32.const 0))
    (local.set $out (i32.const 0))

    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $pi (i32.add (local.get $pts) (i32.shl (local.get $i) (i32.const 3))))
        (local.set $px (i32.load (local.get $pi)))
        (local.set $py (i32.load offset=4 (local.get $pi)))

        ;; Advance hull pointer j while hull[j] < pts[i]
        (block $adv_done
          (loop $adv
            (br_if $adv_done (i32.ge_u (local.get $j) (local.get $m)))
            (local.set $pj (i32.add (local.get $sorted_hull) (i32.shl (local.get $j) (i32.const 3))))
            (local.set $hx (i32.load (local.get $pj)))
            (local.set $hy (i32.load offset=4 (local.get $pj)))
            (if (i32.or (i32.lt_s (local.get $hx) (local.get $px))
                        (i32.and (i32.eq (local.get $hx) (local.get $px)) (i32.lt_s (local.get $hy) (local.get $py))))
              (then
                (local.set $j (i32.add (local.get $j) (i32.const 1)))
                (br $adv)
              )
            )
          )
        )

        ;; Check if pts[i] == hull[j]
        (if (i32.and (i32.lt_u (local.get $j) (local.get $m))
                     (i64.eq (i64.load (local.get $pi))
                             (i64.load (i32.add (local.get $sorted_hull) (i32.shl (local.get $j) (i32.const 3))))))
          (then
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
          )
          (else
            (i64.store (i32.add (local.get $dst) (i32.shl (local.get $out) (i32.const 3))) (i64.load (local.get $pi)))
            (local.set $out (i32.add (local.get $out) (i32.const 1)))
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
    (local.get $out)
  )

  ;; --------------------------------------------------------------------------
  ;; Sort -> dedup -> Andrew's monotone chain -> verify & hash helper
  ;; --------------------------------------------------------------------------
  (func $solve_hull_instance (param $n i32) (param $acc i64) (result i64)
    (local $u i32)
    (local $m i32)
    (call $sort_points (global.get $PTS_A) (global.get $TMP_BUF) (local.get $n))
    (local.set $u (call $dedup_points (global.get $PTS_A) (local.get $n)))
    (local.set $m (call $monotone_chain_hull (global.get $PTS_A) (local.get $u) (global.get $HULL_BUF)))
    (call $verify_and_hash_hull (global.get $HULL_BUF) (local.get $m) (local.get $acc))
  )

  ;; --------------------------------------------------------------------------
  ;; Convex hull onion peeling: peel up to 12 nested convex layers
  ;; --------------------------------------------------------------------------
  (func $run_onion_peeling (param $n i32) (param $seed i32) (param $acc i64) (result i64)
    (local $layer i32)
    (local $cur_n i32)
    (local $m i32)

    (call $gen_uniform_square (global.get $PTS_A) (local.get $n) (local.get $seed))
    (call $sort_points (global.get $PTS_A) (global.get $TMP_BUF) (local.get $n))
    (local.set $cur_n (call $dedup_points (global.get $PTS_A) (local.get $n)))

    (local.set $layer (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $layer) (i32.const 12)))
        (br_if $done (i32.lt_u (local.get $cur_n) (i32.const 3)))
        (local.set $m (call $monotone_chain_hull (global.get $PTS_A) (local.get $cur_n) (global.get $HULL_BUF)))
        (local.set $acc (call $verify_and_hash_hull (global.get $HULL_BUF) (local.get $m) (local.get $acc)))

        ;; Sort hull vertices into REM_BUF? Copy hull to REM_BUF, sort using TMP_BUF, then filter PTS_A -> TMP_BUF -> PTS_A
        (call $copy_pts (global.get $REM_BUF) (global.get $HULL_BUF) (local.get $m))
        (call $sort_points (global.get $REM_BUF) (global.get $TMP_BUF) (local.get $m))
        (local.set $cur_n (call $filter_out_sorted (global.get $PTS_A) (local.get $cur_n) (global.get $REM_BUF) (local.get $m) (global.get $TMP_BUF)))
        (call $copy_pts (global.get $PTS_A) (global.get $TMP_BUF) (local.get $cur_n))

        (local.set $layer (i32.add (local.get $layer) (i32.const 1)))
        (br $loop)
      )
    )
    (local.get $acc)
  )

  ;; --------------------------------------------------------------------------
  ;; Benchmark entry point: pure, idempotent, zero imports, returns u64
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $acc i64)
    (local $n i32)
    (local.set $acc (i64.const 0x811c9dc5a9f3e217))

    ;; 1. Uniform square point clouds (N = 4096, 3 seeds)
    (call $gen_uniform_square (global.get $PTS_A) (i32.const 4096) (i32.const 0x12345678))
    (local.set $acc (call $solve_hull_instance (i32.const 4096) (local.get $acc)))
    (call $gen_uniform_square (global.get $PTS_A) (i32.const 4096) (i32.const 0x9abcdef1))
    (local.set $acc (call $solve_hull_instance (i32.const 4096) (local.get $acc)))
    (call $gen_uniform_square (global.get $PTS_A) (i32.const 4096) (i32.const 0x31415926))
    (local.set $acc (call $solve_hull_instance (i32.const 4096) (local.get $acc)))

    ;; 2. Noisy ellipse/ring distributions (N = 2048, 3 seeds — high hull vertex counts)
    (call $gen_noisy_ring (global.get $PTS_A) (i32.const 2048) (i32.const 0x27182818))
    (local.set $acc (call $solve_hull_instance (i32.const 2048) (local.get $acc)))
    (call $gen_noisy_ring (global.get $PTS_A) (i32.const 2048) (i32.const 0x16180339))
    (local.set $acc (call $solve_hull_instance (i32.const 2048) (local.get $acc)))
    (call $gen_noisy_ring (global.get $PTS_A) (i32.const 2048) (i32.const 0xdeadbeef))
    (local.set $acc (call $solve_hull_instance (i32.const 2048) (local.get $acc)))

    ;; 3. Collinear integer grid with duplicates (32x32 + 256 dups = 1280 pts)
    (local.set $n (call $gen_collinear_grid (global.get $PTS_A) (i32.const 32) (i32.const 0xcafebabe)))
    (local.set $acc (call $solve_hull_instance (local.get $n) (local.get $acc)))
    (local.set $n (call $gen_collinear_grid (global.get $PTS_A) (i32.const 48) (i32.const 0xfeedface)))
    (local.set $acc (call $solve_hull_instance (local.get $n) (local.get $acc)))

    ;; 4. Clustered Gaussian-like blobs (N = 4096, 2 seeds)
    (call $gen_clustered_blobs (global.get $PTS_A) (i32.const 4096) (i32.const 0x55aa55aa))
    (local.set $acc (call $solve_hull_instance (i32.const 4096) (local.get $acc)))
    (call $gen_clustered_blobs (global.get $PTS_A) (i32.const 4096) (i32.const 0x77cc33ee))
    (local.set $acc (call $solve_hull_instance (i32.const 4096) (local.get $acc)))

    ;; 5. Convex hull onion peeling (12 nested layers on N = 1536 points)
    (local.set $acc (call $run_onion_peeling (i32.const 1536) (i32.const 0x42424242) (local.get $acc)))

    (local.get $acc)
  )
)
