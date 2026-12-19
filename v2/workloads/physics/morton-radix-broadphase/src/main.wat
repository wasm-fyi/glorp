;; 32-bit Morton-Sorted 8-bit LSD Radix Broadphase Pair Finder (Wasm 2.0 WAT)
;;
;; Memory layout (6 pages = 384 KiB, N = 2048 dynamic 3D AABBs):
;;   0x00000 .. 0x0FFFF : AABB_ORIG   (2048 * 32 B: [minX,minY,minZ,0.0] [maxX,maxY,maxZ,1.0])
;;   0x10000 .. 0x13FFF : PAIRS_A     (2048 * 8 B:  [morton: u32, body_idx: u32])
;;   0x14000 .. 0x17FFF : PAIRS_B     (2048 * 8 B:  radix ping-pong buffer)
;;   0x18000 .. 0x183FF : HIST        (256 * 4 B:   8-bit radix bucket histogram / offsets)
;;   0x18400 .. 0x283FF : AABB_SORTED (2048 * 32 B: Morton-reordered cache-local AABBs)
;;   0x28400 .. 0x303FF : VELOCITIES  (2048 * 16 B: [vx,vy,vz,0.0] for multi-frame advection)

(module
  (memory 6)

  ;; Overlap predicate function signature for reference-types indirect dispatch
  (type $overlap_sig (func (param i32 i32) (result i32)))

  ;; Function table with two distinct SIMD overlap kernels (exact & speculative-margin)
  (table $testers 2 funcref)
  (elem (i32.const 0) $overlap_exact_simd $overlap_margin_simd)

  ;; Constants
  ;; N = 2048 bodies, WORLD_SIZE = 1024.0
  (global $N i32 (i32.const 2048))
  (global $AABB_ORIG i32 (i32.const 0x00000))
  (global $PAIRS_A i32 (i32.const 0x10000))
  (global $PAIRS_B i32 (i32.const 0x14000))
  (global $HIST i32 (i32.const 0x18000))
  (global $AABB_SORTED i32 (i32.const 0x18400))
  (global $VELOCITIES i32 (i32.const 0x28400))

  ;; Multi-value SplitMix64 PRNG step: returns (next_state: i64, output_u32: i32)
  (func $prng_next (param $s i64) (result i64 i32)
    (local $z i64)
    (local.set $s (i64.add (local.get $s) (i64.const 0x9e3779b97f4a7c15)))
    (local.set $z (local.get $s))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30)))
                           (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27)))
                           (i64.const 0x94d049bb133111eb)))
    (local.set $z (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31))))
    (local.get $s)
    (i32.wrap_i64 (local.get $z))
  )

  ;; FNV-1a 64-bit mix helper
  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 1099511628211)
    )
  )

  ;; Expand 10-bit coordinate [0..1023] to 30-bit dilated Morton bits
  (func $expand_bits_10 (param $x i32) (result i32)
    (local.set $x (i32.and (local.get $x) (i32.const 0x3ff)))
    (local.set $x (i32.and (i32.or (local.get $x) (i32.shl (local.get $x) (i32.const 16))) (i32.const 0x030000ff)))
    (local.set $x (i32.and (i32.or (local.get $x) (i32.shl (local.get $x) (i32.const 8)))  (i32.const 0x0300f00f)))
    (local.set $x (i32.and (i32.or (local.get $x) (i32.shl (local.get $x) (i32.const 4)))  (i32.const 0x030c30c3)))
    (local.set $x (i32.and (i32.or (local.get $x) (i32.shl (local.get $x) (i32.const 2)))  (i32.const 0x09249249)))
    (local.get $x)
  )

  ;; Compute 30-bit 3D Morton Z-order code for normalized [0, 1024) centroid (cx, cy, cz)
  (func $morton3d (param $cx f32) (param $cy f32) (param $cz f32) (result i32)
    (local $ix i32)
    (local $iy i32)
    (local $iz i32)
    ;; Clamp to [0, 1023] using saturating float-to-int
    (local.set $ix (i32.trunc_sat_f32_u (f32.min (f32.max (local.get $cx) (f32.const 0.0)) (f32.const 1023.0))))
    (local.set $iy (i32.trunc_sat_f32_u (f32.min (f32.max (local.get $cy) (f32.const 0.0)) (f32.const 1023.0))))
    (local.set $iz (i32.trunc_sat_f32_u (f32.min (f32.max (local.get $cz) (f32.const 0.0)) (f32.const 1023.0))))
    (i32.or
      (i32.or
        (i32.shl (call $expand_bits_10 (local.get $ix)) (i32.const 2))
        (i32.shl (call $expand_bits_10 (local.get $iy)) (i32.const 1))
      )
      (call $expand_bits_10 (local.get $iz))
    )
  )

  ;; Table entry 0: Exact 3D AABB overlap predicate using SIMD128 f32x4.le
  ;; Returns 1 if AABBs at byte offsets $addrA and $addrB overlap in all 3 axes.
  (func $overlap_exact_simd (type $overlap_sig)
    (local $minA v128)
    (local $maxA v128)
    (local $minB v128)
    (local $maxB v128)
    (local.set $minA (v128.load offset=0  (local.get 0)))
    (local.set $maxA (v128.load offset=16 (local.get 0)))
    (local.set $minB (v128.load offset=0  (local.get 1)))
    (local.set $maxB (v128.load offset=16 (local.get 1)))
    ;; Lane 3 holds 0.0 in min and 1.0 in max, so lane 3 comparison is always true!
    (i32x4.all_true
      (v128.and
        (f32x4.le (local.get $minA) (local.get $maxB))
        (f32x4.le (local.get $minB) (local.get $maxA))
      )
    )
  )

  ;; Table entry 1: Speculative margin-expanded (+1.5 units) 3D AABB overlap predicate using SIMD128
  (func $overlap_margin_simd (type $overlap_sig)
    (local $minA v128)
    (local $maxA v128)
    (local $minB v128)
    (local $maxB v128)
    (local $pad v128)
    (local.set $pad (v128.const f32x4 1.5 1.5 1.5 0.0))
    (local.set $minA (f32x4.sub (v128.load offset=0  (local.get 0)) (local.get $pad)))
    (local.set $maxA (f32x4.add (v128.load offset=16 (local.get 0)) (local.get $pad)))
    (local.set $minB (v128.load offset=0  (local.get 1)))
    (local.set $maxB (v128.load offset=16 (local.get 1)))
    (i32x4.all_true
      (v128.and
        (f32x4.le (local.get $minA) (local.get $maxB))
        (f32x4.le (local.get $minB) (local.get $maxA))
      )
    )
  )

  ;; Generate N = 2048 clustered dynamic 3D AABBs + velocities in [0, 1024)^3
  (func $generate_scene (param $seed i64)
    (local $i i32)
    (local $r i32)
    (local $cluster i32)
    (local $baseX f32)
    (local $baseY f32)
    (local $baseZ f32)
    (local $cx f32)
    (local $cy f32)
    (local $cz f32)
    (local $hx f32)
    (local $hy f32)
    (local $hz f32)
    (local $aabb_ptr i32)
    (local $vel_ptr i32)

    (local.set $i (i32.const 0))
    (loop $gen_loop
      (if (i32.lt_u (local.get $i) (global.get $N))
        (then
          ;; Distribute bodies across 16 spatial clusters (4x2x2 grid) for realistic overlap density
          (local.set $cluster (i32.and (local.get $i) (i32.const 15)))
          (local.set $baseX (f32.mul (f32.convert_i32_u (i32.and (local.get $cluster) (i32.const 3))) (f32.const 240.0)))
          (local.set $baseY (f32.mul (f32.convert_i32_u (i32.and (i32.shr_u (local.get $cluster) (i32.const 2)) (i32.const 1))) (f32.const 460.0)))
          (local.set $baseZ (f32.mul (f32.convert_i32_u (i32.shr_u (local.get $cluster) (i32.const 3))) (f32.const 460.0)))

          ;; Random local offset inside cluster using multi-value PRNG
          (call $prng_next (local.get $seed))
          (local.set $r)
          (local.set $seed)
          (local.set $cx (f32.add (local.get $baseX)
            (f32.add (f32.const 40.0)
              (f32.mul (f32.convert_i32_u (i32.and (local.get $r) (i32.const 0x3ff))) (f32.const 0.18)))))
          (local.set $cy (f32.add (local.get $baseY)
            (f32.add (f32.const 40.0)
              (f32.mul (f32.convert_i32_u (i32.and (i32.shr_u (local.get $r) (i32.const 10)) (i32.const 0x3ff))) (f32.const 0.36)))))
          (local.set $cz (f32.add (local.get $baseZ)
            (f32.add (f32.const 40.0)
              (f32.mul (f32.convert_i32_u (i32.and (i32.shr_u (local.get $r) (i32.const 20)) (i32.const 0x3ff))) (f32.const 0.36)))))

          ;; Random half-extents in [3.0, 15.0] and velocities in [-4.0, +4.0]
          (call $prng_next (local.get $seed))
          (local.set $r)
          (local.set $seed)
          (local.set $hx (f32.add (f32.const 3.0) (f32.mul (f32.convert_i32_u (i32.and (local.get $r) (i32.const 255))) (f32.const 0.048))))
          (local.set $hy (f32.add (f32.const 3.0) (f32.mul (f32.convert_i32_u (i32.and (i32.shr_u (local.get $r) (i32.const 8)) (i32.const 255))) (f32.const 0.048))))
          (local.set $hz (f32.add (f32.const 3.0) (f32.mul (f32.convert_i32_u (i32.and (i32.shr_u (local.get $r) (i32.const 16)) (i32.const 255))) (f32.const 0.048))))

          (local.set $aabb_ptr (i32.add (global.get $AABB_ORIG) (i32.shl (local.get $i) (i32.const 5))))
          ;; Store min = [cx-hx, cy-hy, cz-hz, 0.0]
          (f32.store offset=0  (local.get $aabb_ptr) (f32.sub (local.get $cx) (local.get $hx)))
          (f32.store offset=4  (local.get $aabb_ptr) (f32.sub (local.get $cy) (local.get $hy)))
          (f32.store offset=8  (local.get $aabb_ptr) (f32.sub (local.get $cz) (local.get $hz)))
          (f32.store offset=12 (local.get $aabb_ptr) (f32.const 0.0))
          ;; Store max = [cx+hx, cy+hy, cz+hz, 1.0]
          (f32.store offset=16 (local.get $aabb_ptr) (f32.add (local.get $cx) (local.get $hx)))
          (f32.store offset=20 (local.get $aabb_ptr) (f32.add (local.get $cy) (local.get $hy)))
          (f32.store offset=24 (local.get $aabb_ptr) (f32.add (local.get $cz) (local.get $hz)))
          (f32.store offset=28 (local.get $aabb_ptr) (f32.const 1.0))

          ;; Store velocities [vx, vy, vz, 0.0]
          (call $prng_next (local.get $seed))
          (local.set $r)
          (local.set $seed)
          (local.set $vel_ptr (i32.add (global.get $VELOCITIES) (i32.shl (local.get $i) (i32.const 4))))
          (f32.store offset=0  (local.get $vel_ptr) (f32.sub (f32.mul (f32.convert_i32_u (i32.and (local.get $r) (i32.const 255))) (f32.const 0.03125)) (f32.const 4.0)))
          (f32.store offset=4  (local.get $vel_ptr) (f32.sub (f32.mul (f32.convert_i32_u (i32.and (i32.shr_u (local.get $r) (i32.const 8)) (i32.const 255))) (f32.const 0.03125)) (f32.const 4.0)))
          (f32.store offset=8  (local.get $vel_ptr) (f32.sub (f32.mul (f32.convert_i32_u (i32.and (i32.shr_u (local.get $r) (i32.const 16)) (i32.const 255))) (f32.const 0.03125)) (f32.const 4.0)))
          (f32.store offset=12 (local.get $vel_ptr) (f32.const 0.0))

          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $gen_loop)
        )
      )
    )
  )

  ;; Advect all N AABBs by velocity vector using SIMD128 f32x4.add
  (func $advect_bodies
    (local $i i32)
    (local $aabb_ptr i32)
    (local $vel v128)
    (local.set $i (i32.const 0))
    (loop $adv_loop
      (if (i32.lt_u (local.get $i) (global.get $N))
        (then
          (local.set $aabb_ptr (i32.add (global.get $AABB_ORIG) (i32.shl (local.get $i) (i32.const 5))))
          (local.set $vel (v128.load (i32.add (global.get $VELOCITIES) (i32.shl (local.get $i) (i32.const 4)))))
          (v128.store offset=0  (local.get $aabb_ptr) (f32x4.add (v128.load offset=0  (local.get $aabb_ptr)) (local.get $vel)))
          (v128.store offset=16 (local.get $aabb_ptr) (f32x4.add (v128.load offset=16 (local.get $aabb_ptr)) (local.get $vel)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $adv_loop)
        )
      )
    )
  )

  ;; Compute 30-bit Morton codes for all N AABBs into PAIRS_A
  (func $encode_mortons
    (local $i i32)
    (local $aabb_ptr i32)
    (local $pair_ptr i32)
    (local $cx f32)
    (local $cy f32)
    (local $cz f32)
    (local $code i32)

    (local.set $i (i32.const 0))
    (loop $enc_loop
      (if (i32.lt_u (local.get $i) (global.get $N))
        (then
          (local.set $aabb_ptr (i32.add (global.get $AABB_ORIG) (i32.shl (local.get $i) (i32.const 5))))
          (local.set $cx (f32.mul (f32.add (f32.load offset=0 (local.get $aabb_ptr)) (f32.load offset=16 (local.get $aabb_ptr))) (f32.const 0.5)))
          (local.set $cy (f32.mul (f32.add (f32.load offset=4 (local.get $aabb_ptr)) (f32.load offset=20 (local.get $aabb_ptr))) (f32.const 0.5)))
          (local.set $cz (f32.mul (f32.add (f32.load offset=8 (local.get $aabb_ptr)) (f32.load offset=24 (local.get $aabb_ptr))) (f32.const 0.5)))
          (local.set $code (call $morton3d (local.get $cx) (local.get $cy) (local.get $cz)))

          (local.set $pair_ptr (i32.add (global.get $PAIRS_A) (i32.shl (local.get $i) (i32.const 3))))
          (i32.store offset=0 (local.get $pair_ptr) (local.get $code))
          (i32.store offset=4 (local.get $pair_ptr) (local.get $i))

          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $enc_loop)
        )
      )
    )
  )

  ;; Single 8-bit LSD radix pass from $src to $dst shifting by $shift (0, 8, 16, 24)
  (func $radix_pass (param $src i32) (param $dst i32) (param $shift i32)
    (local $i i32)
    (local $b i32)
    (local $sum i32)
    (local $cnt i32)
    (local $key i32)
    (local $idx i32)
    (local $pos i32)
    (local $hptr i32)
    (local $sptr i32)
    (local $dptr i32)

    ;; 1. Zero 256-entry histogram via bulk-memory memory.fill
    (memory.fill (global.get $HIST) (i32.const 0) (i32.const 1024))

    ;; 2. Count byte frequencies
    (local.set $i (i32.const 0))
    (loop $cnt_loop
      (if (i32.lt_u (local.get $i) (global.get $N))
        (then
          (local.set $key (i32.load (i32.add (local.get $src) (i32.shl (local.get $i) (i32.const 3)))))
          (local.set $b (i32.and (i32.shr_u (local.get $key) (local.get $shift)) (i32.const 255)))
          (local.set $hptr (i32.add (global.get $HIST) (i32.shl (local.get $b) (i32.const 2))))
          (i32.store (local.get $hptr) (i32.add (i32.load (local.get $hptr)) (i32.const 1)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $cnt_loop)
        )
      )
    )

    ;; 3. Exclusive prefix sum in-place over 256 buckets
    (local.set $sum (i32.const 0))
    (local.set $b (i32.const 0))
    (loop $pref_loop
      (if (i32.lt_u (local.get $b) (i32.const 256))
        (then
          (local.set $hptr (i32.add (global.get $HIST) (i32.shl (local.get $b) (i32.const 2))))
          (local.set $cnt (i32.load (local.get $hptr)))
          (i32.store (local.get $hptr) (local.get $sum))
          (local.set $sum (i32.add (local.get $sum) (local.get $cnt)))
          (local.set $b (i32.add (local.get $b) (i32.const 1)))
          (br $pref_loop)
        )
      )
    )

    ;; 4. Stable scatter (key, idx) pairs into $dst
    (local.set $i (i32.const 0))
    (loop $scat_loop
      (if (i32.lt_u (local.get $i) (global.get $N))
        (then
          (local.set $sptr (i32.add (local.get $src) (i32.shl (local.get $i) (i32.const 3))))
          (local.set $key (i32.load offset=0 (local.get $sptr)))
          (local.set $idx (i32.load offset=4 (local.get $sptr)))
          (local.set $b (i32.and (i32.shr_u (local.get $key) (local.get $shift)) (i32.const 255)))
          (local.set $hptr (i32.add (global.get $HIST) (i32.shl (local.get $b) (i32.const 2))))
          (local.set $pos (i32.load (local.get $hptr)))
          (i32.store (local.get $hptr) (i32.add (local.get $pos) (i32.const 1)))

          (local.set $dptr (i32.add (local.get $dst) (i32.shl (local.get $pos) (i32.const 3))))
          (i32.store offset=0 (local.get $dptr) (local.get $key))
          (i32.store offset=4 (local.get $dptr) (local.get $idx))

          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $scat_loop)
        )
      )
    )
  )

  ;; Full 4-pass 8-bit LSD radix sort (32-bit keys, ends cleanly in PAIRS_A) + bulk-memory AABB reorder
  (func $radix_sort_and_reorder
    (local $i i32)
    (local $body_idx i32)
    (local $src_aabb i32)
    (local $dst_aabb i32)

    (call $radix_pass (global.get $PAIRS_A) (global.get $PAIRS_B) (i32.const 0))
    (call $radix_pass (global.get $PAIRS_B) (global.get $PAIRS_A) (i32.const 8))
    (call $radix_pass (global.get $PAIRS_A) (global.get $PAIRS_B) (i32.const 16))
    (call $radix_pass (global.get $PAIRS_B) (global.get $PAIRS_A) (i32.const 24))

    ;; Gather AABBs into cache-local Morton-sorted order via bulk-memory memory.copy
    (local.set $i (i32.const 0))
    (loop $reorder_loop
      (if (i32.lt_u (local.get $i) (global.get $N))
        (then
          (local.set $body_idx (i32.load offset=4 (i32.add (global.get $PAIRS_A) (i32.shl (local.get $i) (i32.const 3)))))
          (local.set $src_aabb (i32.add (global.get $AABB_ORIG) (i32.shl (local.get $body_idx) (i32.const 5))))
          (local.set $dst_aabb (i32.add (global.get $AABB_SORTED) (i32.shl (local.get $i) (i32.const 5))))
          (memory.copy (local.get $dst_aabb) (local.get $src_aabb) (i32.const 32))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $reorder_loop)
        )
      )
    )
  )

  ;; Cache-local Morton-window broadphase sweep using reference-types indirect overlap predicate.
  ;; Multi-value return: (pair_count: i32, canonical_pair_hash: i64)
  (func $sweep_broadphase (param $window i32) (param $mode i32) (result i32 i64)
    (local $i i32)
    (local $j i32)
    (local $j_end i32)
    (local $count i32)
    (local $hash i64)
    (local $addrA i32)
    (local $addrB i32)
    (local $idA i32)
    (local $idB i32)
    (local $mA i32)
    (local $mB i32)
    (local $lo i32)
    (local $hi i32)
    (local $prevM i32)

    (local.set $count (i32.const 0))
    (local.set $hash (i64.const 14695981039346656037))
    (local.set $prevM (i32.const 0))

    (local.set $i (i32.const 0))
    (loop $outer
      (if (i32.lt_u (local.get $i) (global.get $N))
        (then
          (local.set $mA (i32.load offset=0 (i32.add (global.get $PAIRS_A) (i32.shl (local.get $i) (i32.const 3)))))
          ;; Verify strictly non-decreasing Morton sort invariant
          (if (i32.lt_u (local.get $mA) (local.get $prevM))
            (then (unreachable))
          )
          (local.set $prevM (local.get $mA))

          (local.set $idA (i32.load offset=4 (i32.add (global.get $PAIRS_A) (i32.shl (local.get $i) (i32.const 3)))))
          (local.set $addrA (i32.add (global.get $AABB_SORTED) (i32.shl (local.get $i) (i32.const 5))))

          (local.set $j (i32.add (local.get $i) (i32.const 1)))
          (local.set $j_end (i32.add (local.get $i) (local.get $window)))
          (if (i32.gt_u (local.get $j_end) (global.get $N))
            (then (local.set $j_end (global.get $N)))
          )

          (block $inner_break
            (loop $inner
              (br_if $inner_break (i32.ge_u (local.get $j) (local.get $j_end)))

              ;; Early Z-order Morton prefix prune: if Morton codes diverge by > 2^19, break out of cluster
              (local.set $mB (i32.load offset=0 (i32.add (global.get $PAIRS_A) (i32.shl (local.get $j) (i32.const 3)))))
              (br_if $inner_break (i32.gt_u (i32.sub (local.get $mB) (local.get $mA)) (i32.const 0x80000)))

              (local.set $addrB (i32.add (global.get $AABB_SORTED) (i32.shl (local.get $j) (i32.const 5))))
              ;; Dispatch overlap test via funcref table ($mode = 0 exact, 1 speculative margin)
              (if (call_indirect $testers (type $overlap_sig) (local.get $addrA) (local.get $addrB) (local.get $mode))
                (then
                  (local.set $count (i32.add (local.get $count) (i32.const 1)))
                  (local.set $idB (i32.load offset=4 (i32.add (global.get $PAIRS_A) (i32.shl (local.get $j) (i32.const 3)))))
                  ;; Canonicalize unordered pair (min(idA, idB), max(idA, idB))
                  (if (i32.lt_u (local.get $idA) (local.get $idB))
                    (then
                      (local.set $lo (local.get $idA))
                      (local.set $hi (local.get $idB))
                    )
                    (else
                      (local.set $lo (local.get $idB))
                      (local.set $hi (local.get $idA))
                    )
                  )
                  (local.set $hash
                    (call $fnv_mix
                      (local.get $hash)
                      (i64.or (i64.shl (i64.extend_i32_u (local.get $lo)) (i64.const 16))
                              (i64.extend_i32_u (local.get $hi)))
                    )
                  )
                )
              )

              (local.set $j (i32.add (local.get $j) (i32.const 1)))
              (br $inner)
            )
          )

          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $outer)
        )
      )
    )

    (local.get $count)
    (local.get $hash)
  )

  ;; Benchmark entry point: 3 dynamic frames of Morton Z-order encoding, 4-pass 8-bit LSD radix sort,
  ;; bulk-memory AABB reordering, and cache-local SIMD broadphase overlap sweeping.
  (func (export "benchmark") (result i64)
    (local $frame i32)
    (local $mode i32)
    (local $pairs i32)
    (local $frame_hash i64)
    (local $acc i64)

    ;; Reset memory cleanly for 100% idempotency
    (memory.fill (i32.const 0) (i32.const 0) (i32.const 0x30400))

    ;; Generate initial scene of 2048 dynamic 3D AABBs
    (call $generate_scene (i64.const 0x6d6f72746f6e3332))

    (local.set $acc (i64.const 14695981039346656037))
    (local.set $frame (i32.const 0))

    (loop $frame_loop
      (if (i32.lt_u (local.get $frame) (i32.const 3))
        (then
          (if (i32.gt_u (local.get $frame) (i32.const 0))
            (then (call $advect_bodies))
          )

          (call $encode_mortons)
          (call $radix_sort_and_reorder)

          ;; Alternate between exact overlap (mode 0) and speculative margin overlap (mode 1) via table.size wrap
          (local.set $mode (i32.rem_u (local.get $frame) (table.size $testers)))
          (call $sweep_broadphase (i32.const 64) (local.get $mode))
          (local.set $frame_hash)
          (local.set $pairs)

          ;; Verify non-trivial overlap pair counts
          (if (i32.lt_u (local.get $pairs) (i32.const 100))
            (then (unreachable))
          )

          (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (local.get $pairs))))
          (local.set $acc (call $fnv_mix (local.get $acc) (local.get $frame_hash)))
          ;; Fold sample sorted Morton codes (first, middle, last)
          (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (i32.load (global.get $PAIRS_A)))))
          (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (i32.load (i32.add (global.get $PAIRS_A) (i32.const 8192))))))
          (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (i32.load (i32.add (global.get $PAIRS_A) (i32.const 16376))))))

          (local.set $frame (i32.add (local.get $frame) (i32.const 1)))
          (br $frame_loop)
        )
      )
    )

    (local.get $acc)
  )
)
