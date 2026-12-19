(module
  ;; ==========================================================================
  ;; gc-extern-any-bridge (Wasm 3.0)
  ;;
  ;; Handcrafted Wasm 3.0 handle-table and object-graph marshaling bridge
  ;; exercising `extern.convert_any` and `any.convert_extern` round-trips
  ;; between opaque `externref` handle tables, GC `externref` arrays,
  ;; unboxed `i31ref` tokens, null sentinels, and typed GC struct hierarchies.
  ;; ==========================================================================

  (rec
    ;; Mutable GC arrays
    (type $i32_arr (array (mut i32)))
    (type $ext_arr (array (mut externref)))
    (type $any_arr (array (mut anyref)))

    ;; Open base bridged object
    (type $obj (sub (struct
      (field $id i32)
      (field $gen (mut i32))
      (field $flags (mut i32))
    )))

    ;; Bridged entity holding an opaque externref peer handle inside a GC struct
    (type $entity (sub final $obj (struct
      (field $id i32)
      (field $gen (mut i32))
      (field $flags (mut i32))
      (field $payload (mut i32))
      (field $weight i32)
      (field $peer (mut externref))
    )))

    ;; Bridged buffer object holding a GC i32 array
    (type $buf_obj (sub final $obj (struct
      (field $id i32)
      (field $gen (mut i32))
      (field $flags (mut i32))
      (field $data (ref $i32_arr))
      (field $checksum (mut i32))
    )))

    ;; Bridged envelope pairing an internal anyref with an externalized externref
    (type $envelope (sub final $obj (struct
      (field $id i32)
      (field $gen (mut i32))
      (field $flags (mut i32))
      (field $topic i32)
      (field $head (mut anyref))
      (field $tail (mut externref))
    )))
  )

  ;; ==========================================================================
  ;; Opaque Externref Handle Tables (primary registry + compaction staging)
  ;; ==========================================================================
  (table $handle_tbl 256 externref)
  (table $staging_tbl 256 externref)

  ;; Deterministic PRNG, ID generator, and bridge verification counters
  ;; (all explicitly reset at the start of benchmark() for strict idempotency)
  (global $rng (mut i32) (i32.const 0))
  (global $next_id (mut i32) (i32.const 1))
  (global $id_matches (mut i32) (i32.const 0))
  (global $null_trips (mut i32) (i32.const 0))

  ;; ==========================================================================
  ;; Deterministic PRNG & Mix Helpers
  ;; ==========================================================================
  (func $next_rand (result i32)
    (local $x i32)
    (local.set $x (global.get $rng))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
    (global.set $rng (local.get $x))
    (local.get $x)
  )

  (func $fnv_mix (param $h i32) (param $v i32) (result i32)
    (i32.mul
      (i32.xor (local.get $h) (local.get $v))
      (i32.const 16777619)
    )
  )

  (func $alloc_id (result i32)
    (local $id i32)
    (local.set $id (global.get $next_id))
    (global.set $next_id (i32.add (local.get $id) (i32.const 1)))
    (local.get $id)
  )

  ;; ==========================================================================
  ;; Core Extern <-> Any Bridge Primitives
  ;; ==========================================================================
  (func $export_any (param $val anyref) (result externref)
    (extern.convert_any (local.get $val))
  )

  (func $import_extern (param $ext externref) (result anyref)
    (any.convert_extern (local.get $ext))
  )

  (func $register_handle (param $slot i32) (param $val anyref)
    (table.set $handle_tbl
      (local.get $slot)
      (extern.convert_any (local.get $val))
    )
  )

  (func $lookup_handle (param $slot i32) (result anyref)
    (any.convert_extern (table.get $handle_tbl (local.get $slot)))
  )

  ;; Double round-trip identity check: any -> extern -> table -> any -> extern -> any
  ;; Verifies `ref.eq` preserves object identity for structs, i31s, and nulls.
  (func $verify_double_roundtrip (param $slot i32) (param $orig anyref) (result i32)
    (local $e1 externref)
    (local $a1 anyref)
    (local $e2 externref)
    (local $a2 anyref)

    (local.set $e1 (extern.convert_any (local.get $orig)))
    (table.set $staging_tbl (local.get $slot) (local.get $e1))
    (local.set $a1 (any.convert_extern (table.get $staging_tbl (local.get $slot))))
    (local.set $e2 (extern.convert_any (local.get $a1)))
    (local.set $a2 (any.convert_extern (local.get $e2)))

    (if (ref.is_null (local.get $orig))
      (then
        (if (i32.and (ref.is_null (local.get $e1)) (ref.is_null (local.get $a2)))
          (then
            (global.set $null_trips (i32.add (global.get $null_trips) (i32.const 1)))
          )
        )
      )
    )

    (if (result i32)
      (ref.eq
        (ref.cast eqref (local.get $orig))
        (ref.cast eqref (local.get $a2))
      )
      (then
        (global.set $id_matches (i32.add (global.get $id_matches) (i32.const 1)))
        (i32.const 1)
      )
      (else
        (i32.const 0)
      )
    )
  )

  ;; ==========================================================================
  ;; Secondary Peer Inspection Across an Extra `any.convert_extern` Hop
  ;; ==========================================================================
  (func $inspect_peer (param $peer_ext externref) (result i32)
    (local $peer_any anyref)
    (local $ent (ref $entity))
    (local $buf (ref $buf_obj))
    (local $env (ref $envelope))
    (local $i31v (ref i31))

    (if (ref.is_null (local.get $peer_ext))
      (then (return (i32.const 19)))
    )

    (local.set $peer_any (any.convert_extern (local.get $peer_ext)))

    ;; Fast check for unboxed i31ref peer
    (block $not_i31
      (block $is_i31 (result (ref i31))
        (drop (br_on_cast $is_i31 anyref (ref i31) (local.get $peer_any)))
        (br $not_i31)
      )
      (local.set $i31v)
      (return (i32.xor (i31.get_s (local.get $i31v)) (i32.const 0x5a5a)))
    )

    ;; Entity peer
    (block $not_ent
      (block $is_ent (result (ref $entity))
        (drop (br_on_cast $is_ent anyref (ref $entity) (local.get $peer_any)))
        (br $not_ent)
      )
      (local.set $ent)
      (return
        (i32.add
          (i32.mul (struct.get $entity $id (local.get $ent)) (i32.const 7))
          (struct.get $entity $payload (local.get $ent))
        )
      )
    )

    ;; Buffer peer
    (block $not_buf
      (block $is_buf (result (ref $buf_obj))
        (drop (br_on_cast $is_buf anyref (ref $buf_obj) (local.get $peer_any)))
        (br $not_buf)
      )
      (local.set $buf)
      (return
        (i32.xor
          (struct.get $buf_obj $checksum (local.get $buf))
          (array.len (struct.get $buf_obj $data (local.get $buf)))
        )
      )
    )

    ;; Envelope peer
    (block $not_env
      (block $is_env (result (ref $envelope))
        (drop (br_on_cast $is_env anyref (ref $envelope) (local.get $peer_any)))
        (br $not_env)
      )
      (local.set $env)
      (return
        (i32.add
          (struct.get $envelope $topic (local.get $env))
          (struct.get $envelope $gen (local.get $env))
        )
      )
    )

    (i32.const 37)
  )

  ;; ==========================================================================
  ;; Cross-Boundary Dispatch & Mutation on an Opaque Externref Handle
  ;; ==========================================================================
  (func $process_extern_handle (param $ext externref) (param $salt i32) (result i32)
    (local $a anyref)
    (local $i31v (ref i31))
    (local $ent (ref $entity))
    (local $buf (ref $buf_obj))
    (local $env (ref $envelope))
    (local $arr (ref $i32_arr))
    (local $len i32)
    (local $i i32)
    (local $v i32)
    (local $acc i32)
    (local $old_head anyref)
    (local $old_tail externref)
    (local $swapped_head anyref)
    (local $swapped_tail externref)

    ;; Null externref -> must convert to null anyref
    (local.set $a (any.convert_extern (local.get $ext)))
    (if (ref.is_null (local.get $a))
      (then
        (global.set $null_trips (i32.add (global.get $null_trips) (i32.const 1)))
        (return (i32.xor (local.get $salt) (i32.const 0x13572468)))
      )
    )

    ;; Case 1: unboxed i31ref bridged through externref
    (block $after_i31
      (block $is_i31 (result (ref i31))
        (drop (br_on_cast $is_i31 anyref (ref i31) (local.get $a)))
        (br $after_i31)
      )
      (local.set $i31v)
      (return
        (i32.xor
          (i32.add (i31.get_s (local.get $i31v)) (local.get $salt))
          (i32.rotl (i31.get_u (local.get $i31v)) (i32.const 7))
        )
      )
    )

    ;; Case 2: $entity -> mutate generation/payload and follow externref $peer
    (block $after_ent
      (block $is_ent (result (ref $entity))
        (drop (br_on_cast $is_ent anyref (ref $entity) (local.get $a)))
        (br $after_ent)
      )
      (local.set $ent)
      (struct.set $entity $gen (local.get $ent)
        (i32.add (struct.get $entity $gen (local.get $ent)) (i32.const 1)))
      (local.set $v (call $inspect_peer (struct.get $entity $peer (local.get $ent))))
      (struct.set $entity $payload (local.get $ent)
        (i32.xor
          (i32.add (struct.get $entity $payload (local.get $ent)) (local.get $v))
          (i32.mul (struct.get $entity $weight (local.get $ent)) (local.get $salt))
        )
      )
      (struct.set $entity $flags (local.get $ent)
        (i32.or (struct.get $entity $flags (local.get $ent)) (i32.const 1)))
      (return
        (i32.xor
          (struct.get $entity $payload (local.get $ent))
          (i32.shl (struct.get $entity $gen (local.get $ent)) (i32.const 4))
        )
      )
    )

    ;; Case 3: $buf_obj -> mutate GC i32 array and update checksum
    (block $after_buf
      (block $is_buf (result (ref $buf_obj))
        (drop (br_on_cast $is_buf anyref (ref $buf_obj) (local.get $a)))
        (br $after_buf)
      )
      (local.set $buf)
      (local.set $arr (struct.get $buf_obj $data (local.get $buf)))
      (local.set $len (array.len (local.get $arr)))
      (local.set $acc (struct.get $buf_obj $checksum (local.get $buf)))
      (local.set $i (i32.const 0))
      (block $arr_done
        (loop $arr_lp
          (br_if $arr_done (i32.ge_u (local.get $i) (local.get $len)))
          (local.set $v
            (i32.add
              (array.get $i32_arr (local.get $arr) (local.get $i))
              (i32.xor (local.get $salt) (local.get $i))
            )
          )
          (array.set $i32_arr (local.get $arr) (local.get $i) (local.get $v))
          (local.set $acc (call $fnv_mix (local.get $acc) (local.get $v)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $arr_lp)
        )
      )
      (struct.set $buf_obj $checksum (local.get $buf) (local.get $acc))
      (struct.set $buf_obj $gen (local.get $buf)
        (i32.add (struct.get $buf_obj $gen (local.get $buf)) (i32.const 1)))
      (return (local.get $acc))
    )

    ;; Case 4: $envelope -> swap $head (anyref) <-> $tail (externref) across the boundary!
    (block $after_env
      (block $is_env (result (ref $envelope))
        (drop (br_on_cast $is_env anyref (ref $envelope) (local.get $a)))
        (br $after_env)
      )
      (local.set $env)
      (local.set $old_head (struct.get $envelope $head (local.get $env)))
      (local.set $old_tail (struct.get $envelope $tail (local.get $env)))

      ;; Cross-convert: old_tail (externref) -> swapped_head (anyref)
      ;;                old_head (anyref)    -> swapped_tail (externref)
      (local.set $swapped_head (any.convert_extern (local.get $old_tail)))
      (local.set $swapped_tail (extern.convert_any (local.get $old_head)))

      (struct.set $envelope $head (local.get $env) (local.get $swapped_head))
      (struct.set $envelope $tail (local.get $env) (local.get $swapped_tail))
      (struct.set $envelope $gen (local.get $env)
        (i32.add (struct.get $envelope $gen (local.get $env)) (i32.const 1)))

      ;; Verify round-trip identity of old_head after any -> extern -> any
      (local.set $acc (struct.get $envelope $topic (local.get $env)))
      (if (ref.eq
            (ref.cast eqref (local.get $old_head))
            (ref.cast eqref (any.convert_extern (local.get $swapped_tail)))
          )
        (then
          (global.set $id_matches (i32.add (global.get $id_matches) (i32.const 1)))
          (local.set $acc (i32.xor (local.get $acc) (i32.const 0x2468ace1)))
        )
      )
      (local.set $acc
        (call $fnv_mix (local.get $acc) (call $inspect_peer (local.get $swapped_tail))))
      (local.set $acc
        (call $fnv_mix (local.get $acc)
          (call $inspect_peer (extern.convert_any (local.get $swapped_head)))))
      (return (local.get $acc))
    )

    ;; Fallback: base $obj
    (if (ref.test (ref $obj) (local.get $a))
      (then
        (return (struct.get $obj $id (ref.cast (ref $obj) (local.get $a))))
      )
    )
    (i32.const 0)
  )

  ;; ==========================================================================
  ;; Handle Table Compaction & GC Array Bridging
  ;; Filters tombstones & nulls from $handle_tbl -> $staging_tbl -> $handle_tbl,
  ;; mirrors into GC (array (mut externref)) and back to (array (mut anyref)).
  ;; ==========================================================================
  (func $compact_and_mirror (param $count i32) (param $drop_mask i32) (result i32)
    (local $i i32)
    (local $out i32)
    (local $ext externref)
    (local $a anyref)
    (local $ext_slab (ref $ext_arr))
    (local $any_slab (ref $any_arr))
    (local $h i32)

    ;; Clear staging table
    (table.fill $staging_tbl (i32.const 0) (ref.null extern) (local.get $count))

    ;; Compact non-null handles that pass the retention mask
    (local.set $i (i32.const 0))
    (local.set $out (i32.const 0))
    (block $scan_done
      (loop $scan_lp
        (br_if $scan_done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $ext (table.get $handle_tbl (local.get $i)))
        (if (i32.eqz (ref.is_null (local.get $ext)))
          (then
            ;; Drop every 8th slot matching drop_mask to simulate handle release
            (if (i32.ne (i32.and (local.get $i) (i32.const 7)) (local.get $drop_mask))
              (then
                (table.set $staging_tbl (local.get $out) (local.get $ext))
                (local.set $out (i32.add (local.get $out) (i32.const 1)))
              )
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $scan_lp)
      )
    )

    ;; Clear primary handle table and bulk-copy compacted handles back
    (table.fill $handle_tbl (i32.const 0) (ref.null extern) (local.get $count))
    (table.copy $handle_tbl $staging_tbl (i32.const 0) (i32.const 0) (local.get $out))

    ;; Bridge compacted handles into a GC externref array and convert into an anyref array
    (local.set $ext_slab (array.new $ext_arr (ref.null extern) (local.get $out)))
    (local.set $any_slab (array.new $any_arr (ref.null any) (local.get $out)))
    (local.set $h (i32.const -2128831035))
    (local.set $i (i32.const 0))
    (block $mirror_done
      (loop $mirror_lp
        (br_if $mirror_done (i32.ge_u (local.get $i) (local.get $out)))
        (local.set $ext (table.get $handle_tbl (local.get $i)))
        (array.set $ext_arr (local.get $ext_slab) (local.get $i) (local.get $ext))

        ;; Convert GC externref array element -> anyref -> store in GC anyref array
        (local.set $a (any.convert_extern (array.get $ext_arr (local.get $ext_slab) (local.get $i))))
        (array.set $any_arr (local.get $any_slab) (local.get $i) (local.get $a))

        ;; Convert back to externref and verify ref.eq after array roundtrip
        (if (ref.eq
              (ref.cast eqref (local.get $a))
              (ref.cast eqref (any.convert_extern (extern.convert_any (array.get $any_arr (local.get $any_slab) (local.get $i))))))
          (then
            (global.set $id_matches (i32.add (global.get $id_matches) (i32.const 1)))
          )
        )

        (local.set $h
          (call $fnv_mix
            (local.get $h)
            (call $process_extern_handle (array.get $ext_arr (local.get $ext_slab) (local.get $i)) (local.get $i))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $mirror_lp)
      )
    )

    ;; Fold live count into hash
    (call $fnv_mix (local.get $h) (local.get $out))
  )

  ;; ==========================================================================
  ;; Populate 128 Mixed Handles (GC Structs, Arrays, i31ref, Nulls)
  ;; ==========================================================================
  (func $populate_round (param $round i32) (result i32)
    (local $i i32)
    (local $kind i32)
    (local $r i32)
    (local $id i32)
    (local $arr (ref $i32_arr))
    (local $j i32)
    (local $prev_ext externref)
    (local $obj anyref)
    (local $acc i32)

    (table.fill $handle_tbl (i32.const 0) (ref.null extern) (i32.const 256))
    (table.fill $staging_tbl (i32.const 0) (ref.null extern) (i32.const 256))

    (local.set $acc (i32.const -2128831035))
    (local.set $prev_ext (ref.null extern))
    (local.set $i (i32.const 0))

    (block $pop_done
      (loop $pop_lp
        (br_if $pop_done (i32.ge_u (local.get $i) (i32.const 128)))
        (local.set $r (call $next_rand))
        (local.set $kind (i32.rem_u (i32.add (local.get $i) (local.get $round)) (i32.const 6)))

        (block $set_done
          ;; kind 0 or 1: $entity linked to previous externref handle
          (if (i32.le_u (local.get $kind) (i32.const 1))
            (then
              (local.set $id (call $alloc_id))
              (local.set $obj
                (struct.new $entity
                  (local.get $id)
                  (local.get $round)
                  (i32.and (local.get $r) (i32.const 255))
                  (local.get $r)
                  (i32.add (i32.and (local.get $r) (i32.const 15)) (i32.const 1))
                  (local.get $prev_ext)
                )
              )
              (br $set_done)
            )
          )

          ;; kind 2: $buf_obj with 8-element GC i32 array
          (if (i32.eq (local.get $kind) (i32.const 2))
            (then
              (local.set $id (call $alloc_id))
              (local.set $arr (array.new $i32_arr (i32.const 0) (i32.const 8)))
              (local.set $j (i32.const 0))
              (block $init_done
                (loop $init_lp
                  (br_if $init_done (i32.ge_u (local.get $j) (i32.const 8)))
                  (array.set $i32_arr (local.get $arr) (local.get $j)
                    (i32.xor (local.get $r) (i32.mul (local.get $j) (i32.const 2654435761))))
                  (local.set $j (i32.add (local.get $j) (i32.const 1)))
                  (br $init_lp)
                )
              )
              (local.set $obj
                (struct.new $buf_obj
                  (local.get $id)
                  (local.get $round)
                  (i32.const 2)
                  (local.get $arr)
                  (local.get $r)
                )
              )
              (br $set_done)
            )
          )

          ;; kind 3: $envelope carrying both an internal anyref (i31) and previous externref
          (if (i32.eq (local.get $kind) (i32.const 3))
            (then
              (local.set $id (call $alloc_id))
              (local.set $obj
                (struct.new $envelope
                  (local.get $id)
                  (local.get $round)
                  (i32.const 4)
                  (i32.and (local.get $r) (i32.const 1023))
                  (ref.i31 (i32.sub (i32.and (local.get $r) (i32.const 0x1ffff)) (i32.const 0x10000)))
                  (local.get $prev_ext)
                )
              )
              (br $set_done)
            )
          )

          ;; kind 4: unboxed i31ref (signed negative & positive values)
          (if (i32.eq (local.get $kind) (i32.const 4))
            (then
              (local.set $obj (ref.i31 (local.get $r)))
              (br $set_done)
            )
          )

          ;; kind 5: intentional null sentinel to test null anyref <-> null externref
          (local.set $obj (ref.null any))
        )

        ;; Export to primary handle table via extern.convert_any
        (call $register_handle (local.get $i) (local.get $obj))
        ;; Verify double round-trip identity via staging table
        (local.set $acc
          (call $fnv_mix (local.get $acc) (call $verify_double_roundtrip (local.get $i) (local.get $obj))))
        ;; Keep exported externref as peer link for next object
        (local.set $prev_ext (call $export_any (local.get $obj)))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $pop_lp)
      )
    )

    ;; Close peer link of slot 0 to last handle so the graph forms a cyclic bridge
    (if (ref.test (ref $entity) (call $lookup_handle (i32.const 0)))
      (then
        (struct.set $entity $peer
          (ref.cast (ref $entity) (call $lookup_handle (i32.const 0)))
          (local.get $prev_ext)
        )
      )
    )

    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entrypoint (Pure & Idempotent)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $round i32)
    (local $pass i32)
    (local $slot i32)
    (local $h i32)
    (local $ext externref)

    ;; Reset all mutable state for strict double-invocation idempotency
    (global.set $rng (i32.const 0x6d2b79f5))
    (global.set $next_id (i32.const 1))
    (global.set $id_matches (i32.const 0))
    (global.set $null_trips (i32.const 0))

    (local.set $h (i32.const -2128831035))
    (local.set $round (i32.const 0))

    (block $rounds_done
      (loop $round_lp
        (br_if $rounds_done (i32.ge_u (local.get $round) (i32.const 48)))

        ;; 1. Build 128 mixed GC objects/i31s/nulls & register in externref table
        (local.set $h (call $fnv_mix (local.get $h) (call $populate_round (local.get $round))))

        ;; 2. Run 3 cross-boundary dispatch & mutation sweeps across all 128 handles
        (local.set $pass (i32.const 0))
        (block $passes_done
          (loop $pass_lp
            (br_if $passes_done (i32.ge_u (local.get $pass) (i32.const 3)))
            (local.set $slot (i32.const 0))
            (block $slots_done
              (loop $slot_lp
                (br_if $slots_done (i32.ge_u (local.get $slot) (i32.const 128)))
                (local.set $ext (table.get $handle_tbl (local.get $slot)))
                (local.set $h
                  (call $fnv_mix
                    (local.get $h)
                    (call $process_extern_handle
                      (local.get $ext)
                      (i32.add (i32.mul (local.get $round) (i32.const 131)) (i32.add (local.get $slot) (local.get $pass)))
                    )
                  )
                )
                (local.set $slot (i32.add (local.get $slot) (i32.const 1)))
                (br $slot_lp)
              )
            )
            (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
            (br $pass_lp)
          )
        )

        ;; 3. Compact handle table via staging table + mirror through GC extern/any arrays
        (local.set $h
          (call $fnv_mix
            (local.get $h)
            (call $compact_and_mirror (i32.const 128) (i32.and (local.get $round) (i32.const 7)))
          )
        )

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $round_lp)
      )
    )

    ;; Fold verification telemetry counters into final checksum
    (local.set $h (call $fnv_mix (local.get $h) (global.get $id_matches)))
    (local.set $h (call $fnv_mix (local.get $h) (global.get $null_trips)))
    (local.set $h (call $fnv_mix (local.get $h) (global.get $next_id)))

    ;; Release all externref table slots so no objects are retained across calls
    (table.fill $handle_tbl (i32.const 0) (ref.null extern) (i32.const 256))
    (table.fill $staging_tbl (i32.const 0) (ref.null extern) (i32.const 256))

    (local.get $h)
  )
)
