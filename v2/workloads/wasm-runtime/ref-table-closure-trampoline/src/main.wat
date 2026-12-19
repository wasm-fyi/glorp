(module
  ;; ============================================================================
  ;; ref-table-closure-trampoline (Wasm 2.0)
  ;; Medium-complexity CPS closure trampoline & dynamic reference-table runtime.
  ;; Exercises:
  ;;   - funcref & externref tables: table.grow (both valid growth & OOM -1 returns),
  ;;     table.fill, table.init, table.copy, table.get, table.set, table.size
  ;;   - ref.null func, ref.null extern, ref.func, ref.is_null (funcref & externref)
  ;;   - Typed select: (select (result funcref) ...) and (select (result externref) ...)
  ;;   - Multi-value closure continuations returning (i32, i64, externref, funcref)
  ;;   - Dynamic sentinel slots (null funcref entries) intercepted via ref.is_null +
  ;;     typed select and redirected to recovery/fallback closures without trapping.
  ;; Pure, zero imports, strictly idempotent across repeated invocations.
  ;; ============================================================================

  ;; Closure continuation signature:
  ;;   params : (node_ptr: i32, acc: i64, ctx_ref: externref)
  ;;   results: (next_id: i32, new_acc: i64, next_ctx: externref, override_fn: funcref)
  (type $closure_sig (func (param i32 i64 externref) (result i32 i64 externref funcref)))

  ;; 1 page linear memory (65536 bytes):
  ;;   0x0400..0x2400 : 256 closure nodes x 32 bytes each
  ;;       +0  slot_idx  (i32) : index into $dispatch [0..63]
  ;;       +4  arg0      (i32)
  ;;       +8  arg1      (i32)
  ;;       +12 next_a    (i32) : primary continuation node id [0..255] or -1 (halt)
  ;;       +16 next_b    (i32) : secondary branch continuation node id
  ;;       +20 memo      (i32) : mutable per-node state / hit counter
  ;;       +24 flags     (i32) : bit0=use_fallback_on_null, bit1=direct_handoff, bit2=ext_slot_mask
  ;;       +28 salt      (i32)
  ;;   0x3000..0x3800 : Trace / telemetry ring (512 i32 words)
  (memory $mem 1)

  ;; Dynamic funcref & externref tables (bounded so OOM is deterministically testable!)
  (table $dispatch   8 64 funcref)
  (table $backup     8 32 funcref)
  (table $tramp_slot 1  1 funcref)
  (table $ext_tags   4 32 externref)
  (table $oom_func   4  4 funcref)
  (table $oom_ext    4  4 externref)

  ;; Mutable globals (reset per call except $tables_grown which guards one-time table.grow)
  (global $tables_grown (mut i32) (i32.const 0))
  (global $sentinel_hits (mut i32) (i32.const 0))
  (global $direct_handoffs (mut i32) (i32.const 0))
  (global $ext_null_checks (mut i32) (i32.const 0))

  ;; Passive element segments for closure dispatch population
  (elem $core_closures func
    $k_map_xor
    $k_fold_lcg
    $k_branch_split
    $k_compose_chain
    $k_memo_probe
    $k_tail_bounce
    $k_swap_slot
    $k_filter_gate
  )

  (elem $aux_closures func
    $k_reduce_crc
    $k_rot_mix
    $k_env_patch
    $k_revoker
  )

  ;; Declare all functions referenced via ref.func
  (elem declare func
    $k_map_xor $k_fold_lcg $k_branch_split $k_compose_chain
    $k_memo_probe $k_tail_bounce $k_swap_slot $k_filter_gate
    $k_reduce_crc $k_rot_mix $k_env_patch $k_revoker
    $k_sentinel_recover $k_null_fallback
  )

  ;; ----------------------------------------------------------------------------
  ;; Helper: 64-bit SplitMix/FNV step
  ;; ----------------------------------------------------------------------------
  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (local.set $h (i64.xor (local.get $h) (local.get $v)))
    (local.set $h (i64.mul (local.get $h) (i64.const 0x100000001b3)))
    (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 31)))
  )

  ;; ----------------------------------------------------------------------------
  ;; Helper: read & update externref tag table via table.get/set/is_null + typed select
  ;; ----------------------------------------------------------------------------
  (func $cycle_extern_tag (param $slot i32) (param $incoming externref) (result externref)
    (local $stored externref)
    (local $chosen externref)
    (local $is_n i32)

    (local.set $slot (i32.and (local.get $slot) (i32.const 31)))
    (local.set $stored (table.get $ext_tags (local.get $slot)))
    (local.set $is_n (ref.is_null (local.get $stored)))

    (if (local.get $is_n)
      (then
        (global.set $ext_null_checks (i32.add (global.get $ext_null_checks) (i32.const 1)))
      )
    )

    ;; Typed select on externref
    (local.set $chosen
      (select (result externref)
        (local.get $incoming)
        (local.get $stored)
        (local.get $is_n)
      )
    )

    ;; Rotate into neighbor slot via table.set and occasional table.copy
    (table.set $ext_tags (i32.and (i32.add (local.get $slot) (i32.const 1)) (i32.const 31)) (local.get $chosen))
    (if (i32.eqz (i32.and (local.get $slot) (i32.const 7)))
      (then
        (table.copy $ext_tags $ext_tags (i32.const 0) (i32.const 1) (i32.const 15))
      )
    )

    (local.get $chosen)
  )

  ;; ----------------------------------------------------------------------------
  ;; Helper: multi-value funcref resolver exercising ref.is_null & nested typed select
  ;; Returns: (resolved_fn: funcref, was_sentinel: i32)
  ;; ----------------------------------------------------------------------------
  (func $resolve_closure_ref
    (param $slot i32) (param $override funcref) (param $flags i32)
    (result funcref i32)
    (local $cand funcref)
    (local $fallback funcref)
    (local $is_ov_null i32)
    (local $is_cand_null i32)

    (local.set $is_ov_null (ref.is_null (local.get $override)))

    ;; Pick between direct override_fn and $dispatch[slot] using typed select (result funcref)
    (local.set $cand
      (select (result funcref)
        (table.get $dispatch (i32.and (local.get $slot) (i32.const 63)))
        (local.get $override)
        (local.get $is_ov_null)
      )
    )

    (if (i32.eqz (local.get $is_ov_null))
      (then
        (global.set $direct_handoffs (i32.add (global.get $direct_handoffs) (i32.const 1)))
      )
    )

    ;; Choose sentinel recovery handler based on closure flag bit 0 via typed select
    (local.set $fallback
      (select (result funcref)
        (ref.func $k_null_fallback)
        (ref.func $k_sentinel_recover)
        (i32.and (local.get $flags) (i32.const 1))
      )
    )

    ;; If candidate funcref is a null sentinel slot, redirect safely to fallback
    (local.set $is_cand_null (ref.is_null (local.get $cand)))
    (select (result funcref)
      (local.get $fallback)
      (local.get $cand)
      (local.get $is_cand_null)
    )
    (local.get $is_cand_null)
  )

  ;; ============================================================================
  ;; 14 CPS Closure Handlers (signature: $closure_sig)
  ;; ============================================================================

  ;; 0: XOR/rotate closure with optional direct funcref handoff
  (func $k_map_xor (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $a0 i32) (local $a1 i32) (local $memo i32) (local $flags i32)
    (local.set $a0 (i32.load offset=4 (local.get $ptr)))
    (local.set $a1 (i32.load offset=8 (local.get $ptr)))
    (local.set $memo (i32.add (i32.load offset=20 (local.get $ptr)) (i32.const 1)))
    (i32.store offset=20 (local.get $ptr) (local.get $memo))
    (local.set $flags (i32.load offset=24 (local.get $ptr)))

    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.xor (local.get $a0) (i32.rotl (local.get $a1) (local.get $memo))))))

    (i32.load offset=12 (local.get $ptr))
    (local.get $acc)
    (call $cycle_extern_tag (local.get $memo) (local.get $ctx))
    (select (result funcref)
      (ref.func $k_fold_lcg)
      (ref.null func)
      (i32.and (local.get $flags) (i32.const 2))
    )
  )

  ;; 1: LCG accumulator closure
  (func $k_fold_lcg (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $a0 i32) (local $salt i32) (local $next_id i32)
    (local.set $a0 (i32.load offset=4 (local.get $ptr)))
    (local.set $salt (i32.load offset=28 (local.get $ptr)))
    (local.set $acc (i64.add (i64.mul (local.get $acc) (i64.const 6364136223846793005)) (i64.extend_i32_u (i32.xor (local.get $a0) (local.get $salt)))))
    (i32.store offset=4 (local.get $ptr) (i32.add (local.get $a0) (i32.const 17)))
    (local.set $next_id (i32.load offset=12 (local.get $ptr)))

    (local.get $next_id)
    (local.get $acc)
    (local.get $ctx)
    (ref.null func)
  )

  ;; 2: Conditional branch-split closure selecting next_a vs next_b
  (func $k_branch_split (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $memo i32) (local $take_b i32) (local $nxt i32)
    (local.set $memo (i32.load offset=20 (local.get $ptr)))
    (i32.store offset=20 (local.get $ptr) (i32.add (local.get $memo) (i32.const 1)))
    (local.set $take_b (i32.and (i32.xor (local.get $memo) (i32.wrap_i64 (local.get $acc))) (i32.const 1)))
    (local.set $nxt
      (select
        (i32.load offset=16 (local.get $ptr))
        (i32.load offset=12 (local.get $ptr))
        (local.get $take_b)
      )
    )
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.add (local.get $nxt) (i32.shl (local.get $take_b) (i32.const 8))))))

    (local.get $nxt)
    (local.get $acc)
    (call $cycle_extern_tag (local.get $nxt) (local.get $ctx))
    (select (result funcref)
      (ref.func $k_rot_mix)
      (ref.null func)
      (i32.eqz (i32.and (local.get $memo) (i32.const 3)))
    )
  )

  ;; 3: Composition chain closure — passes direct funcref from $backup table
  (func $k_compose_chain (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $b_idx i32) (local $fn funcref)
    (local.set $b_idx (i32.and (i32.add (i32.load offset=4 (local.get $ptr)) (i32.wrap_i64 (local.get $acc))) (i32.const 31)))
    (local.set $fn (table.get $backup (local.get $b_idx)))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.add (local.get $b_idx) (ref.is_null (local.get $fn))))))

    (i32.load offset=12 (local.get $ptr))
    (local.get $acc)
    (local.get $ctx)
    (local.get $fn)
  )

  ;; 4: Memoizing probe closure updating node memory & checking dispatch nullity
  (func $k_memo_probe (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $probe_slot i32) (local $is_n i32) (local $memo i32)
    (local.set $memo (i32.load offset=20 (local.get $ptr)))
    (local.set $probe_slot (i32.and (i32.add (local.get $memo) (i32.load offset=8 (local.get $ptr))) (i32.const 63)))
    (local.set $is_n (ref.is_null (table.get $dispatch (local.get $probe_slot))))
    (i32.store offset=20 (local.get $ptr) (i32.add (i32.mul (local.get $memo) (i32.const 3)) (i32.add (local.get $is_n) (i32.const 1))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.xor (local.get $probe_slot) (i32.shl (local.get $is_n) (i32.const 16))))))

    (i32.load offset=16 (local.get $ptr))
    (local.get $acc)
    (call $cycle_extern_tag (local.get $probe_slot) (local.get $ctx))
    (ref.null func)
  )

  ;; 5: Tail-bounce closure testing typed select between two concrete funcrefs
  (func $k_tail_bounce (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $a0 i32) (local $a1 i32) (local $next_fn funcref)
    (local.set $a0 (i32.load offset=4 (local.get $ptr)))
    (local.set $a1 (i32.load offset=8 (local.get $ptr)))
    (local.set $acc (i64.rotl (i64.xor (local.get $acc) (i64.extend_i32_u (i32.mul (local.get $a0) (i32.const 2654435761)))) (i64.const 11)))
    (local.set $next_fn
      (select (result funcref)
        (ref.func $k_reduce_crc)
        (ref.null func)
        (i32.and (local.get $a1) (i32.const 1))
      )
    )
    (i32.store offset=8 (local.get $ptr) (i32.add (local.get $a1) (i32.const 1)))

    (i32.load offset=12 (local.get $ptr))
    (local.get $acc)
    (local.get $ctx)
    (local.get $next_fn)
  )

  ;; 6: Dynamic dispatch-slot swapper (mutates $dispatch live via table.get/set/copy!)
  (func $k_swap_slot (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $s1 i32) (local $s2 i32) (local $f1 funcref) (local $f2 funcref)
    (local.set $s1 (i32.and (i32.load offset=4 (local.get $ptr)) (i32.const 63)))
    (local.set $s2 (i32.and (i32.add (local.get $s1) (i32.const 9)) (i32.const 63)))

    ;; Swap $dispatch[s1] and $dispatch[s2] (may swap null sentinels into active slots!)
    (local.set $f1 (table.get $dispatch (local.get $s1)))
    (local.set $f2 (table.get $dispatch (local.get $s2)))
    (table.set $dispatch (local.get $s1) (local.get $f2))
    (table.set $dispatch (local.get $s2) (local.get $f1))

    ;; Also copy a small slice from $backup into $dispatch[48..52]
    (table.copy $dispatch $backup (i32.const 48) (i32.and (local.get $s1) (i32.const 15)) (i32.const 4))

    (local.set $acc
      (call $mix64
        (local.get $acc)
        (i64.extend_i32_u (i32.or (i32.shl (ref.is_null (local.get $f1)) (i32.const 1)) (ref.is_null (local.get $f2))))
      )
    )

    (i32.load offset=12 (local.get $ptr))
    (local.get $acc)
    (call $cycle_extern_tag (local.get $s2) (local.get $ctx))
    (ref.null func)
  )

  ;; 7: Filter-gate closure
  (func $k_filter_gate (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $salt i32) (local $cond i32)
    (local.set $salt (i32.load offset=28 (local.get $ptr)))
    (local.set $cond (i32.lt_u (i32.and (i32.wrap_i64 (local.get $acc)) (i32.const 255)) (i32.const 128)))
    (local.set $acc (i64.xor (local.get $acc) (i64.extend_i32_u (i32.mul (local.get $salt) (i32.add (local.get $cond) (i32.const 3))))))

    (select (i32.load offset=12 (local.get $ptr)) (i32.load offset=16 (local.get $ptr)) (local.get $cond))
    (local.get $acc)
    (local.get $ctx)
    (ref.null func)
  )

  ;; 8: Bitwise CRC-step closure
  (func $k_reduce_crc (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $x i32) (local $i i32)
    (local.set $x (i32.xor (i32.wrap_i64 (local.get $acc)) (i32.load offset=4 (local.get $ptr))))
    (local.set $i (i32.const 0))
    (loop $crc_lp
      (local.set $x
        (i32.xor
          (i32.shr_u (local.get $x) (i32.const 1))
          (i32.mul (i32.and (local.get $x) (i32.const 1)) (i32.const 0xedb88320))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $crc_lp (i32.lt_u (local.get $i) (i32.const 8)))
    )
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $x))))

    (i32.load offset=12 (local.get $ptr))
    (local.get $acc)
    (local.get $ctx)
    (ref.null func)
  )

  ;; 9: Rotation/permutation mixer closure
  (func $k_rot_mix (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $r i64)
    (local.set $r (i64.extend_i32_u (i32.and (i32.load offset=8 (local.get $ptr)) (i32.const 63))))
    (local.set $acc (i64.add (i64.rotl (local.get $acc) (local.get $r)) (i64.const 0x9e3779b97f4a7c15)))

    (i32.load offset=16 (local.get $ptr))
    (local.get $acc)
    (call $cycle_extern_tag (i32.wrap_i64 (local.get $r)) (local.get $ctx))
    (ref.null func)
  )

  ;; 10: Environment patcher closure (mutates node salt + installs handler in $dispatch)
  (func $k_env_patch (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $target_slot i32) (local $salt i32)
    (local.set $salt (i32.xor (i32.load offset=28 (local.get $ptr)) (i32.wrap_i64 (local.get $acc))))
    (i32.store offset=28 (local.get $ptr) (local.get $salt))
    (local.set $target_slot (i32.and (local.get $salt) (i32.const 63)))

    ;; Re-populate a potentially revoked slot with $k_map_xor or $k_fold_lcg via typed select
    (table.set $dispatch
      (local.get $target_slot)
      (select (result funcref)
        (ref.func $k_map_xor)
        (ref.func $k_fold_lcg)
        (i32.and (local.get $salt) (i32.const 1))
      )
    )
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $salt))))

    (i32.load offset=12 (local.get $ptr))
    (local.get $acc)
    (local.get $ctx)
    (ref.null func)
  )

  ;; 11: Slot revoker closure — uses table.fill to revoke a small span back to ref.null func!
  (func $k_revoker (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $base i32)
    (local.set $base (i32.and (i32.load offset=4 (local.get $ptr)) (i32.const 56)))
    ;; Revoke 2 slots in $dispatch to sentinel null (later hits will trigger $k_sentinel_recover!)
    (table.fill $dispatch (local.get $base) (ref.null func) (i32.const 2))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.add (local.get $base) (i32.const 0x55aa)))))

    (i32.load offset=12 (local.get $ptr))
    (local.get $acc)
    (call $cycle_extern_tag (local.get $base) (local.get $ctx))
    (ref.null func)
  )

  ;; 12: Sentinel recovery closure (invoked when $dispatch[slot] was null and flags&1 == 0)
  (func $k_sentinel_recover (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $slot i32)
    (local.set $slot (i32.and (i32.load (local.get $ptr)) (i32.const 63)))
    (global.set $sentinel_hits (i32.add (global.get $sentinel_hits) (i32.const 1)))

    ;; Heal the revoked sentinel slot using $backup[slot & 31] or $k_reduce_crc via typed select!
    (table.set $dispatch
      (local.get $slot)
      (select (result funcref)
        (ref.func $k_reduce_crc)
        (table.get $backup (i32.and (local.get $slot) (i32.const 31)))
        (ref.is_null (table.get $backup (i32.and (local.get $slot) (i32.const 31))))
      )
    )
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (i64.const 0xdeadbeef00000001) (i64.extend_i32_u (local.get $slot)))))

    (i32.load offset=12 (local.get $ptr))
    (local.get $acc)
    (call $cycle_extern_tag (local.get $slot) (local.get $ctx))
    (ref.null func)
  )

  ;; 13: Alternate null-slot fallback closure (invoked when flags&1 == 1)
  (func $k_null_fallback (type $closure_sig) (param $ptr i32) (param $acc i64) (param $ctx externref) (result i32 i64 externref funcref)
    (local $slot i32)
    (local.set $slot (i32.and (i32.load (local.get $ptr)) (i32.const 63)))
    (global.set $sentinel_hits (i32.add (global.get $sentinel_hits) (i32.const 1)))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (i64.const 0xcafebabe00000002) (i64.extend_i32_u (local.get $slot)))))

    (i32.load offset=16 (local.get $ptr))
    (local.get $acc)
    (local.get $ctx)
    (ref.func $k_env_patch)
  )

  ;; ============================================================================
  ;; One-time table.grow bootstrap (idempotent; checks exact old sizes!)
  ;; ============================================================================
  (func $ensure_table_capacity
    (local $old i32)
    (if (i32.eqz (global.get $tables_grown))
      (then
        ;; Grow $dispatch: 8 -> 16 (null) -> 32 ($k_sentinel_recover) -> 64 (null)
        (local.set $old (table.grow $dispatch (ref.null func) (i32.const 8)))
        (if (i32.ne (local.get $old) (i32.const 8)) (then (unreachable)))

        (local.set $old (table.grow $dispatch (ref.func $k_sentinel_recover) (i32.const 16)))
        (if (i32.ne (local.get $old) (i32.const 16)) (then (unreachable)))

        (local.set $old (table.grow $dispatch (ref.null func) (i32.const 32)))
        (if (i32.ne (local.get $old) (i32.const 32)) (then (unreachable)))

        ;; Grow $backup: 8 -> 16 -> 32
        (local.set $old (table.grow $backup (ref.null func) (i32.const 8)))
        (if (i32.ne (local.get $old) (i32.const 8)) (then (unreachable)))

        (local.set $old (table.grow $backup (ref.func $k_fold_lcg) (i32.const 16)))
        (if (i32.ne (local.get $old) (i32.const 16)) (then (unreachable)))

        ;; Grow externref table $ext_tags: 4 -> 16 -> 32
        (local.set $old (table.grow $ext_tags (ref.null extern) (i32.const 12)))
        (if (i32.ne (local.get $old) (i32.const 4)) (then (unreachable)))

        (local.set $old (table.grow $ext_tags (ref.null extern) (i32.const 16)))
        (if (i32.ne (local.get $old) (i32.const 16)) (then (unreachable)))

        (global.set $tables_grown (i32.const 1))
      )
    )
  )

  ;; ============================================================================
  ;; Per-call table.grow OOM & zero-delta probe suite (100% idempotent!)
  ;; Verifies OOM (-1) and zero-growth (current size) on both funcref & externref
  ;; ============================================================================
  (func $probe_table_grow_oom (result i64)
    (local $h i64)
    (local $r i32)

    (local.set $h (i64.const 0xcbf29ce484222325))

    ;; $oom_func (size 4, max 4): delta=1, 0x7fffffff, 0xffffffff -> -1; delta=0 -> 4
    (local.set $r (table.grow $oom_func (ref.null func) (i32.const 1)))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $r))))

    (local.set $r (table.grow $oom_func (ref.func $k_sentinel_recover) (i32.const 0x7fffffff)))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $r))))

    (local.set $r (table.grow $oom_func (ref.null func) (i32.const 0xffffffff)))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $r))))

    (local.set $r (table.grow $oom_func (ref.func $k_null_fallback) (i32.const 0)))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $r))))

    ;; $oom_ext (externref, size 4, max 4): delta=1, 0xffffffff -> -1; delta=0 -> 4
    (local.set $r (table.grow $oom_ext (ref.null extern) (i32.const 1)))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $r))))

    (local.set $r (table.grow $oom_ext (ref.null extern) (i32.const 0xffffffff)))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $r))))

    (local.set $r (table.grow $oom_ext (ref.null extern) (i32.const 0)))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $r))))

    ;; $dispatch (at max 64): delta=1 -> -1, delta=0 -> 64
    (local.set $r (table.grow $dispatch (ref.null func) (i32.const 1)))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $r))))

    (local.set $r (table.grow $dispatch (ref.null func) (i32.const 0)))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $r))))

    ;; $ext_tags (at max 32): delta=1 -> -1, delta=0 -> 32
    (local.set $r (table.grow $ext_tags (ref.null extern) (i32.const 1)))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $r))))

    (local.set $r (table.grow $ext_tags (ref.null extern) (i32.const 0)))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $r))))

    ;; $tramp_slot (at max 1): delta=1 -> -1, delta=0 -> 1
    (local.set $r (table.grow $tramp_slot (ref.null func) (i32.const 1)))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $r))))

    ;; Mix all 6 table sizes
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (table.size $dispatch))))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (table.size $backup))))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (table.size $ext_tags))))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (table.size $oom_func))))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (table.size $oom_ext))))
    (call $mix64 (local.get $h) (i64.extend_i32_u (table.size $tramp_slot)))
  )

  ;; ============================================================================
  ;; Per-call reset: rebuild tables with intentional null sentinels + closure graph
  ;; ============================================================================
  (func $reset_trampoline_world
    (local $i i32)
    (local $ptr i32)
    (local $rng i32)

    (global.set $sentinel_hits (i32.const 0))
    (global.set $direct_handoffs (i32.const 0))
    (global.set $ext_null_checks (i32.const 0))

    ;; Fill all tables cleanly with null refs first
    (table.fill $dispatch   (i32.const 0) (ref.null func)   (i32.const 64))
    (table.fill $backup     (i32.const 0) (ref.null func)   (i32.const 32))
    (table.fill $tramp_slot (i32.const 0) (ref.null func)   (i32.const 1))
    (table.fill $ext_tags   (i32.const 0) (ref.null extern) (i32.const 32))
    (table.fill $oom_func   (i32.const 0) (ref.func $k_sentinel_recover) (i32.const 4))
    (table.fill $oom_ext    (i32.const 0) (ref.null extern) (i32.const 4))

    ;; Populate sparse slices of $dispatch, leaving sentinel null gaps!
    ;;   0..7   : $core_closures
    ;;   8..13  : NULL sentinels!
    ;;   14..15 : $k_reduce_crc, $k_rot_mix via table.set
    ;;   16..23 : $core_closures
    ;;   24..27 : $aux_closures
    ;;   28..35 : NULL sentinels!
    ;;   36..43 : $core_closures
    ;;   44..47 : $aux_closures
    ;;   48..63 : NULL sentinels (partially healed dynamically during runs)
    (table.init $dispatch $core_closures (i32.const 0)  (i32.const 0) (i32.const 8))
    (table.set  $dispatch (i32.const 14) (ref.func $k_reduce_crc))
    (table.set  $dispatch (i32.const 15) (ref.func $k_rot_mix))
    (table.init $dispatch $core_closures (i32.const 16) (i32.const 0) (i32.const 8))
    (table.init $dispatch $aux_closures  (i32.const 24) (i32.const 0) (i32.const 4))
    (table.init $dispatch $core_closures (i32.const 36) (i32.const 0) (i32.const 8))
    (table.init $dispatch $aux_closures  (i32.const 44) (i32.const 0) (i32.const 4))

    ;; Populate $backup (32 slots): mix of core, aux, and intentional null slots
    (table.init $backup $core_closures (i32.const 0)  (i32.const 0) (i32.const 8))
    (table.init $backup $aux_closures  (i32.const 8)  (i32.const 0) (i32.const 4))
    (table.copy $backup $dispatch      (i32.const 16) (i32.const 12) (i32.const 12))

    ;; Clear trace buffer
    (memory.fill (i32.const 12288) (i32.const 0) (i32.const 2048))

    ;; Build deterministic 256-node closure graph at 0x0400..0x2400
    (local.set $rng (i32.const 0x6d2b79f5))
    (local.set $i (i32.const 0))
    (loop $build_nodes
      ;; xorshift32
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))

      (local.set $ptr (i32.add (i32.const 1024) (i32.shl (local.get $i) (i32.const 5))))

      ;; slot_idx in [0..63] — deliberately hits both populated and null sentinel slots!
      (i32.store offset=0  (local.get $ptr) (i32.and (local.get $rng) (i32.const 63)))
      ;; arg0, arg1
      (i32.store offset=4  (local.get $ptr) (i32.xor (local.get $rng) (i32.mul (local.get $i) (i32.const 1664525))))
      (i32.store offset=8  (local.get $ptr) (i32.add (i32.rotl (local.get $rng) (i32.const 9)) (local.get $i)))
      ;; next_a, next_b in [0..255]
      (i32.store offset=12 (local.get $ptr) (i32.and (i32.add (local.get $i) (i32.add (i32.const 1) (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 31)))) (i32.const 255)))
      (i32.store offset=16 (local.get $ptr) (i32.and (i32.add (local.get $i) (i32.add (i32.const 7) (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 63)))) (i32.const 255)))
      ;; memo = 0
      (i32.store offset=20 (local.get $ptr) (i32.const 0))
      ;; flags
      (i32.store offset=24 (local.get $ptr) (i32.and (i32.shr_u (local.get $rng) (i32.const 24)) (i32.const 7)))
      ;; salt
      (i32.store offset=28 (local.get $ptr) (i32.xor (local.get $rng) (i32.const 0x9e3779b9)))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $build_nodes (i32.lt_u (local.get $i) (i32.const 256)))
    )
  )

  ;; ============================================================================
  ;; Run one trampoline chain of $max_bounces steps starting at $start_node
  ;; ============================================================================
  (func $run_chain (param $start_node i32) (param $max_bounces i32) (param $init_acc i64) (result i64)
    (local $node_id i32)
    (local $ptr i32)
    (local $slot i32)
    (local $flags i32)
    (local $step i32)
    (local $acc i64)
    (local $ctx externref)
    (local $override funcref)
    (local $resolved funcref)
    (local $was_sentinel i32)

    (local.set $node_id (i32.and (local.get $start_node) (i32.const 255)))
    (local.set $acc (local.get $init_acc))
    (local.set $ctx (ref.null extern))
    (local.set $override (ref.null func))
    (local.set $step (i32.const 0))

    (loop $bounce_lp
      (local.set $ptr (i32.add (i32.const 1024) (i32.shl (local.get $node_id) (i32.const 5))))
      (local.set $slot (i32.load offset=0 (local.get $ptr)))
      (local.set $flags (i32.load offset=24 (local.get $ptr)))

      ;; Resolve funcref via multi-value helper (ref.is_null + nested typed select)
      (call $resolve_closure_ref (local.get $slot) (local.get $override) (local.get $flags))
      local.set $was_sentinel
      local.set $resolved

      ;; Load resolved funcref into single-slot trampoline table & bounce via call_indirect!
      (table.set $tramp_slot (i32.const 0) (local.get $resolved))
      (call_indirect $tramp_slot (type $closure_sig)
        (local.get $ptr)
        (local.get $acc)
        (local.get $ctx)
        (i32.const 0)
      )
      ;; Receive multi-value continuation tuple: (next_id, new_acc, next_ctx, override_fn)
      local.set $override
      local.set $ctx
      local.set $acc
      local.set $node_id
      (local.set $node_id (i32.and (local.get $node_id) (i32.const 255)))

      ;; Record trace telemetry word
      (i32.store
        (i32.add (i32.const 12288) (i32.shl (i32.and (local.get $step) (i32.const 511)) (i32.const 2)))
        (i32.xor
          (i32.wrap_i64 (local.get $acc))
          (i32.or (i32.shl (local.get $was_sentinel) (i32.const 24)) (local.get $node_id))
        )
      )

      (local.set $step (i32.add (local.get $step) (i32.const 1)))
      (br_if $bounce_lp (i32.lt_u (local.get $step) (local.get $max_bounces)))
    )

    ;; Verify final externref nullity and fold into acc
    (call $mix64 (local.get $acc) (i64.extend_i32_u (ref.is_null (local.get $ctx))))
  )

  ;; ============================================================================
  ;; Exported benchmark: runs OOM probes + 16 trampoline chains (4096 bounces)
  ;; + full dispatch-table null-bitmap and closure heap verification checksum.
  ;; ============================================================================
  (func (export "benchmark") (result i64)
    (local $hash i64)
    (local $chain i32)
    (local $i i32)
    (local $null_bitmap i64)

    ;; 1. Ensure dynamic tables reached max capacity (idempotent across calls)
    (call $ensure_table_capacity)

    ;; 2. Reset tables & closure graph cleanly
    (call $reset_trampoline_world)

    ;; 3. Run per-call table.grow OOM & zero-delta probe suite
    (local.set $hash (call $probe_table_grow_oom))

    ;; 4. Execute 16 closure trampoline chains x 256 bounces = 4096 bounces
    (local.set $chain (i32.const 0))
    (loop $chain_lp
      (local.set $hash
        (call $run_chain
          (i32.mul (local.get $chain) (i32.const 17))
          (i32.const 256)
          (local.get $hash)
        )
      )
      (local.set $chain (i32.add (local.get $chain) (i32.const 1)))
      (br_if $chain_lp (i32.lt_u (local.get $chain) (i32.const 16)))
    )

    ;; 5. Compute exact 64-bit null-slot bitmap across $dispatch[0..63]
    (local.set $null_bitmap (i64.const 0))
    (local.set $i (i32.const 0))
    (loop $bmp_lp
      (if (ref.is_null (table.get $dispatch (local.get $i)))
        (then
          (local.set $null_bitmap
            (i64.or (local.get $null_bitmap) (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $i))))
          )
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $bmp_lp (i32.lt_u (local.get $i) (i32.const 64)))
    )

    ;; Fold telemetry counters and null bitmap
    (local.set $hash (call $mix64 (local.get $hash) (local.get $null_bitmap)))
    (local.set $hash (call $mix64 (local.get $hash) (i64.extend_i32_u (global.get $sentinel_hits))))
    (local.set $hash (call $mix64 (local.get $hash) (i64.extend_i32_u (global.get $direct_handoffs))))
    (local.set $hash (call $mix64 (local.get $hash) (i64.extend_i32_u (global.get $ext_null_checks))))

    ;; 6. Fold closure heap (0x0400..0x2400) and trace ring (0x3000..0x3800)
    (local.set $i (i32.const 1024))
    (loop $hash_heap
      (local.set $hash (call $mix64 (local.get $hash) (i64.load (local.get $i))))
      (local.set $i (i32.add (local.get $i) (i32.const 8)))
      (br_if $hash_heap (i32.lt_u (local.get $i) (i32.const 9216)))
    )

    (local.set $i (i32.const 12288))
    (loop $hash_trace
      (local.set $hash (call $mix64 (local.get $hash) (i64.load (local.get $i))))
      (local.set $i (i32.add (local.get $i) (i32.const 8)))
      (br_if $hash_trace (i32.lt_u (local.get $i) (i32.const 14336)))
    )

    (local.get $hash)
  )
)
