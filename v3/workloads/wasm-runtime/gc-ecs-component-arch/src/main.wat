(module
  ;; ==========================================================================
  ;; gc-ecs-component-arch (Wasm 3.0)
  ;;
  ;; Archetype Entity-Component-System (ECS) tick simulator:
  ;;   - WasmGC struct/array archetype tables, entity-location index, and
  ;;     component arrays (Health, AI, Collider)
  ;;   - Typed function references (`call_ref`) for bitmask-filtered ECS systems
  ;;   - Linear-memory SOA physics chunks updated 4-wide with Wasm 3.0
  ;;     relaxed-SIMD (`f32x4.relaxed_madd`, `f32x4.relaxed_nmadd`,
  ;;     `f32x4.relaxed_min`, `f32x4.relaxed_max`, `i32x4.relaxed_laneselect`,
  ;;     `i32x4.relaxed_trunc_f32x4_s`)
  ;;   - Structural archetype migration (swap-remove + cross-archetype copy)
  ;;   - Bulk-memory (`memory.fill`, `memory.copy`) for spatial grid & snapshots
  ;; ==========================================================================

  (rec
    (type $i32_arr (array (mut i32)))

    ;; Entity location handle inside archetype storage
    (type $entity_loc (struct
      (field $arch_id (mut i32))
      (field $row     (mut i32))
      (field $gen     (mut i32))
    ))

    ;; Archetype descriptor: bitmask + SOA chunk base + GC component columns
    (type $archetype (struct
      (field $id         i32)
      (field $mask       i32)
      (field $count      (mut i32))
      (field $cap        i32)
      (field $soa_base   i32)
      (field $entity_ids (ref $i32_arr))
      (field $hp         (ref null $i32_arr))
      (field $ai         (ref null $i32_arr))
      (field $col        (ref null $i32_arr))
    ))

    (type $arch_arr (array (mut (ref null $archetype))))
    (type $loc_arr  (array (mut (ref null $entity_loc))))

    ;; Typed ECS system function signature
    (type $sys_fn (func (param (ref $world)) (param (ref $archetype)) (param f32) (result i32)))

    ;; Registered ECS system with required & excluded component bitmasks
    (type $system (struct
      (field $req_mask  i32)
      (field $excl_mask i32)
      (field $fn        (ref $sys_fn))
    ))

    (type $sys_arr (array (mut (ref null $system))))

    ;; Root ECS world container
    (type $world (struct
      (field $archetypes (ref $arch_arr))
      (field $entities   (ref $loc_arr))
      (field $systems    (ref $sys_arr))
      (field $tick       (mut i32))
      (field $migrations (mut i32))
      (field $hits       (mut i32))
      (field $snap_hash  (mut i64))
    ))
  )

  ;; Declare system functions referenced by ref.func
  (elem declare func
    $sys_ai_steering
    $sys_physics_accel
    $sys_physics_kinematic
    $sys_spatial_collision
    $sys_health_migrate
  )

  ;; 2 pages (131,072 bytes):
  ;;   0x00000 .. 0x0D7FF : 6 archetypes * 9 SOA f32 columns * 256 entities (55,296 B)
  ;;   0x10000 .. 0x10FFF : 1024-cell spatial collision hash grid (4,096 B)
  ;;   0x12000 .. 0x143FF : telemetry SOA snapshot buffer (9,216 B)
  (memory $mem 2)

  ;; Component bitmask constants
  (global $C_POS      i32 (i32.const 1))
  (global $C_VEL      i32 (i32.const 2))
  (global $C_ACC      i32 (i32.const 4))
  (global $C_HEALTH   i32 (i32.const 8))
  (global $C_AI       i32 (i32.const 16))
  (global $C_COLLIDER i32 (i32.const 32))
  (global $C_DEAD     i32 (i32.const 64))

  ;; SOA column byte offsets within an archetype chunk (CAP=256 => 1024 B/col)
  (global $ARCH_CAP   i32 (i32.const 256))
  (global $COL_BYTES  i32 (i32.const 1024))
  (global $ARCH_BYTES i32 (i32.const 9216))
  (global $GRID_BASE  i32 (i32.const 65536))
  (global $SNAP_BASE  i32 (i32.const 73728))

  ;; ==========================================================================
  ;; Helpers: FNV-1a 64-bit Fold & Scalar SOA Column Accessors
  ;; ==========================================================================
  (func $fnv64 (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 0x100000001b3))
  )

  (func $soa_addr (param $base i32) (param $col i32) (param $row i32) (result i32)
    (i32.add
      (i32.add (local.get $base) (i32.mul (local.get $col) (global.get $COL_BYTES)))
      (i32.shl (local.get $row) (i32.const 2)))
  )

  ;; ==========================================================================
  ;; Archetype Construction & Entity Spawning
  ;; ==========================================================================
  (func $make_archetype (param $id i32) (param $mask i32) (result (ref $archetype))
    (local $cap i32)
    (local.set $cap (global.get $ARCH_CAP))
    (struct.new $archetype
      (local.get $id)
      (local.get $mask)
      (i32.const 0)
      (local.get $cap)
      (i32.mul (local.get $id) (global.get $ARCH_BYTES))
      (array.new_default $i32_arr (local.get $cap))
      (if (result (ref null $i32_arr)) (i32.and (local.get $mask) (global.get $C_HEALTH))
        (then (array.new_default $i32_arr (local.get $cap)))
        (else (ref.null $i32_arr)))
      (if (result (ref null $i32_arr)) (i32.and (local.get $mask) (global.get $C_AI))
        (then (array.new_default $i32_arr (local.get $cap)))
        (else (ref.null $i32_arr)))
      (if (result (ref null $i32_arr)) (i32.and (local.get $mask) (global.get $C_COLLIDER))
        (then (array.new_default $i32_arr (local.get $cap)))
        (else (ref.null $i32_arr)))
    )
  )

  (func $spawn_entity
    (param $w (ref $world))
    (param $eid i32)
    (param $arch_id i32)
    (param $rng i32)
    (result i32)
    (local $arch (ref $archetype))
    (local $row i32)
    (local $base i32)
    (local $mask i32)
    (local $v i32)

    (local.set $arch (ref.as_non_null (array.get $arch_arr (struct.get $world $archetypes (local.get $w)) (local.get $arch_id))))
    (local.set $row (struct.get $archetype $count (local.get $arch)))
    (local.set $base (struct.get $archetype $soa_base (local.get $arch)))
    (local.set $mask (struct.get $archetype $mask (local.get $arch)))

    ;; Record entity location & ID
    (array.set $loc_arr (struct.get $world $entities (local.get $w)) (local.get $eid)
      (struct.new $entity_loc (local.get $arch_id) (local.get $row) (i32.const 1)))
    (array.set $i32_arr (struct.get $archetype $entity_ids (local.get $arch)) (local.get $row) (local.get $eid))

    ;; Position (columns 0,1,2) in [-96.0, +96.0] using exact quarter-integer steps
    (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
    (f32.store (call $soa_addr (local.get $base) (i32.const 0) (local.get $row))
      (f32.mul (f32.convert_i32_s (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 511)) (i32.const 256))) (f32.const 0.25)))
    (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
    (f32.store (call $soa_addr (local.get $base) (i32.const 1) (local.get $row))
      (f32.mul (f32.convert_i32_s (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 511)) (i32.const 256))) (f32.const 0.25)))
    (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
    (f32.store (call $soa_addr (local.get $base) (i32.const 2) (local.get $row))
      (f32.mul (f32.convert_i32_s (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 511)) (i32.const 256))) (f32.const 0.25)))

    ;; Velocity (columns 3,4,5) if C_VEL
    (if (i32.and (local.get $mask) (global.get $C_VEL))
      (then
        (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
        (f32.store (call $soa_addr (local.get $base) (i32.const 3) (local.get $row))
          (f32.mul (f32.convert_i32_s (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 127)) (i32.const 64))) (f32.const 0.25)))
        (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
        (f32.store (call $soa_addr (local.get $base) (i32.const 4) (local.get $row))
          (f32.mul (f32.convert_i32_s (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 127)) (i32.const 64))) (f32.const 0.25)))
        (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
        (f32.store (call $soa_addr (local.get $base) (i32.const 5) (local.get $row))
          (f32.mul (f32.convert_i32_s (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 127)) (i32.const 64))) (f32.const 0.25)))
      ))

    ;; Acceleration (columns 6,7,8) if C_ACC
    (if (i32.and (local.get $mask) (global.get $C_ACC))
      (then
        (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
        (f32.store (call $soa_addr (local.get $base) (i32.const 6) (local.get $row))
          (f32.mul (f32.convert_i32_s (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 31)) (i32.const 16))) (f32.const 0.125)))
        (f32.store (call $soa_addr (local.get $base) (i32.const 7) (local.get $row)) (f32.const -1.5))
        (f32.store (call $soa_addr (local.get $base) (i32.const 8) (local.get $row))
          (f32.mul (f32.convert_i32_s (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 31)) (i32.const 16))) (f32.const 0.125)))
      ))

    ;; Health component (packed: low 16 = hp 80..207, high 16 = shield 16..79)
    (if (i32.and (local.get $mask) (global.get $C_HEALTH))
      (then
        (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
        (local.set $v
          (i32.or
            (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 12)) (i32.const 127)) (i32.const 80))
            (i32.shl (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 20)) (i32.const 63)) (i32.const 16)) (i32.const 16))))
        (array.set $i32_arr (ref.as_non_null (struct.get $archetype $hp (local.get $arch))) (local.get $row) (local.get $v))))

    ;; AI component (bits 0..1 = state, bits 2..3 = team, bits 8..15 = cooldown)
    (if (i32.and (local.get $mask) (global.get $C_AI))
      (then
        (array.set $i32_arr (ref.as_non_null (struct.get $archetype $ai (local.get $arch))) (local.get $row)
          (i32.or
            (i32.and (local.get $eid) (i32.const 15))
            (i32.shl (i32.and (local.get $rng) (i32.const 31)) (i32.const 8))))))

    ;; Collider component (low 8 = radius, high 24 = hit count)
    (if (i32.and (local.get $mask) (global.get $C_COLLIDER))
      (then
        (array.set $i32_arr (ref.as_non_null (struct.get $archetype $col (local.get $arch))) (local.get $row)
          (i32.add (i32.and (local.get $eid) (i32.const 7)) (i32.const 2)))))

    (struct.set $archetype $count (local.get $arch) (i32.add (local.get $row) (i32.const 1)))
    (local.get $rng)
  )

  ;; ==========================================================================
  ;; Structural Archetype Migration (Source -> Arch 5: Disabled/Debris)
  ;; Swap-removes vacated row in source & updates entity_loc table
  ;; ==========================================================================
  (func $migrate_to_debris (param $w (ref $world)) (param $src (ref $archetype)) (param $row i32) (result i32)
    (local $dst (ref $archetype))
    (local $dst_row i32)
    (local $last_row i32)
    (local $eid i32)
    (local $moved_eid i32)
    (local $sbase i32)
    (local $dbase i32)
    (local $c i32)
    (local $loc (ref $entity_loc))

    (local.set $dst (ref.as_non_null (array.get $arch_arr (struct.get $world $archetypes (local.get $w)) (i32.const 5))))
    (local.set $dst_row (struct.get $archetype $count (local.get $dst)))
    (if (i32.ge_u (local.get $dst_row) (struct.get $archetype $cap (local.get $dst)))
      (then (return (i32.const 0))))

    (local.set $sbase (struct.get $archetype $soa_base (local.get $src)))
    (local.set $dbase (struct.get $archetype $soa_base (local.get $dst)))
    (local.set $eid (array.get $i32_arr (struct.get $archetype $entity_ids (local.get $src)) (local.get $row)))

    ;; Copy POS & VEL (columns 0..5) into destination debris row (halving velocity)
    (local.set $c (i32.const 0))
    (loop $copy_cols
      (f32.store
        (call $soa_addr (local.get $dbase) (local.get $c) (local.get $dst_row))
        (if (result f32) (i32.lt_u (local.get $c) (i32.const 3))
          (then (f32.load (call $soa_addr (local.get $sbase) (local.get $c) (local.get $row))))
          (else (f32.mul (f32.load (call $soa_addr (local.get $sbase) (local.get $c) (local.get $row))) (f32.const 0.5)))))
      (local.set $c (i32.add (local.get $c) (i32.const 1)))
      (br_if $copy_cols (i32.lt_u (local.get $c) (i32.const 6)))
    )

    ;; Register entity in destination archetype
    (array.set $i32_arr (struct.get $archetype $entity_ids (local.get $dst)) (local.get $dst_row) (local.get $eid))
    (struct.set $archetype $count (local.get $dst) (i32.add (local.get $dst_row) (i32.const 1)))

    (local.set $loc (ref.as_non_null (array.get $loc_arr (struct.get $world $entities (local.get $w)) (local.get $eid))))
    (struct.set $entity_loc $arch_id (local.get $loc) (i32.const 5))
    (struct.set $entity_loc $row (local.get $loc) (local.get $dst_row))
    (struct.set $entity_loc $gen (local.get $loc) (i32.add (struct.get $entity_loc $gen (local.get $loc)) (i32.const 1)))

    ;; Swap-remove last row of source archetype into vacated $row
    (local.set $last_row (i32.sub (struct.get $archetype $count (local.get $src)) (i32.const 1)))
    (if (i32.lt_u (local.get $row) (local.get $last_row))
      (then
        (local.set $moved_eid (array.get $i32_arr (struct.get $archetype $entity_ids (local.get $src)) (local.get $last_row)))
        (array.set $i32_arr (struct.get $archetype $entity_ids (local.get $src)) (local.get $row) (local.get $moved_eid))

        ;; Copy all 9 SOA float lanes from last_row -> row
        (local.set $c (i32.const 0))
        (loop $swap_soa
          (f32.store
            (call $soa_addr (local.get $sbase) (local.get $c) (local.get $row))
            (f32.load (call $soa_addr (local.get $sbase) (local.get $c) (local.get $last_row))))
          (local.set $c (i32.add (local.get $c) (i32.const 1)))
          (br_if $swap_soa (i32.lt_u (local.get $c) (i32.const 9)))
        )

        ;; Copy GC component arrays if present
        (if (i32.eqz (ref.is_null (struct.get $archetype $hp (local.get $src))))
          (then
            (array.set $i32_arr (ref.as_non_null (struct.get $archetype $hp (local.get $src))) (local.get $row)
              (array.get $i32_arr (ref.as_non_null (struct.get $archetype $hp (local.get $src))) (local.get $last_row)))))
        (if (i32.eqz (ref.is_null (struct.get $archetype $ai (local.get $src))))
          (then
            (array.set $i32_arr (ref.as_non_null (struct.get $archetype $ai (local.get $src))) (local.get $row)
              (array.get $i32_arr (ref.as_non_null (struct.get $archetype $ai (local.get $src))) (local.get $last_row)))))
        (if (i32.eqz (ref.is_null (struct.get $archetype $col (local.get $src))))
          (then
            (array.set $i32_arr (ref.as_non_null (struct.get $archetype $col (local.get $src))) (local.get $row)
              (array.get $i32_arr (ref.as_non_null (struct.get $archetype $col (local.get $src))) (local.get $last_row)))))

        ;; Update moved entity's row pointer
        (local.set $loc (ref.as_non_null (array.get $loc_arr (struct.get $world $entities (local.get $w)) (local.get $moved_eid))))
        (struct.set $entity_loc $row (local.get $loc) (local.get $row))
      ))

    (struct.set $archetype $count (local.get $src) (local.get $last_row))
    (struct.set $world $migrations (local.get $w) (i32.add (struct.get $world $migrations (local.get $w)) (i32.const 1)))
    (i32.const 1)
  )

  ;; ==========================================================================
  ;; System 1: AI Steering & Waypoint Force Generator (req: POS | VEL | AI)
  ;; ==========================================================================
  (func $sys_ai_steering (type $sys_fn)
    (param $w (ref $world)) (param $arch (ref $archetype)) (param $dt f32) (result i32)
    (local $ai_arr (ref $i32_arr))
    (local $n i32) (local $i i32) (local $base i32)
    (local $has_acc i32) (local $tick i32)
    (local $packed i32) (local $state i32) (local $team i32) (local $cd i32)
    (local $tx f32) (local $tz f32)
    (local $dx f32) (local $dz f32)

    (local.set $ai_arr (ref.as_non_null (struct.get $archetype $ai (local.get $arch))))
    (local.set $n (struct.get $archetype $count (local.get $arch)))
    (local.set $base (struct.get $archetype $soa_base (local.get $arch)))
    (local.set $has_acc (i32.and (struct.get $archetype $mask (local.get $arch)) (global.get $C_ACC)))
    (local.set $tick (struct.get $world $tick (local.get $w)))

    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $packed (array.get $i32_arr (local.get $ai_arr) (local.get $i)))
        (local.set $state (i32.and (local.get $packed) (i32.const 3)))
        (local.set $team  (i32.and (i32.shr_u (local.get $packed) (i32.const 2)) (i32.const 3)))
        (local.set $cd    (i32.shr_u (local.get $packed) (i32.const 8)))

        ;; Transition AI state when cooldown expires
        (if (i32.eqz (local.get $cd))
          (then
            (local.set $state (i32.and (i32.add (local.get $state) (i32.const 1)) (i32.const 3)))
            (local.set $cd (i32.add (i32.and (i32.add (local.get $tick) (local.get $i)) (i32.const 7)) (i32.const 4))))
          (else
            (local.set $cd (i32.sub (local.get $cd) (i32.const 1)))))

        (array.set $i32_arr (local.get $ai_arr) (local.get $i)
          (i32.or (i32.or (local.get $state) (i32.shl (local.get $team) (i32.const 2))) (i32.shl (local.get $cd) (i32.const 8))))

        ;; Waypoint target derived from state & team
        (local.set $tx (f32.mul (f32.convert_i32_s (i32.sub (i32.mul (local.get $state) (i32.const 32)) (i32.const 48))) (f32.const 1.0)))
        (local.set $tz (f32.mul (f32.convert_i32_s (i32.sub (i32.mul (local.get $team) (i32.const 32)) (i32.const 48))) (f32.const 1.0)))

        (local.set $dx (f32.sub (local.get $tx) (f32.load (call $soa_addr (local.get $base) (i32.const 0) (local.get $i)))))
        (local.set $dz (f32.sub (local.get $tz) (f32.load (call $soa_addr (local.get $base) (i32.const 2) (local.get $i)))))

        (if (local.get $has_acc)
          (then
            (f32.store (call $soa_addr (local.get $base) (i32.const 6) (local.get $i)) (f32.mul (local.get $dx) (f32.const 0.125)))
            (f32.store (call $soa_addr (local.get $base) (i32.const 8) (local.get $i)) (f32.mul (local.get $dz) (f32.const 0.125))))
          (else
            ;; Kinematic drone velocity nudge
            (f32.store (call $soa_addr (local.get $base) (i32.const 3) (local.get $i))
              (f32.add (f32.load (call $soa_addr (local.get $base) (i32.const 3) (local.get $i))) (f32.mul (local.get $dx) (f32.const 0.03125))))
            (f32.store (call $soa_addr (local.get $base) (i32.const 5) (local.get $i))
              (f32.add (f32.load (call $soa_addr (local.get $base) (i32.const 5) (local.get $i))) (f32.mul (local.get $dz) (f32.const 0.03125))))))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
    (local.get $n)
  )

  ;; ==========================================================================
  ;; System 2: Relaxed-SIMD Accelerated Physics Integrator
  ;; (req: POS | VEL | ACC) — processes 4 SOA entities per iteration using
  ;;   f32x4.relaxed_madd, f32x4.relaxed_nmadd,
  ;;   f32x4.relaxed_min, f32x4.relaxed_max, i32x4.relaxed_laneselect
  ;; ==========================================================================
  (func $sys_physics_accel (type $sys_fn)
    (param $w (ref $world)) (param $arch (ref $archetype)) (param $dt f32) (result i32)
    (local $n i32) (local $i i32) (local $base i32) (local $axis i32)
    (local $p_off i32) (local $v_off i32) (local $a_off i32)
    (local $v_dt v128) (local $v_drag v128)
    (local $v_lo v128) (local $v_hi v128)
    (local $p v128) (local $v v128) (local $a v128)
    (local $clamped v128) (local $oob v128) (local $neg_v v128)

    (local.set $n (struct.get $archetype $count (local.get $arch)))
    (if (i32.eqz (local.get $n)) (then (return (i32.const 0))))
    (local.set $base (struct.get $archetype $soa_base (local.get $arch)))

    (local.set $v_dt   (f32x4.splat (local.get $dt)))
    (local.set $v_drag (f32x4.splat (f32.const 0.015625))) ;; 1/64 aerodynamic drag
    (local.set $v_lo   (f32x4.splat (f32.const -128.0)))
    (local.set $v_hi   (f32x4.splat (f32.const 128.0)))

    ;; Integrate X, Y, Z SOA columns 4-wide (round up to multiple of 4 within CAP=256)
    (local.set $axis (i32.const 0))
    (loop $axes
      (local.set $p_off (i32.add (local.get $base) (i32.mul (local.get $axis) (global.get $COL_BYTES))))
      (local.set $v_off (i32.add (local.get $base) (i32.mul (i32.add (local.get $axis) (i32.const 3)) (global.get $COL_BYTES))))
      (local.set $a_off (i32.add (local.get $base) (i32.mul (i32.add (local.get $axis) (i32.const 6)) (global.get $COL_BYTES))))

      (local.set $i (i32.const 0))
      (loop $vec_loop
        (local.set $p (v128.load (i32.add (local.get $p_off) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $v (v128.load (i32.add (local.get $v_off) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $a (v128.load (i32.add (local.get $a_off) (i32.shl (local.get $i) (i32.const 2)))))

        ;; Dragged acceleration: a_eff = a - v * drag  (f32x4.relaxed_nmadd)
        (local.set $a (f32x4.relaxed_nmadd (local.get $v) (local.get $v_drag) (local.get $a)))

        ;; Velocity update: v' = a_eff * dt + v  (f32x4.relaxed_madd)
        (local.set $v (f32x4.relaxed_madd (local.get $a) (local.get $v_dt) (local.get $v)))

        ;; Position update: p' = v' * dt + p  (f32x4.relaxed_madd)
        (local.set $p (f32x4.relaxed_madd (local.get $v) (local.get $v_dt) (local.get $p)))

        ;; Clamp to [-128, +128] using f32x4.relaxed_min / f32x4.relaxed_max
        (local.set $clamped
          (f32x4.relaxed_max (local.get $v_lo) (f32x4.relaxed_min (local.get $v_hi) (local.get $p))))

        ;; Reflect velocity if out of bounds via i32x4.relaxed_laneselect
        (local.set $oob (f32x4.ne (local.get $p) (local.get $clamped)))
        (local.set $neg_v (f32x4.mul (local.get $v) (f32x4.splat (f32.const -0.75))))
        (local.set $v (i32x4.relaxed_laneselect (local.get $neg_v) (local.get $v) (local.get $oob)))

        (v128.store (i32.add (local.get $p_off) (i32.shl (local.get $i) (i32.const 2))) (local.get $clamped))
        (v128.store (i32.add (local.get $v_off) (i32.shl (local.get $i) (i32.const 2))) (local.get $v))

        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br_if $vec_loop (i32.lt_u (local.get $i) (local.get $n)))
      )

      (local.set $axis (i32.add (local.get $axis) (i32.const 1)))
      (br_if $axes (i32.lt_u (local.get $axis) (i32.const 3)))
    )
    (local.get $n)
  )

  ;; ==========================================================================
  ;; System 3: Relaxed-SIMD Kinematic Integrator (req: POS | VEL, excl: ACC)
  ;; ==========================================================================
  (func $sys_physics_kinematic (type $sys_fn)
    (param $w (ref $world)) (param $arch (ref $archetype)) (param $dt f32) (result i32)
    (local $n i32) (local $i i32) (local $base i32) (local $axis i32)
    (local $p_off i32) (local $v_off i32)
    (local $v_dt v128) (local $v_lo v128) (local $v_hi v128) (local $v_damp v128)
    (local $p v128) (local $v v128) (local $clamped v128) (local $oob v128)

    (local.set $n (struct.get $archetype $count (local.get $arch)))
    (if (i32.eqz (local.get $n)) (then (return (i32.const 0))))
    (local.set $base (struct.get $archetype $soa_base (local.get $arch)))

    (local.set $v_dt   (f32x4.splat (local.get $dt)))
    (local.set $v_lo   (f32x4.splat (f32.const -128.0)))
    (local.set $v_hi   (f32x4.splat (f32.const 128.0)))
    (local.set $v_damp (f32x4.splat (f32.const 0.0078125))) ;; gentle damping for debris/drones

    (local.set $axis (i32.const 0))
    (loop $axes
      (local.set $p_off (i32.add (local.get $base) (i32.mul (local.get $axis) (global.get $COL_BYTES))))
      (local.set $v_off (i32.add (local.get $base) (i32.mul (i32.add (local.get $axis) (i32.const 3)) (global.get $COL_BYTES))))

      (local.set $i (i32.const 0))
      (loop $vec_loop
        (local.set $p (v128.load (i32.add (local.get $p_off) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $v (v128.load (i32.add (local.get $v_off) (i32.shl (local.get $i) (i32.const 2)))))

        ;; Damped velocity: v' = v - v * damp
        (local.set $v (f32x4.relaxed_nmadd (local.get $v) (local.get $v_damp) (local.get $v)))
        ;; Position step: p' = v' * dt + p
        (local.set $p (f32x4.relaxed_madd (local.get $v) (local.get $v_dt) (local.get $p)))
        ;; Clamp & bounce
        (local.set $clamped
          (f32x4.relaxed_max (local.get $v_lo) (f32x4.relaxed_min (local.get $v_hi) (local.get $p))))
        (local.set $oob (f32x4.ne (local.get $p) (local.get $clamped)))
        (local.set $v (i32x4.relaxed_laneselect (f32x4.neg (local.get $v)) (local.get $v) (local.get $oob)))

        (v128.store (i32.add (local.get $p_off) (i32.shl (local.get $i) (i32.const 2))) (local.get $clamped))
        (v128.store (i32.add (local.get $v_off) (i32.shl (local.get $i) (i32.const 2))) (local.get $v))

        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br_if $vec_loop (i32.lt_u (local.get $i) (local.get $n)))
      )
      (local.set $axis (i32.add (local.get $axis) (i32.const 1)))
      (br_if $axes (i32.lt_u (local.get $axis) (i32.const 3)))
    )
    (local.get $n)
  )

  ;; ==========================================================================
  ;; System 4: Spatial Hash Collision Sweep (req: POS | COLLIDER)
  ;; Uses i32x4.relaxed_trunc_f32x4_s to quantize 4 entity coords -> grid cells
  ;; ==========================================================================
  (func $sys_spatial_collision (type $sys_fn)
    (param $w (ref $world)) (param $arch (ref $archetype)) (param $dt f32) (result i32)
    (local $n i32) (local $i i32) (local $lane i32) (local $base i32)
    (local $col_arr (ref $i32_arr))
    (local $hp_arr (ref null $i32_arr))
    (local $vx v128) (local $vz v128) (local $q_x v128) (local $q_z v128) (local $cell_vec v128)
    (local $v_bias v128) (local $v_scale v128)
    (local $cell i32) (local $gptr i32) (local $prev i32) (local $hits i32)
    (local $row i32) (local $packed i32) (local $hp i32) (local $sh i32)

    (local.set $n (struct.get $archetype $count (local.get $arch)))
    (if (i32.eqz (local.get $n)) (then (return (i32.const 0))))
    (local.set $base (struct.get $archetype $soa_base (local.get $arch)))
    (local.set $col_arr (ref.as_non_null (struct.get $archetype $col (local.get $arch))))
    (local.set $hp_arr (struct.get $archetype $hp (local.get $arch)))

    (local.set $v_bias  (f32x4.splat (f32.const 128.0)))
    (local.set $v_scale (f32x4.splat (f32.const 0.125))) ;; 256 / 8 = 32 cells per axis -> 32x32 = 1024 cells
    (local.set $hits (i32.const 0))

    (local.set $i (i32.const 0))
    (loop $chunk
      (local.set $vx (v128.load (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 2)))))
      (local.set $vz (v128.load (i32.add (i32.add (local.get $base) (i32.const 2048)) (i32.shl (local.get $i) (i32.const 2)))))

      ;; Quantize 4 positions into 0..31 cell indices via relaxed-SIMD trunc
      (local.set $q_x
        (v128.and
          (i32x4.relaxed_trunc_f32x4_s (f32x4.mul (f32x4.add (local.get $vx) (local.get $v_bias)) (local.get $v_scale)))
          (i32x4.splat (i32.const 31))))
      (local.set $q_z
        (v128.and
          (i32x4.relaxed_trunc_f32x4_s (f32x4.mul (f32x4.add (local.get $vz) (local.get $v_bias)) (local.get $v_scale)))
          (i32x4.splat (i32.const 31))))
      (local.set $cell_vec (v128.or (i32x4.shl (local.get $q_z) (i32.const 5)) (local.get $q_x)))

      ;; Unpack 4 lanes and update spatial grid occupancy
      (local.set $lane (i32.const 0))
      (loop $lanes
        (local.set $row (i32.add (local.get $i) (local.get $lane)))
        (if (i32.lt_u (local.get $row) (local.get $n))
          (then
            (local.set $cell
              (if (result i32) (i32.eq (local.get $lane) (i32.const 0))
                (then (i32x4.extract_lane 0 (local.get $cell_vec)))
                (else
                  (if (result i32) (i32.eq (local.get $lane) (i32.const 1))
                    (then (i32x4.extract_lane 1 (local.get $cell_vec)))
                    (else
                      (if (result i32) (i32.eq (local.get $lane) (i32.const 2))
                        (then (i32x4.extract_lane 2 (local.get $cell_vec)))
                        (else (i32x4.extract_lane 3 (local.get $cell_vec)))))))))

            (local.set $gptr (i32.add (global.get $GRID_BASE) (i32.shl (local.get $cell) (i32.const 2))))
            (local.set $prev (i32.load (local.get $gptr)))
            (i32.store (local.get $gptr) (i32.add (local.get $prev) (i32.const 1)))

            (if (i32.gt_u (local.get $prev) (i32.const 0))
              (then
                ;; Collision detected in spatial cell!
                (local.set $hits (i32.add (local.get $hits) (i32.const 1)))
                (array.set $i32_arr (local.get $col_arr) (local.get $row)
                  (i32.add (array.get $i32_arr (local.get $col_arr) (local.get $row)) (i32.const 256)))

                ;; Apply collision damage if entity has HEALTH
                (if (i32.eqz (ref.is_null (local.get $hp_arr)))
                  (then
                    (local.set $packed (array.get $i32_arr (ref.as_non_null (local.get $hp_arr)) (local.get $row)))
                    (local.set $hp (i32.and (local.get $packed) (i32.const 0xffff)))
                    (local.set $sh (i32.shr_u (local.get $packed) (i32.const 16)))
                    (if (i32.ge_u (local.get $sh) (i32.const 12))
                      (then (local.set $sh (i32.sub (local.get $sh) (i32.const 12))))
                      (else
                        (local.set $hp (i32.sub (local.get $hp) (i32.sub (i32.const 18) (local.get $sh))))
                        (local.set $sh (i32.const 0))
                        (if (i32.lt_s (local.get $hp) (i32.const 0))
                          (then (local.set $hp (i32.const 0))))))
                    (array.set $i32_arr (ref.as_non_null (local.get $hp_arr)) (local.get $row)
                      (i32.or (local.get $hp) (i32.shl (local.get $sh) (i32.const 16))))))))))

        (local.set $lane (i32.add (local.get $lane) (i32.const 1)))
        (br_if $lanes (i32.lt_u (local.get $lane) (i32.const 4)))
      )

      (local.set $i (i32.add (local.get $i) (i32.const 4)))
      (br_if $chunk (i32.lt_u (local.get $i) (local.get $n)))
    )

    (struct.set $world $hits (local.get $w) (i32.add (struct.get $world $hits (local.get $w)) (local.get $hits)))
    (local.get $hits)
  )

  ;; ==========================================================================
  ;; System 5: Health Attrition, Shield Regen & Structural Migration
  ;; (req: HEALTH, excl: DEAD)
  ;; ==========================================================================
  (func $sys_health_migrate (type $sys_fn)
    (param $w (ref $world)) (param $arch (ref $archetype)) (param $dt f32) (result i32)
    (local $hp_arr (ref $i32_arr))
    (local $i i32) (local $packed i32) (local $hp i32) (local $sh i32)
    (local $tick i32) (local $migrated i32)

    (local.set $hp_arr (ref.as_non_null (struct.get $archetype $hp (local.get $arch))))
    (local.set $tick (struct.get $world $tick (local.get $w)))
    (local.set $migrated (i32.const 0))
    (local.set $i (i32.const 0))

    (block $done
      (loop $scan
        (br_if $done (i32.ge_u (local.get $i) (struct.get $archetype $count (local.get $arch))))
        (local.set $packed (array.get $i32_arr (local.get $hp_arr) (local.get $i)))
        (local.set $hp (i32.and (local.get $packed) (i32.const 0xffff)))
        (local.set $sh (i32.shr_u (local.get $packed) (i32.const 16)))

        ;; Periodic environmental wear + slow shield regeneration
        (if (i32.eqz (i32.and (i32.add (local.get $tick) (local.get $i)) (i32.const 3)))
          (then
            (if (i32.gt_u (local.get $hp) (i32.const 5))
              (then (local.set $hp (i32.sub (local.get $hp) (i32.const 5))))
              (else (local.set $hp (i32.const 0)))))
          (else
            (if (i32.lt_u (local.get $sh) (i32.const 64))
              (then (local.set $sh (i32.add (local.get $sh) (i32.const 1)))))))

        (if (i32.eqz (local.get $hp))
          (then
            ;; Entity expired -> migrate structurally to Archetype 5 (Debris)
            ;; Do NOT increment $i because swap-remove places last row at $i
            (if (call $migrate_to_debris (local.get $w) (local.get $arch) (local.get $i))
              (then
                (local.set $migrated (i32.add (local.get $migrated) (i32.const 1)))
                (br $scan))
              (else
                ;; Debris archetype full: keep clamped at hp=0 and advance
                (array.set $i32_arr (local.get $hp_arr) (local.get $i) (i32.const 0))
                (local.set $i (i32.add (local.get $i) (i32.const 1)))
                (br $scan))))
          (else
            (array.set $i32_arr (local.get $hp_arr) (local.get $i)
              (i32.or (local.get $hp) (i32.shl (local.get $sh) (i32.const 16))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $scan)))
      )
    )
    (local.get $migrated)
  )

  ;; ==========================================================================
  ;; World Construction & Tick Scheduler (bitmask query + typed call_ref)
  ;; ==========================================================================
  (func $build_world (result (ref $world))
    (local $archs (ref $arch_arr))
    (local $locs  (ref $loc_arr))
    (local $syss  (ref $sys_arr))
    (local $w     (ref $world))
    (local $i i32) (local $rng i32) (local $eid i32)

    ;; 6 Archetypes
    (local.set $archs (array.new_default $arch_arr (i32.const 6)))
    ;; 0: Static Props (POS | COLLIDER)
    (array.set $arch_arr (local.get $archs) (i32.const 0)
      (call $make_archetype (i32.const 0) (i32.or (global.get $C_POS) (global.get $C_COLLIDER))))
    ;; 1: Projectiles (POS | VEL | COLLIDER)
    (array.set $arch_arr (local.get $archs) (i32.const 1)
      (call $make_archetype (i32.const 1)
        (i32.or (i32.or (global.get $C_POS) (global.get $C_VEL)) (global.get $C_COLLIDER))))
    ;; 2: Dynamic Bodies (POS | VEL | ACC | COLLIDER)
    (array.set $arch_arr (local.get $archs) (i32.const 2)
      (call $make_archetype (i32.const 2)
        (i32.or (i32.or (global.get $C_POS) (global.get $C_VEL))
          (i32.or (global.get $C_ACC) (global.get $C_COLLIDER)))))
    ;; 3: NPC Agents (POS | VEL | ACC | HEALTH | AI | COLLIDER)
    (array.set $arch_arr (local.get $archs) (i32.const 3)
      (call $make_archetype (i32.const 3)
        (i32.or
          (i32.or (global.get $C_POS) (global.get $C_VEL))
          (i32.or (i32.or (global.get $C_ACC) (global.get $C_HEALTH))
            (i32.or (global.get $C_AI) (global.get $C_COLLIDER))))))
    ;; 4: Armored Drones (POS | VEL | HEALTH | AI | COLLIDER)
    (array.set $arch_arr (local.get $archs) (i32.const 4)
      (call $make_archetype (i32.const 4)
        (i32.or
          (i32.or (global.get $C_POS) (global.get $C_VEL))
          (i32.or (global.get $C_HEALTH) (i32.or (global.get $C_AI) (global.get $C_COLLIDER))))))
    ;; 5: Disabled/Debris (POS | VEL | DEAD)
    (array.set $arch_arr (local.get $archs) (i32.const 5)
      (call $make_archetype (i32.const 5)
        (i32.or (i32.or (global.get $C_POS) (global.get $C_VEL)) (global.get $C_DEAD))))

    ;; 5 Registered ECS Systems with required & excluded component bitmasks
    (local.set $syss (array.new_default $sys_arr (i32.const 5)))
    (array.set $sys_arr (local.get $syss) (i32.const 0)
      (struct.new $system
        (i32.or (i32.or (global.get $C_POS) (global.get $C_VEL)) (global.get $C_AI))
        (global.get $C_DEAD)
        (ref.func $sys_ai_steering)))
    (array.set $sys_arr (local.get $syss) (i32.const 1)
      (struct.new $system
        (i32.or (i32.or (global.get $C_POS) (global.get $C_VEL)) (global.get $C_ACC))
        (i32.const 0)
        (ref.func $sys_physics_accel)))
    (array.set $sys_arr (local.get $syss) (i32.const 2)
      (struct.new $system
        (i32.or (global.get $C_POS) (global.get $C_VEL))
        (global.get $C_ACC)
        (ref.func $sys_physics_kinematic)))
    (array.set $sys_arr (local.get $syss) (i32.const 3)
      (struct.new $system
        (i32.or (global.get $C_POS) (global.get $C_COLLIDER))
        (global.get $C_DEAD)
        (ref.func $sys_spatial_collision)))
    (array.set $sys_arr (local.get $syss) (i32.const 4)
      (struct.new $system
        (global.get $C_HEALTH)
        (global.get $C_DEAD)
        (ref.func $sys_health_migrate)))

    ;; Entity table (768 entities)
    (local.set $locs (array.new_default $loc_arr (i32.const 768)))
    (local.set $w
      (struct.new $world
        (local.get $archs)
        (local.get $locs)
        (local.get $syss)
        (i32.const 0)
        (i32.const 0)
        (i32.const 0)
        (i64.const 0xcbf29ce484222325)))

    ;; Populate 768 entities across Archetypes 0..4:
    ;;   128 Static Props, 160 Projectiles, 160 Dynamic Bodies,
    ;;   192 NPC Agents, 128 Armored Drones
    (local.set $rng (i32.const 0x517cc1b7))
    (local.set $eid (i32.const 0))

    (local.set $i (i32.const 0))
    (loop $sp0
      (local.set $rng (call $spawn_entity (local.get $w) (local.get $eid) (i32.const 0) (local.get $rng)))
      (local.set $eid (i32.add (local.get $eid) (i32.const 1)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $sp0 (i32.lt_u (local.get $i) (i32.const 128))))

    (local.set $i (i32.const 0))
    (loop $sp1
      (local.set $rng (call $spawn_entity (local.get $w) (local.get $eid) (i32.const 1) (local.get $rng)))
      (local.set $eid (i32.add (local.get $eid) (i32.const 1)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $sp1 (i32.lt_u (local.get $i) (i32.const 160))))

    (local.set $i (i32.const 0))
    (loop $sp2
      (local.set $rng (call $spawn_entity (local.get $w) (local.get $eid) (i32.const 2) (local.get $rng)))
      (local.set $eid (i32.add (local.get $eid) (i32.const 1)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $sp2 (i32.lt_u (local.get $i) (i32.const 160))))

    (local.set $i (i32.const 0))
    (loop $sp3
      (local.set $rng (call $spawn_entity (local.get $w) (local.get $eid) (i32.const 3) (local.get $rng)))
      (local.set $eid (i32.add (local.get $eid) (i32.const 1)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $sp3 (i32.lt_u (local.get $i) (i32.const 192))))

    (local.set $i (i32.const 0))
    (loop $sp4
      (local.set $rng (call $spawn_entity (local.get $w) (local.get $eid) (i32.const 4) (local.get $rng)))
      (local.set $eid (i32.add (local.get $eid) (i32.const 1)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $sp4 (i32.lt_u (local.get $i) (i32.const 128))))

    (local.get $w)
  )

  (func $step_world (param $w (ref $world)) (param $dt f32)
    (local $syss (ref $sys_arr))
    (local $archs (ref $arch_arr))
    (local $sys (ref $system))
    (local $arch (ref $archetype))
    (local $s i32) (local $a i32) (local $mask i32) (local $req i32) (local $excl i32)
    (local $tick i32) (local $h i64) (local $res i32)

    ;; Clear spatial hash grid with bulk-memory fill each tick
    (memory.fill (global.get $GRID_BASE) (i32.const 0) (i32.const 4096))

    (local.set $syss (struct.get $world $systems (local.get $w)))
    (local.set $archs (struct.get $world $archetypes (local.get $w)))
    (local.set $h (struct.get $world $snap_hash (local.get $w)))

    (local.set $s (i32.const 0))
    (loop $sys_loop
      (local.set $sys (ref.as_non_null (array.get $sys_arr (local.get $syss) (local.get $s))))
      (local.set $req  (struct.get $system $req_mask (local.get $sys)))
      (local.set $excl (struct.get $system $excl_mask (local.get $sys)))

      (local.set $a (i32.const 0))
      (loop $arch_loop
        (local.set $arch (ref.as_non_null (array.get $arch_arr (local.get $archs) (local.get $a))))
        (local.set $mask (struct.get $archetype $mask (local.get $arch)))
        ;; Archetype bitmask query: (mask & req) == req && (mask & excl) == 0
        (if (i32.and
              (i32.eq (i32.and (local.get $mask) (local.get $req)) (local.get $req))
              (i32.eqz (i32.and (local.get $mask) (local.get $excl))))
          (then
            (local.set $res
              (call_ref $sys_fn (local.get $w) (local.get $arch) (local.get $dt) (struct.get $system $fn (local.get $sys))))
            (local.set $h (call $fnv64 (local.get $h) (i64.extend_i32_u (local.get $res))))))
        (local.set $a (i32.add (local.get $a) (i32.const 1)))
        (br_if $arch_loop (i32.lt_u (local.get $a) (array.len (local.get $archs))))
      )

      (local.set $s (i32.add (local.get $s) (i32.const 1)))
      (br_if $sys_loop (i32.lt_u (local.get $s) (array.len (local.get $syss))))
    )

    ;; Every 8 ticks, bulk-copy an archetype SOA chunk into telemetry snapshot band
    (local.set $tick (struct.get $world $tick (local.get $w)))
    (if (i32.eqz (i32.and (local.get $tick) (i32.const 7)))
      (then
        (local.set $arch
          (ref.as_non_null
            (array.get $arch_arr (local.get $archs) (i32.rem_u (i32.shr_u (local.get $tick) (i32.const 3)) (i32.const 6)))))
        (memory.copy (global.get $SNAP_BASE) (struct.get $archetype $soa_base (local.get $arch)) (global.get $ARCH_BYTES))
        (local.set $h
          (call $fnv64 (local.get $h)
            (i64.extend_i32_u (i32.reinterpret_f32 (f32.load (global.get $SNAP_BASE))))))))

    (struct.set $world $snap_hash (local.get $w) (local.get $h))
    (struct.set $world $tick (local.get $w) (i32.add (local.get $tick) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; Final World State Reduction (Quantized SOA Physics + GC Component Tables)
  ;; ==========================================================================
  (func $digest_world (param $w (ref $world)) (result i64)
    (local $archs (ref $arch_arr))
    (local $locs  (ref $loc_arr))
    (local $arch  (ref $archetype))
    (local $loc   (ref $entity_loc))
    (local $a i32) (local $i i32) (local $n i32) (local $base i32)
    (local $h i64)
    (local $q v128) (local $v_scale v128)
    (local $hp_arr (ref null $i32_arr))
    (local $ai_arr (ref null $i32_arr))
    (local $col_arr (ref null $i32_arr))

    (local.set $h (struct.get $world $snap_hash (local.get $w)))
    (local.set $h (call $fnv64 (local.get $h) (i64.extend_i32_u (struct.get $world $migrations (local.get $w)))))
    (local.set $h (call $fnv64 (local.get $h) (i64.extend_i32_u (struct.get $world $hits (local.get $w)))))
    (local.set $v_scale (f32x4.splat (f32.const 16.0)))

    (local.set $archs (struct.get $world $archetypes (local.get $w)))
    (local.set $a (i32.const 0))
    (loop $arch_loop
      (local.set $arch (ref.as_non_null (array.get $arch_arr (local.get $archs) (local.get $a))))
      (local.set $n (struct.get $archetype $count (local.get $arch)))
      (local.set $base (struct.get $archetype $soa_base (local.get $arch)))
      (local.set $hp_arr  (struct.get $archetype $hp  (local.get $arch)))
      (local.set $ai_arr  (struct.get $archetype $ai  (local.get $arch)))
      (local.set $col_arr (struct.get $archetype $col (local.get $arch)))

      (local.set $h (call $fnv64 (local.get $h) (i64.extend_i32_u (local.get $n))))

      ;; Quantize 4-wide SOA positions (px, py, pz) using relaxed-SIMD trunc
      (local.set $i (i32.const 0))
      (block $end_vec
        (loop $vec_digest
          (br_if $end_vec (i32.gt_u (i32.add (local.get $i) (i32.const 4)) (local.get $n)))
          (local.set $q
            (i32x4.add
              (i32x4.relaxed_trunc_f32x4_s (f32x4.mul (v128.load (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 2)))) (local.get $v_scale)))
              (i32x4.add
                (i32x4.relaxed_trunc_f32x4_s (f32x4.mul (v128.load (i32.add (i32.add (local.get $base) (i32.const 1024)) (i32.shl (local.get $i) (i32.const 2)))) (local.get $v_scale)))
                (i32x4.relaxed_trunc_f32x4_s (f32x4.mul (v128.load (i32.add (i32.add (local.get $base) (i32.const 2048)) (i32.shl (local.get $i) (i32.const 2)))) (local.get $v_scale))))))
          (local.set $h (call $fnv64 (local.get $h) (i64x2.extract_lane 0 (local.get $q))))
          (local.set $h (call $fnv64 (local.get $h) (i64x2.extract_lane 1 (local.get $q))))
          (local.set $i (i32.add (local.get $i) (i32.const 4)))
          (br $vec_digest)
        )
      )

      ;; Fold GC component columns (entity_ids, hp, ai, col)
      (local.set $i (i32.const 0))
      (block $end_gc
        (loop $gc_digest
          (br_if $end_gc (i32.ge_u (local.get $i) (local.get $n)))
          (local.set $h (call $fnv64 (local.get $h)
            (i64.extend_i32_u (array.get $i32_arr (struct.get $archetype $entity_ids (local.get $arch)) (local.get $i)))))
          (if (i32.eqz (ref.is_null (local.get $hp_arr)))
            (then (local.set $h (call $fnv64 (local.get $h)
              (i64.extend_i32_u (array.get $i32_arr (ref.as_non_null (local.get $hp_arr)) (local.get $i)))))))
          (if (i32.eqz (ref.is_null (local.get $ai_arr)))
            (then (local.set $h (call $fnv64 (local.get $h)
              (i64.extend_i32_u (array.get $i32_arr (ref.as_non_null (local.get $ai_arr)) (local.get $i)))))))
          (if (i32.eqz (ref.is_null (local.get $col_arr)))
            (then (local.set $h (call $fnv64 (local.get $h)
              (i64.extend_i32_u (array.get $i32_arr (ref.as_non_null (local.get $col_arr)) (local.get $i)))))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $gc_digest)
        )
      )

      (local.set $a (i32.add (local.get $a) (i32.const 1)))
      (br_if $arch_loop (i32.lt_u (local.get $a) (array.len (local.get $archs))))
    )

    ;; Fold entity-location index (arch_id, row, gen)
    (local.set $locs (struct.get $world $entities (local.get $w)))
    (local.set $i (i32.const 0))
    (loop $loc_digest
      (local.set $loc (ref.as_non_null (array.get $loc_arr (local.get $locs) (local.get $i))))
      (local.set $h
        (call $fnv64 (local.get $h)
          (i64.extend_i32_u
            (i32.or
              (i32.shl (struct.get $entity_loc $arch_id (local.get $loc)) (i32.const 16))
              (i32.or
                (i32.shl (struct.get $entity_loc $gen (local.get $loc)) (i32.const 9))
                (struct.get $entity_loc $row (local.get $loc)))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $loc_digest (i32.lt_u (local.get $i) (array.len (local.get $locs))))
    )

    (local.get $h)
  )

  ;; ==========================================================================
  ;; Exported Pure & Idempotent Entrypoint
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $w (ref $world))
    (local $t i32)

    ;; Reset all linear memory (SOA chunks + spatial grid + snapshot buffer)
    (memory.fill (i32.const 0) (i32.const 0) (i32.const 83000))

    (local.set $w (call $build_world))

    ;; Run 48 ECS simulation ticks (dt = 0.0625 = 1/16)
    (local.set $t (i32.const 0))
    (loop $ticks
      (call $step_world (local.get $w) (f32.const 0.0625))
      (local.set $t (i32.add (local.get $t) (i32.const 1)))
      (br_if $ticks (i32.lt_u (local.get $t) (i32.const 48)))
    )

    (call $digest_world (local.get $w))
  )
)
