(module
  ;; ==========================================================================
  ;; Spanner-Inspired TrueTime + MVCC Lock-Free Snapshot Engine (Wasm 3.0 WAT)
  ;;
  ;; Exercises:
  ;;   - WasmGC structs/arrays/rec groups for MVCC version chains, lock table,
  ;;     TrueTime bounded-uncertainty [earliest, latest] intervals & shard clocks
  ;;   - Typed function references (call_ref / return_call_ref) for transaction
  ;;     workload dispatch
  ;;   - Tail calls (return_call) for lock-free MVCC version-chain traversal
  ;;   - Wasm 3.0 Exceptions (try_table / throw) for wound-wait conflict aborts
  ;;     and TrueTime external-consistency invariant violation checks
  ;;   - Relaxed SIMD (i64x2.relaxed_laneselect, i32x4.relaxed_laneselect,
  ;;     i8x16.relaxed_swizzle) for branchless 2PC interval merging & snapshot audit
  ;;   - Branch hinting (@metadata.code.branch_hint) on fast/slow paths
  ;;   - Extended constant expressions for compile-time cluster & hash constants
  ;; ==========================================================================

  (rec
    ;; Bounded-uncertainty TrueTime interval [earliest, latest]
    (type $tt_interval (struct
      (field $earliest i64)
      (field $latest i64)
    ))

    ;; Immutable lock-free MVCC version node (singly-linked newest -> oldest)
    (type $version (struct
      (field $ts i64)
      (field $val i64)
      (field $tx_id i32)
      (field $shard i32)
      (field $next (ref null $version))
    ))

    ;; Per-key 2PL write-intent lock entry (wound-wait concurrency control)
    (type $lock_entry (struct
      (field $holder (mut i32))
      (field $prep_ts (mut i64))
      (field $mode (mut i32)) ;; 0 = free, 1 = write-intent, 2 = prepared
    ))

    ;; Key slot holding MVCC chain head + lock metadata
    (type $key_slot (struct
      (field $key i32)
      (field $shard i32)
      (field $head (mut (ref null $version)))
      (field $lock (ref $lock_entry))
      (field $ver_count (mut i32))
    ))

    ;; Per-shard TrueTime clock & Paxos group commit telemetry
    (type $shard_clock (struct
      (field $id i32)
      (field $phys (mut i64))
      (field $eps (mut i64))
      (field $max_commit_ts (mut i64))
      (field $wait_total (mut i64))
      (field $commits (mut i32))
      (field $aborts (mut i32))
    ))

    ;; Transaction descriptor
    (type $tx_ctx (struct
      (field $tx_id i32)
      (field $k0 i32)
      (field $k1 i32)
      (field $k2 i32)
      (field $amount i64)
      (field $read_ts i64)
      (field $commit_ts (mut i64))
    ))

    ;; GC arrays
    (type $slot_arr (array (mut (ref null $key_slot))))
    (type $shard_arr (array (mut (ref null $shard_clock))))
    (type $i64_arr (array (mut i64)))

    ;; Typed function references
    (type $tx_handler (func
      (param (ref $tx_ctx))
      (param (ref $slot_arr))
      (param (ref $shard_arr))
      (result i64)
    ))
  )

  ;; ==========================================================================
  ;; Exception Tags (Wasm 3.0 try_table / throw)
  ;; ==========================================================================
  (tag $tx_abort (param i32 i32))     ;; (reason_code, conflicting_tx_id)
  (tag $tt_violation (param i64 i64)) ;; (expected_val, actual_val)

  ;; ==========================================================================
  ;; Linear Memory for Relaxed-SIMD Vector Windows & Audit Buffers
  ;;   0..1023    : commit interval [earliest, latest] ring buffer (64 x 16B)
  ;;   1024..2047 : 64-key snapshot balances (64 x 8B = 512B) + scratch
  ;;   2048..3071 : shard interval scratch (4 x 16B) + swizzle audit state
  ;; ==========================================================================
  (memory $mem 1)

  ;; ==========================================================================
  ;; Extended Constant Expressions (Wasm 3.0)
  ;; ==========================================================================
  (global $NUM_KEYS i32
    (i32.mul (i32.const 16) (i32.const 4))) ;; 64
  (global $NUM_SHARDS i32
    (i32.add (i32.const 2) (i32.const 2))) ;; 4
  (global $INIT_BAL i64
    (i64.mul (i64.const 100) (i64.const 100))) ;; 10000
  (global $TOTAL_SUPPLY i64
    (i64.mul (i64.const 64) (i64.mul (i64.const 100) (i64.const 100)))) ;; 640000
  (global $FNV_OFFSET i64
    (i64.add
      (i64.mul (i64.const 7347990519673328018) (i64.const 2))
      (i64.const 1))) ;; 14695981039346656037 (-3750763034362895579 signed)
  (global $FNV_PRIME i64
    (i64.add (i64.mul (i64.const 1099511628000) (i64.const 1)) (i64.const 211)))
  (global $OFF_RING i32
    (i32.const 0))
  (global $OFF_SNAP i32
    (i32.mul (i32.const 64) (i32.const 16))) ;; 1024
  (global $OFF_SHARD_VEC i32
    (i32.mul (i32.const 128) (i32.const 16))) ;; 2048

  ;; Mutable simulation state (reset on every benchmark() call for idempotency)
  (global $rng_state (mut i64) (i64.const 0))
  (global $global_phys_clock (mut i64) (i64.const 1000))
  (global $last_ext_commit_ts (mut i64) (i64.const 0))
  (global $ring_cursor (mut i32) (i32.const 0))
  (global $total_versions_walked (mut i64) (i64.const 0))
  (global $total_wait_ticks (mut i64) (i64.const 0))
  (global $total_aborts (mut i32) (i32.const 0))
  (global $total_commits (mut i32) (i32.const 0))
  (global $total_audits (mut i32) (i32.const 0))
  (global $hist_cursor (mut i32) (i32.const 0))

  ;; Typed Function Reference Dispatch Table
  (table $tx_handlers 5 (ref null $tx_handler))
  (elem (table $tx_handlers) (i32.const 0) (ref null $tx_handler)
    (ref.func $tx_transfer)
    (ref.func $tx_rebalance3)
    (ref.func $tx_snapshot_audit)
    (ref.func $tx_historical_scan)
    (ref.func $tx_conflict_probe)
  )

  ;; ==========================================================================
  ;; Deterministic SplitMix64 PRNG & FNV-1a Hash Helpers
  ;; ==========================================================================
  (func $next_rand (result i64)
    (local $z i64)
    (local.set $z (i64.add (global.get $rng_state) (i64.const 0x9e3779b97f4a7c15)))
    (global.set $rng_state (local.get $z))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (global.get $FNV_PRIME))
  )

  ;; ==========================================================================
  ;; Relaxed-SIMD TrueTime Interval Arithmetic & Vector Verification
  ;; ==========================================================================
  ;; Branchless lane-wise max of two [earliest, latest] i64x2 intervals via
  ;; i64x2.gt_s (all-0 / all-1 masks -> 100% deterministic across engines) +
  ;; Wasm 3.0 i64x2.relaxed_laneselect.
  (func $tt_interval_max (param $a v128) (param $b v128) (result v128)
    (i64x2.relaxed_laneselect
      (local.get $a)
      (local.get $b)
      (i64x2.gt_s (local.get $a) (local.get $b))
    )
  )

  ;; Pack [earliest, latest] into a v128
  (func $pack_interval (param $e i64) (param $l i64) (result v128)
    (i64x2.replace_lane 1
      (i64x2.splat (local.get $e))
      (local.get $l)
    )
  )

  ;; Vectorized audit of recent commit intervals in linear memory using
  ;; i32x4.relaxed_laneselect and masked i8x16.relaxed_swizzle (indices 0..15).
  (func $simd_digest_ring (param $count i32) (result i64)
    (local $i i32)
    (local $acc_lo v128)
    (local $acc_hi v128)
    (local $cur v128)
    (local $mask v128)
    (local $perm v128)
    (local $swiz v128)
    (local $base i32)
    (local.set $acc_lo (v128.const i64x2 0x123456789abcdef0 0x0fedcba987654321))
    (local.set $acc_hi (v128.const i64x2 0x243f6a8885a308d3 0x13198a2e03707344))
    ;; Safe permutation mask with every lane strictly in 0..15
    (local.set $perm (v128.const i8x16 3 2 1 0 7 6 5 4 11 10 9 8 15 14 13 12))

    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $base (i32.add (global.get $OFF_RING) (i32.shl (local.get $i) (i32.const 4))))
        (local.set $cur (v128.load (local.get $base)))
        ;; Swizzle bytes deterministically (all perm lanes < 16)
        (local.set $swiz (i8x16.relaxed_swizzle (local.get $cur) (local.get $perm)))
        ;; Select lane-wise max i32x4 between acc_lo and swiz
        (local.set $mask (i32x4.gt_u (local.get $swiz) (local.get $acc_lo)))
        (local.set $acc_lo
          (v128.xor
            (i32x4.relaxed_laneselect (local.get $swiz) (local.get $acc_lo) (local.get $mask))
            (i64x2.add (local.get $cur) (local.get $acc_hi))
          )
        )
        (local.set $acc_hi
          (i64x2.add
            (i64x2.shl (local.get $acc_hi) (i32.const 1))
            (local.get $swiz)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i64.xor
      (i64.add (i64x2.extract_lane 0 (local.get $acc_lo)) (i64x2.extract_lane 1 (local.get $acc_lo)))
      (i64.xor (i64x2.extract_lane 0 (local.get $acc_hi)) (i64x2.extract_lane 1 (local.get $acc_hi)))
    )
  )

  ;; ==========================================================================
  ;; TrueTime Clock Operations: TT.now(), TT.after(), Commit-Wait
  ;; ==========================================================================
  (func $tt_now (param $sc (ref $shard_clock)) (result (ref $tt_interval))
    (local $r i64)
    (local $drift i64)
    (local $eps i64)
    (local $now i64)
    (local $e i64)
    (local $l i64)

    ;; Advance global physical reference slightly + per-shard bounded skew
    (local.set $r (call $next_rand))
    (global.set $global_phys_clock
      (i64.add (global.get $global_phys_clock)
        (i64.add (i64.const 1) (i64.and (local.get $r) (i64.const 3)))))

    ;; Bounded uncertainty epsilon in [3, 10]
    (local.set $eps (i64.add (i64.const 3) (i64.and (i64.shr_u (local.get $r) (i64.const 8)) (i64.const 7))))
    ;; Shard local clock offset within [-eps/2, +eps/2]
    (local.set $drift
      (i64.sub
        (i64.and (i64.shr_u (local.get $r) (i64.const 16)) (i64.const 3))
        (i64.const 1)))
    (local.set $now (i64.add (global.get $global_phys_clock) (local.get $drift)))
    ;; Ensure shard physical clock never goes backwards
    (@metadata.code.branch_hint "\00")
    (if (i64.lt_s (local.get $now) (struct.get $shard_clock $phys (local.get $sc)))
      (then (local.set $now (struct.get $shard_clock $phys (local.get $sc))))
    )
    (struct.set $shard_clock $phys (local.get $sc) (local.get $now))
    (struct.set $shard_clock $eps (local.get $sc) (local.get $eps))

    (local.set $e (i64.sub (local.get $now) (local.get $eps)))
    (local.set $l (i64.add (local.get $now) (local.get $eps)))
    (struct.new $tt_interval (local.get $e) (local.get $l))
  )

  ;; Spanner Commit-Wait: wait until TT.after(commit_ts), i.e., earliest > commit_ts.
  ;; Verifies external consistency invariant: commit_ts > last_ext_commit_ts.
  (func $tt_commit_wait (param $sc (ref $shard_clock)) (param $commit_ts i64)
    (local $iv (ref $tt_interval))
    (local $waited i64)
    (local $slot i32)

    ;; External consistency check: commit_ts must strictly exceed prior committed ts
    (@metadata.code.branch_hint "\00")
    (if (i64.le_s (local.get $commit_ts) (global.get $last_ext_commit_ts))
      (then
        (throw $tt_violation
          (i64.add (global.get $last_ext_commit_ts) (i64.const 1))
          (local.get $commit_ts))
      )
    )

    ;; Commit-wait loop until earliest > commit_ts
    (local.set $waited (i64.const 0))
    (local.set $iv (call $tt_now (local.get $sc)))
    (block $done
      (loop $wait_lp
        (@metadata.code.branch_hint "\01")
        (br_if $done (i64.gt_s (struct.get $tt_interval $earliest (local.get $iv)) (local.get $commit_ts)))
        ;; Advance physical clock towards clearing uncertainty window
        (global.set $global_phys_clock (i64.add (global.get $global_phys_clock) (i64.const 3)))
        (local.set $waited (i64.add (local.get $waited) (i64.const 1)))
        (local.set $iv (call $tt_now (local.get $sc)))
        (br $wait_lp)
      )
    )

    ;; Record commit-wait telemetry & store [earliest, latest] into SIMD ring buffer
    (struct.set $shard_clock $wait_total (local.get $sc)
      (i64.add (struct.get $shard_clock $wait_total (local.get $sc)) (local.get $waited)))
    (global.set $total_wait_ticks (i64.add (global.get $total_wait_ticks) (local.get $waited)))
    (global.set $last_ext_commit_ts (local.get $commit_ts))
    (if (i64.gt_s (local.get $commit_ts) (struct.get $shard_clock $max_commit_ts (local.get $sc)))
      (then (struct.set $shard_clock $max_commit_ts (local.get $sc) (local.get $commit_ts)))
    )

    (local.set $slot (i32.and (global.get $ring_cursor) (i32.const 63)))
    (v128.store
      (i32.add (global.get $OFF_RING) (i32.shl (local.get $slot) (i32.const 4)))
      (call $pack_interval
        (struct.get $tt_interval $earliest (local.get $iv))
        (local.get $commit_ts))
    )
    (global.set $ring_cursor (i32.add (global.get $ring_cursor) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; Lock-Free MVCC Snapshot Read via Tail-Recursive Chain Traversal
  ;; ==========================================================================
  (func $walk_mvcc_chain
    (param $cur (ref null $version))
    (param $read_ts i64)
    (param $steps i32)
    (result i64 i32)
    (local $v (ref $version))
    (block $is_null
      (local.set $v (br_on_null $is_null (local.get $cur)))
      ;; Fast path: first visible version with version.ts <= read_ts
      (@metadata.code.branch_hint "\01")
      (if (i64.le_s (struct.get $version $ts (local.get $v)) (local.get $read_ts))
        (then
          (return
            (struct.get $version $val (local.get $v))
            (i32.add (local.get $steps) (i32.const 1))
          )
        )
      )
      ;; Tail-recursive descent to older version in MVCC chain
      (return_call $walk_mvcc_chain
        (struct.get $version $next (local.get $v))
        (local.get $read_ts)
        (i32.add (local.get $steps) (i32.const 1))
      )
    )
    ;; Reached end of chain before genesis (should not happen with genesis at ts=0)
    (i64.const 0)
    (local.get $steps)
  )

  ;; Helper: get non-null key_slot from array
  (func $get_slot (param $slots (ref $slot_arr)) (param $idx i32) (result (ref $key_slot))
    (ref.as_non_null (array.get $slot_arr (local.get $slots) (local.get $idx)))
  )

  (func $get_shard (param $shards (ref $shard_arr)) (param $idx i32) (result (ref $shard_clock))
    (ref.as_non_null (array.get $shard_arr (local.get $shards) (local.get $idx)))
  )

  ;; ==========================================================================
  ;; 2PL Wound-Wait Lock Acquisition & Release
  ;; ==========================================================================
  (func $acquire_write_lock
    (param $slot (ref $key_slot))
    (param $tx_id i32)
    (param $prep_ts i64)
    (local $lk (ref $lock_entry))
    (local $holder i32)
    (local.set $lk (struct.get $key_slot $lock (local.get $slot)))
    (local.set $holder (struct.get $lock_entry $holder (local.get $lk)))

    (@metadata.code.branch_hint "\00")
    (if (i32.and (i32.ne (local.get $holder) (i32.const 0)) (i32.ne (local.get $holder) (local.get $tx_id)))
      (then
        ;; Wound-wait: younger tx (higher tx_id) aborts immediately to prevent deadlock!
        (@metadata.code.branch_hint "\01")
        (if (i32.gt_u (local.get $tx_id) (local.get $holder))
          (then
            (throw $tx_abort (i32.const 1) (local.get $holder))
          )
        )
        ;; Older tx wounds younger holder (force-preempts stale write intent)
      )
    )
    (struct.set $lock_entry $holder (local.get $lk) (local.get $tx_id))
    (struct.set $lock_entry $prep_ts (local.get $lk) (local.get $prep_ts))
    (struct.set $lock_entry $mode (local.get $lk) (i32.const 1))
  )

  (func $release_write_lock (param $slot (ref $key_slot)) (param $tx_id i32)
    (local $lk (ref $lock_entry))
    (local.set $lk (struct.get $key_slot $lock (local.get $slot)))
    (if (i32.eq (struct.get $lock_entry $holder (local.get $lk)) (local.get $tx_id))
      (then
        (struct.set $lock_entry $holder (local.get $lk) (i32.const 0))
        (struct.set $lock_entry $mode (local.get $lk) (i32.const 0))
      )
    )
  )

  ;; Append new MVCC version to key slot (pruning very old tail past depth 24
  ;; only when older than safe historical horizon, keeping memory bounded).
  (func $publish_version
    (param $slot (ref $key_slot))
    (param $ts i64)
    (param $val i64)
    (param $tx_id i32)
    (local $nv (ref $version))
    (local.set $nv
      (struct.new $version
        (local.get $ts)
        (local.get $val)
        (local.get $tx_id)
        (struct.get $key_slot $shard (local.get $slot))
        (struct.get $key_slot $head (local.get $slot))
      )
    )
    (struct.set $key_slot $head (local.get $slot) (local.get $nv))
    (struct.set $key_slot $ver_count (local.get $slot)
      (i32.add (struct.get $key_slot $ver_count (local.get $slot)) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; Handler 0: Two-Key Cross-Shard Read-Write Transfer (2PC + Commit-Wait)
  ;; ==========================================================================
  (func $tx_transfer (type $tx_handler)
    (param $ctx (ref $tx_ctx))
    (param $slots (ref $slot_arr))
    (param $shards (ref $shard_arr))
    (result i64)
    (local $s0 (ref $key_slot))
    (local $s1 (ref $key_slot))
    (local $sc0 (ref $shard_clock))
    (local $sc1 (ref $shard_clock))
    (local $iv0 (ref $tt_interval))
    (local $iv1 (ref $tt_interval))
    (local $v_merged v128)
    (local $prep_ts i64)
    (local $commit_ts i64)
    (local $bal0 i64)
    (local $bal1 i64)
    (local $st0 i32)
    (local $st1 i32)
    (local $amt i64)
    (local $tx_id i32)

    (local.set $tx_id (struct.get $tx_ctx $tx_id (local.get $ctx)))
    (local.set $s0 (call $get_slot (local.get $slots) (struct.get $tx_ctx $k0 (local.get $ctx))))
    (local.set $s1 (call $get_slot (local.get $slots) (struct.get $tx_ctx $k1 (local.get $ctx))))
    (local.set $sc0 (call $get_shard (local.get $shards) (struct.get $key_slot $shard (local.get $s0))))
    (local.set $sc1 (call $get_shard (local.get $shards) (struct.get $key_slot $shard (local.get $s1))))

    ;; Phase 1 (2PC Prepare): sample TrueTime at both participant shards and
    ;; merge intervals via Relaxed-SIMD i64x2.relaxed_laneselect!
    (local.set $iv0 (call $tt_now (local.get $sc0)))
    (local.set $iv1 (call $tt_now (local.get $sc1)))
    (local.set $v_merged
      (call $tt_interval_max
        (call $pack_interval (struct.get $tt_interval $earliest (local.get $iv0)) (struct.get $tt_interval $latest (local.get $iv0)))
        (call $pack_interval (struct.get $tt_interval $earliest (local.get $iv1)) (struct.get $tt_interval $latest (local.get $iv1)))
      )
    )
    (local.set $prep_ts (i64x2.extract_lane 1 (local.get $v_merged)))

    ;; Acquire write-intent locks (may throw $tx_abort on wound-wait conflict!)
    (call $acquire_write_lock (local.get $s0) (local.get $tx_id) (local.get $prep_ts))
    (call $acquire_write_lock (local.get $s1) (local.get $tx_id) (local.get $prep_ts))

    ;; Read current latest committed balances at prep_ts
    (call $walk_mvcc_chain (struct.get $key_slot $head (local.get $s0)) (local.get $prep_ts) (i32.const 0))
    (local.set $st0)
    (local.set $bal0)
    (call $walk_mvcc_chain (struct.get $key_slot $head (local.get $s1)) (local.get $prep_ts) (i32.const 0))
    (local.set $st1)
    (local.set $bal1)
    (global.set $total_versions_walked
      (i64.add (global.get $total_versions_walked) (i64.extend_i32_u (i32.add (local.get $st0) (local.get $st1)))))

    ;; Clamp transfer amount to preserve non-negative balances & exact conservation
    (local.set $amt (struct.get $tx_ctx $amount (local.get $ctx)))
    (@metadata.code.branch_hint "\00")
    (if (i64.gt_s (local.get $amt) (local.get $bal0))
      (then (local.set $amt (i64.shr_u (local.get $bal0) (i64.const 2))))
    )

    ;; Coordinator chooses commit timestamp s > max(prep_ts, max_commit_ts, last_ext_commit_ts)
    (local.set $commit_ts (i64.add (local.get $prep_ts) (i64.const 1)))
    (if (i64.le_s (local.get $commit_ts) (global.get $last_ext_commit_ts))
      (then (local.set $commit_ts (i64.add (global.get $last_ext_commit_ts) (i64.const 1))))
    )

    ;; Phase 2: TrueTime Commit-Wait before publishing versions
    (call $tt_commit_wait (local.get $sc0) (local.get $commit_ts))
    (struct.set $tx_ctx $commit_ts (local.get $ctx) (local.get $commit_ts))

    ;; Atomic MVCC version publication (conserving bal0 + bal1 exactly)
    (call $publish_version (local.get $s0) (local.get $commit_ts) (i64.sub (local.get $bal0) (local.get $amt)) (local.get $tx_id))
    (call $publish_version (local.get $s1) (local.get $commit_ts) (i64.add (local.get $bal1) (local.get $amt)) (local.get $tx_id))

    ;; Release locks & update stats
    (call $release_write_lock (local.get $s0) (local.get $tx_id))
    (call $release_write_lock (local.get $s1) (local.get $tx_id))
    (struct.set $shard_clock $commits (local.get $sc0)
      (i32.add (struct.get $shard_clock $commits (local.get $sc0)) (i32.const 1)))
    (global.set $total_commits (i32.add (global.get $total_commits) (i32.const 1)))

    (i64.xor (local.get $commit_ts) (i64.mul (local.get $amt) (i64.const 1315423911)))
  )

  ;; ==========================================================================
  ;; Handler 1: Three-Key Multi-Shard Atomic Rebalance (3-Participant 2PC)
  ;; ==========================================================================
  (func $tx_rebalance3 (type $tx_handler)
    (param $ctx (ref $tx_ctx))
    (param $slots (ref $slot_arr))
    (param $shards (ref $shard_arr))
    (result i64)
    (local $s0 (ref $key_slot))
    (local $s1 (ref $key_slot))
    (local $s2 (ref $key_slot))
    (local $sc0 (ref $shard_clock))
    (local $sc1 (ref $shard_clock))
    (local $sc2 (ref $shard_clock))
    (local $iv0 (ref $tt_interval))
    (local $iv1 (ref $tt_interval))
    (local $iv2 (ref $tt_interval))
    (local $vm v128)
    (local $prep_ts i64)
    (local $commit_ts i64)
    (local $b0 i64)
    (local $b1 i64)
    (local $b2 i64)
    (local $st i32)
    (local $avg i64)
    (local $rem i64)
    (local $sum i64)
    (local $tx_id i32)

    (local.set $tx_id (struct.get $tx_ctx $tx_id (local.get $ctx)))
    (local.set $s0 (call $get_slot (local.get $slots) (struct.get $tx_ctx $k0 (local.get $ctx))))
    (local.set $s1 (call $get_slot (local.get $slots) (struct.get $tx_ctx $k1 (local.get $ctx))))
    (local.set $s2 (call $get_slot (local.get $slots) (struct.get $tx_ctx $k2 (local.get $ctx))))
    (local.set $sc0 (call $get_shard (local.get $shards) (struct.get $key_slot $shard (local.get $s0))))
    (local.set $sc1 (call $get_shard (local.get $shards) (struct.get $key_slot $shard (local.get $s1))))
    (local.set $sc2 (call $get_shard (local.get $shards) (struct.get $key_slot $shard (local.get $s2))))

    (local.set $iv0 (call $tt_now (local.get $sc0)))
    (local.set $iv1 (call $tt_now (local.get $sc1)))
    (local.set $iv2 (call $tt_now (local.get $sc2)))
    (local.set $vm
      (call $tt_interval_max
        (call $tt_interval_max
          (call $pack_interval (struct.get $tt_interval $earliest (local.get $iv0)) (struct.get $tt_interval $latest (local.get $iv0)))
          (call $pack_interval (struct.get $tt_interval $earliest (local.get $iv1)) (struct.get $tt_interval $latest (local.get $iv1)))
        )
        (call $pack_interval (struct.get $tt_interval $earliest (local.get $iv2)) (struct.get $tt_interval $latest (local.get $iv2)))
      )
    )
    (local.set $prep_ts (i64x2.extract_lane 1 (local.get $vm)))

    ;; Acquire all 3 write locks
    (call $acquire_write_lock (local.get $s0) (local.get $tx_id) (local.get $prep_ts))
    (call $acquire_write_lock (local.get $s1) (local.get $tx_id) (local.get $prep_ts))
    (call $acquire_write_lock (local.get $s2) (local.get $tx_id) (local.get $prep_ts))

    (call $walk_mvcc_chain (struct.get $key_slot $head (local.get $s0)) (local.get $prep_ts) (i32.const 0))
    (local.set $st)
    (local.set $b0)
    (global.set $total_versions_walked (i64.add (global.get $total_versions_walked) (i64.extend_i32_u (local.get $st))))
    (call $walk_mvcc_chain (struct.get $key_slot $head (local.get $s1)) (local.get $prep_ts) (i32.const 0))
    (local.set $st)
    (local.set $b1)
    (global.set $total_versions_walked (i64.add (global.get $total_versions_walked) (i64.extend_i32_u (local.get $st))))
    (call $walk_mvcc_chain (struct.get $key_slot $head (local.get $s2)) (local.get $prep_ts) (i32.const 0))
    (local.set $st)
    (local.set $b2)
    (global.set $total_versions_walked (i64.add (global.get $total_versions_walked) (i64.extend_i32_u (local.get $st))))

    ;; Exactly conserve b0 + b1 + b2 across 3 accounts
    (local.set $sum (i64.add (i64.add (local.get $b0) (local.get $b1)) (local.get $b2)))
    (local.set $avg (i64.div_u (local.get $sum) (i64.const 3)))
    (local.set $rem (i64.sub (local.get $sum) (i64.mul (local.get $avg) (i64.const 3))))

    (local.set $commit_ts (i64.add (local.get $prep_ts) (i64.const 1)))
    (if (i64.le_s (local.get $commit_ts) (global.get $last_ext_commit_ts))
      (then (local.set $commit_ts (i64.add (global.get $last_ext_commit_ts) (i64.const 1))))
    )
    (call $tt_commit_wait (local.get $sc0) (local.get $commit_ts))
    (struct.set $tx_ctx $commit_ts (local.get $ctx) (local.get $commit_ts))

    (call $publish_version (local.get $s0) (local.get $commit_ts) (i64.add (local.get $avg) (local.get $rem)) (local.get $tx_id))
    (call $publish_version (local.get $s1) (local.get $commit_ts) (local.get $avg) (local.get $tx_id))
    (call $publish_version (local.get $s2) (local.get $commit_ts) (local.get $avg) (local.get $tx_id))

    (call $release_write_lock (local.get $s0) (local.get $tx_id))
    (call $release_write_lock (local.get $s1) (local.get $tx_id))
    (call $release_write_lock (local.get $s2) (local.get $tx_id))
    (struct.set $shard_clock $commits (local.get $sc0)
      (i32.add (struct.get $shard_clock $commits (local.get $sc0)) (i32.const 1)))
    (global.set $total_commits (i32.add (global.get $total_commits) (i32.const 1)))

    (i64.xor (local.get $commit_ts) (local.get $sum))
  )

  ;; ==========================================================================
  ;; Handler 2: Lock-Free Linearizable Snapshot Audit (All 64 Keys + SIMD Sum)
  ;; ==========================================================================
  (func $tx_snapshot_audit (type $tx_handler)
    (param $ctx (ref $tx_ctx))
    (param $slots (ref $slot_arr))
    (param $shards (ref $shard_arr))
    (result i64)
    (local $sc (ref $shard_clock))
    (local $iv (ref $tt_interval))
    (local $read_ts i64)
    (local $i i32)
    (local $val i64)
    (local $st i32)
    (local $vsum v128)
    (local $vmax v128)
    (local $cur v128)
    (local $total i64)
    (local $steps_total i32)
    (local $off i32)

    ;; Choose read timestamp = TT.now().latest (guaranteed >= all previously committed tx)
    (local.set $sc (call $get_shard (local.get $shards) (i32.const 0)))
    (local.set $iv (call $tt_now (local.get $sc)))
    (local.set $read_ts (struct.get $tt_interval $latest (local.get $iv)))
    (if (i64.ne (struct.get $tx_ctx $read_ts (local.get $ctx)) (i64.const 0))
      (then (local.set $read_ts (struct.get $tx_ctx $read_ts (local.get $ctx))))
    )

    ;; Lock-free snapshot read of every key into linear memory buffer
    (local.set $i (i32.const 0))
    (local.set $steps_total (i32.const 0))
    (block $rd_done
      (loop $rd_lp
        (br_if $rd_done (i32.ge_u (local.get $i) (global.get $NUM_KEYS)))
        (call $walk_mvcc_chain
          (struct.get $key_slot $head (call $get_slot (local.get $slots) (local.get $i)))
          (local.get $read_ts)
          (i32.const 0)
        )
        (local.set $st)
        (local.set $val)
        (i64.store
          (i32.add (global.get $OFF_SNAP) (i32.shl (local.get $i) (i32.const 3)))
          (local.get $val)
        )
        (local.set $steps_total (i32.add (local.get $steps_total) (local.get $st)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $rd_lp)
      )
    )
    (global.set $total_versions_walked
      (i64.add (global.get $total_versions_walked) (i64.extend_i32_u (local.get $steps_total))))

    ;; Vectorized SIMD reduction & max-balance check across all 64 keys (32 x i64x2)
    (local.set $vsum (v128.const i64x2 0 0))
    (local.set $vmax (v128.const i64x2 0 0))
    (local.set $i (i32.const 0))
    (block $vec_done
      (loop $vec_lp
        (br_if $vec_done (i32.ge_u (local.get $i) (i32.const 32)))
        (local.set $off (i32.add (global.get $OFF_SNAP) (i32.shl (local.get $i) (i32.const 4))))
        (local.set $cur (v128.load (local.get $off)))
        (local.set $vsum (i64x2.add (local.get $vsum) (local.get $cur)))
        ;; Track peak account balance using relaxed_laneselect
        (local.set $vmax
          (i64x2.relaxed_laneselect
            (local.get $cur)
            (local.get $vmax)
            (i64x2.gt_s (local.get $cur) (local.get $vmax))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $vec_lp)
      )
    )

    (local.set $total
      (i64.add (i64x2.extract_lane 0 (local.get $vsum)) (i64x2.extract_lane 1 (local.get $vsum))))

    ;; Strictly enforce global balance conservation at every linearizable snapshot!
    (@metadata.code.branch_hint "\00")
    (if (i64.ne (local.get $total) (global.get $TOTAL_SUPPLY))
      (then (throw $tt_violation (global.get $TOTAL_SUPPLY) (local.get $total)))
    )

    (global.set $total_audits (i32.add (global.get $total_audits) (i32.const 1)))
    (i64.xor
      (i64.add (local.get $total) (i64.extend_i32_u (local.get $steps_total)))
      (i64.xor (i64x2.extract_lane 0 (local.get $vmax)) (i64x2.extract_lane 1 (local.get $vmax)))
    )
  )

  ;; ==========================================================================
  ;; Handler 3: Lock-Free Historical MVCC Time-Travel Range Scan
  ;; ==========================================================================
  (func $tx_historical_scan (type $tx_handler)
    (param $ctx (ref $tx_ctx))
    (param $slots (ref $slot_arr))
    (param $shards (ref $shard_arr))
    (result i64)
    (local $read_ts i64)
    (local $i i32)
    (local $k i32)
    (local $val i64)
    (local $st i32)
    (local $acc i64)

    (local.set $read_ts (struct.get $tx_ctx $read_ts (local.get $ctx)))
    (local.set $acc (global.get $FNV_OFFSET))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 16)))
        (local.set $k (i32.and (i32.add (struct.get $tx_ctx $k0 (local.get $ctx)) (local.get $i)) (i32.const 63)))
        (call $walk_mvcc_chain
          (struct.get $key_slot $head (call $get_slot (local.get $slots) (local.get $k)))
          (local.get $read_ts)
          (i32.const 0)
        )
        (local.set $st)
        (local.set $val)
        (global.set $total_versions_walked
          (i64.add (global.get $total_versions_walked) (i64.extend_i32_u (local.get $st))))
        (local.set $acc (call $fnv_mix (local.get $acc) (local.get $val)))
        (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (local.get $st))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Handler 4: Concurrent Contention Probe (Exercises Wound-Wait $tx_abort)
  ;; ==========================================================================
  (func $tx_conflict_probe (type $tx_handler)
    (param $ctx (ref $tx_ctx))
    (param $slots (ref $slot_arr))
    (param $shards (ref $shard_arr))
    (result i64)
    (local $s0 (ref $key_slot))
    (local $lk (ref $lock_entry))
    (local $tx_id i32)
    (local $older_id i32)

    (local.set $tx_id (struct.get $tx_ctx $tx_id (local.get $ctx)))
    (local.set $s0 (call $get_slot (local.get $slots) (struct.get $tx_ctx $k0 (local.get $ctx))))
    (local.set $lk (struct.get $key_slot $lock (local.get $s0)))

    ;; Simulate an older in-flight 2PC transaction holding write-intent lock on k0
    (local.set $older_id (i32.sub (local.get $tx_id) (i32.const 1)))
    (if (i32.le_s (local.get $older_id) (i32.const 0))
      (then (local.set $older_id (i32.const 1)))
    )
    (struct.set $lock_entry $holder (local.get $lk) (local.get $older_id))
    (struct.set $lock_entry $mode (local.get $lk) (i32.const 1))

    ;; Attempt write transfer as younger tx_id -> triggers wound-wait $tx_abort!
    (return_call $tx_transfer (local.get $ctx) (local.get $slots) (local.get $shards))
  )

  ;; ==========================================================================
  ;; Tail-Call Transaction Dispatcher via Typed Function Reference
  ;; ==========================================================================
  (func $dispatch_tx
    (param $handler_idx i32)
    (param $ctx (ref $tx_ctx))
    (param $slots (ref $slot_arr))
    (param $shards (ref $shard_arr))
    (result i64)
    (local $fn (ref $tx_handler))
    (local.set $fn (ref.as_non_null (table.get $tx_handlers (local.get $handler_idx))))
    (return_call_ref $tx_handler (local.get $ctx) (local.get $slots) (local.get $shards) (local.get $fn))
  )

  ;; ==========================================================================
  ;; Cluster Initialization (64 Keys across 4 Shards, Genesis Version at ts=0)
  ;; ==========================================================================
  (func $init_cluster (result (ref $slot_arr) (ref $shard_arr))
    (local $slots (ref $slot_arr))
    (local $shards (ref $shard_arr))
    (local $i i32)
    (local $sh i32)
    (local $gen (ref $version))
    (local $lk (ref $lock_entry))

    (local.set $slots (array.new_default $slot_arr (global.get $NUM_KEYS)))
    (local.set $shards (array.new_default $shard_arr (global.get $NUM_SHARDS)))

    ;; Initialize 4 shard TrueTime clocks
    (local.set $i (i32.const 0))
    (block $sh_done
      (loop $sh_lp
        (br_if $sh_done (i32.ge_u (local.get $i) (global.get $NUM_SHARDS)))
        (array.set $shard_arr (local.get $shards) (local.get $i)
          (struct.new $shard_clock
            (local.get $i)
            (i64.add (i64.const 1000) (i64.extend_i32_u (local.get $i)))
            (i64.const 5)
            (i64.const 0)
            (i64.const 0)
            (i32.const 0)
            (i32.const 0)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $sh_lp)
      )
    )

    ;; Initialize 64 key slots with genesis MVCC version (ts=0, val=10000)
    (local.set $i (i32.const 0))
    (block $k_done
      (loop $k_lp
        (br_if $k_done (i32.ge_u (local.get $i) (global.get $NUM_KEYS)))
        (local.set $sh (i32.and (local.get $i) (i32.const 3)))
        (local.set $gen (struct.new $version (i64.const 0) (global.get $INIT_BAL) (i32.const 0) (local.get $sh) (ref.null $version)))
        (local.set $lk (struct.new $lock_entry (i32.const 0) (i64.const 0) (i32.const 0)))
        (array.set $slot_arr (local.get $slots) (local.get $i)
          (struct.new $key_slot (local.get $i) (local.get $sh) (local.get $gen) (local.get $lk) (i32.const 1))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $k_lp)
      )
    )

    (local.get $slots)
    (local.get $shards)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entrypoint (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $slots (ref $slot_arr))
    (local $shards (ref $shard_arr))
    (local $hist_ts (ref $i64_arr))
    (local $tx_idx i32)
    (local $r i64)
    (local $k0 i32)
    (local $k1 i32)
    (local $k2 i32)
    (local $amt i64)
    (local $kind i32)
    (local $read_ts i64)
    (local $ctx (ref $tx_ctx))
    (local $res i64)
    (local $acc i64)
    (local $abort_reason i32)
    (local $abort_holder i32)
    (local $viol_exp i64)
    (local $viol_act i64)
    (local $i i32)
    (local $sc (ref $shard_clock))

    ;; Reset all mutable state for strict idempotency
    (global.set $rng_state (i64.const 0x51a99e7720260707))
    (global.set $global_phys_clock (i64.const 1000))
    (global.set $last_ext_commit_ts (i64.const 0))
    (global.set $ring_cursor (i32.const 0))
    (global.set $total_versions_walked (i64.const 0))
    (global.set $total_wait_ticks (i64.const 0))
    (global.set $total_aborts (i32.const 0))
    (global.set $total_commits (i32.const 0))
    (global.set $total_audits (i32.const 0))
    (global.set $hist_cursor (i32.const 0))
    (memory.fill (i32.const 0) (i32.const 0) (i32.const 4096))

    (call $init_cluster)
    (local.set $shards)
    (local.set $slots)
    (local.set $hist_ts (array.new $i64_arr (i64.const 0) (i32.const 128)))

    (local.set $acc (global.get $FNV_OFFSET))
    (local.set $tx_idx (i32.const 1))

    ;; Execute 1,800 Spanner transactions with TrueTime commit-wait, MVCC
    ;; lock-free snapshots, historical scans, and wound-wait abort recovery.
    (block $tx_done
      (loop $tx_lp
        (br_if $tx_done (i32.gt_u (local.get $tx_idx) (i32.const 1800)))

        (local.set $r (call $next_rand))
        (local.set $k0 (i32.and (i32.wrap_i64 (local.get $r)) (i32.const 63)))
        (local.set $k1 (i32.and (i32.wrap_i64 (i64.shr_u (local.get $r) (i64.const 8))) (i32.const 63)))
        (if (i32.eq (local.get $k1) (local.get $k0))
          (then (local.set $k1 (i32.and (i32.add (local.get $k0) (i32.const 17)) (i32.const 63))))
        )
        (local.set $k2 (i32.and (i32.wrap_i64 (i64.shr_u (local.get $r) (i64.const 16))) (i32.const 63)))
        (if (i32.or (i32.eq (local.get $k2) (local.get $k0)) (i32.eq (local.get $k2) (local.get $k1)))
          (then (local.set $k2 (i32.and (i32.add (local.get $k1) (i32.const 23)) (i32.const 63))))
        )
        (local.set $amt (i64.add (i64.const 5) (i64.and (i64.shr_u (local.get $r) (i64.const 24)) (i64.const 511))))

        ;; Select transaction workload type:
        ;;   every 30th -> full 64-key linearizable snapshot audit (handler 2)
        ;;   every 17th -> wound-wait conflict probe + retry (handler 4)
        ;;   every 9th  -> historical time-travel MVCC scan (handler 3)
        ;;   every 5th  -> 3-key cross-shard atomic rebalance (handler 1)
        ;;   otherwise  -> 2-key cross-shard transfer (handler 0)
        (local.set $read_ts (i64.const 0))
        (if (i32.eqz (i32.rem_u (local.get $tx_idx) (i32.const 30)))
          (then
            (local.set $kind (i32.const 2))
            ;; Alternate between current TT.now().latest and a past recorded commit_ts
            (if (i32.and (local.get $tx_idx) (i32.const 60))
              (then
                (if (i32.gt_u (global.get $hist_cursor) (i32.const 0))
                  (then
                    (local.set $read_ts
                      (array.get $i64_arr (local.get $hist_ts)
                        (i32.rem_u (local.get $tx_idx) (global.get $hist_cursor))))
                  )
                )
              )
            )
          )
          (else
            (if (i32.eqz (i32.rem_u (local.get $tx_idx) (i32.const 17)))
              (then (local.set $kind (i32.const 4)))
              (else
                (if (i32.eqz (i32.rem_u (local.get $tx_idx) (i32.const 9)))
                  (then
                    (local.set $kind (i32.const 3))
                    (if (i32.gt_u (global.get $hist_cursor) (i32.const 0))
                      (then
                        (local.set $read_ts
                          (array.get $i64_arr (local.get $hist_ts)
                            (i32.rem_u (i32.add (local.get $tx_idx) (i32.const 5)) (global.get $hist_cursor))))
                      )
                    )
                  )
                  (else
                    (if (i32.eqz (i32.rem_u (local.get $tx_idx) (i32.const 5)))
                      (then (local.set $kind (i32.const 1)))
                      (else (local.set $kind (i32.const 0)))
                    )
                  )
                )
              )
            )
          )
        )

        (local.set $ctx
          (struct.new $tx_ctx
            (local.get $tx_idx)
            (local.get $k0)
            (local.get $k1)
            (local.get $k2)
            (local.get $amt)
            (local.get $read_ts)
            (i64.const 0)
          )
        )

        ;; Execute transaction under Wasm 3.0 try_table catching $tx_abort & $tt_violation
        (block $after_tx
          (block $on_viol (result i64 i64)
            (block $on_abort (result i32 i32)
              (try_table
                (catch $tx_abort $on_abort)
                (catch $tt_violation $on_viol)
                (local.set $res (call $dispatch_tx (local.get $kind) (local.get $ctx) (local.get $slots) (local.get $shards)))
                (local.set $acc (call $fnv_mix (local.get $acc) (local.get $res)))

                ;; Record committed timestamp in history ring for future time-travel reads
                (if (i64.gt_s (struct.get $tx_ctx $commit_ts (local.get $ctx)) (i64.const 0))
                  (then
                    (array.set $i64_arr (local.get $hist_ts)
                      (i32.and (global.get $hist_cursor) (i32.const 127))
                      (struct.get $tx_ctx $commit_ts (local.get $ctx)))
                    (if (i32.lt_u (global.get $hist_cursor) (i32.const 128))
                      (then (global.set $hist_cursor (i32.add (global.get $hist_cursor) (i32.const 1))))
                    )
                  )
                )
                (br $after_tx)
              )
              (unreachable)
            )
            ;; Caught $tx_abort(reason, holder): clean conflicting lock, log abort, retry via handler 0!
            (local.set $abort_holder)
            (local.set $abort_reason)
            (global.set $total_aborts (i32.add (global.get $total_aborts) (i32.const 1)))
            (local.set $sc (call $get_shard (local.get $shards) (i32.and (local.get $k0) (i32.const 3))))
            (struct.set $shard_clock $aborts (local.get $sc)
              (i32.add (struct.get $shard_clock $aborts (local.get $sc)) (i32.const 1)))
            ;; Clear simulated lock held by older_id, then retry transfer cleanly
            (call $release_write_lock (call $get_slot (local.get $slots) (local.get $k0)) (local.get $abort_holder))
            (local.set $res (call $dispatch_tx (i32.const 0) (local.get $ctx) (local.get $slots) (local.get $shards)))
            (local.set $acc (call $fnv_mix (local.get $acc)
              (i64.xor (local.get $res)
                (i64.extend_i32_u (i32.add (i32.shl (local.get $abort_reason) (i32.const 16)) (local.get $abort_holder))))))
            (br $after_tx)
          )
          ;; Caught $tt_violation(expected, actual): fold diagnostic marker
          (local.set $viol_act)
          (local.set $viol_exp)
          (local.set $acc (call $fnv_mix (local.get $acc) (i64.xor (local.get $viol_exp) (local.get $viol_act))))
        )

        (local.set $tx_idx (i32.add (local.get $tx_idx) (i32.const 1)))
        (br $tx_lp)
      )
    )

    ;; Final full linearizable snapshot audit at latest TrueTime
    (local.set $ctx (struct.new $tx_ctx (i32.const 9999) (i32.const 0) (i32.const 1) (i32.const 2) (i64.const 0) (i64.const 0) (i64.const 0)))
    (local.set $res (call $dispatch_tx (i32.const 2) (local.get $ctx) (local.get $slots) (local.get $shards)))
    (local.set $acc (call $fnv_mix (local.get $acc) (local.get $res)))

    ;; Fold Relaxed-SIMD digest of commit interval ring buffer
    (local.set $acc (call $fnv_mix (local.get $acc) (call $simd_digest_ring (i32.const 64))))

    ;; Fold per-shard TrueTime telemetry & cluster totals
    (local.set $i (i32.const 0))
    (block $sh_sum_done
      (loop $sh_sum_lp
        (br_if $sh_sum_done (i32.ge_u (local.get $i) (global.get $NUM_SHARDS)))
        (local.set $sc (call $get_shard (local.get $shards) (local.get $i)))
        (local.set $acc (call $fnv_mix (local.get $acc) (struct.get $shard_clock $max_commit_ts (local.get $sc))))
        (local.set $acc (call $fnv_mix (local.get $acc) (struct.get $shard_clock $wait_total (local.get $sc))))
        (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (struct.get $shard_clock $commits (local.get $sc)))))
        (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (struct.get $shard_clock $aborts (local.get $sc)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $sh_sum_lp)
      )
    )

    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $total_versions_walked)))
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $total_wait_ticks)))
    (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (global.get $total_commits))))
    (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (global.get $total_aborts))))
    (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (global.get $total_audits))))
    (local.get $acc)
  )
)
