(module
  ;; Wasm 3.0 Memory64 Cuckoo Trie Arena + Tail-Call Eviction + Exception Cycle Detection
  (memory $trie64 i64 64 4096)

  (tag $exn_cuckoo_cycle (param i64 i32))

  ;; Arena & table layout globals
  (global $table_base i64 (i64.const 4096))
  (global $num_buckets (mut i64) (i64.const 4096))
  (global $arena_base (mut i64) (i64.const 1052672))
  (global $arena_cursor (mut i64) (i64.const 1052672))
  (global $evictions (mut i64) (i64.const 0))
  (global $cycle_catches (mut i64) (i64.const 0))

  ;; Ensure memory64 has enough pages for [0, end_off)
  (func $ensure_cap (param $end_off i64)
    (local $need_pages i64)
    (local $cur_pages i64)
    (local.set $need_pages
      (i64.shr_u (i64.add (local.get $end_off) (i64.const 65535)) (i64.const 16)))
    (local.set $cur_pages (memory.size $trie64))
    (if (i64.gt_u (local.get $need_pages) (local.get $cur_pages))
      (then
        (drop (memory.grow $trie64 (i64.sub (local.get $need_pages) (local.get $cur_pages))))
      )
    )
  )

  ;; Reset Cuckoo Trie table for `buckets` (power of 2), clearing bucket memory via memory.fill
  (func (export "ct64_reset") (param $buckets i64)
    (local $table_bytes i64)
    (local $abase i64)
    (local.set $table_bytes (i64.mul (local.get $buckets) (i64.const 256)))
    (local.set $abase (i64.add (global.get $table_base) (local.get $table_bytes)))
    (call $ensure_cap (i64.add (local.get $abase) (i64.const 65536)))
    (memory.fill $trie64 (global.get $table_base) (i32.const 0) (local.get $table_bytes))
    (global.set $num_buckets (local.get $buckets))
    (global.set $arena_base (local.get $abase))
    (global.set $arena_cursor (local.get $abase))
    (global.set $evictions (i64.const 0))
    (global.set $cycle_catches (i64.const 0))
  )

  ;; Reset only the bucket table during rehash while preserving arena records
  (func (export "ct64_reset_table_only") (param $buckets i64) (result i64)
    (local $old_table_bytes i64)
    (local $new_table_bytes i64)
    (local $new_table_off i64)
    ;; Place rehashed bucket table at current arena_cursor (8-byte aligned)
    (local.set $new_table_off
      (i64.and (i64.add (global.get $arena_cursor) (i64.const 63)) (i64.const -64)))
    (local.set $new_table_bytes (i64.mul (local.get $buckets) (i64.const 256)))
    (call $ensure_cap (i64.add (local.get $new_table_off) (i64.add (local.get $new_table_bytes) (i64.const 65536))))
    (memory.fill $trie64 (local.get $new_table_off) (i32.const 0) (local.get $new_table_bytes))
    (global.set $arena_cursor (i64.add (local.get $new_table_off) (local.get $new_table_bytes)))
    (global.set $num_buckets (local.get $buckets))
    (local.get $new_table_off)
  )

  ;; Write 8-byte word into scratch key buffer at offset 64 + word_idx*8
  (func (export "ct64_scratch_put_u64") (param $word_idx i32) (param $val i64)
    (i64.store $trie64
      (i64.add (i64.const 64) (i64.shl (i64.extend_i32_u (local.get $word_idx)) (i64.const 3)))
      (local.get $val))
  )

  ;; Allocate a record in memory64 arena: header (32 bytes) + aligned key bytes, copying key from scratch
  (func (export "ct64_alloc_record")
    (param $kind i32) (param $key_len i32) (param $f1 i64) (param $f2 i64) (param $f3 i64)
    (result i64)
    (local $off i64)
    (local $aligned_klen i64)
    (local $total i64)
    (local.set $off (global.get $arena_cursor))
    (local.set $aligned_klen
      (i64.and (i64.add (i64.extend_i32_u (local.get $key_len)) (i64.const 7)) (i64.const -8)))
    (local.set $total (i64.add (i64.const 32) (local.get $aligned_klen)))
    (call $ensure_cap (i64.add (local.get $off) (local.get $total)))
    (i32.store $trie64 (local.get $off) (local.get $kind))
    (i32.store $trie64 (i64.add (local.get $off) (i64.const 4)) (local.get $key_len))
    (i64.store $trie64 (i64.add (local.get $off) (i64.const 8)) (local.get $f1))
    (i64.store $trie64 (i64.add (local.get $off) (i64.const 16)) (local.get $f2))
    (i64.store $trie64 (i64.add (local.get $off) (i64.const 24)) (local.get $f3))
    (if (i32.gt_u (local.get $key_len) (i32.const 0))
      (then
        (memory.copy $trie64 $trie64
          (i64.add (local.get $off) (i64.const 32))
          (i64.const 64)
          (i64.extend_i32_u (local.get $key_len)))
      )
    )
    (global.set $arena_cursor (i64.add (local.get $off) (local.get $total)))
    (local.get $off)
  )

  ;; Compare scratch key (of len $key_len) with record key at $rec_off. Returns 1 if equal, 0 otherwise.
  (func (export "ct64_record_key_eq_scratch") (param $rec_off i64) (param $key_len i32) (result i32)
    (local $rlen i32)
    (local $i i32)
    (local $rkey i64)
    (local.set $rlen (i32.load $trie64 (i64.add (local.get $rec_off) (i64.const 4))))
    (if (i32.ne (local.get $rlen) (local.get $key_len))
      (then (return (i32.const 0)))
    )
    (local.set $rkey (i64.add (local.get $rec_off) (i64.const 32)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (i32.add (local.get $i) (i32.const 8)) (local.get $key_len)))
        (if (i64.ne
              (i64.load $trie64 (i64.add (local.get $rkey) (i64.extend_i32_u (local.get $i))))
              (i64.load $trie64 (i64.add (i64.const 64) (i64.extend_i32_u (local.get $i)))))
          (then (return (i32.const 0)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 8)))
        (br $lp)
      )
    )
    (block $done_b
      (loop $lp_b
        (br_if $done_b (i32.ge_u (local.get $i) (local.get $key_len)))
        (if (i32.ne
              (i32.load8_u $trie64 (i64.add (local.get $rkey) (i64.extend_i32_u (local.get $i))))
              (i32.load8_u $trie64 (i64.add (i64.const 64) (i64.extend_i32_u (local.get $i)))))
          (then (return (i32.const 0)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_b)
      )
    )
    (i32.const 1)
  )

  ;; Lexicographic compare between scratch key ($key_len) and record at $rec_off:
  ;; returns -1 if scratch < record, 0 if equal, 1 if scratch > record.
  (func (export "ct64_cmp_scratch_record") (param $rec_off i64) (param $key_len i32) (result i32)
    (local $rlen i32)
    (local $min_len i32)
    (local $i i32)
    (local $a i32)
    (local $b i32)
    (local $rkey i64)
    (local.set $rlen (i32.load $trie64 (i64.add (local.get $rec_off) (i64.const 4))))
    (local.set $min_len (select (local.get $key_len) (local.get $rlen) (i32.lt_u (local.get $key_len) (local.get $rlen))))
    (local.set $rkey (i64.add (local.get $rec_off) (i64.const 32)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $min_len)))
        (local.set $a (i32.load8_u $trie64 (i64.add (i64.const 64) (i64.extend_i32_u (local.get $i)))))
        (local.set $b (i32.load8_u $trie64 (i64.add (local.get $rkey) (i64.extend_i32_u (local.get $i)))))
        (if (i32.lt_u (local.get $a) (local.get $b)) (then (return (i32.const -1))))
        (if (i32.gt_u (local.get $a) (local.get $b)) (then (return (i32.const 1))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (if (i32.lt_u (local.get $key_len) (local.get $rlen)) (then (return (i32.const -1))))
    (if (i32.gt_u (local.get $key_len) (local.get $rlen)) (then (return (i32.const 1))))
    (i32.const 0)
  )

  ;; Read/write record fields
  (func (export "ct64_rec_get_kind") (param $off i64) (result i32)
    (i32.load $trie64 (local.get $off)))
  (func (export "ct64_rec_set_kind") (param $off i64) (param $v i32)
    (i32.store $trie64 (local.get $off) (local.get $v)))
  (func (export "ct64_rec_get_key_len") (param $off i64) (result i32)
    (i32.load $trie64 (i64.add (local.get $off) (i64.const 4))))
  (func (export "ct64_rec_get_f1") (param $off i64) (result i64)
    (i64.load $trie64 (i64.add (local.get $off) (i64.const 8))))
  (func (export "ct64_rec_set_f1") (param $off i64) (param $v i64)
    (i64.store $trie64 (i64.add (local.get $off) (i64.const 8)) (local.get $v)))
  (func (export "ct64_rec_get_f2") (param $off i64) (result i64)
    (i64.load $trie64 (i64.add (local.get $off) (i64.const 16))))
  (func (export "ct64_rec_set_f2") (param $off i64) (param $v i64)
    (i64.store $trie64 (i64.add (local.get $off) (i64.const 16)) (local.get $v)))
  (func (export "ct64_rec_get_f3") (param $off i64) (result i64)
    (i64.load $trie64 (i64.add (local.get $off) (i64.const 24))))
  (func (export "ct64_rec_set_f3") (param $off i64) (param $v i64)
    (i64.store $trie64 (i64.add (local.get $off) (i64.const 24)) (local.get $v)))
  (func (export "ct64_rec_get_key_byte") (param $off i64) (param $idx i32) (result i32)
    (i32.load8_u $trie64 (i64.add (local.get $off) (i64.add (i64.const 32) (i64.extend_i32_u (local.get $idx))))))

  ;; Compute slot byte offset in table_base for (bucket, slot)
  (func $slot_addr (param $table_off i64) (param $bucket i64) (param $slot i32) (result i64)
    (i64.add
      (local.get $table_off)
      (i64.add
        (i64.mul (local.get $bucket) (i64.const 256))
        (i64.shl (i64.extend_i32_u (local.get $slot)) (i64.const 6))))
  )

  ;; Probe 4-slot bucket in table_off for matching (tag, h1, key_len) vs scratch key.
  ;; Returns slot offset (i64) if found, 0 if not found.
  (func (export "ct64_probe_bucket")
    (param $table_off i64) (param $bucket i64) (param $tag i64) (param $h1 i64) (param $key_len i32)
    (result i64)
    (local $s i32)
    (local $addr i64)
    (local $rec i64)
    (local.set $s (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $s) (i32.const 4)))
        (local.set $addr (call $slot_addr (local.get $table_off) (local.get $bucket) (local.get $s)))
        (if (i64.eq (i64.load $trie64 (local.get $addr)) (local.get $tag))
          (then
            (if (i64.eq (i64.load $trie64 (i64.add (local.get $addr) (i64.const 8))) (local.get $h1))
              (then
                (local.set $rec (i64.load $trie64 (i64.add (local.get $addr) (i64.const 24))))
                (if (i64.ne (local.get $rec) (i64.const 0))
                  (then
                    (if (call $ct64_record_key_eq_scratch_internal (local.get $rec) (local.get $key_len))
                      (then (return (local.get $addr)))
                    )
                  )
                )
              )
            )
          )
        )
        (local.set $s (i32.add (local.get $s) (i32.const 1)))
        (br $lp)
      )
    )
    (i64.const 0)
  )

  (func $ct64_record_key_eq_scratch_internal (param $rec_off i64) (param $key_len i32) (result i32)
    (local $rlen i32)
    (local $i i32)
    (local $rkey i64)
    (local.set $rlen (i32.load $trie64 (i64.add (local.get $rec_off) (i64.const 4))))
    (if (i32.ne (local.get $rlen) (local.get $key_len))
      (then (return (i32.const 0)))
    )
    (local.set $rkey (i64.add (local.get $rec_off) (i64.const 32)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $key_len)))
        (if (i32.ne
              (i32.load8_u $trie64 (i64.add (local.get $rkey) (i64.extend_i32_u (local.get $i))))
              (i32.load8_u $trie64 (i64.add (i64.const 64) (i64.extend_i32_u (local.get $i)))))
          (then (return (i32.const 0)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.const 1)
  )

  ;; Tail-recursive Cuckoo eviction loop throwing $exn_cuckoo_cycle when depth >= max_kicks
  (func $cuckoo_evict_tail
    (param $table_off i64) (param $mask i64)
    (param $cur_bucket i64) (param $tag i64) (param $h1 i64) (param $h2 i64)
    (param $rec i64) (param $b0 i64) (param $b1 i64) (param $b2 i64) (param $b3 i64)
    (param $kicks i32) (param $max_kicks i32)
    (result i32)
    (local $s i32)
    (local $addr i64)
    (local $v_slot i32)
    (local $v_addr i64)
    (local $v_tag i64)
    (local $v_h1 i64)
    (local $v_h2 i64)
    (local $v_rec i64)
    (local $v_b0 i64)
    (local $v_b1 i64)
    (local $v_b2 i64)
    (local $v_b3 i64)
    (local $next_bucket i64)

    ;; Check free slot in cur_bucket
    (local.set $s (i32.const 0))
    (block $found_none
      (loop $lp
        (br_if $found_none (i32.ge_u (local.get $s) (i32.const 4)))
        (local.set $addr (call $slot_addr (local.get $table_off) (local.get $cur_bucket) (local.get $s)))
        (if (i64.eq (i64.load $trie64 (local.get $addr)) (i64.const 0))
          (then
            (i64.store $trie64 (local.get $addr) (local.get $tag))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 8)) (local.get $h1))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 16)) (local.get $h2))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 24)) (local.get $rec))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 32)) (local.get $b0))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 40)) (local.get $b1))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 48)) (local.get $b2))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 56)) (local.get $b3))
            (return (i32.const 1))
          )
        )
        (local.set $s (i32.add (local.get $s) (i32.const 1)))
        (br $lp)
      )
    )

    ;; If max_kicks reached, throw Wasm 3.0 exception
    (if (i32.ge_u (local.get $kicks) (local.get $max_kicks))
      (then
        (throw $exn_cuckoo_cycle (local.get $h1) (local.get $kicks))
      )
    )

    ;; Deterministic victim selection in cur_bucket
    (local.set $v_slot (i32.and (i32.add (local.get $kicks) (i32.wrap_i64 (local.get $h1))) (i32.const 3)))
    (local.set $v_addr (call $slot_addr (local.get $table_off) (local.get $cur_bucket) (local.get $v_slot)))

    (local.set $v_tag (i64.load $trie64 (local.get $v_addr)))
    (local.set $v_h1  (i64.load $trie64 (i64.add (local.get $v_addr) (i64.const 8))))
    (local.set $v_h2  (i64.load $trie64 (i64.add (local.get $v_addr) (i64.const 16))))
    (local.set $v_rec (i64.load $trie64 (i64.add (local.get $v_addr) (i64.const 24))))
    (local.set $v_b0  (i64.load $trie64 (i64.add (local.get $v_addr) (i64.const 32))))
    (local.set $v_b1  (i64.load $trie64 (i64.add (local.get $v_addr) (i64.const 40))))
    (local.set $v_b2  (i64.load $trie64 (i64.add (local.get $v_addr) (i64.const 48))))
    (local.set $v_b3  (i64.load $trie64 (i64.add (local.get $v_addr) (i64.const 56))))

    ;; Place incoming entry into victim slot
    (i64.store $trie64 (local.get $v_addr) (local.get $tag))
    (i64.store $trie64 (i64.add (local.get $v_addr) (i64.const 8)) (local.get $h1))
    (i64.store $trie64 (i64.add (local.get $v_addr) (i64.const 16)) (local.get $h2))
    (i64.store $trie64 (i64.add (local.get $v_addr) (i64.const 24)) (local.get $rec))
    (i64.store $trie64 (i64.add (local.get $v_addr) (i64.const 32)) (local.get $b0))
    (i64.store $trie64 (i64.add (local.get $v_addr) (i64.const 40)) (local.get $b1))
    (i64.store $trie64 (i64.add (local.get $v_addr) (i64.const 48)) (local.get $b2))
    (i64.store $trie64 (i64.add (local.get $v_addr) (i64.const 56)) (local.get $b3))

    (global.set $evictions (i64.add (global.get $evictions) (i64.const 1)))

    ;; Compute victim's alternate bucket
    (local.set $next_bucket
      (select
        (i64.and (local.get $v_h2) (local.get $mask))
        (i64.and (local.get $v_h1) (local.get $mask))
        (i64.eq (local.get $cur_bucket) (i64.and (local.get $v_h1) (local.get $mask)))))

    (return_call $cuckoo_evict_tail
      (local.get $table_off) (local.get $mask)
      (local.get $next_bucket)
      (local.get $v_tag) (local.get $v_h1) (local.get $v_h2)
      (local.get $v_rec) (local.get $v_b0) (local.get $v_b1) (local.get $v_b2) (local.get $v_b3)
      (i32.add (local.get $kicks) (i32.const 1)) (local.get $max_kicks))
  )

  ;; Insert slot with try_table catching $exn_cuckoo_cycle -> returns -1 on cycle, 1 on success.
  (func (export "ct64_insert_slot")
    (param $table_off i64) (param $mask i64)
    (param $tag i64) (param $h1 i64) (param $h2 i64)
    (param $rec i64) (param $b0 i64) (param $b1 i64) (param $b2 i64) (param $b3 i64)
    (param $max_kicks i32)
    (result i32)
    (local $b1_idx i64)
    (local $b2_idx i64)
    (local $s i32)
    (local $addr i64)

    (local.set $b1_idx (i64.and (local.get $h1) (local.get $mask)))
    (local.set $b2_idx (i64.and (local.get $h2) (local.get $mask)))

    ;; Fast check bucket 1 then bucket 2 for empty slot
    (local.set $s (i32.const 0))
    (block $done1
      (loop $lp1
        (br_if $done1 (i32.ge_u (local.get $s) (i32.const 4)))
        (local.set $addr (call $slot_addr (local.get $table_off) (local.get $b1_idx) (local.get $s)))
        (if (i64.eq (i64.load $trie64 (local.get $addr)) (i64.const 0))
          (then
            (i64.store $trie64 (local.get $addr) (local.get $tag))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 8)) (local.get $h1))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 16)) (local.get $h2))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 24)) (local.get $rec))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 32)) (local.get $b0))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 40)) (local.get $b1))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 48)) (local.get $b2))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 56)) (local.get $b3))
            (return (i32.const 1))
          )
        )
        (local.set $s (i32.add (local.get $s) (i32.const 1)))
        (br $lp1)
      )
    )

    (local.set $s (i32.const 0))
    (block $done2
      (loop $lp2
        (br_if $done2 (i32.ge_u (local.get $s) (i32.const 4)))
        (local.set $addr (call $slot_addr (local.get $table_off) (local.get $b2_idx) (local.get $s)))
        (if (i64.eq (i64.load $trie64 (local.get $addr)) (i64.const 0))
          (then
            (i64.store $trie64 (local.get $addr) (local.get $tag))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 8)) (local.get $h1))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 16)) (local.get $h2))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 24)) (local.get $rec))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 32)) (local.get $b0))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 40)) (local.get $b1))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 48)) (local.get $b2))
            (i64.store $trie64 (i64.add (local.get $addr) (i64.const 56)) (local.get $b3))
            (return (i32.const 1))
          )
        )
        (local.set $s (i32.add (local.get $s) (i32.const 1)))
        (br $lp2)
      )
    )

    ;; Both buckets full -> Cuckoo eviction with Wasm 3.0 try_table
    (block $on_cycle (result i64 i32)
      (return
        (try_table (result i32) (catch $exn_cuckoo_cycle $on_cycle)
          (call $cuckoo_evict_tail
            (local.get $table_off) (local.get $mask)
            (local.get $b1_idx)
            (local.get $tag) (local.get $h1) (local.get $h2)
            (local.get $rec) (local.get $b0) (local.get $b1) (local.get $b2) (local.get $b3)
            (i32.const 0) (local.get $max_kicks))
        )
      )
    )
    (drop) ;; kick count
    (drop) ;; h1
    (global.set $cycle_catches (i64.add (global.get $cycle_catches) (i64.const 1)))
    (i32.const -1)
  )

  ;; Direct slot accessors
  (func (export "ct64_slot_get_u64") (param $slot_addr i64) (param $word i32) (result i64)
    (i64.load $trie64 (i64.add (local.get $slot_addr) (i64.shl (i64.extend_i32_u (local.get $word)) (i64.const 3))))
  )
  (func (export "ct64_slot_set_u64") (param $slot_addr i64) (param $word i32) (param $val i64)
    (i64.store $trie64 (i64.add (local.get $slot_addr) (i64.shl (i64.extend_i32_u (local.get $word)) (i64.const 3))) (local.get $val))
  )

  ;; Tail-recursive ordered leaf chain digest walk
  (func $walk_leaves_tail (param $cur i64) (param $rem i32) (param $acc i64) (result i64)
    (local $kind i32)
    (local $val i64)
    (local $next i64)
    (if (i32.le_s (local.get $rem) (i32.const 0)) (then (return (local.get $acc))))
    (if (i64.eq (local.get $cur) (i64.const 0)) (then (return (local.get $acc))))
    (local.set $kind (i32.load $trie64 (local.get $cur)))
    (local.set $val (i64.load $trie64 (i64.add (local.get $cur) (i64.const 8))))
    (local.set $next (i64.load $trie64 (i64.add (local.get $cur) (i64.const 24))))
    (if (i32.eq (local.get $kind) (i32.const 1))
      (then
        (local.set $acc
          (i64.mul
            (i64.xor (local.get $acc) (local.get $val))
            (i64.const 1099511628211)))
      )
    )
    (return_call $walk_leaves_tail (local.get $next) (i32.sub (local.get $rem) (i32.const 1)) (local.get $acc))
  )

  (func (export "ct64_walk_leaves_digest") (param $head i64) (param $limit i32) (result i64)
    (call $walk_leaves_tail (local.get $head) (local.get $limit) (i64.const -3750763034362895579))
  )

  (func (export "ct64_get_evictions") (result i64) (global.get $evictions))
  (func (export "ct64_get_cycle_catches") (result i64) (global.get $cycle_catches))
  (func (export "ct64_get_table_base") (result i64) (global.get $table_base))
  (func (export "ct64_get_arena_used") (result i64) (i64.sub (global.get $arena_cursor) (global.get $arena_base)))
)
