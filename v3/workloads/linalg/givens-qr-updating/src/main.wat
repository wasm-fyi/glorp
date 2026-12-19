;; Rank-1 QR Factorization Update, Column Delete/Append, and Row Append/Downdate
;; Handwritten Wasm 3.0 WAT using:
;;   - simd128 (f64x2 vectorized row rotations & dot products)
;;   - relaxed-simd (f64x2.relaxed_madd, f64x2.relaxed_nmadd)
;;   - tail-call (return_call for bottom-up/top-down Givens & downdate sweeps)
;;   - extended-const (arithmetic constant expressions for matrix/vector layout offsets)
(module
  (memory (export "memory") 2)

  ;; Extended-const layout constants for N = 16 f64 matrices (128 bytes/row, 2048 bytes/matrix)
  (global $N i32 (i32.const 16))
  (global $ROW_BYTES i32 (i32.mul (i32.const 16) (i32.const 8)))
  (global $BASE_A i32 (i32.const 0))
  (global $BASE_QT i32 (i32.mul (i32.const 1) (i32.mul (i32.const 16) (i32.const 128))))
  (global $BASE_R i32 (i32.mul (i32.const 2) (i32.mul (i32.const 16) (i32.const 128))))
  (global $BASE_U i32 (i32.add (i32.mul (i32.const 3) (i32.const 2048)) (i32.const 0)))
  (global $BASE_V i32 (i32.add (i32.mul (i32.const 3) (i32.const 2048)) (i32.const 128)))
  (global $BASE_W i32 (i32.add (i32.mul (i32.const 3) (i32.const 2048)) (i32.const 256)))
  (global $BASE_X i32 (i32.add (i32.mul (i32.const 3) (i32.const 2048)) (i32.const 384)))
  (global $BASE_TMP i32 (i32.add (i32.mul (i32.const 3) (i32.const 2048)) (i32.const 512)))
  (global $BASE_G i32 (i32.add (i32.mul (i32.const 3) (i32.const 2048)) (i32.const 640)))

  ;; Deterministic SplitMix64 PRNG state (reset at start of every benchmark() call)
  (global $rng_state (mut i64) (i64.const 0))

  (func $next_u64 (result i64)
    (local $z i64)
    (global.set $rng_state (i64.add (global.get $rng_state) (i64.const 0x9e3779b97f4a7c15)))
    (local.set $z (global.get $rng_state))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31))))

  ;; Uniform f64 in [-1.0, 1.0)
  (func $next_f64 (result f64)
    (local $u i64)
    (local.set $u (i64.shr_u (call $next_u64) (i64.const 11)))
    (f64.sub
      (f64.mul (f64.convert_i64_u (local.get $u)) (f64.const 0x1p-52))
      (f64.const 1.0)))

  ;; Element address helper: base + row*128 + col*8
  (func $mat_addr (param $base i32) (param $r i32) (param $c i32) (result i32)
    (i32.add
      (local.get $base)
      (i32.add (i32.shl (local.get $r) (i32.const 7)) (i32.shl (local.get $c) (i32.const 3)))))

  ;; Compute orthogonal Givens rotation (c, s) such that:
  ;;   [ c  s ] [ a ] = [ r ]
  ;;   [-s  c ] [ b ]   [ 0 ]
  (func $givens_cs (param $a f64) (param $b f64) (result f64 f64)
    (local $t f64)
    (local $u f64)
    (local $c f64)
    (local $s f64)
    (if (f64.eq (local.get $b) (f64.const 0.0))
      (then
        (return (f64.const 1.0) (f64.const 0.0))))
    (if (f64.gt (f64.abs (local.get $b)) (f64.abs (local.get $a)))
      (then
        (local.set $t (f64.div (local.get $a) (local.get $b)))
        (local.set $u (f64.sqrt (f64.add (f64.const 1.0) (f64.mul (local.get $t) (local.get $t)))))
        (local.set $s (f64.div (f64.const 1.0) (local.get $u)))
        (local.set $c (f64.mul (local.get $t) (local.get $s)))
        (return (local.get $c) (local.get $s))))
    (local.set $t (f64.div (local.get $b) (local.get $a)))
    (local.set $u (f64.sqrt (f64.add (f64.const 1.0) (f64.mul (local.get $t) (local.get $t)))))
    (local.set $c (f64.div (f64.const 1.0) (local.get $u)))
    (local.set $s (f64.mul (local.get $t) (local.get $c)))
    (local.get $c)
    (local.get $s))

  ;; Apply Givens [[c, s], [-s, c]] to two 16-element f64 rows at p1 and p2 using f64x2 relaxed-SIMD
  (func $apply_givens_rows_ptr (param $p1 i32) (param $p2 i32) (param $c f64) (param $s f64) (param $col_even i32)
    (local $vc v128)
    (local $vs v128)
    (local $off i32)
    (local $v1 v128)
    (local $v2 v128)
    (local $n1 v128)
    (local $n2 v128)
    (local.set $vc (f64x2.splat (local.get $c)))
    (local.set $vs (f64x2.splat (local.get $s)))
    (local.set $off (i32.shl (i32.and (local.get $col_even) (i32.const -2)) (i32.const 3)))
    (loop $L
      (local.set $v1 (v128.load (i32.add (local.get $p1) (local.get $off))))
      (local.set $v2 (v128.load (i32.add (local.get $p2) (local.get $off))))
      ;; n1 = c * v1 + s * v2
      (local.set $n1 (f64x2.relaxed_madd (local.get $vc) (local.get $v1) (f64x2.mul (local.get $vs) (local.get $v2))))
      ;; n2 = -s * v1 + c * v2
      (local.set $n2 (f64x2.relaxed_nmadd (local.get $vs) (local.get $v1) (f64x2.mul (local.get $vc) (local.get $v2))))
      (v128.store (i32.add (local.get $p1) (local.get $off)) (local.get $n1))
      (v128.store (i32.add (local.get $p2) (local.get $off)) (local.get $n2))
      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (br_if $L (i32.lt_u (local.get $off) (global.get $ROW_BYTES)))))

  ;; Vectorized dot product of two 16-element f64 vectors using f64x2.relaxed_madd
  (func $dot16 (param $p1 i32) (param $p2 i32) (result f64)
    (local $acc v128)
    (local $off i32)
    (local.set $acc (f64x2.splat (f64.const 0.0)))
    (local.set $off (i32.const 0))
    (loop $L
      (local.set $acc
        (f64x2.relaxed_madd
          (v128.load (i32.add (local.get $p1) (local.get $off)))
          (v128.load (i32.add (local.get $p2) (local.get $off)))
          (local.get $acc)))
      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (br_if $L (i32.lt_u (local.get $off) (global.get $ROW_BYTES))))
    (f64.add (f64x2.extract_lane 0 (local.get $acc)) (f64x2.extract_lane 1 (local.get $acc))))

  ;; Compute y = QT * x (both length 16)
  (func $matvec_qt (param $x_ptr i32) (param $y_ptr i32)
    (local $r i32)
    (local.set $r (i32.const 0))
    (loop $L
      (f64.store
        (i32.add (local.get $y_ptr) (i32.shl (local.get $r) (i32.const 3)))
        (call $dot16
          (i32.add (global.get $BASE_QT) (i32.shl (local.get $r) (i32.const 7)))
          (local.get $x_ptr)))
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $r) (global.get $N)))))

  ;; Tail-recursive bottom-up Givens sweep for rank-1 update: reduces w[k+1] -> 0 for k = N-2 .. 0
  (func $sweep_up_w (param $k i32)
    (local $a f64)
    (local $b f64)
    (local $c f64)
    (local $s f64)
    (local $pk i32)
    (local $pk1 i32)
    (local.set $pk (i32.add (global.get $BASE_W) (i32.shl (local.get $k) (i32.const 3))))
    (local.set $pk1 (i32.add (local.get $pk) (i32.const 8)))
    (local.set $a (f64.load (local.get $pk)))
    (local.set $b (f64.load (local.get $pk1)))
    (call $givens_cs (local.get $a) (local.get $b))
    (local.set $s)
    (local.set $c)
    ;; Update w[k], w[k+1] = 0
    (f64.store (local.get $pk) (f64.add (f64.mul (local.get $c) (local.get $a)) (f64.mul (local.get $s) (local.get $b))))
    (f64.store (local.get $pk1) (f64.const 0.0))
    ;; Rotate rows (k, k+1) of R (from col k) and QT (from col 0)
    (call $apply_givens_rows_ptr
      (i32.add (global.get $BASE_R) (i32.shl (local.get $k) (i32.const 7)))
      (i32.add (global.get $BASE_R) (i32.shl (i32.add (local.get $k) (i32.const 1)) (i32.const 7)))
      (local.get $c) (local.get $s) (local.get $k))
    (call $apply_givens_rows_ptr
      (i32.add (global.get $BASE_QT) (i32.shl (local.get $k) (i32.const 7)))
      (i32.add (global.get $BASE_QT) (i32.shl (i32.add (local.get $k) (i32.const 1)) (i32.const 7)))
      (local.get $c) (local.get $s) (i32.const 0))
    (if (i32.gt_s (local.get $k) (i32.const 0))
      (then
        (return_call $sweep_up_w (i32.sub (local.get $k) (i32.const 1))))))

  ;; Tail-recursive top-down Hessenberg-to-triangular Givens chase: zeros R[k+1, k] for k = start .. N-2
  (func $sweep_down_hess (param $k i32)
    (local $a f64)
    (local $b f64)
    (local $c f64)
    (local $s f64)
    (if (i32.ge_u (local.get $k) (i32.const 15))
      (then (return)))
    (local.set $a (f64.load (call $mat_addr (global.get $BASE_R) (local.get $k) (local.get $k))))
    (local.set $b (f64.load (call $mat_addr (global.get $BASE_R) (i32.add (local.get $k) (i32.const 1)) (local.get $k))))
    (call $givens_cs (local.get $a) (local.get $b))
    (local.set $s)
    (local.set $c)
    (call $apply_givens_rows_ptr
      (i32.add (global.get $BASE_R) (i32.shl (local.get $k) (i32.const 7)))
      (i32.add (global.get $BASE_R) (i32.shl (i32.add (local.get $k) (i32.const 1)) (i32.const 7)))
      (local.get $c) (local.get $s) (local.get $k))
    (f64.store (call $mat_addr (global.get $BASE_R) (i32.add (local.get $k) (i32.const 1)) (local.get $k)) (f64.const 0.0))
    (call $apply_givens_rows_ptr
      (i32.add (global.get $BASE_QT) (i32.shl (local.get $k) (i32.const 7)))
      (i32.add (global.get $BASE_QT) (i32.shl (i32.add (local.get $k) (i32.const 1)) (i32.const 7)))
      (local.get $c) (local.get $s) (i32.const 0))
    (return_call $sweep_down_hess (i32.add (local.get $k) (i32.const 1))))

  ;; Enforce positive diagonal on R only (used after R-only append/downdate where QT is unchanged)
  (func $canonicalize_r_only
    (local $r i32)
    (local $off i32)
    (local $pr i32)
    (local $neg v128)
    (local.set $neg (f64x2.splat (f64.const -1.0)))
    (local.set $r (i32.const 0))
    (loop $rows
      (if (f64.lt (f64.load (call $mat_addr (global.get $BASE_R) (local.get $r) (local.get $r))) (f64.const 0.0))
        (then
          (local.set $pr (i32.add (global.get $BASE_R) (i32.shl (local.get $r) (i32.const 7))))
          (local.set $off (i32.const 0))
          (loop $cols
            (v128.store (i32.add (local.get $pr) (local.get $off))
              (f64x2.mul (v128.load (i32.add (local.get $pr) (local.get $off))) (local.get $neg)))
            (local.set $off (i32.add (local.get $off) (i32.const 16)))
            (br_if $cols (i32.lt_u (local.get $off) (global.get $ROW_BYTES))))))
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (br_if $rows (i32.lt_u (local.get $r) (global.get $N)))))

  ;; Enforce positive diagonal on R (flipping corresponding row of R and QT) so QR is canonical
  (func $canonicalize_signs
    (local $r i32)
    (local $off i32)
    (local $pr i32)
    (local $pq i32)
    (local $neg v128)
    (local.set $neg (f64x2.splat (f64.const -1.0)))
    (local.set $r (i32.const 0))
    (loop $rows
      (if (f64.lt (f64.load (call $mat_addr (global.get $BASE_R) (local.get $r) (local.get $r))) (f64.const 0.0))
        (then
          (local.set $pr (i32.add (global.get $BASE_R) (i32.shl (local.get $r) (i32.const 7))))
          (local.set $pq (i32.add (global.get $BASE_QT) (i32.shl (local.get $r) (i32.const 7))))
          (local.set $off (i32.const 0))
          (loop $cols
            (v128.store (i32.add (local.get $pr) (local.get $off))
              (f64x2.mul (v128.load (i32.add (local.get $pr) (local.get $off))) (local.get $neg)))
            (v128.store (i32.add (local.get $pq) (local.get $off))
              (f64x2.mul (v128.load (i32.add (local.get $pq) (local.get $off))) (local.get $neg)))
            (local.set $off (i32.add (local.get $off) (i32.const 16)))
            (br_if $cols (i32.lt_u (local.get $off) (global.get $ROW_BYTES))))))
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (br_if $rows (i32.lt_u (local.get $r) (global.get $N)))))

  ;; Initial matrix generation + full Givens QR factorization
  (func $init_qr
    (local $r i32)
    (local $c i32)
    (local $val f64)
    (local $a f64)
    (local $b f64)
    (local $gc f64)
    (local $gs f64)
    ;; Fill A and R, set QT = I
    (local.set $r (i32.const 0))
    (loop $init_r
      (local.set $c (i32.const 0))
      (loop $init_c
        (local.set $val (f64.mul (call $next_f64) (f64.const 0.45)))
        (if (i32.eq (local.get $r) (local.get $c))
          (then (local.set $val (f64.add (local.get $val) (f64.const 5.5)))))
        (f64.store (call $mat_addr (global.get $BASE_A) (local.get $r) (local.get $c)) (local.get $val))
        (f64.store (call $mat_addr (global.get $BASE_R) (local.get $r) (local.get $c)) (local.get $val))
        (f64.store (call $mat_addr (global.get $BASE_QT) (local.get $r) (local.get $c))
          (select (f64.const 1.0) (f64.const 0.0) (i32.eq (local.get $r) (local.get $c))))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (br_if $init_c (i32.lt_u (local.get $c) (global.get $N))))
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (br_if $init_r (i32.lt_u (local.get $r) (global.get $N))))

    ;; Eliminate subdiagonal entries column by column
    (local.set $c (i32.const 0))
    (loop $fac_c
      (local.set $r (i32.add (local.get $c) (i32.const 1)))
      (block $done_r
        (loop $fac_r
          (br_if $done_r (i32.ge_u (local.get $r) (global.get $N)))
          (local.set $a (f64.load (call $mat_addr (global.get $BASE_R) (local.get $c) (local.get $c))))
          (local.set $b (f64.load (call $mat_addr (global.get $BASE_R) (local.get $r) (local.get $c))))
          (call $givens_cs (local.get $a) (local.get $b))
          (local.set $gs)
          (local.set $gc)
          (call $apply_givens_rows_ptr
            (i32.add (global.get $BASE_R) (i32.shl (local.get $c) (i32.const 7)))
            (i32.add (global.get $BASE_R) (i32.shl (local.get $r) (i32.const 7)))
            (local.get $gc) (local.get $gs) (local.get $c))
          (f64.store (call $mat_addr (global.get $BASE_R) (local.get $r) (local.get $c)) (f64.const 0.0))
          (call $apply_givens_rows_ptr
            (i32.add (global.get $BASE_QT) (i32.shl (local.get $c) (i32.const 7)))
            (i32.add (global.get $BASE_QT) (i32.shl (local.get $r) (i32.const 7)))
            (local.get $gc) (local.get $gs) (i32.const 0))
          (local.set $r (i32.add (local.get $r) (i32.const 1)))
          (br $fac_r)))
      (local.set $c (i32.add (local.get $c) (i32.const 1)))
      (br_if $fac_c (i32.lt_u (local.get $c) (i32.const 15))))
    (call $canonicalize_signs))

  ;; Rank-1 QR update: A <- A + u * v^T (O(n^2))
  (func $rank1_update
    (local $r i32)
    (local $off i32)
    (local $vu v128)
    (local $vw0 v128)
    (local $pa i32)
    ;; 1. Update reference A <- A + u * v^T using relaxed_madd
    (local.set $r (i32.const 0))
    (loop $upd_a_r
      (local.set $vu (f64x2.splat (f64.load (i32.add (global.get $BASE_U) (i32.shl (local.get $r) (i32.const 3))))))
      (local.set $pa (i32.add (global.get $BASE_A) (i32.shl (local.get $r) (i32.const 7))))
      (local.set $off (i32.const 0))
      (loop $upd_a_c
        (v128.store (i32.add (local.get $pa) (local.get $off))
          (f64x2.relaxed_madd
            (local.get $vu)
            (v128.load (i32.add (global.get $BASE_V) (local.get $off)))
            (v128.load (i32.add (local.get $pa) (local.get $off)))))
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br_if $upd_a_c (i32.lt_u (local.get $off) (global.get $ROW_BYTES))))
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (br_if $upd_a_r (i32.lt_u (local.get $r) (global.get $N))))

    ;; 2. w = Q^T * u
    (call $matvec_qt (global.get $BASE_U) (global.get $BASE_W))

    ;; 3. Bottom-up tail-recursive Givens sweep reducing w to w[0] * e_0
    (call $sweep_up_w (i32.const 14))

    ;; 4. R[0, :] += w[0] * v[:]
    (local.set $vw0 (f64x2.splat (f64.load (global.get $BASE_W))))
    (local.set $off (i32.const 0))
    (loop $add_r0
      (v128.store (i32.add (global.get $BASE_R) (local.get $off))
        (f64x2.relaxed_madd
          (local.get $vw0)
          (v128.load (i32.add (global.get $BASE_V) (local.get $off)))
          (v128.load (i32.add (global.get $BASE_R) (local.get $off)))))
      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (br_if $add_r0 (i32.lt_u (local.get $off) (global.get $ROW_BYTES))))

    ;; 5. Top-down tail-recursive Hessenberg Givens sweep restoring upper-triangular R
    (call $sweep_down_hess (i32.const 0))
    (call $canonicalize_signs))

  ;; Column delete at col_idx + append new column x at col 15 (O(n^2))
  (func $col_delete_append (param $del_col i32)
    (local $r i32)
    (local $c i32)
    ;; Compute w = Q^T * x (new rightmost column of R)
    (call $matvec_qt (global.get $BASE_X) (global.get $BASE_W))

    ;; Shift columns [del_col+1 .. 15] left in A and R, place x in A[:,15] and w in R[:,15]
    (local.set $r (i32.const 0))
    (loop $shift_r
      (local.set $c (local.get $del_col))
      (block $done_c
        (loop $shift_c
          (br_if $done_c (i32.ge_u (local.get $c) (i32.const 15)))
          (f64.store (call $mat_addr (global.get $BASE_A) (local.get $r) (local.get $c))
            (f64.load (call $mat_addr (global.get $BASE_A) (local.get $r) (i32.add (local.get $c) (i32.const 1)))))
          (f64.store (call $mat_addr (global.get $BASE_R) (local.get $r) (local.get $c))
            (f64.load (call $mat_addr (global.get $BASE_R) (local.get $r) (i32.add (local.get $c) (i32.const 1)))))
          (local.set $c (i32.add (local.get $c) (i32.const 1)))
          (br $shift_c)))
      (f64.store (call $mat_addr (global.get $BASE_A) (local.get $r) (i32.const 15))
        (f64.load (i32.add (global.get $BASE_X) (i32.shl (local.get $r) (i32.const 3)))))
      (f64.store (call $mat_addr (global.get $BASE_R) (local.get $r) (i32.const 15))
        (f64.load (i32.add (global.get $BASE_W) (i32.shl (local.get $r) (i32.const 3)))))
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (br_if $shift_r (i32.lt_u (local.get $r) (global.get $N))))

    ;; Chase subdiagonal bulge from del_col to 14 via tail-call Givens sweep
    (call $sweep_down_hess (local.get $del_col))
    (call $canonicalize_signs))

  ;; Tail-recursive row append sweep: eliminates appended row in BASE_TMP against rows k=0..15 of R
  (func $row_append_sweep (param $k i32)
    (local $a f64)
    (local $b f64)
    (local $c f64)
    (local $s f64)
    (if (i32.ge_u (local.get $k) (global.get $N))
      (then (return)))
    (local.set $a (f64.load (call $mat_addr (global.get $BASE_R) (local.get $k) (local.get $k))))
    (local.set $b (f64.load (i32.add (global.get $BASE_TMP) (i32.shl (local.get $k) (i32.const 3)))))
    (call $givens_cs (local.get $a) (local.get $b))
    (local.set $s)
    (local.set $c)
    (call $apply_givens_rows_ptr
      (i32.add (global.get $BASE_R) (i32.shl (local.get $k) (i32.const 7)))
      (global.get $BASE_TMP)
      (local.get $c) (local.get $s) (local.get $k))
    (f64.store (i32.add (global.get $BASE_TMP) (i32.shl (local.get $k) (i32.const 3))) (f64.const 0.0))
    (return_call $row_append_sweep (i32.add (local.get $k) (i32.const 1))))

  ;; Tail-recursive downdate rotation construction: reduces [a; rho] -> [0; 1] storing (c_k, s_k) in BASE_G
  (func $downdate_build_rot (param $k i32) (param $rho f64)
    (local $ak f64)
    (local $r f64)
    (local $c f64)
    (local $s f64)
    (local $gp i32)
    (local.set $ak (f64.load (i32.add (global.get $BASE_W) (i32.shl (local.get $k) (i32.const 3)))))
    (local.set $r (f64.sqrt (f64.add (f64.mul (local.get $rho) (local.get $rho)) (f64.mul (local.get $ak) (local.get $ak)))))
    (if (f64.eq (local.get $r) (f64.const 0.0))
      (then
        (local.set $c (f64.const 1.0))
        (local.set $s (f64.const 0.0)))
      (else
        (local.set $c (f64.div (local.get $rho) (local.get $r)))
        (local.set $s (f64.div (local.get $ak) (local.get $r)))))
    (local.set $gp (i32.add (global.get $BASE_G) (i32.shl (local.get $k) (i32.const 4))))
    (f64.store (local.get $gp) (local.get $c))
    (f64.store (i32.add (local.get $gp) (i32.const 8)) (local.get $s))
    (if (i32.gt_s (local.get $k) (i32.const 0))
      (then
        (return_call $downdate_build_rot (i32.sub (local.get $k) (i32.const 1)) (local.get $r)))))

  ;; Tail-recursive downdate application: applies [[c, -s], [s, c]] to (R[k,:], BASE_TMP) for k=15..0
  ;; Uses apply_givens_rows_ptr with (c, -s) since [[c, -s], [s, c]] == [[c, (-s)], [-(-s), c]]!
  (func $downdate_apply_rot (param $k i32)
    (local $gp i32)
    (local $c f64)
    (local $s f64)
    (local.set $gp (i32.add (global.get $BASE_G) (i32.shl (local.get $k) (i32.const 4))))
    (local.set $c (f64.load (local.get $gp)))
    (local.set $s (f64.load (i32.add (local.get $gp) (i32.const 8))))
    (call $apply_givens_rows_ptr
      (i32.add (global.get $BASE_R) (i32.shl (local.get $k) (i32.const 7)))
      (global.get $BASE_TMP)
      (local.get $c) (f64.neg (local.get $s)) (local.get $k))
    (if (i32.gt_s (local.get $k) (i32.const 0))
      (then
        (return_call $downdate_apply_rot (i32.sub (local.get $k) (i32.const 1))))))

  ;; Append row x^T to R (R^T R <- R^T R + x x^T) then exact LINPACK/Stewart downdate back to R,
  ;; returning the downdate recovery error ||recovered_x - x||_2
  (func $row_append_then_downdate (result f64)
    (local $i i32)
    (local $j i32)
    (local $sum f64)
    (local $norm2 f64)
    (local $rho f64)
    (local $err2 f64)
    (local $diff f64)
    (local $off i32)

    ;; Copy x into BASE_TMP and eliminate via Givens row append sweep
    (local.set $off (i32.const 0))
    (loop $cp_x
      (v128.store (i32.add (global.get $BASE_TMP) (local.get $off))
        (v128.load (i32.add (global.get $BASE_X) (local.get $off))))
      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (br_if $cp_x (i32.lt_u (local.get $off) (global.get $ROW_BYTES))))
    (call $row_append_sweep (i32.const 0))

    ;; Forward substitution: solve R^T * w = x
    (local.set $norm2 (f64.const 0.0))
    (local.set $i (i32.const 0))
    (loop $fwd_i
      (local.set $sum (f64.load (i32.add (global.get $BASE_X) (i32.shl (local.get $i) (i32.const 3)))))
      (local.set $j (i32.const 0))
      (block $done_j
        (loop $fwd_j
          (br_if $done_j (i32.ge_u (local.get $j) (local.get $i)))
          (local.set $sum
            (f64.sub
              (local.get $sum)
              (f64.mul
                (f64.load (call $mat_addr (global.get $BASE_R) (local.get $j) (local.get $i)))
                (f64.load (i32.add (global.get $BASE_W) (i32.shl (local.get $j) (i32.const 3)))))))
          (local.set $j (i32.add (local.get $j) (i32.const 1)))
          (br $fwd_j)))
      (local.set $sum (f64.div (local.get $sum) (f64.load (call $mat_addr (global.get $BASE_R) (local.get $i) (local.get $i)))))
      (f64.store (i32.add (global.get $BASE_W) (i32.shl (local.get $i) (i32.const 3))) (local.get $sum))
      (local.set $norm2 (f64.add (local.get $norm2) (f64.mul (local.get $sum) (local.get $sum))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $fwd_i (i32.lt_u (local.get $i) (global.get $N))))

    ;; rho = sqrt(max(1e-15, 1 - ||w||^2))
    (local.set $rho (f64.sqrt (f64.max (f64.const 1e-15) (f64.sub (f64.const 1.0) (local.get $norm2)))))

    ;; Build downdate rotations k = 15..0
    (call $downdate_build_rot (i32.const 15) (local.get $rho))

    ;; Zero BASE_TMP and apply downdate rotations k = 15..0
    (local.set $off (i32.const 0))
    (loop $zero_tmp
      (v128.store (i32.add (global.get $BASE_TMP) (local.get $off)) (f64x2.splat (f64.const 0.0)))
      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (br_if $zero_tmp (i32.lt_u (local.get $off) (global.get $ROW_BYTES))))
    (call $downdate_apply_rot (i32.const 15))
    (call $canonicalize_r_only)

    ;; Measure ||BASE_TMP - BASE_X||_2 (should be ~1e-14)
    (local.set $err2 (f64.const 0.0))
    (local.set $i (i32.const 0))
    (loop $chk
      (local.set $diff
        (f64.sub
          (f64.load (i32.add (global.get $BASE_TMP) (i32.shl (local.get $i) (i32.const 3))))
          (f64.load (i32.add (global.get $BASE_X) (i32.shl (local.get $i) (i32.const 3))))))
      (local.set $err2 (f64.add (local.get $err2) (f64.mul (local.get $diff) (local.get $diff))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $chk (i32.lt_u (local.get $i) (global.get $N))))
    (f64.sqrt (local.get $err2)))

  ;; Compute orthogonality residual ||Q^T Q - I||_F and reconstruction residual ||Q R - A||_F
  (func $verify_residuals (result f64 f64)
    (local $i i32)
    (local $j i32)
    (local $k i32)
    (local $ortho2 f64)
    (local $recon2 f64)
    (local $d f64)
    (local $sum f64)
    (local.set $ortho2 (f64.const 0.0))
    (local.set $recon2 (f64.const 0.0))

    (local.set $i (i32.const 0))
    (loop $vi
      (local.set $j (i32.const 0))
      (loop $vj
        ;; (Q^T Q)[i, j] = dot(QT[i,:], QT[j,:])
        (local.set $d
          (f64.sub
            (call $dot16
              (i32.add (global.get $BASE_QT) (i32.shl (local.get $i) (i32.const 7)))
              (i32.add (global.get $BASE_QT) (i32.shl (local.get $j) (i32.const 7))))
            (select (f64.const 1.0) (f64.const 0.0) (i32.eq (local.get $i) (local.get $j)))))
        (local.set $ortho2 (f64.add (local.get $ortho2) (f64.mul (local.get $d) (local.get $d))))

        ;; (Q R)[i, j] = sum_k Q[i, k] * R[k, j] = sum_k QT[k, i] * R[k, j]
        (local.set $sum (f64.const 0.0))
        (local.set $k (i32.const 0))
        (loop $vk
          (local.set $sum
            (f64.add
              (local.get $sum)
              (f64.mul
                (f64.load (call $mat_addr (global.get $BASE_QT) (local.get $k) (local.get $i)))
                (f64.load (call $mat_addr (global.get $BASE_R) (local.get $k) (local.get $j))))))
          (local.set $k (i32.add (local.get $k) (i32.const 1)))
          (br_if $vk (i32.le_u (local.get $k) (local.get $j))))
        (local.set $d (f64.sub (local.get $sum) (f64.load (call $mat_addr (global.get $BASE_A) (local.get $i) (local.get $j)))))
        (local.set $recon2 (f64.add (local.get $recon2) (f64.mul (local.get $d) (local.get $d))))

        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br_if $vj (i32.lt_u (local.get $j) (global.get $N))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $vi (i32.lt_u (local.get $i) (global.get $N))))

    (f64.sqrt (local.get $ortho2))
    (f64.sqrt (local.get $recon2)))

  ;; FNV-1a 64-bit mix helper
  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211)))

  ;; Quantize f64 to fixed-point i64 (1e5 scale) for deterministic cross-runtime checksum
  (func $quant (param $x f64) (result i64)
    (i64.trunc_f64_s (f64.floor (f64.add (f64.mul (local.get $x) (f64.const 100000.0)) (f64.const 0.5)))))

  (func (export "benchmark") (result i64)
    (local $round i32)
    (local $i i32)
    (local $j i32)
    (local $hash i64)
    (local $down_err f64)
    (local $ortho_err f64)
    (local $recon_err f64)
    (local $ok_flags i64)

    ;; Reset deterministic PRNG so every invocation is 100% idempotent
    (global.set $rng_state (i64.const 0x20260719517cc1b7))
    (local.set $hash (i64.const 14695981039346656037))
    (local.set $ok_flags (i64.const 0))

    (call $init_qr)

    ;; Run 24 rounds of rank-1 updates, column delete+append, and row append+downdate
    (local.set $round (i32.const 0))
    (loop $rounds
      ;; Generate rank-1 vectors u, v
      (local.set $i (i32.const 0))
      (loop $gen_uv
        (f64.store (i32.add (global.get $BASE_U) (i32.shl (local.get $i) (i32.const 3)))
          (f64.mul (call $next_f64) (f64.const 0.35)))
        (f64.store (i32.add (global.get $BASE_V) (i32.shl (local.get $i) (i32.const 3)))
          (f64.mul (call $next_f64) (f64.const 0.35)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $gen_uv (i32.lt_u (local.get $i) (global.get $N))))
      (call $rank1_update)

      ;; Generate column vector x and perform column delete + append
      (local.set $i (i32.const 0))
      (loop $gen_col
        (f64.store (i32.add (global.get $BASE_X) (i32.shl (local.get $i) (i32.const 3)))
          (f64.add
            (f64.mul (call $next_f64) (f64.const 0.4))
            (select (f64.const 4.5) (f64.const 0.0) (i32.eq (local.get $i) (i32.const 15)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $gen_col (i32.lt_u (local.get $i) (global.get $N))))
      (call $col_delete_append (i32.and (local.get $round) (i32.const 15)))

      ;; Generate row vector x and perform Givens row append + LINPACK/Stewart downdate
      (local.set $i (i32.const 0))
      (loop $gen_row
        (f64.store (i32.add (global.get $BASE_X) (i32.shl (local.get $i) (i32.const 3)))
          (f64.mul (call $next_f64) (f64.const 0.6)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $gen_row (i32.lt_u (local.get $i) (global.get $N))))
      (local.set $down_err (call $row_append_then_downdate))

      ;; Every 6 rounds, verify exact QR invariants
      (if (i32.eqz (i32.rem_u (local.get $round) (i32.const 6)))
        (then
          (call $verify_residuals)
          (local.set $recon_err)
          (local.set $ortho_err)
          (if (i32.and
                (f64.lt (local.get $down_err) (f64.const 1e-9))
                (i32.and
                  (f64.lt (local.get $ortho_err) (f64.const 1e-9))
                  (f64.lt (local.get $recon_err) (f64.const 1e-9))))
            (then
              (local.set $ok_flags (i64.add (local.get $ok_flags) (i64.const 1)))))))

      ;; Mix diagonal of R into checksum
      (local.set $i (i32.const 0))
      (loop $mix_diag
        (local.set $hash
          (call $fnv_mix
            (local.get $hash)
            (call $quant (f64.load (call $mat_addr (global.get $BASE_R) (local.get $i) (local.get $i))))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $mix_diag (i32.lt_u (local.get $i) (global.get $N))))

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $rounds (i32.lt_u (local.get $round) (i32.const 24))))

    ;; Final full matrix hash of upper-triangular R and QT + invariant pass counter
    (local.set $i (i32.const 0))
    (loop $fin_i
      (local.set $j (i32.const 0))
      (loop $fin_j
        (if (i32.ge_u (local.get $j) (local.get $i))
          (then
            (local.set $hash
              (call $fnv_mix (local.get $hash)
                (call $quant (f64.load (call $mat_addr (global.get $BASE_R) (local.get $i) (local.get $j))))))))
        (local.set $hash
          (call $fnv_mix (local.get $hash)
            (call $quant (f64.load (call $mat_addr (global.get $BASE_QT) (local.get $i) (local.get $j))))))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br_if $fin_j (i32.lt_u (local.get $j) (global.get $N))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $fin_i (i32.lt_u (local.get $i) (global.get $N))))

    ;; Verify all 4 checkpoints satisfied ||Q^T Q - I|| < 1e-9, ||QR - A|| < 1e-9, ||x_rec - x|| < 1e-9
    (if (i64.ne (local.get $ok_flags) (i64.const 4))
      (then (unreachable)))

    ;; Mix ok_flags (4 when all QR/downdate residuals < 1e-9)
    (call $fnv_mix (local.get $hash) (local.get $ok_flags)))
)
