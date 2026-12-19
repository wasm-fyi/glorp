(module
  ;; ==========================================================================
  ;; shadowcasting-fov-2d: Exact Symmetric Recursive Shadowcasting 2D FOV
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - extended-const  : memory base offsets & data segment offset via
  ;;                       i32.add / i32.mul constant expressions
  ;;   - tail-call       : return_call for octant dispatch and trailing-floor
  ;;                       row recursion in symmetric shadowcasting
  ;;   - branch-hinting  : @metadata.code.branch_hint on hot wall/floor,
  ;;                       symmetry, bounds, and loop branches
  ;;
  ;; Computes exact symmetric roguelike line-of-sight visibility, light falloff,
  ;; and persistent fog-of-war across 8 octants on procedurally generated
  ;; 128x128 dungeons using exact rational slopes (zero floating-point trig).
  ;; ==========================================================================

  ;; Linear memory: 2 pages (128 KiB)
  ;;   0x0000 .. 0x07FF : MAP_BASE   (128x128 wall bitboard, 256 x i64 = 2048 B)
  ;;   0x0800 .. 0x0FFF : VIS_BASE   (128x128 current FOV bitboard, 2048 B)
  ;;   0x1000 .. 0x17FF : FOG_BASE   (128x128 persistent fog-of-war, 2048 B)
  ;;   0x1800 .. 0x1FFF : SYMV_BASE  (128x128 symmetry-check copy, 2048 B)
  ;;   0x2000 .. 0x5FFF : LIGHT_BASE (128x128 light intensity u8 grid, 16384 B)
  ;;   0x6000 .. 0x607F : OCTANT_BASE (8 octants x 4 i32 = 128 B)
  (memory (export "memory") 2)

  ;; Extended-const layout globals (Wasm 3.0 extended-const)
  (global $MAP_W       i32 (i32.const 128))
  (global $MAP_H       i32 (i32.const 128))
  (global $BITBOARD_B  i32 (i32.mul (i32.const 256) (i32.const 8)))
  (global $MAP_BASE    i32 (i32.const 0))
  (global $VIS_BASE    i32 (i32.add (i32.const 0) (i32.mul (i32.const 256) (i32.const 8))))
  (global $FOG_BASE    i32 (i32.add (i32.mul (i32.const 256) (i32.const 8)) (i32.mul (i32.const 256) (i32.const 8))))
  (global $SYMV_BASE   i32 (i32.mul (i32.const 3) (i32.mul (i32.const 256) (i32.const 8))))
  (global $LIGHT_BASE  i32 (i32.mul (i32.const 4) (i32.mul (i32.const 256) (i32.const 8))))
  (global $OCTANT_BASE i32 (i32.add
                             (i32.mul (i32.const 4) (i32.mul (i32.const 256) (i32.const 8)))
                             (i32.mul (i32.const 128) (i32.const 128))))

  ;; Mutable PRNG and telemetry globals (all reset at start of benchmark)
  (global $rng_state    (mut i64) (i64.const 0))
  (global $vis_tiles    (mut i64) (i64.const 0))
  (global $rows_scanned (mut i64) (i64.const 0))

  ;; 8 octant transform matrices (xx, xy, yx, yy) at extended-const offset 0x6000 (24576):
  ;;   world_x = ox + depth * xx + col * xy
  ;;   world_y = oy + depth * yx + col * yy
  (data (offset (i32.add (i32.mul (i32.const 128) (i32.const 128)) (i32.mul (i32.const 4) (i32.const 2048))))
    ;; Octant 0 (E-NE): ( 1,  0,  0, -1)
    "\01\00\00\00" "\00\00\00\00" "\00\00\00\00" "\ff\ff\ff\ff"
    ;; Octant 1 (N-NE): ( 0,  1, -1,  0)
    "\00\00\00\00" "\01\00\00\00" "\ff\ff\ff\ff" "\00\00\00\00"
    ;; Octant 2 (N-NW): ( 0, -1, -1,  0)
    "\00\00\00\00" "\ff\ff\ff\ff" "\ff\ff\ff\ff" "\00\00\00\00"
    ;; Octant 3 (W-NW): (-1,  0,  0, -1)
    "\ff\ff\ff\ff" "\00\00\00\00" "\00\00\00\00" "\ff\ff\ff\ff"
    ;; Octant 4 (W-SW): (-1,  0,  0,  1)
    "\ff\ff\ff\ff" "\00\00\00\00" "\00\00\00\00" "\01\00\00\00"
    ;; Octant 5 (S-SW): ( 0, -1,  1,  0)
    "\00\00\00\00" "\ff\ff\ff\ff" "\01\00\00\00" "\00\00\00\00"
    ;; Octant 6 (S-SE): ( 0,  1,  1,  0)
    "\00\00\00\00" "\01\00\00\00" "\01\00\00\00" "\00\00\00\00"
    ;; Octant 7 (E-SE): ( 1,  0,  0,  1)
    "\01\00\00\00" "\00\00\00\00" "\00\00\00\00" "\01\00\00\00"
  )

  ;; --------------------------------------------------------------------------
  ;; Deterministic SplitMix64 PRNG
  ;; --------------------------------------------------------------------------
  (func $next_u64 (result i64)
    (local $z i64)
    (local.set $z (i64.add (global.get $rng_state) (i64.const 0x9e3779b97f4a7c15)))
    (global.set $rng_state (local.get $z))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $next_u32 (result i32)
    (i32.wrap_i64 (i64.shr_u (call $next_u64) (i64.const 32)))
  )

  ;; --------------------------------------------------------------------------
  ;; Bitboard helpers (128x128 = 16384 bits = 256 x i64 words)
  ;; --------------------------------------------------------------------------
  (func $bit_set (param $base i32) (param $x i32) (param $y i32)
    (local $idx i32)
    (local $addr i32)
    (local $mask i64)
    (local.set $idx (i32.or (i32.shl (local.get $y) (i32.const 7)) (local.get $x)))
    (local.set $addr (i32.add (local.get $base) (i32.shl (i32.shr_u (local.get $idx) (i32.const 6)) (i32.const 3))))
    (local.set $mask (i64.shl (i64.const 1) (i64.extend_i32_u (i32.and (local.get $idx) (i32.const 63)))))
    (i64.store (local.get $addr) (i64.or (i64.load (local.get $addr)) (local.get $mask)))
  )

  (func $bit_clear (param $base i32) (param $x i32) (param $y i32)
    (local $idx i32)
    (local $addr i32)
    (local $mask i64)
    (local.set $idx (i32.or (i32.shl (local.get $y) (i32.const 7)) (local.get $x)))
    (local.set $addr (i32.add (local.get $base) (i32.shl (i32.shr_u (local.get $idx) (i32.const 6)) (i32.const 3))))
    (local.set $mask (i64.xor (i64.const -1) (i64.shl (i64.const 1) (i64.extend_i32_u (i32.and (local.get $idx) (i32.const 63))))))
    (i64.store (local.get $addr) (i64.and (i64.load (local.get $addr)) (local.get $mask)))
  )

  (func $bit_get (param $base i32) (param $x i32) (param $y i32) (result i32)
    (local $idx i32)
    (local $addr i32)
    (local.set $idx (i32.or (i32.shl (local.get $y) (i32.const 7)) (local.get $x)))
    (local.set $addr (i32.add (local.get $base) (i32.shl (i32.shr_u (local.get $idx) (i32.const 6)) (i32.const 3))))
    (i32.and
      (i32.wrap_i64 (i64.shr_u (i64.load (local.get $addr)) (i64.extend_i32_u (i32.and (local.get $idx) (i32.const 63)))))
      (i32.const 1))
  )

  ;; Returns 1 if (x, y) is out-of-bounds or opaque wall
  (func $is_wall (param $x i32) (param $y i32) (result i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (i32.and (i32.or (local.get $x) (local.get $y)) (i32.const -128)) (i32.const 0))
      (then (return (i32.const 1)))
    )
    (call $bit_get (global.get $MAP_BASE) (local.get $x) (local.get $y))
  )

  ;; Mark tile (x, y) visible in VIS_BASE and accumulate distance-attenuated light
  (func $mark_visible (param $x i32) (param $y i32) (param $depth i32) (param $col i32) (param $max_r i32)
    (local $idx i32)
    (local $addr i32)
    (local $mask i64)
    (local $word i64)
    (local $laddr i32)
    (local $gain i32)
    (local $cur i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (i32.and (i32.or (local.get $x) (local.get $y)) (i32.const -128)) (i32.const 0))
      (then (return))
    )
    (local.set $idx (i32.or (i32.shl (local.get $y) (i32.const 7)) (local.get $x)))
    (local.set $addr (i32.add (global.get $VIS_BASE) (i32.shl (i32.shr_u (local.get $idx) (i32.const 6)) (i32.const 3))))
    (local.set $mask (i64.shl (i64.const 1) (i64.extend_i32_u (i32.and (local.get $idx) (i32.const 63)))))
    (local.set $word (i64.load (local.get $addr)))
    (@metadata.code.branch_hint "\01")
    (if (i64.eqz (i64.and (local.get $word) (local.get $mask)))
      (then
        (i64.store (local.get $addr) (i64.or (local.get $word) (local.get $mask)))
        (global.set $vis_tiles (i64.add (global.get $vis_tiles) (i64.const 1)))
        ;; Integer Chebyshev + half-col distance falloff (no float)
        (local.set $gain (i32.sub (i32.add (local.get $max_r) (i32.const 1))
                                  (i32.add (local.get $depth) (i32.shr_u (local.get $col) (i32.const 1)))))
        (@metadata.code.branch_hint "\01")
        (if (i32.gt_s (local.get $gain) (i32.const 0))
          (then
            (local.set $laddr (i32.add (global.get $LIGHT_BASE) (local.get $idx)))
            (local.set $cur (i32.add (i32.load8_u (local.get $laddr)) (local.get $gain)))
            (i32.store8 (local.get $laddr)
              (select (i32.const 255) (local.get $cur) (i32.gt_s (local.get $cur) (i32.const 255))))
          )
        )
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Exact Integer Rational Rounding (zero floating point)
  ;;   floor_div_s(a, b) for b > 0
  ;;   round_ties_up(depth * num / den)   = floor((2*depth*num + den) / (2*den))
  ;;   round_ties_down(depth * num / den) = floor((2*depth*num + den - 1) / (2*den))
  ;; --------------------------------------------------------------------------
  (func $floor_div_s (param $a i32) (param $b i32) (result i32)
    (@metadata.code.branch_hint "\01")
    (if (result i32) (i32.ge_s (local.get $a) (i32.const 0))
      (then (i32.div_s (local.get $a) (local.get $b)))
      (else (i32.div_s (i32.add (i32.sub (local.get $a) (local.get $b)) (i32.const 1)) (local.get $b)))
    )
  )

  (func $round_ties_up (param $depth i32) (param $num i32) (param $den i32) (result i32)
    (call $floor_div_s
      (i32.add (i32.shl (i32.mul (local.get $depth) (local.get $num)) (i32.const 1)) (local.get $den))
      (i32.shl (local.get $den) (i32.const 1)))
  )

  (func $round_ties_down (param $depth i32) (param $num i32) (param $den i32) (result i32)
    (call $floor_div_s
      (i32.sub (i32.add (i32.shl (i32.mul (local.get $depth) (local.get $num)) (i32.const 1)) (local.get $den)) (i32.const 1))
      (i32.shl (local.get $den) (i32.const 1)))
  )

  ;; --------------------------------------------------------------------------
  ;; Symmetric Recursive Shadowcasting Row Scanner (Albert Ford exact octant scan)
  ;;
  ;; Uses tail-call (return_call) when continuing a trailing floor interval to
  ;; depth + 1, and direct recursion only when a wall splits the beam into a
  ;; sub-sector.
  ;; --------------------------------------------------------------------------
  (func $scan_row
    (param $ox i32) (param $oy i32)
    (param $oct i32) (param $max_r i32)
    (param $depth i32)
    (param $s_num i32) (param $s_den i32)
    (param $e_num i32) (param $e_den i32)

    (local $min_col i32)
    (local $max_col i32)
    (local $col i32)
    (local $oct_ptr i32)
    (local $xx i32) (local $xy i32) (local $yx i32) (local $yy i32)
    (local $wx i32) (local $wy i32)
    (local $tile_wall i32)
    (local $prev_wall i32)
    (local $sym i32)
    (local $r2_max i32)
    (local $slope_num i32)
    (local $slope_den i32)

    ;; Depth or empty-cone cutoff
    (@metadata.code.branch_hint "\00")
    (if (i32.gt_s (local.get $depth) (local.get $max_r))
      (then (return))
    )
    ;; Check s_num / s_den > e_num / e_den  <=>  s_num * e_den > e_num * s_den
    (@metadata.code.branch_hint "\00")
    (if (i32.gt_s (i32.mul (local.get $s_num) (local.get $e_den))
                  (i32.mul (local.get $e_num) (local.get $s_den)))
      (then (return))
    )

    (global.set $rows_scanned (i64.add (global.get $rows_scanned) (i64.const 1)))

    ;; Load octant transform matrix
    (local.set $oct_ptr (i32.add (global.get $OCTANT_BASE) (i32.shl (local.get $oct) (i32.const 4))))
    (local.set $xx (i32.load (local.get $oct_ptr)))
    (local.set $xy (i32.load offset=4 (local.get $oct_ptr)))
    (local.set $yx (i32.load offset=8 (local.get $oct_ptr)))
    (local.set $yy (i32.load offset=12 (local.get $oct_ptr)))

    ;; Compute exact integer column span [min_col .. max_col] clamped to [0 .. depth]
    (local.set $min_col (call $round_ties_up (local.get $depth) (local.get $s_num) (local.get $s_den)))
    (local.set $max_col (call $round_ties_down (local.get $depth) (local.get $e_num) (local.get $e_den)))
    (if (i32.lt_s (local.get $min_col) (i32.const 0))
      (then (local.set $min_col (i32.const 0)))
    )
    (if (i32.gt_s (local.get $max_col) (local.get $depth))
      (then (local.set $max_col (local.get $depth)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.gt_s (local.get $min_col) (local.get $max_col))
      (then (return))
    )

    ;; Radius squared limit: depth^2 + col^2 <= (max_r + 0.5)^2 -> 4*(d^2+c^2) <= (2*r+1)^2
    (local.set $r2_max (i32.mul (i32.add (i32.shl (local.get $max_r) (i32.const 1)) (i32.const 1))
                                (i32.add (i32.shl (local.get $max_r) (i32.const 1)) (i32.const 1))))

    (local.set $prev_wall (i32.const -1))
    (local.set $col (local.get $min_col))

    (loop $col_loop
      ;; Transform (depth, col) -> (wx, wy)
      (local.set $wx (i32.add (local.get $ox)
                              (i32.add (i32.mul (local.get $depth) (local.get $xx))
                                       (i32.mul (local.get $col)   (local.get $xy)))))
      (local.set $wy (i32.add (local.get $oy)
                              (i32.add (i32.mul (local.get $depth) (local.get $yx))
                                       (i32.mul (local.get $col)   (local.get $yy)))))

      (local.set $tile_wall (call $is_wall (local.get $wx) (local.get $wy)))

      ;; Exact symmetry test: col/depth in [s_num/s_den, e_num/e_den]
      (local.set $sym
        (i32.and
          (i32.ge_s (i32.mul (local.get $col) (local.get $s_den))
                    (i32.mul (local.get $depth) (local.get $s_num)))
          (i32.le_s (i32.mul (local.get $col) (local.get $e_den))
                    (i32.mul (local.get $depth) (local.get $e_num)))))

      ;; Walls are always revealed when scanned; floor tiles require symmetry
      (@metadata.code.branch_hint "\01")
      (if (i32.or (local.get $tile_wall) (local.get $sym))
        (then
          ;; Circular radius check (exact integer)
          (@metadata.code.branch_hint "\01")
          (if (i32.le_s
                (i32.shl (i32.add (i32.mul (local.get $depth) (local.get $depth))
                                  (i32.mul (local.get $col)   (local.get $col)))
                         (i32.const 2))
                (local.get $r2_max))
            (then
              (call $mark_visible (local.get $wx) (local.get $wy)
                                  (local.get $depth) (local.get $col) (local.get $max_r))
            )
          )
        )
      )

      ;; Transition: prev was floor (0) and current is wall (1) -> split beam & recurse
      (@metadata.code.branch_hint "\00")
      (if (i32.and (i32.eqz (local.get $prev_wall)) (local.get $tile_wall))
        (then
          ;; New end_slope = (2*col - 1) / (2*depth)
          (local.set $slope_num (i32.sub (i32.shl (local.get $col) (i32.const 1)) (i32.const 1)))
          (local.set $slope_den (i32.shl (local.get $depth) (i32.const 1)))
          (call $scan_row
            (local.get $ox) (local.get $oy) (local.get $oct) (local.get $max_r)
            (i32.add (local.get $depth) (i32.const 1))
            (local.get $s_num) (local.get $s_den)
            (local.get $slope_num) (local.get $slope_den))
        )
      )

      ;; Transition: prev was wall (1) and current is floor (0) -> advance start_slope
      (@metadata.code.branch_hint "\00")
      (if (i32.and (i32.eq (local.get $prev_wall) (i32.const 1)) (i32.eqz (local.get $tile_wall)))
        (then
          (local.set $s_num (i32.sub (i32.shl (local.get $col) (i32.const 1)) (i32.const 1)))
          (local.set $s_den (i32.shl (local.get $depth) (i32.const 1)))
        )
      )

      (local.set $prev_wall (local.get $tile_wall))
      (local.set $col (i32.add (local.get $col) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $col_loop (i32.le_s (local.get $col) (local.get $max_col)))
    )

    ;; Tail-recursive continuation if the row ended on an open floor tile
    (@metadata.code.branch_hint "\01")
    (if (i32.eqz (local.get $prev_wall))
      (then
        (return_call $scan_row
          (local.get $ox) (local.get $oy) (local.get $oct) (local.get $max_r)
          (i32.add (local.get $depth) (i32.const 1))
          (local.get $s_num) (local.get $s_den)
          (local.get $e_num) (local.get $e_den))
      )
    )
  )

  ;; Tail-recursive 8-octant dispatcher
  (func $cast_octants (param $ox i32) (param $oy i32) (param $max_r i32) (param $oct i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $oct) (i32.const 8))
      (then (return))
    )
    (call $scan_row
      (local.get $ox) (local.get $oy) (local.get $oct) (local.get $max_r)
      (i32.const 1)
      (i32.const 0) (i32.const 1)
      (i32.const 1) (i32.const 1))
    (return_call $cast_octants
      (local.get $ox) (local.get $oy) (local.get $max_r)
      (i32.add (local.get $oct) (i32.const 1)))
  )

  ;; Compute full 360-degree symmetric FOV from (ox, oy) into VIS_BASE
  (func $compute_fov (param $ox i32) (param $oy i32) (param $max_r i32)
    (memory.fill (global.get $VIS_BASE) (i32.const 0) (global.get $BITBOARD_B))
    (call $mark_visible (local.get $ox) (local.get $oy) (i32.const 0) (i32.const 0) (local.get $max_r))
    (call $cast_octants (local.get $ox) (local.get $oy) (local.get $max_r) (i32.const 0))
  )

  ;; Merge VIS_BASE into FOG_BASE and return count of newly discovered tiles
  (func $merge_fog (result i64)
    (local $i i32)
    (local $v i64)
    (local $f i64)
    (local $newly i64)
    (local.set $i (i32.const 0))
    (local.set $newly (i64.const 0))
    (loop $wloop
      (local.set $v (i64.load (i32.add (global.get $VIS_BASE) (local.get $i))))
      (local.set $f (i64.load (i32.add (global.get $FOG_BASE) (local.get $i))))
      (local.set $newly (i64.add (local.get $newly)
                                 (i64.popcnt (i64.and (local.get $v) (i64.xor (local.get $f) (i64.const -1))))))
      (i64.store (i32.add (global.get $FOG_BASE) (local.get $i)) (i64.or (local.get $f) (local.get $v)))
      (local.set $i (i32.add (local.get $i) (i32.const 8)))
      (@metadata.code.branch_hint "\01")
      (br_if $wloop (i32.lt_u (local.get $i) (global.get $BITBOARD_B)))
    )
    (local.get $newly)
  )

  ;; --------------------------------------------------------------------------
  ;; Procedural Roguelike Dungeon Generator (rooms, corridors, pillars, alcoves)
  ;; --------------------------------------------------------------------------
  (func $carve_rect (param $x0 i32) (param $y0 i32) (param $x1 i32) (param $y1 i32)
    (local $y i32)
    (local $x i32)
    (local.set $y (local.get $y0))
    (loop $yloop
      (local.set $x (local.get $x0))
      (loop $xloop
        (call $bit_clear (global.get $MAP_BASE) (local.get $x) (local.get $y))
        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $xloop (i32.le_s (local.get $x) (local.get $x1)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $yloop (i32.le_s (local.get $y) (local.get $y1)))
    )
  )

  (func $build_dungeon (param $seed i64)
    (local $r i32)
    (local $rx i32) (local $ry i32) (local $rw i32) (local $rh i32)
    (local $cx i32) (local $cy i32)
    (local $px i32) (local $py i32)
    (local $x0 i32) (local $x1 i32) (local $y0 i32) (local $y1 i32)
    (local $p i32)
    (local $tx i32) (local $ty i32)

    (global.set $rng_state (local.get $seed))
    ;; Fill entire 128x128 map with walls (0xFF)
    (memory.fill (global.get $MAP_BASE) (i32.const 255) (global.get $BITBOARD_B))

    (local.set $px (i32.const 64))
    (local.set $py (i32.const 64))
    (call $carve_rect (i32.const 56) (i32.const 56) (i32.const 72) (i32.const 72))

    ;; Carve 42 interconnected chambers with wide corridors
    (local.set $r (i32.const 0))
    (loop $rooms
      (local.set $rw (i32.add (i32.const 8) (i32.and (call $next_u32) (i32.const 15))))
      (local.set $rh (i32.add (i32.const 8) (i32.and (call $next_u32) (i32.const 15))))
      (local.set $rx (i32.add (i32.const 3) (i32.rem_u (call $next_u32) (i32.sub (i32.const 122) (local.get $rw)))))
      (local.set $ry (i32.add (i32.const 3) (i32.rem_u (call $next_u32) (i32.sub (i32.const 122) (local.get $rh)))))

      (call $carve_rect (local.get $rx) (local.get $ry)
                        (i32.add (local.get $rx) (local.get $rw))
                        (i32.add (local.get $ry) (local.get $rh)))

      (local.set $cx (i32.add (local.get $rx) (i32.shr_u (local.get $rw) (i32.const 1))))
      (local.set $cy (i32.add (local.get $ry) (i32.shr_u (local.get $rh) (i32.const 1))))

      ;; L-shaped 2-tile-wide corridor from (px, py) to (cx, cy)
      (local.set $x0 (select (local.get $px) (local.get $cx) (i32.lt_s (local.get $px) (local.get $cx))))
      (local.set $x1 (select (local.get $cx) (local.get $px) (i32.lt_s (local.get $px) (local.get $cx))))
      (call $carve_rect (local.get $x0) (local.get $py) (local.get $x1) (i32.add (local.get $py) (i32.const 1)))

      (local.set $y0 (select (local.get $py) (local.get $cy) (i32.lt_s (local.get $py) (local.get $cy))))
      (local.set $y1 (select (local.get $cy) (local.get $py) (i32.lt_s (local.get $py) (local.get $cy))))
      (call $carve_rect (local.get $cx) (local.get $y0) (i32.add (local.get $cx) (i32.const 1)) (local.get $y1))

      (local.set $px (local.get $cx))
      (local.set $py (local.get $cy))

      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $rooms (i32.lt_u (local.get $r) (i32.const 42)))
    )

    ;; Scatter 260 single-tile pillars and columns to create rich shadow splits
    (local.set $p (i32.const 0))
    (loop $pillars
      (local.set $tx (i32.add (i32.const 4) (i32.rem_u (call $next_u32) (i32.const 120))))
      (local.set $ty (i32.add (i32.const 4) (i32.rem_u (call $next_u32) (i32.const 120))))
      (call $bit_set (global.get $MAP_BASE) (local.get $tx) (local.get $ty))
      ;; Occasionally make a 2x1 or 1x2 column
      (if (i32.eqz (i32.and (local.get $p) (i32.const 3)))
        (then (call $bit_set (global.get $MAP_BASE) (i32.add (local.get $tx) (i32.const 1)) (local.get $ty)))
      )
      (local.set $p (i32.add (local.get $p) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $pillars (i32.lt_u (local.get $p) (i32.const 260)))
    )
  )

  ;; Mix a 64-bit value into running hash
  (func $hash_mix (param $h i64) (param $v i64) (result i64)
    (local $x i64)
    (local.set $x (i64.xor (local.get $h) (i64.add (local.get $v) (i64.const 0x9e3779b97f4a7c15))))
    (i64.mul (i64.rotl (local.get $x) (i64.const 27)) (i64.const 0xbf58476d1ce4e5b9))
  )

  ;; --------------------------------------------------------------------------
  ;; Exported Benchmark Entrypoint: pure, deterministic, idempotent
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $map_idx i32)
    (local $step i32)
    (local $ox i32) (local $oy i32)
    (local $bx i32) (local $by i32)
    (local $tries i32)
    (local $radius i32)
    (local $hash i64)
    (local $newly i64)
    (local $i i32)
    (local $ab i32) (local $ba i32)
    (local $sym_ok i64) (local $sym_fail i64)

    ;; Reset all mutable state
    (global.set $vis_tiles (i64.const 0))
    (global.set $rows_scanned (i64.const 0))
    (local.set $hash (i64.const 0xcbf29ce484222325))
    (local.set $sym_ok (i64.const 0))
    (local.set $sym_fail (i64.const 0))

    ;; Run across 6 procedurally generated 128x128 roguelike dungeons
    (local.set $map_idx (i32.const 0))
    (loop $map_loop
      (call $build_dungeon (i64.add (i64.const 0x51a7f01234567890)
                                    (i64.mul (i64.extend_i32_u (local.get $map_idx))
                                             (i64.const 0x2545f4914f6cdd1d))))

      ;; Clear fog-of-war & light grids for this dungeon
      (memory.fill (global.get $FOG_BASE) (i32.const 0) (global.get $BITBOARD_B))
      (memory.fill (global.get $LIGHT_BASE) (i32.const 0) (i32.const 16384))

      ;; Patrol 24 open-floor observer positions per dungeon (144 full 8-octant casts)
      (local.set $step (i32.const 0))
      (loop $patrol_loop
        ;; Find an open floor tile deterministically
        (local.set $tries (i32.const 0))
        (local.set $ox (i32.const 64))
        (local.set $oy (i32.const 64))
        (loop $find_open
          (local.set $ox (i32.add (i32.const 6) (i32.rem_u (call $next_u32) (i32.const 116))))
          (local.set $oy (i32.add (i32.const 6) (i32.rem_u (call $next_u32) (i32.const 116))))
          (local.set $tries (i32.add (local.get $tries) (i32.const 1)))
          (@metadata.code.branch_hint "\00")
          (br_if $find_open
            (i32.and (call $is_wall (local.get $ox) (local.get $oy))
                     (i32.lt_u (local.get $tries) (i32.const 64))))
        )
        ;; Ensure origin is floor if fallback triggered
        (call $bit_clear (global.get $MAP_BASE) (local.get $ox) (local.get $oy))

        ;; Varying torch radii in [22 .. 33]
        (local.set $radius (i32.add (i32.const 22) (i32.rem_u (local.get $step) (i32.const 12))))
        (call $compute_fov (local.get $ox) (local.get $oy) (local.get $radius))
        (local.set $newly (call $merge_fog))
        (local.set $hash (call $hash_mix (local.get $hash) (local.get $newly)))

        ;; Every 6th step, perform an exact symmetry audit between (ox, oy) and a nearby floor tile (bx, by)
        (@metadata.code.branch_hint "\00")
        (if (i32.eqz (i32.rem_u (local.get $step) (i32.const 6)))
          (then
            (memory.copy (global.get $SYMV_BASE) (global.get $VIS_BASE) (global.get $BITBOARD_B))
            (local.set $bx (i32.add (local.get $ox) (i32.sub (i32.rem_u (call $next_u32) (i32.const 21)) (i32.const 10))))
            (local.set $by (i32.add (local.get $oy) (i32.sub (i32.rem_u (call $next_u32) (i32.const 21)) (i32.const 10))))
            (if (i32.and (i32.and (i32.ge_s (local.get $bx) (i32.const 2)) (i32.lt_s (local.get $bx) (i32.const 126)))
                         (i32.and (i32.ge_s (local.get $by) (i32.const 2)) (i32.lt_s (local.get $by) (i32.const 126))))
              (then
                (if (i32.eqz (call $is_wall (local.get $bx) (local.get $by)))
                  (then
                    (local.set $ab (call $bit_get (global.get $SYMV_BASE) (local.get $bx) (local.get $by)))
                    (call $compute_fov (local.get $bx) (local.get $by) (local.get $radius))
                    (local.set $ba (call $bit_get (global.get $VIS_BASE) (local.get $ox) (local.get $oy)))
                    (@metadata.code.branch_hint "\01")
                    (if (i32.eq (local.get $ab) (local.get $ba))
                      (then (local.set $sym_ok (i64.add (local.get $sym_ok) (i64.const 1))))
                      (else (local.set $sym_fail (i64.add (local.get $sym_fail) (i64.const 1))))
                    )
                  )
                )
              )
            )
          )
        )

        (local.set $step (i32.add (local.get $step) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $patrol_loop (i32.lt_u (local.get $step) (i32.const 24)))
      )

      ;; Fold FOG_BASE bitboard (256 x i64) into checksum
      (local.set $i (i32.const 0))
      (loop $fog_hash
        (local.set $hash (call $hash_mix (local.get $hash) (i64.load (i32.add (global.get $FOG_BASE) (local.get $i)))))
        (local.set $i (i32.add (local.get $i) (i32.const 8)))
        (@metadata.code.branch_hint "\01")
        (br_if $fog_hash (i32.lt_u (local.get $i) (global.get $BITBOARD_B)))
      )

      ;; Fold LIGHT_BASE (2048 x i64 = 16384 bytes) into checksum
      (local.set $i (i32.const 0))
      (loop $light_hash
        (local.set $hash (call $hash_mix (local.get $hash) (i64.load (i32.add (global.get $LIGHT_BASE) (local.get $i)))))
        (local.set $i (i32.add (local.get $i) (i32.const 8)))
        (@metadata.code.branch_hint "\01")
        (br_if $light_hash (i32.lt_u (local.get $i) (i32.const 16384)))
      )

      (local.set $map_idx (i32.add (local.get $map_idx) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $map_loop (i32.lt_u (local.get $map_idx) (i32.const 6)))
    )

    ;; Trap if any symmetry violation ever occurred (guarantees exact symmetry!)
    (@metadata.code.branch_hint "\00")
    (if (i64.ne (local.get $sym_fail) (i64.const 0))
      (then (unreachable))
    )

    ;; Mix telemetry into final checksum
    (local.set $hash (call $hash_mix (local.get $hash) (global.get $vis_tiles)))
    (local.set $hash (call $hash_mix (local.get $hash) (global.get $rows_scanned)))
    (local.set $hash (call $hash_mix (local.get $hash) (local.get $sym_ok)))
    (local.get $hash)
  )
)
