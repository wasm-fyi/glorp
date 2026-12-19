(module
  ;; ==========================================================================
  ;; Wasm 3.0 Mutual rec Hierarchy, Multi-Level sub/sub final Inheritance,
  ;; Packed i8/i16 Fields (struct.get_s/u), struct.new_default, and ref.eq
  ;; Domain: Hierarchical Scene-Graph & Telemetry Entity Simulator
  ;; ==========================================================================
  (rec
    ;; Level 0: Open base entity, mutually recursive with $group
    (type $entity (sub (struct
      (field $id (mut i32))
      (field $flags (mut i8))                 ;; unsigned flags (struct.get_u)
      (field $layer (mut i8))                 ;; signed z-layer (struct.get_s)
      (field $parent (mut (ref null $group))) ;; mutual recursion with $group
      (field $next (mut (ref null $entity)))  ;; intrusive sibling link
    )))

    ;; Level 1: Open spatial entity adding packed signed i16 coords & i8 velocity
    (type $spatial (sub $entity (struct
      (field $id (mut i32))
      (field $flags (mut i8))
      (field $layer (mut i8))
      (field $parent (mut (ref null $group)))
      (field $next (mut (ref null $entity)))
      (field $x (mut i16))                    ;; signed local X (struct.get_s)
      (field $y (mut i16))                    ;; signed local Y (struct.get_s)
      (field $dx (mut i8))                    ;; signed vel X (struct.get_s)
      (field $dy (mut i8))                    ;; signed vel Y (struct.get_s)
    )))

    ;; Level 2 (final): Container group node forming mutual tree with $entity
    (type $group (sub final $spatial (struct
      (field $id (mut i32))
      (field $flags (mut i8))
      (field $layer (mut i8))
      (field $parent (mut (ref null $group)))
      (field $next (mut (ref null $entity)))
      (field $x (mut i16))
      (field $y (mut i16))
      (field $dx (mut i8))
      (field $dy (mut i8))
      (field $first_child (mut (ref null $entity)))
      (field $child_count (mut i16))          ;; unsigned count (struct.get_u)
      (field $tint (mut i8))                  ;; unsigned tint (struct.get_u)
    )))

    ;; Level 2 (final): Renderable sprite with unsigned i16 dims & i8 alpha/atlas
    (type $sprite (sub final $spatial (struct
      (field $id (mut i32))
      (field $flags (mut i8))
      (field $layer (mut i8))
      (field $parent (mut (ref null $group)))
      (field $next (mut (ref null $entity)))
      (field $x (mut i16))
      (field $y (mut i16))
      (field $dx (mut i8))
      (field $dy (mut i8))
      (field $w (mut i16))                    ;; unsigned width (struct.get_u)
      (field $h (mut i16))                    ;; unsigned height (struct.get_u)
      (field $alpha (mut i8))                 ;; unsigned opacity (struct.get_u)
      (field $atlas (mut i8))                 ;; unsigned atlas id (struct.get_u)
    )))

    ;; Level 2 (open): Intermediate sensor subtype
    (type $sensor (sub $spatial (struct
      (field $id (mut i32))
      (field $flags (mut i8))
      (field $layer (mut i8))
      (field $parent (mut (ref null $group)))
      (field $next (mut (ref null $entity)))
      (field $x (mut i16))
      (field $y (mut i16))
      (field $dx (mut i8))
      (field $dy (mut i8))
      (field $radius (mut i16))               ;; unsigned radius (struct.get_u)
      (field $temp_bias (mut i8))             ;; signed bias (struct.get_s)
      (field $channel (mut i8))               ;; unsigned channel (struct.get_u)
    )))

    ;; Level 3 (final): Specialized thermal sensor (4-level inheritance depth)
    (type $thermal_sensor (sub final $sensor (struct
      (field $id (mut i32))
      (field $flags (mut i8))
      (field $layer (mut i8))
      (field $parent (mut (ref null $group)))
      (field $next (mut (ref null $entity)))
      (field $x (mut i16))
      (field $y (mut i16))
      (field $dx (mut i8))
      (field $dy (mut i8))
      (field $radius (mut i16))
      (field $temp_bias (mut i8))
      (field $channel (mut i8))
      (field $min_c (mut i16))                ;; signed min temp (struct.get_s)
      (field $max_c (mut i16))                ;; signed max temp (struct.get_s)
      (field $alert_code (mut i8))            ;; unsigned status (struct.get_u)
    )))

    ;; Level 1 (final): Non-spatial cross-entity trigger node
    (type $trigger (sub final $entity (struct
      (field $id (mut i32))
      (field $flags (mut i8))
      (field $layer (mut i8))
      (field $parent (mut (ref null $group)))
      (field $next (mut (ref null $entity)))
      (field $target (mut (ref null $entity)))
      (field $cooldown (mut i16))             ;; unsigned cooldown (struct.get_u)
      (field $priority (mut i8))              ;; signed priority (struct.get_s)
    )))

    ;; Scene registry arrays
    (type $entity_arr (array (mut (ref null $entity))))
    (type $group_arr (array (mut (ref null $group))))

    ;; Typed function reference for entity pass evaluators
    (type $pass_fn (func (param (ref $entity)) (param i32) (param i32) (result i32)))
  )

  (elem declare func $pass_physics $pass_audit)

  ;; ==========================================================================
  ;; Hash & PRNG Utilities
  ;; ==========================================================================
  (func $fnv1a (param $h i32) (param $x i32) (result i32)
    (i32.mul (i32.xor (local.get $h) (local.get $x)) (i32.const 16777619))
  )

  (func $xorshift32 (param $x i32) (result i32)
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5)))
  )

  ;; ==========================================================================
  ;; Constructors using struct.new_default + struct.set AND struct.new
  ;; ==========================================================================
  (func $make_group (param $id i32) (param $x i32) (param $y i32) (param $layer i32) (param $tint i32) (result (ref $group))
    (local $g (ref $group))
    (local.set $g (struct.new_default $group))
    (struct.set $group $id (local.get $g) (local.get $id))
    (struct.set $group $flags (local.get $g) (i32.const 0x81))
    (struct.set $group $layer (local.get $g) (local.get $layer))
    (struct.set $group $x (local.get $g) (local.get $x))
    (struct.set $group $y (local.get $g) (local.get $y))
    (struct.set $group $dx (local.get $g) (i32.sub (i32.and (local.get $id) (i32.const 7)) (i32.const 3)))
    (struct.set $group $dy (local.get $g) (i32.sub (i32.and (local.get $tint) (i32.const 7)) (i32.const 4)))
    (struct.set $group $tint (local.get $g) (local.get $tint))
    (local.get $g)
  )

  (func $make_thermal_sensor
    (param $id i32) (param $x i32) (param $y i32) (param $dx i32) (param $dy i32)
    (param $radius i32) (param $bias i32) (param $min_c i32) (param $max_c i32)
    (result (ref $thermal_sensor))
    (local $ts (ref $thermal_sensor))
    ;; Exercise struct.new_default on the deepest 4-level subtype
    (local.set $ts (struct.new_default $thermal_sensor))
    (struct.set $thermal_sensor $id (local.get $ts) (local.get $id))
    (struct.set $thermal_sensor $flags (local.get $ts) (i32.const 0xc3))
    (struct.set $thermal_sensor $layer (local.get $ts) (i32.sub (i32.and (local.get $id) (i32.const 31)) (i32.const 16)))
    (struct.set $thermal_sensor $x (local.get $ts) (local.get $x))
    (struct.set $thermal_sensor $y (local.get $ts) (local.get $y))
    (struct.set $thermal_sensor $dx (local.get $ts) (local.get $dx))
    (struct.set $thermal_sensor $dy (local.get $ts) (local.get $dy))
    (struct.set $thermal_sensor $radius (local.get $ts) (local.get $radius))
    (struct.set $thermal_sensor $temp_bias (local.get $ts) (local.get $bias))
    (struct.set $thermal_sensor $channel (local.get $ts) (i32.and (local.get $id) (i32.const 15)))
    (struct.set $thermal_sensor $min_c (local.get $ts) (local.get $min_c))
    (struct.set $thermal_sensor $max_c (local.get $ts) (local.get $max_c))
    (struct.set $thermal_sensor $alert_code (local.get $ts) (i32.const 0))
    (local.get $ts)
  )

  (func $make_trigger (param $id i32) (param $target (ref null $entity)) (param $cd i32) (param $prio i32) (result (ref $trigger))
    (local $tr (ref $trigger))
    (local.set $tr (struct.new_default $trigger))
    (struct.set $trigger $id (local.get $tr) (local.get $id))
    (struct.set $trigger $flags (local.get $tr) (i32.const 0x45))
    (struct.set $trigger $layer (local.get $tr) (i32.const -5))
    (struct.set $trigger $target (local.get $tr) (local.get $target))
    (struct.set $trigger $cooldown (local.get $tr) (local.get $cd))
    (struct.set $trigger $priority (local.get $tr) (local.get $prio))
    (local.get $tr)
  )

  ;; ==========================================================================
  ;; Intrusive Group Hierarchy Management with ref.eq Identity Verification
  ;; ==========================================================================
  (func $group_add_child (param $grp (ref $group)) (param $child (ref $entity))
    ;; Prevent attaching a group to itself via ref.eq
    (if (ref.eq (local.get $grp) (local.get $child))
      (then (return))
    )
    (struct.set $entity $next (local.get $child) (struct.get $group $first_child (local.get $grp)))
    (struct.set $entity $parent (local.get $child) (local.get $grp))
    (struct.set $group $first_child (local.get $grp) (local.get $child))
    (struct.set $group $child_count
      (local.get $grp)
      (i32.add (struct.get_u $group $child_count (local.get $grp)) (i32.const 1)))
  )

  ;; Unlink a child from its current parent group using ref.eq identity comparison
  (func $detach_from_parent (param $child (ref $entity)) (result i32)
    (local $p (ref $group))
    (local $cur (ref null $entity))
    (local $cur_nn (ref $entity))
    (local $prev (ref null $entity))
    (local $prev_nn (ref $entity))

    (block $no_parent
      (local.set $p (br_on_null $no_parent (struct.get $entity $parent (local.get $child))))
      (local.set $cur (struct.get $group $first_child (local.get $p)))
      (block $not_found
        (loop $scan
          (local.set $cur_nn (br_on_null $not_found (local.get $cur)))
          (if (ref.eq (local.get $cur_nn) (local.get $child))
            (then
              (block $was_head
                (local.set $prev_nn (br_on_null $was_head (local.get $prev)))
                (struct.set $entity $next (local.get $prev_nn) (struct.get $entity $next (local.get $cur_nn)))
                (br $not_found)
              )
              (struct.set $group $first_child (local.get $p) (struct.get $entity $next (local.get $cur_nn)))
              (br $not_found)
            )
          )
          (local.set $prev (local.get $cur_nn))
          (local.set $cur (struct.get $entity $next (local.get $cur_nn)))
          (br $scan)
        )
      )
      (struct.set $entity $parent (local.get $child) (ref.null $group))
      (struct.set $entity $next (local.get $child) (ref.null $entity))
      (struct.set $group $child_count
        (local.get $p)
        (i32.sub (struct.get_u $group $child_count (local.get $p)) (i32.const 1)))
      (return (i32.const 1))
    )
    (i32.const 0)
  )

  ;; Check whether $anc is an ancestor of $node (or identical) using ref.eq
  (func $is_ancestor (param $anc (ref $entity)) (param $node (ref $entity)) (result i32)
    (local $cur (ref null $entity))
    (local $cur_nn (ref $entity))
    (local.set $cur (local.get $node))
    (block $done
      (loop $up
        (local.set $cur_nn (br_on_null $done (local.get $cur)))
        (if (ref.eq (local.get $cur_nn) (local.get $anc))
          (then (return (i32.const 1)))
        )
        (local.set $cur (struct.get $entity $parent (local.get $cur_nn)))
        (br $up)
      )
    )
    (i32.const 0)
  )

  ;; Find Lowest Common Ancestor group of two entities via ref.eq
  (func $find_lca (param $a (ref $entity)) (param $b (ref $entity)) (result (ref null $group))
    (local $pa (ref null $group))
    (local $pa_nn (ref $group))
    (local $pb (ref null $group))
    (local $pb_nn (ref $group))

    (local.set $pa (struct.get $entity $parent (local.get $a)))
    (block $done_a
      (loop $up_a
        (local.set $pa_nn (br_on_null $done_a (local.get $pa)))
        (local.set $pb (struct.get $entity $parent (local.get $b)))
        (block $done_b
          (loop $up_b
            (local.set $pb_nn (br_on_null $done_b (local.get $pb)))
            (if (ref.eq (local.get $pa_nn) (local.get $pb_nn))
              (then (return (local.get $pa_nn)))
            )
            (local.set $pb (struct.get $entity $parent (local.get $pb_nn)))
            (br $up_b)
          )
        )
        (local.set $pa (struct.get $entity $parent (local.get $pa_nn)))
        (br $up_a)
      )
    )
    (ref.null $group)
  )

  ;; Compute world (x, y) by accumulating signed i16 coords along ancestor chain
  (func $world_pos (param $e (ref $entity)) (result i32 i32)
    (local $wx i32)
    (local $wy i32)
    (local $sp (ref $spatial))
    (local $p (ref null $group))
    (local $p_nn (ref $group))

    (block $not_spatial
      (block $is_sp (result (ref $spatial))
        (br_on_cast $is_sp (ref $entity) (ref $spatial) (local.get $e))
        (drop)
        (br $not_spatial)
      )
      (local.set $sp)
      (local.set $wx (struct.get_s $spatial $x (local.get $sp)))
      (local.set $wy (struct.get_s $spatial $y (local.get $sp)))
    )

    (local.set $p (struct.get $entity $parent (local.get $e)))
    (block $done
      (loop $climb
        (local.set $p_nn (br_on_null $done (local.get $p)))
        (local.set $wx (i32.add (local.get $wx) (struct.get_s $group $x (local.get $p_nn))))
        (local.set $wy (i32.add (local.get $wy) (struct.get_s $group $y (local.get $p_nn))))
        (local.set $p (struct.get $entity $parent (local.get $p_nn)))
        (br $climb)
      )
    )
    (local.get $wx)
    (local.get $wy)
  )

  ;; ==========================================================================
  ;; Pass 1 (call_ref): Physics, Packed Signed/Unsigned Updates & Subtype Tests
  ;; ==========================================================================
  (func $pass_physics (type $pass_fn) (param $e (ref $entity)) (param $tick i32) (param $h i32) (result i32)
    (local $sp (ref $spatial))
    (local $spr (ref $sprite))
    (local $sen (ref $sensor))
    (local $ts (ref $thermal_sensor))
    (local $tr (ref $trigger))
    (local $tgt (ref $entity))
    (local $nx i32)
    (local $ny i32)
    (local $dx i32)
    (local $dy i32)
    (local $temp i32)
    (local $cd i32)
    (local $alert i32)

    ;; Base entity packed fields: unsigned flags vs signed layer
    (local.set $h (call $fnv1a (local.get $h) (struct.get_u $entity $flags (local.get $e))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get_s $entity $layer (local.get $e))))

    ;; Subtype branch 1: any $spatial (covers $group, $sprite, $sensor, $thermal_sensor)
    (block $after_spatial
      (block $is_spatial (result (ref $spatial))
        (br_on_cast $is_spatial (ref $entity) (ref $spatial) (local.get $e))
        (drop)
        (br $after_spatial)
      )
      (local.set $sp)
      (local.set $dx (struct.get_s $spatial $dx (local.get $sp)))
      (local.set $dy (struct.get_s $spatial $dy (local.get $sp)))
      (local.set $nx (i32.add (struct.get_s $spatial $x (local.get $sp)) (local.get $dx)))
      (local.set $ny (i32.add (struct.get_s $spatial $y (local.get $sp)) (local.get $dy)))

      ;; Bounce within [-2048, 2048]
      (if (i32.or (i32.gt_s (local.get $nx) (i32.const 2048)) (i32.lt_s (local.get $nx) (i32.const -2048)))
        (then
          (local.set $dx (i32.sub (i32.const 0) (local.get $dx)))
          (struct.set $spatial $dx (local.get $sp) (local.get $dx))
          (local.set $nx (i32.add (struct.get_s $spatial $x (local.get $sp)) (local.get $dx)))
        )
      )
      (if (i32.or (i32.gt_s (local.get $ny) (i32.const 2048)) (i32.lt_s (local.get $ny) (i32.const -2048)))
        (then
          (local.set $dy (i32.sub (i32.const 0) (local.get $dy)))
          (struct.set $spatial $dy (local.get $sp) (local.get $dy))
          (local.set $ny (i32.add (struct.get_s $spatial $y (local.get $sp)) (local.get $dy)))
        )
      )
      (struct.set $spatial $x (local.get $sp) (local.get $nx))
      (struct.set $spatial $y (local.get $sp) (local.get $ny))
      (local.set $h (call $fnv1a (local.get $h) (i32.xor (local.get $nx) (local.get $ny))))

      ;; Subtype branch 1a: $sprite (unsigned i16 w/h, unsigned i8 alpha/atlas)
      (if (ref.test (ref $sprite) (local.get $sp))
        (then
          (local.set $spr (ref.cast (ref $sprite) (local.get $sp)))
          (local.set $h
            (call $fnv1a (local.get $h)
              (i32.mul
                (i32.mul (struct.get_u $sprite $w (local.get $spr)) (struct.get_u $sprite $h (local.get $spr)))
                (i32.add (struct.get_u $sprite $alpha (local.get $spr)) (struct.get_u $sprite $atlas (local.get $spr))))))
          ;; Cycle packed unsigned i8 alpha with natural 8-bit wrap
          (struct.set $sprite $alpha (local.get $spr)
            (i32.add (struct.get_u $sprite $alpha (local.get $spr)) (i32.const 7)))
          (return (local.get $h))
        )
      )

      ;; Subtype branch 1b: open intermediate $sensor (matches both $sensor and $thermal_sensor!)
      (if (ref.test (ref $sensor) (local.get $sp))
        (then
          (local.set $sen (ref.cast (ref $sensor) (local.get $sp)))
          ;; Simulated local temperature from signed coords + signed temp_bias + tick
          (local.set $temp
            (i32.add
              (i32.shr_s (i32.add (local.get $nx) (local.get $ny)) (i32.const 3))
              (i32.add
                (struct.get_s $sensor $temp_bias (local.get $sen))
                (i32.mul (local.get $tick) (i32.const 11)))))
          (local.set $h
            (call $fnv1a (local.get $h)
              (i32.xor
                (local.get $temp)
                (i32.add
                  (struct.get_u $sensor $radius (local.get $sen))
                  (struct.get_u $sensor $channel (local.get $sen))))))

          ;; Subtype branch 1b-i: 4th-level $thermal_sensor specialization
          (if (ref.test (ref $thermal_sensor) (local.get $sen))
            (then
              (local.set $ts (ref.cast (ref $thermal_sensor) (local.get $sen)))
              (local.set $alert (i32.const 0))
              (if (i32.lt_s (local.get $temp) (struct.get_s $thermal_sensor $min_c (local.get $ts)))
                (then (local.set $alert (i32.const 1)))
              )
              (if (i32.gt_s (local.get $temp) (struct.get_s $thermal_sensor $max_c (local.get $ts)))
                (then (local.set $alert (i32.const 2)))
              )
              (struct.set $thermal_sensor $alert_code (local.get $ts) (local.get $alert))
              (local.set $h (call $fnv1a (local.get $h) (struct.get_u $thermal_sensor $alert_code (local.get $ts))))
            )
          )
          (return (local.get $h))
        )
      )

      ;; Otherwise $group
      (if (ref.test (ref $group) (local.get $sp))
        (then
          (local.set $h
            (call $fnv1a (local.get $h)
              (i32.add
                (struct.get_u $group $child_count (ref.cast (ref $group) (local.get $sp)))
                (struct.get_u $group $tint (ref.cast (ref $group) (local.get $sp))))))
        )
      )
      (return (local.get $h))
    )

    ;; Subtype branch 2: non-spatial $trigger with ref.eq self/sibling guards
    (if (ref.test (ref $trigger) (local.get $e))
      (then
        (local.set $tr (ref.cast (ref $trigger) (local.get $e)))
        (local.set $cd (struct.get_u $trigger $cooldown (local.get $tr)))
        (if (i32.gt_u (local.get $cd) (i32.const 0))
          (then
            (struct.set $trigger $cooldown (local.get $tr) (i32.sub (local.get $cd) (i32.const 1)))
          )
          (else
            ;; Fire trigger on non-null, non-self target
            (block $no_target
              (local.set $tgt (br_on_null $no_target (struct.get $trigger $target (local.get $tr))))
              (if (i32.eqz (ref.eq (local.get $tr) (local.get $tgt)))
                (then
                  ;; Toggle flag bit 0x10 on target, extra bit 0x20 if same parent group (ref.eq)
                  (struct.set $entity $flags (local.get $tgt)
                    (i32.xor
                      (struct.get_u $entity $flags (local.get $tgt))
                      (select
                        (i32.const 0x30)
                        (i32.const 0x10)
                        (ref.eq
                          (struct.get $entity $parent (local.get $tr))
                          (struct.get $entity $parent (local.get $tgt))))))
                  (local.set $h
                    (call $fnv1a (local.get $h)
                      (i32.add
                        (struct.get $entity $id (local.get $tgt))
                        (struct.get_s $trigger $priority (local.get $tr)))))
                )
              )
            )
            (struct.set $trigger $cooldown (local.get $tr) (i32.const 5))
          )
        )
      )
    )
    (local.get $h)
  )

  ;; ==========================================================================
  ;; Pass 2 (call_ref): World-Transform & Structural Identity Audit
  ;; ==========================================================================
  (func $pass_audit (type $pass_fn) (param $e (ref $entity)) (param $tick i32) (param $h i32) (result i32)
    (local $wx i32)
    (local $wy i32)
    (local $p (ref $group))
    (local $cur (ref null $entity))
    (local $cur_nn (ref $entity))
    (local $seen i32)

    (call $world_pos (local.get $e))
    (local.set $wy)
    (local.set $wx)
    (local.set $h (call $fnv1a (call $fnv1a (local.get $h) (local.get $wx)) (local.get $wy)))

    ;; Verify parent's child linked list actually contains $e (via ref.eq)
    (block $root_ok
      (local.set $p (br_on_null $root_ok (struct.get $entity $parent (local.get $e))))
      (local.set $cur (struct.get $group $first_child (local.get $p)))
      (block $found_self
        (loop $walk
          (local.set $cur_nn (br_on_null $found_self (local.get $cur)))
          (if (ref.eq (local.get $cur_nn) (local.get $e))
            (then
              (local.set $seen (i32.const 1))
              (br $found_self)
            )
          )
          (local.set $cur (struct.get $entity $next (local.get $cur_nn)))
          (br $walk)
        )
      )
      (if (i32.eqz (local.get $seen)) (then (unreachable)))
    )
    (call $fnv1a (local.get $h) (i32.add (struct.get $entity $id (local.get $e)) (local.get $tick)))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Deterministic, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $entities (ref $entity_arr))
    (local $groups (ref $group_arr))
    (local $g (ref $group))
    (local $pg (ref $group))
    (local $ent (ref $entity))
    (local $ent2 (ref $entity))
    (local $lca (ref null $group))
    (local $lca_nn (ref $group))
    (local $rng i32)
    (local $i i32)
    (local $tick i32)
    (local $k i32)
    (local $idx i32)
    (local $gidx i32)
    (local $kind i32)
    (local $h i32)

    ;; 25 groups + 360 leaf entities = 385 total entities
    (local.set $entities (array.new_default $entity_arr (i32.const 385)))
    (local.set $groups (array.new_default $group_arr (i32.const 25)))
    (local.set $rng (i32.const 0x517cc1b7))
    (local.set $h (i32.const 2166136261))

    ;; Build 3-level group hierarchy (0 = root, 1..6 = zones, 7..24 = sub-groups)
    (local.set $i (i32.const 0))
    (loop $build_groups
      (if (i32.lt_u (local.get $i) (i32.const 25))
        (then
          (local.set $rng (call $xorshift32 (local.get $rng)))
          (local.set $g
            (call $make_group
              (local.get $i)
              (i32.sub (i32.and (local.get $rng) (i32.const 511)) (i32.const 256))
              (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 9)) (i32.const 511)) (i32.const 256))
              (i32.sub (i32.and (local.get $i) (i32.const 15)) (i32.const 8))
              (i32.and (i32.shr_u (local.get $rng) (i32.const 18)) (i32.const 255))))
          (array.set $group_arr (local.get $groups) (local.get $i) (local.get $g))
          (array.set $entity_arr (local.get $entities) (local.get $i) (local.get $g))
          (if (i32.gt_u (local.get $i) (i32.const 0))
            (then
              (local.set $gidx
                (select
                  (i32.const 0)
                  (i32.add (i32.const 1) (i32.rem_u (i32.sub (local.get $i) (i32.const 7)) (i32.const 6)))
                  (i32.le_u (local.get $i) (i32.const 6))))
              (local.set $pg (ref.as_non_null (array.get $group_arr (local.get $groups) (local.get $gidx))))
              (call $group_add_child (local.get $pg) (local.get $g))
            )
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $build_groups)
        )
      )
    )

    ;; Populate 360 entities across $sprite, $sensor, $thermal_sensor, $trigger
    (local.set $i (i32.const 25))
    (loop $build_entities
      (if (i32.lt_u (local.get $i) (i32.const 385))
        (then
          (local.set $rng (call $xorshift32 (local.get $rng)))
          (local.set $kind (i32.and (local.get $i) (i32.const 3)))
          (local.set $gidx (i32.rem_u (local.get $rng) (i32.const 25)))
          (local.set $pg (ref.as_non_null (array.get $group_arr (local.get $groups) (local.get $gidx))))

          (local.set $ent
            (if (result (ref $entity)) (i32.eq (local.get $kind) (i32.const 0))
              (then
                ;; Construct $sprite directly via struct.new
                (struct.new $sprite
                  (local.get $i)
                  (i32.const 0xa5)
                  (i32.sub (i32.and (local.get $rng) (i32.const 63)) (i32.const 32))
                  (ref.null $group)
                  (ref.null $entity)
                  (i32.sub (i32.and (local.get $rng) (i32.const 2047)) (i32.const 1024))
                  (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 11)) (i32.const 2047)) (i32.const 1024))
                  (i32.sub (i32.and (local.get $rng) (i32.const 31)) (i32.const 15))
                  (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 5)) (i32.const 31)) (i32.const 15))
                  (i32.add (i32.const 16) (i32.and (local.get $rng) (i32.const 255)))
                  (i32.add (i32.const 16) (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 255)))
                  (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 255))
                  (i32.and (i32.shr_u (local.get $rng) (i32.const 24)) (i32.const 63)))
              )
              (else
                (if (result (ref $entity)) (i32.eq (local.get $kind) (i32.const 1))
                  (then
                    ;; Construct open $sensor via struct.new
                    (struct.new $sensor
                      (local.get $i)
                      (i32.const 0x5c)
                      (i32.sub (i32.and (local.get $rng) (i32.const 31)) (i32.const 16))
                      (ref.null $group)
                      (ref.null $entity)
                      (i32.sub (i32.and (local.get $rng) (i32.const 1023)) (i32.const 512))
                      (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 10)) (i32.const 1023)) (i32.const 512))
                      (i32.sub (i32.and (local.get $rng) (i32.const 15)) (i32.const 7))
                      (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 4)) (i32.const 15)) (i32.const 7))
                      (i32.add (i32.const 32) (i32.and (local.get $rng) (i32.const 511)))
                      (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 9)) (i32.const 127)) (i32.const 64))
                      (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 255)))
                  )
                  (else
                    (if (result (ref $entity)) (i32.eq (local.get $kind) (i32.const 2))
                      (then
                        ;; Construct 4-level $thermal_sensor via struct.new_default
                        (call $make_thermal_sensor
                          (local.get $i)
                          (i32.sub (i32.and (local.get $rng) (i32.const 1023)) (i32.const 512))
                          (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 10)) (i32.const 1023)) (i32.const 512))
                          (i32.sub (i32.and (local.get $rng) (i32.const 15)) (i32.const 8))
                          (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 4)) (i32.const 15)) (i32.const 8))
                          (i32.add (i32.const 48) (i32.and (local.get $rng) (i32.const 255)))
                          (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 63)) (i32.const 32))
                          (i32.const -120)
                          (i32.const 240))
                      )
                      (else
                        ;; Construct $trigger via struct.new_default pointing to an earlier entity
                        (local.set $idx (i32.rem_u (local.get $rng) (local.get $i)))
                        (call $make_trigger
                          (local.get $i)
                          (array.get $entity_arr (local.get $entities) (local.get $idx))
                          (i32.and (local.get $rng) (i32.const 7))
                          (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 127)) (i32.const 64)))
                      )
                    )
                  )
                )
              )
            ))

          (array.set $entity_arr (local.get $entities) (local.get $i) (local.get $ent))
          (call $group_add_child (local.get $pg) (local.get $ent))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $build_entities)
        )
      )
    )

    ;; Run 24 simulation ticks
    (local.set $tick (i32.const 0))
    (loop $sim_ticks
      (if (i32.lt_u (local.get $tick) (i32.const 24))
        (then
          ;; Physics & sensor update pass via typed call_ref
          (local.set $i (i32.const 0))
          (loop $phys_lp
            (if (i32.lt_u (local.get $i) (i32.const 385))
              (then
                (local.set $ent (ref.as_non_null (array.get $entity_arr (local.get $entities) (local.get $i))))
                (local.set $h
                  (call_ref $pass_fn (local.get $ent) (local.get $tick) (local.get $h) (ref.func $pass_physics)))
                (local.set $i (i32.add (local.get $i) (i32.const 1)))
                (br $phys_lp)
              )
            )
          )

          ;; Deterministic reparenting of 16 leaf entities per tick (uses ref.eq unlink)
          (local.set $k (i32.const 0))
          (loop $reparent_lp
            (if (i32.lt_u (local.get $k) (i32.const 16))
              (then
                (local.set $rng (call $xorshift32 (local.get $rng)))
                (local.set $idx (i32.add (i32.const 25) (i32.rem_u (local.get $rng) (i32.const 360))))
                (local.set $gidx (i32.rem_u (i32.shr_u (local.get $rng) (i32.const 10)) (i32.const 25)))
                (local.set $ent (ref.as_non_null (array.get $entity_arr (local.get $entities) (local.get $idx))))
                (local.set $pg (ref.as_non_null (array.get $group_arr (local.get $groups) (local.get $gidx))))
                (if (i32.eqz (call $is_ancestor (local.get $ent) (local.get $pg)))
                  (then
                    (local.set $h (call $fnv1a (local.get $h) (call $detach_from_parent (local.get $ent))))
                    (call $group_add_child (local.get $pg) (local.get $ent))
                  )
                )
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $reparent_lp)
              )
            )
          )

          ;; 32 pairwise Lowest Common Ancestor queries using ref.eq
          (local.set $k (i32.const 0))
          (loop $lca_lp
            (if (i32.lt_u (local.get $k) (i32.const 32))
              (then
                (local.set $rng (call $xorshift32 (local.get $rng)))
                (local.set $ent (ref.as_non_null (array.get $entity_arr (local.get $entities) (i32.rem_u (local.get $rng) (i32.const 385)))))
                (local.set $rng (call $xorshift32 (local.get $rng)))
                (local.set $ent2 (ref.as_non_null (array.get $entity_arr (local.get $entities) (i32.rem_u (local.get $rng) (i32.const 385)))))
                (local.set $lca (call $find_lca (local.get $ent) (local.get $ent2)))
                (block $no_lca
                  (local.set $lca_nn (br_on_null $no_lca (local.get $lca)))
                  (local.set $h (call $fnv1a (local.get $h) (struct.get $group $id (local.get $lca_nn))))
                  (local.set $k (i32.add (local.get $k) (i32.const 1)))
                  (br $lca_lp)
                )
                (local.set $h (call $fnv1a (local.get $h) (i32.const 0xdead)))
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $lca_lp)
              )
            )
          )

          ;; Structural audit & world-coordinate pass every 4 ticks via call_ref
          (if (i32.eqz (i32.and (local.get $tick) (i32.const 3)))
            (then
              (local.set $i (i32.const 0))
              (loop $audit_lp
                (if (i32.lt_u (local.get $i) (i32.const 385))
                  (then
                    (local.set $ent (ref.as_non_null (array.get $entity_arr (local.get $entities) (local.get $i))))
                    (local.set $h
                      (call_ref $pass_fn (local.get $ent) (local.get $tick) (local.get $h) (ref.func $pass_audit)))
                    (local.set $i (i32.add (local.get $i) (i32.const 1)))
                    (br $audit_lp)
                  )
                )
              )
            )
          )

          (local.set $tick (i32.add (local.get $tick) (i32.const 1)))
          (br $sim_ticks)
        )
      )
    )

    (local.get $h)
  )
)
