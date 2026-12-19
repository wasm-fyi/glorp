(module
  ;; 2 pages = 128 KiB linear memory (16-byte SIMD aligned layout):
  ;;   0x0000..0x5FFF (24576 B): Primary 256 4-wide SoA AABB packets (1024 AABBs, 96 B/packet)
  ;;   0x6000..0xBFFF (24576 B): Cloned & translated 256 4-wide SoA AABB packets (via memory.copy)
  ;;   0xC000..0xDFFF  (8192 B): 256 rays (32 B/ray: ox, oy, oz, tmax, inv_dx, inv_dy, inv_dz, tmin)
  ;;   0xE000..0xEFFF  (4096 B): Per-ray closest-hit t & hit count workspace + KAT scratch
  (memory 2)

  ;; Deterministic xorshift32 state
  (global $rng (mut i32) (i32.const 0x243F6A88))

  (func $next_u32 (result i32)
    (local $x i32)
    (local.set $x (global.get $rng))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
    (global.set $rng (local.get $x))
    (local.get $x)
  )

  ;; Uniform f32 in [0, 1)
  (func $next_f32 (result f32)
    (f32.mul
      (f32.convert_i32_u (i32.and (call $next_u32) (i32.const 0x00FFFFFF)))
      (f32.const 5.960464477539063e-8) ;; 1 / 2^24
    )
  )

  ;; Uniform f32 in [lo, hi)
  (func $range_f32 (param $lo f32) (param $hi f32) (result f32)
    (f32.add
      (local.get $lo)
      (f32.mul (f32.sub (local.get $hi) (local.get $lo)) (call $next_f32))
    )
  )

  ;; FNV-1a 64-bit mixer
  (func $fnv1a64 (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 1099511628211)
    )
  )

  ;; Procedurally synthesize 256 4-wide SoA AABB packets (1024 boxes) at base 0x0000.
  ;; Packet layout (96 bytes):
  ;;   +0: min_x[4], +16: max_x[4], +32: min_y[4], +48: max_y[4], +64: min_z[4], +80: max_z[4]
  (func $init_aabb_packets
    (local $pkt i32)
    (local $lane i32)
    (local $base i32)
    (local $off i32)
    (local $cx f32)
    (local $cy f32)
    (local $cz f32)
    (local $hx f32)
    (local $hy f32)
    (local $hz f32)

    (local.set $pkt (i32.const 0))
    (loop $pkt_loop
      (local.set $base (i32.mul (local.get $pkt) (i32.const 96)))
      (local.set $lane (i32.const 0))
      (loop $lane_loop
        (local.set $off (i32.add (local.get $base) (i32.shl (local.get $lane) (i32.const 2))))

        ;; Multi-scale bounding volumes distributed across [-12, 12]^3
        (local.set $cx (call $range_f32 (f32.const -11.0) (f32.const 11.0)))
        (local.set $cy (call $range_f32 (f32.const -9.0)  (f32.const 9.0)))
        (local.set $cz (call $range_f32 (f32.const -11.0) (f32.const 11.0)))

        (local.set $hx (call $range_f32 (f32.const 0.25) (f32.const 2.4)))
        (local.set $hy (call $range_f32 (f32.const 0.25) (f32.const 2.4)))
        (local.set $hz (call $range_f32 (f32.const 0.25) (f32.const 2.4)))

        (f32.store offset=0  (local.get $off) (f32.sub (local.get $cx) (local.get $hx)))
        (f32.store offset=16 (local.get $off) (f32.add (local.get $cx) (local.get $hx)))
        (f32.store offset=32 (local.get $off) (f32.sub (local.get $cy) (local.get $hy)))
        (f32.store offset=48 (local.get $off) (f32.add (local.get $cy) (local.get $hy)))
        (f32.store offset=64 (local.get $off) (f32.sub (local.get $cz) (local.get $hz)))
        (f32.store offset=80 (local.get $off) (f32.add (local.get $cz) (local.get $hz)))

        (local.set $lane (i32.add (local.get $lane) (i32.const 1)))
        (br_if $lane_loop (i32.lt_u (local.get $lane) (i32.const 4)))
      )
      (local.set $pkt (i32.add (local.get $pkt) (i32.const 1)))
      (br_if $pkt_loop (i32.lt_u (local.get $pkt) (i32.const 256)))
    )
  )

  ;; Guard direction component away from zero so reciprocal 1/d is always finite & deterministic
  (func $safe_inv (param $d f32) (result f32)
    (if (f32.lt (f32.abs (local.get $d)) (f32.const 0.05))
      (then
        (if (f32.ge (local.get $d) (f32.const 0.0))
          (then (local.set $d (f32.const 0.05)))
          (else (local.set $d (f32.const -0.05)))
        )
      )
    )
    (f32.div (f32.const 1.0) (local.get $d))
  )

  ;; Procedurally synthesize 256 3D rays with precomputed reciprocal directions at base 0xC000
  (func $init_rays
    (local $i i32)
    (local $ptr i32)
    (local $ox f32)
    (local $oy f32)
    (local $oz f32)
    (local $dx f32)
    (local $dy f32)
    (local $dz f32)
    (local $inv_len f32)

    (local.set $i (i32.const 0))
    (loop $ray_loop
      (local.set $ptr (i32.add (i32.const 0xC000) (i32.shl (local.get $i) (i32.const 5))))

      ;; Origins distributed around perimeter looking into scene volume
      (local.set $ox (call $range_f32 (f32.const -14.0) (f32.const 14.0)))
      (local.set $oy (call $range_f32 (f32.const -10.0) (f32.const 10.0)))
      (local.set $oz (call $range_f32 (f32.const -15.0) (f32.const 15.0)))

      ;; Target inside core volume -> direction = normalize(target - origin)
      (local.set $dx (f32.sub (call $range_f32 (f32.const -7.0) (f32.const 7.0)) (local.get $ox)))
      (local.set $dy (f32.sub (call $range_f32 (f32.const -6.0) (f32.const 6.0)) (local.get $oy)))
      (local.set $dz (f32.sub (call $range_f32 (f32.const -7.0) (f32.const 7.0)) (local.get $oz)))

      (local.set $inv_len
        (f32.div
          (f32.const 1.0)
          (f32.sqrt
            (f32.add
              (f32.add (f32.mul (local.get $dx) (local.get $dx))
                       (f32.mul (local.get $dy) (local.get $dy)))
              (f32.add (f32.mul (local.get $dz) (local.get $dz)) (f32.const 1e-6))
            )
          )
        )
      )
      (local.set $dx (f32.mul (local.get $dx) (local.get $inv_len)))
      (local.set $dy (f32.mul (local.get $dy) (local.get $inv_len)))
      (local.set $dz (f32.mul (local.get $dz) (local.get $inv_len)))

      (f32.store offset=0  (local.get $ptr) (local.get $ox))
      (f32.store offset=4  (local.get $ptr) (local.get $oy))
      (f32.store offset=8  (local.get $ptr) (local.get $oz))
      (f32.store offset=12 (local.get $ptr) (f32.const 45.0))       ;; t_max
      (f32.store offset=16 (local.get $ptr) (call $safe_inv (local.get $dx)))
      (f32.store offset=20 (local.get $ptr) (call $safe_inv (local.get $dy)))
      (f32.store offset=24 (local.get $ptr) (call $safe_inv (local.get $dz)))
      (f32.store offset=28 (local.get $ptr) (f32.const 0.001))      ;; t_min

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $ray_loop (i32.lt_u (local.get $i) (i32.const 256)))
    )
  )

  ;; Branchless 4-wide SIMD Kay-Kajiya Slab Ray-AABB Intersection Kernel.
  ;; Tests 1 ray against 4 SoA AABBs simultaneously using zero conditional branches.
  ;; Returns multi-value: (hit_mask_4bit: i32, t_enter_4wide: v128)
  ;; Non-hit lanes in t_enter_4wide are masked to +inf (1e30) branchlessly via v128.bitselect.
  (func $slab_test_4wide
    (param $pkt i32)
    (param $ox v128)
    (param $oy v128)
    (param $oz v128)
    (param $inv_dx v128)
    (param $inv_dy v128)
    (param $inv_dz v128)
    (param $tmin v128)
    (param $tmax v128)
    (result i32 v128)

    (local $t0 v128)
    (local $t1 v128)
    (local $tnear v128)
    (local $tfar v128)
    (local $hit_cmp v128)

    ;; X slab clip
    (local.set $t0 (f32x4.mul (f32x4.sub (v128.load offset=0  (local.get $pkt)) (local.get $ox)) (local.get $inv_dx)))
    (local.set $t1 (f32x4.mul (f32x4.sub (v128.load offset=16 (local.get $pkt)) (local.get $ox)) (local.get $inv_dx)))
    (local.set $tnear (f32x4.pmax (local.get $tmin) (f32x4.pmin (local.get $t0) (local.get $t1))))
    (local.set $tfar  (f32x4.pmin (local.get $tmax) (f32x4.pmax (local.get $t0) (local.get $t1))))

    ;; Y slab clip
    (local.set $t0 (f32x4.mul (f32x4.sub (v128.load offset=32 (local.get $pkt)) (local.get $oy)) (local.get $inv_dy)))
    (local.set $t1 (f32x4.mul (f32x4.sub (v128.load offset=48 (local.get $pkt)) (local.get $oy)) (local.get $inv_dy)))
    (local.set $tnear (f32x4.pmax (local.get $tnear) (f32x4.pmin (local.get $t0) (local.get $t1))))
    (local.set $tfar  (f32x4.pmin (local.get $tfar)  (f32x4.pmax (local.get $t0) (local.get $t1))))

    ;; Z slab clip
    (local.set $t0 (f32x4.mul (f32x4.sub (v128.load offset=64 (local.get $pkt)) (local.get $oz)) (local.get $inv_dz)))
    (local.set $t1 (f32x4.mul (f32x4.sub (v128.load offset=80 (local.get $pkt)) (local.get $oz)) (local.get $inv_dz)))
    (local.set $tnear (f32x4.pmax (local.get $tnear) (f32x4.pmin (local.get $t0) (local.get $t1))))
    (local.set $tfar  (f32x4.pmin (local.get $tfar)  (f32x4.pmax (local.get $t0) (local.get $t1))))

    ;; Branchless hit predicate: tfar >= tnear
    (local.set $hit_cmp (f32x4.ge (local.get $tfar) (local.get $tnear)))

    ;; Return (4-bit hit bitmask, branchlessly masked t_near)
    (i32x4.bitmask (local.get $hit_cmp))
    (v128.bitselect
      (local.get $tnear)
      (v128.const f32x4 1e30 1e30 1e30 1e30)
      (local.get $hit_cmp)
    )
  )

  ;; Horizontal minimum of 4 f32 lanes in a v128 vector (branchless SIMD shuffle + pmin)
  (func $hmin_f32x4 (param $v v128) (result f32)
    (local $m1 v128)
    (local $m2 v128)
    (local.set $m1 (f32x4.pmin (local.get $v) (i8x16.shuffle 8 9 10 11 12 13 14 15 0 1 2 3 4 5 6 7 (local.get $v) (local.get $v))))
    (local.set $m2 (f32x4.pmin (local.get $m1) (i8x16.shuffle 4 5 6 7 0 1 2 3 12 13 14 15 8 9 10 11 (local.get $m1) (local.get $m1))))
    (f32x4.extract_lane 0 (local.get $m2))
  )

  ;; Known-Answer Test at scratch address 0xEE00:
  ;; Ray: origin (0,0,0), dir (+1, +0.05, +0.05) -> inv_d = (1.0, 20.0, 20.0), t in [0.001, 50.0]
  ;;   Lane 0: [2, 4] x [-1, 1] x [-1, 1]   -> HIT,  t_enter = 2.0
  ;;   Lane 1: [-5, -2] x [-1, 1] x [-1, 1] -> MISS (behind origin)
  ;;   Lane 2: [2, 4] x [5, 7] x [-1, 1]    -> MISS (off Y slab)
  ;;   Lane 3: [-1, 3] x [-1, 1] x [-1, 1]  -> HIT  (origin inside box), t_enter = 0.001
  ;; Expected hit bitmask = 0b1001 = 9, lane0 t_enter == 2.0, lane3 t_enter == 0.001
  (func $run_kat (result i32)
    (local $mask i32)
    (local $tvec v128)
    (local $t0 f32)
    (local $t3 f32)

    ;; Store 4-wide KAT AABB packet at 0xEE00
    (v128.store offset=0  (i32.const 0xEE00) (v128.const f32x4  2.0 -5.0  2.0 -1.0)) ;; min_x
    (v128.store offset=16 (i32.const 0xEE00) (v128.const f32x4  4.0 -2.0  4.0  3.0)) ;; max_x
    (v128.store offset=32 (i32.const 0xEE00) (v128.const f32x4 -1.0 -1.0  5.0 -1.0)) ;; min_y
    (v128.store offset=48 (i32.const 0xEE00) (v128.const f32x4  1.0  1.0  7.0  1.0)) ;; max_y
    (v128.store offset=64 (i32.const 0xEE00) (v128.const f32x4 -1.0 -1.0 -1.0 -1.0)) ;; min_z
    (v128.store offset=80 (i32.const 0xEE00) (v128.const f32x4  1.0  1.0  1.0  1.0)) ;; max_z

    (call $slab_test_4wide
      (i32.const 0xEE00)
      (v128.const f32x4 0.0 0.0 0.0 0.0)
      (v128.const f32x4 0.0 0.0 0.0 0.0)
      (v128.const f32x4 0.0 0.0 0.0 0.0)
      (v128.const f32x4 1.0 1.0 1.0 1.0)
      (v128.const f32x4 20.0 20.0 20.0 20.0)
      (v128.const f32x4 20.0 20.0 20.0 20.0)
      (v128.const f32x4 0.001 0.001 0.001 0.001)
      (v128.const f32x4 50.0 50.0 50.0 50.0)
    )
    (local.set $tvec)
    (local.set $mask)

    (if (i32.ne (local.get $mask) (i32.const 9))
      (then (return (i32.const 1)))
    )
    (local.set $t0 (f32x4.extract_lane 0 (local.get $tvec)))
    (local.set $t3 (f32x4.extract_lane 3 (local.get $tvec)))
    (if (f32.gt (f32.abs (f32.sub (local.get $t0) (f32.const 2.0))) (f32.const 1e-5))
      (then (return (i32.const 2)))
    )
    (if (f32.gt (f32.abs (f32.sub (local.get $t3) (f32.const 0.001))) (f32.const 1e-5))
      (then (return (i32.const 3)))
    )
    (i32.const 0)
  )

  ;; Bulk-memory clone all 256 AABB packets from 0x0000 -> 0x6000 and translate bounds in 4-wide SIMD
  (func $clone_and_translate_packets
    (local $pkt i32)
    (local $ptr i32)
    (local $dx v128)
    (local $dy v128)
    (local $dz v128)

    ;; Bulk-memory copy of entire 24,576-byte SoA AABB array
    (memory.copy (i32.const 0x6000) (i32.const 0x0000) (i32.const 24576))

    (local.set $dx (v128.const f32x4 1.75 1.75 1.75 1.75))
    (local.set $dy (v128.const f32x4 -1.25 -1.25 -1.25 -1.25))
    (local.set $dz (v128.const f32x4 0.85 0.85 0.85 0.85))

    (local.set $pkt (i32.const 0))
    (loop $tr_loop
      (local.set $ptr (i32.add (i32.const 0x6000) (i32.mul (local.get $pkt) (i32.const 96))))
      (v128.store offset=0  (local.get $ptr) (f32x4.add (v128.load offset=0  (local.get $ptr)) (local.get $dx)))
      (v128.store offset=16 (local.get $ptr) (f32x4.add (v128.load offset=16 (local.get $ptr)) (local.get $dx)))
      (v128.store offset=32 (local.get $ptr) (f32x4.add (v128.load offset=32 (local.get $ptr)) (local.get $dy)))
      (v128.store offset=48 (local.get $ptr) (f32x4.add (v128.load offset=48 (local.get $ptr)) (local.get $dy)))
      (v128.store offset=64 (local.get $ptr) (f32x4.add (v128.load offset=64 (local.get $ptr)) (local.get $dz)))
      (v128.store offset=80 (local.get $ptr) (f32x4.add (v128.load offset=80 (local.get $ptr)) (local.get $dz)))

      (local.set $pkt (i32.add (local.get $pkt) (i32.const 1)))
      (br_if $tr_loop (i32.lt_u (local.get $pkt) (i32.const 256)))
    )
  )

  ;; Sweep all 256 rays against all 256 4-wide AABB packets (262,144 ray-box tests) at `$aabb_base`
  (func $run_ray_sweep (param $aabb_base i32) (param $h i64) (result i64)
    (local $r i32)
    (local $rptr i32)
    (local $p i32)
    (local $pptr i32)
    (local $ox v128)
    (local $oy v128)
    (local $oz v128)
    (local $inv_dx v128)
    (local $inv_dy v128)
    (local $inv_dz v128)
    (local $tmin v128)
    (local $tmax v128)
    (local $best_t v128)
    (local $tvec v128)
    (local $mask i32)
    (local $ray_hits i32)
    (local $mask_xor i32)
    (local $total_hits i32)
    (local $closest f32)

    (local.set $total_hits (i32.const 0))
    (local.set $r (i32.const 0))
    (loop $ray_loop
      (local.set $rptr (i32.add (i32.const 0xC000) (i32.shl (local.get $r) (i32.const 5))))

      ;; Splat ray origin, reciprocal direction, and [t_min, t_max] into 4-wide SIMD lanes
      (local.set $ox     (v128.load32_splat offset=0  (local.get $rptr)))
      (local.set $oy     (v128.load32_splat offset=4  (local.get $rptr)))
      (local.set $oz     (v128.load32_splat offset=8  (local.get $rptr)))
      (local.set $tmax   (v128.load32_splat offset=12 (local.get $rptr)))
      (local.set $inv_dx (v128.load32_splat offset=16 (local.get $rptr)))
      (local.set $inv_dy (v128.load32_splat offset=20 (local.get $rptr)))
      (local.set $inv_dz (v128.load32_splat offset=24 (local.get $rptr)))
      (local.set $tmin   (v128.load32_splat offset=28 (local.get $rptr)))

      (local.set $best_t (v128.const f32x4 1e30 1e30 1e30 1e30))
      (local.set $ray_hits (i32.const 0))
      (local.set $mask_xor (i32.const 0))

      (local.set $p (i32.const 0))
      (local.set $pptr (local.get $aabb_base))
      (loop $pkt_loop
        (call $slab_test_4wide
          (local.get $pptr)
          (local.get $ox) (local.get $oy) (local.get $oz)
          (local.get $inv_dx) (local.get $inv_dy) (local.get $inv_dz)
          (local.get $tmin) (local.get $tmax)
        )
        (local.set $tvec)
        (local.set $mask)

        ;; Branchless accumulation of closest entry distance across all 4 lanes
        (local.set $best_t (f32x4.pmin (local.get $best_t) (local.get $tvec)))
        (local.set $ray_hits (i32.add (local.get $ray_hits) (i32.popcnt (local.get $mask))))
        (local.set $mask_xor
          (i32.xor
            (local.get $mask_xor)
            (i32.shl (local.get $mask) (i32.and (local.get $p) (i32.const 24)))
          )
        )

        (local.set $pptr (i32.add (local.get $pptr) (i32.const 96)))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (br_if $pkt_loop (i32.lt_u (local.get $p) (i32.const 256)))
      )

      (local.set $closest (call $hmin_f32x4 (local.get $best_t)))
      (local.set $total_hits (i32.add (local.get $total_hits) (local.get $ray_hits)))

      ;; Persist per-ray summary into output buffer 0xE000
      (i32.store (i32.add (i32.const 0xE000) (i32.shl (local.get $r) (i32.const 3))) (local.get $ray_hits))
      (f32.store offset=4 (i32.add (i32.const 0xE000) (i32.shl (local.get $r) (i32.const 3))) (local.get $closest))

      ;; Fold ray hit count, lane hit pattern, and quantized closest-hit distance into checksum
      (local.set $h (call $fnv1a64 (local.get $h) (i64.extend_i32_u (local.get $ray_hits))))
      (local.set $h (call $fnv1a64 (local.get $h) (i64.extend_i32_u (local.get $mask_xor))))
      (if (i32.gt_u (local.get $ray_hits) (i32.const 0))
        (then
          (local.set $h
            (call $fnv1a64
              (local.get $h)
              (i64.trunc_sat_f32_s (f32.mul (local.get $closest) (f32.const 10000.0)))
            )
          )
        )
      )

      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (br_if $ray_loop (i32.lt_u (local.get $r) (i32.const 256)))
    )

    (call $fnv1a64 (local.get $h) (i64.extend_i32_u (local.get $total_hits)))
  )

  (func (export "benchmark") (result i64)
    (local $err i32)
    (local $h i64)

    ;; Reset RNG & zero output workspace with bulk-memory fill for strict idempotence
    (global.set $rng (i32.const 0x243F6A88))
    (memory.fill (i32.const 0xE000) (i32.const 0) (i32.const 4096))

    ;; Verify branchless 4-wide slab kernel on known-answer canonical test boxes
    (local.set $err (call $run_kat))
    (if (i32.ne (local.get $err) (i32.const 0))
      (then (return (i64.or (i64.const 0xDEAD0000) (i64.extend_i32_u (local.get $err)))))
    )

    ;; Generate 1024 AABBs (256 4-wide SoA packets) and 256 rays
    (call $init_aabb_packets)
    (call $init_rays)

    ;; Pass 1: 256 rays x 256 primary AABB packets = 262,144 branchless slab tests
    (local.set $h (i64.const 14695981039346656037))
    (local.set $h (call $run_ray_sweep (i32.const 0x0000) (local.get $h)))

    ;; Bulk-memory clone + 4-wide SIMD translate AABB packets to 0x6000
    (call $clone_and_translate_packets)

    ;; Pass 2: 256 rays x 256 shifted AABB packets = 262,144 branchless slab tests
    (local.set $h (call $run_ray_sweep (i32.const 0x6000) (local.get $h)))
    (local.get $h)
  )
)
