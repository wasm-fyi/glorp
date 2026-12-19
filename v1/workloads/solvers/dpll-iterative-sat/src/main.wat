(module
  ;; Iterative non-recursive DPLL SAT solver with 2-watched-literal unit propagation,
  ;; occurrence-list pure-literal elimination, decision stack, and model verification.
  ;; Pure Wasm 1.0 MVP (handwritten-mvp, zero imports, 100% idempotent).

  (memory (export "memory") 4)

  ;; Memory layout (all 4-byte aligned, fits within 4 pages = 262,144 bytes):
  ;; 0x00000 .. 0x00400 : VAL[0..255]        (i32: 0=unassigned, 1=true, -1=false)
  ;; 0x00400 .. 0x00800 : TRAIL[0..255]      (i32: assigned literals)
  ;; 0x00800 .. 0x00C00 : DEC_LIT[0..255]    (i32: decision stack literal)
  ;; 0x00C00 .. 0x01000 : DEC_MARK[0..255]   (i32: trail index before decision)
  ;; 0x01000 .. 0x01400 : DEC_TRIED[0..255]  (i32: 0=first branch, 1=flipped)
  ;; 0x01400 .. 0x01C00 : WATCH_HEAD[0..511] (i32: head watch node id, -1=null)
  ;; 0x01C00 .. 0x02400 : OCC_HEAD[0..511]   (i32: head occurrence node id, -1=null)
  ;; 0x02400 .. 0x02600 : TEMP_LITS[0..127]  (i32: staging buffer for add_clause)
  ;; 0x03000 .. 0x05000 : CLAUSE_OFF[0..2047]
  ;; 0x05000 .. 0x07000 : CLAUSE_LEN[0..2047]
  ;; 0x07000 .. 0x0B000 : WATCH_NEXT[0..4095] (node id = (clause << 1) | slot)
  ;; 0x0B000 .. 0x1B000 : CLAUSE_LITS[0..16383]
  ;; 0x1B000 .. 0x2B000 : OCC_CLAUSE[0..16383]
  ;; 0x2B000 .. 0x3B000 : OCC_NEXT[0..16383]

  (global $num_vars     (mut i32) (i32.const 0))
  (global $num_clauses  (mut i32) (i32.const 0))
  (global $lits_used    (mut i32) (i32.const 0))
  (global $occ_used     (mut i32) (i32.const 0))
  (global $trail_top    (mut i32) (i32.const 0))
  (global $qhead        (mut i32) (i32.const 0))
  (global $dec_top      (mut i32) (i32.const 0))
  (global $init_unsat   (mut i32) (i32.const 0))

  ;; Solver telemetry counters (reset per instance)
  (global $stat_decisions   (mut i32) (i32.const 0))
  (global $stat_props       (mut i32) (i32.const 0))
  (global $stat_pure        (mut i32) (i32.const 0))
  (global $stat_backtracks  (mut i32) (i32.const 0))

  ;; Deterministic PRNG state (xorshift32)
  (global $rng_state    (mut i32) (i32.const 0))

  ;; ---- Array accessors ----
  (func $get_val (param $v i32) (result i32)
    (i32.load (i32.shl (local.get $v) (i32.const 2)))
  )
  (func $set_val (param $v i32) (param $val i32)
    (i32.store (i32.shl (local.get $v) (i32.const 2)) (local.get $val))
  )

  (func $get_trail (param $i i32) (result i32)
    (i32.load (i32.add (i32.const 0x00400) (i32.shl (local.get $i) (i32.const 2))))
  )
  (func $set_trail (param $i i32) (param $lit i32)
    (i32.store (i32.add (i32.const 0x00400) (i32.shl (local.get $i) (i32.const 2))) (local.get $lit))
  )

  (func $get_dec_lit (param $i i32) (result i32)
    (i32.load (i32.add (i32.const 0x00800) (i32.shl (local.get $i) (i32.const 2))))
  )
  (func $set_dec_lit (param $i i32) (param $lit i32)
    (i32.store (i32.add (i32.const 0x00800) (i32.shl (local.get $i) (i32.const 2))) (local.get $lit))
  )

  (func $get_dec_mark (param $i i32) (result i32)
    (i32.load (i32.add (i32.const 0x00C00) (i32.shl (local.get $i) (i32.const 2))))
  )
  (func $set_dec_mark (param $i i32) (param $m i32)
    (i32.store (i32.add (i32.const 0x00C00) (i32.shl (local.get $i) (i32.const 2))) (local.get $m))
  )

  (func $get_dec_tried (param $i i32) (result i32)
    (i32.load (i32.add (i32.const 0x01000) (i32.shl (local.get $i) (i32.const 2))))
  )
  (func $set_dec_tried (param $i i32) (param $t i32)
    (i32.store (i32.add (i32.const 0x01000) (i32.shl (local.get $i) (i32.const 2))) (local.get $t))
  )

  (func $get_watch_head (param $lit i32) (result i32)
    (i32.load (i32.add (i32.const 0x01400) (i32.shl (local.get $lit) (i32.const 2))))
  )
  (func $set_watch_head (param $lit i32) (param $nid i32)
    (i32.store (i32.add (i32.const 0x01400) (i32.shl (local.get $lit) (i32.const 2))) (local.get $nid))
  )

  (func $get_occ_head (param $lit i32) (result i32)
    (i32.load (i32.add (i32.const 0x01C00) (i32.shl (local.get $lit) (i32.const 2))))
  )
  (func $set_occ_head (param $lit i32) (param $oid i32)
    (i32.store (i32.add (i32.const 0x01C00) (i32.shl (local.get $lit) (i32.const 2))) (local.get $oid))
  )

  (func $get_temp (param $i i32) (result i32)
    (i32.load (i32.add (i32.const 0x02400) (i32.shl (local.get $i) (i32.const 2))))
  )
  (func $set_temp (param $i i32) (param $lit i32)
    (i32.store (i32.add (i32.const 0x02400) (i32.shl (local.get $i) (i32.const 2))) (local.get $lit))
  )

  (func $get_clause_off (param $c i32) (result i32)
    (i32.load (i32.add (i32.const 0x03000) (i32.shl (local.get $c) (i32.const 2))))
  )
  (func $set_clause_off (param $c i32) (param $off i32)
    (i32.store (i32.add (i32.const 0x03000) (i32.shl (local.get $c) (i32.const 2))) (local.get $off))
  )

  (func $get_clause_len (param $c i32) (result i32)
    (i32.load (i32.add (i32.const 0x05000) (i32.shl (local.get $c) (i32.const 2))))
  )
  (func $set_clause_len (param $c i32) (param $len i32)
    (i32.store (i32.add (i32.const 0x05000) (i32.shl (local.get $c) (i32.const 2))) (local.get $len))
  )

  (func $get_watch_next (param $nid i32) (result i32)
    (i32.load (i32.add (i32.const 0x07000) (i32.shl (local.get $nid) (i32.const 2))))
  )
  (func $set_watch_next (param $nid i32) (param $nxt i32)
    (i32.store (i32.add (i32.const 0x07000) (i32.shl (local.get $nid) (i32.const 2))) (local.get $nxt))
  )

  (func $get_clit (param $idx i32) (result i32)
    (i32.load (i32.add (i32.const 0x0B000) (i32.shl (local.get $idx) (i32.const 2))))
  )
  (func $set_clit (param $idx i32) (param $lit i32)
    (i32.store (i32.add (i32.const 0x0B000) (i32.shl (local.get $idx) (i32.const 2))) (local.get $lit))
  )

  (func $get_occ_clause (param $oid i32) (result i32)
    (i32.load (i32.add (i32.const 0x1B000) (i32.shl (local.get $oid) (i32.const 2))))
  )
  (func $set_occ_clause (param $oid i32) (param $c i32)
    (i32.store (i32.add (i32.const 0x1B000) (i32.shl (local.get $oid) (i32.const 2))) (local.get $c))
  )

  (func $get_occ_next (param $oid i32) (result i32)
    (i32.load (i32.add (i32.const 0x2B000) (i32.shl (local.get $oid) (i32.const 2))))
  )
  (func $set_occ_next (param $oid i32) (param $nxt i32)
    (i32.store (i32.add (i32.const 0x2B000) (i32.shl (local.get $oid) (i32.const 2))) (local.get $nxt))
  )

  ;; Evaluate literal: 1 = true, -1 = false, 0 = unassigned
  ;; Literal encoding: var = lit >> 1 (1..num_vars), neg = lit & 1
  (func $eval_lit (param $lit i32) (result i32)
    (local $v i32)
    (local.set $v (call $get_val (i32.shr_u (local.get $lit) (i32.const 1))))
    (if (result i32) (i32.and (local.get $lit) (i32.const 1))
      (then (i32.sub (i32.const 0) (local.get $v)))
      (else (local.get $v))
    )
  )

  ;; Enqueue literal assignment onto trail. Returns 1 on ok, 0 on contradiction.
  (func $enqueue (param $lit i32) (result i32)
    (local $ev i32)
    (local $var i32)
    (local $val i32)
    (local.set $ev (call $eval_lit (local.get $lit)))
    (if (i32.eq (local.get $ev) (i32.const 1))
      (then (return (i32.const 1)))
    )
    (if (i32.eq (local.get $ev) (i32.const -1))
      (then (return (i32.const 0)))
    )
    (local.set $var (i32.shr_u (local.get $lit) (i32.const 1)))
    (local.set $val
      (select (i32.const -1) (i32.const 1) (i32.and (local.get $lit) (i32.const 1)))
    )
    (call $set_val (local.get $var) (local.get $val))
    (call $set_trail (global.get $trail_top) (local.get $lit))
    (global.set $trail_top (i32.add (global.get $trail_top) (i32.const 1)))
    (i32.const 1)
  )

  ;; Initialize / reset solver for n variables (1..n)
  (func $solver_reset (param $n i32)
    (local $i i32)
    (local $max_lit i32)
    (global.set $num_vars (local.get $n))
    (global.set $num_clauses (i32.const 0))
    (global.set $lits_used (i32.const 0))
    (global.set $occ_used (i32.const 0))
    (global.set $trail_top (i32.const 0))
    (global.set $qhead (i32.const 0))
    (global.set $dec_top (i32.const 0))
    (global.set $init_unsat (i32.const 0))
    (global.set $stat_decisions (i32.const 0))
    (global.set $stat_props (i32.const 0))
    (global.set $stat_pure (i32.const 0))
    (global.set $stat_backtracks (i32.const 0))

    ;; Clear VAL[0..n]
    (local.set $i (i32.const 0))
    (block $b1
      (loop $l1
        (br_if $b1 (i32.gt_u (local.get $i) (local.get $n)))
        (call $set_val (local.get $i) (i32.const 0))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l1)
      )
    )

    ;; Clear WATCH_HEAD and OCC_HEAD for 0..(2*n+1)
    (local.set $max_lit (i32.add (i32.shl (local.get $n) (i32.const 1)) (i32.const 1)))
    (local.set $i (i32.const 0))
    (block $b2
      (loop $l2
        (br_if $b2 (i32.gt_u (local.get $i) (local.get $max_lit)))
        (call $set_watch_head (local.get $i) (i32.const -1))
        (call $set_occ_head (local.get $i) (i32.const -1))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l2)
      )
    )
  )

  ;; Add clause currently staged in TEMP_LITS[0..len-1].
  ;; Deduplicates literals, skips tautologies, registers occurrence and 2-watch lists.
  (func $add_clause (param $raw_len i32)
    (local $i i32)
    (local $j i32)
    (local $len i32)
    (local $lit i32)
    (local $other i32)
    (local $dup i32)
    (local $c i32)
    (local $off i32)
    (local $oid i32)
    (local $nid0 i32)
    (local $nid1 i32)
    (local $l0 i32)
    (local $l1 i32)

    ;; Deduplicate and check tautology in-place in TEMP_LITS
    (local.set $len (i32.const 0))
    (local.set $i (i32.const 0))
    (block $dedup_done
      (loop $dedup_loop
        (br_if $dedup_done (i32.ge_u (local.get $i) (local.get $raw_len)))
        (local.set $lit (call $get_temp (local.get $i)))
        (local.set $dup (i32.const 0))
        (local.set $j (i32.const 0))
        (block $chk_done
          (loop $chk_loop
            (br_if $chk_done (i32.ge_u (local.get $j) (local.get $len)))
            (local.set $other (call $get_temp (local.get $j)))
            ;; Tautology: x and ~x both in clause -> drop clause
            (if (i32.eq (local.get $other) (i32.xor (local.get $lit) (i32.const 1)))
              (then (return))
            )
            (if (i32.eq (local.get $other) (local.get $lit))
              (then
                (local.set $dup (i32.const 1))
                (br $chk_done)
              )
            )
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $chk_loop)
          )
        )
        (if (i32.eqz (local.get $dup))
          (then
            (call $set_temp (local.get $len) (local.get $lit))
            (local.set $len (i32.add (local.get $len) (i32.const 1)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $dedup_loop)
      )
    )

    ;; Empty clause -> trivially UNSAT
    (if (i32.eqz (local.get $len))
      (then
        (global.set $init_unsat (i32.const 1))
        (return)
      )
    )

    ;; Store clause in clause database (even unit clauses, so verifier checks them too)
    (local.set $c (global.get $num_clauses))
    (local.set $off (global.get $lits_used))
    (call $set_clause_off (local.get $c) (local.get $off))
    (call $set_clause_len (local.get $c) (local.get $len))

    (local.set $i (i32.const 0))
    (block $copy_done
      (loop $copy_loop
        (br_if $copy_done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $lit (call $get_temp (local.get $i)))
        (call $set_clit (i32.add (local.get $off) (local.get $i)) (local.get $lit))

        ;; Add occurrence list entry for pure-literal elimination
        (local.set $oid (global.get $occ_used))
        (call $set_occ_clause (local.get $oid) (local.get $c))
        (call $set_occ_next (local.get $oid) (call $get_occ_head (local.get $lit)))
        (call $set_occ_head (local.get $lit) (local.get $oid))
        (global.set $occ_used (i32.add (local.get $oid) (i32.const 1)))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $copy_loop)
      )
    )
    (global.set $num_clauses (i32.add (local.get $c) (i32.const 1)))
    (global.set $lits_used (i32.add (local.get $off) (local.get $len)))

    ;; Unit clause -> enqueue at level 0
    (if (i32.eq (local.get $len) (i32.const 1))
      (then
        (if (i32.eqz (call $enqueue (call $get_clit (local.get $off))))
          (then (global.set $init_unsat (i32.const 1)))
        )
        (return)
      )
    )

    ;; Clause length >= 2: attach watch nodes (2*c) and (2*c + 1) to literals 0 and 1
    (local.set $l0 (call $get_clit (local.get $off)))
    (local.set $l1 (call $get_clit (i32.add (local.get $off) (i32.const 1))))
    (local.set $nid0 (i32.shl (local.get $c) (i32.const 1)))
    (local.set $nid1 (i32.or (local.get $nid0) (i32.const 1)))

    (call $set_watch_next (local.get $nid0) (call $get_watch_head (local.get $l0)))
    (call $set_watch_head (local.get $l0) (local.get $nid0))

    (call $set_watch_next (local.get $nid1) (call $get_watch_head (local.get $l1)))
    (call $set_watch_head (local.get $l1) (local.get $nid1))
  )

  ;; Helper: add a binary clause (a v b)
  (func $add_clause2 (param $a i32) (param $b i32)
    (call $set_temp (i32.const 0) (local.get $a))
    (call $set_temp (i32.const 1) (local.get $b))
    (call $add_clause (i32.const 2))
  )

  ;; Helper: add a ternary clause (a v b v c)
  (func $add_clause3 (param $a i32) (param $b i32) (param $c i32)
    (call $set_temp (i32.const 0) (local.get $a))
    (call $set_temp (i32.const 1) (local.get $b))
    (call $set_temp (i32.const 2) (local.get $c))
    (call $add_clause (i32.const 3))
  )

  ;; Two-watched-literal unit propagation.
  ;; Returns 1 if consistent (no conflict), 0 if conflict detected.
  (func $propagate (result i32)
    (local $p i32)
    (local $false_lit i32)
    (local $prev i32)
    (local $cur i32)
    (local $nxt i32)
    (local $c i32)
    (local $off i32)
    (local $len i32)
    (local $l0 i32)
    (local $l1 i32)
    (local $other i32)
    (local $k i32)
    (local $cand i32)
    (local $found i32)

    (block $prop_done
      (loop $prop_loop
        (br_if $prop_done (i32.ge_u (global.get $qhead) (global.get $trail_top)))
        (local.set $p (call $get_trail (global.get $qhead)))
        (global.set $qhead (i32.add (global.get $qhead) (i32.const 1)))
        (global.set $stat_props (i32.add (global.get $stat_props) (i32.const 1)))

        (local.set $false_lit (i32.xor (local.get $p) (i32.const 1)))
        (local.set $prev (i32.const -1))
        (local.set $cur (call $get_watch_head (local.get $false_lit)))

        (block $wl_done
          (loop $wl_loop
            (br_if $wl_done (i32.lt_s (local.get $cur) (i32.const 0)))
            (local.set $nxt (call $get_watch_next (local.get $cur)))
            (local.set $c (i32.shr_u (local.get $cur) (i32.const 1)))
            (local.set $off (call $get_clause_off (local.get $c)))
            (local.set $len (call $get_clause_len (local.get $c)))

            (local.set $l0 (call $get_clit (local.get $off)))
            (local.set $l1 (call $get_clit (i32.add (local.get $off) (i32.const 1))))

            ;; Ensure false_lit is in slot 1 (off + 1)
            (if (i32.eq (local.get $l0) (local.get $false_lit))
              (then
                (call $set_clit (local.get $off) (local.get $l1))
                (call $set_clit (i32.add (local.get $off) (i32.const 1)) (local.get $l0))
                (local.set $other (local.get $l1))
              )
              (else
                (local.set $other (local.get $l0))
              )
            )

            ;; If the other watched literal is already true, clause is satisfied
            (if (i32.eq (call $eval_lit (local.get $other)) (i32.const 1))
              (then
                (local.set $prev (local.get $cur))
                (local.set $cur (local.get $nxt))
                (br $wl_loop)
              )
            )

            ;; Search positions 2..len-1 for a non-false replacement watch
            (local.set $found (i32.const 0))
            (local.set $k (i32.const 2))
            (block $scan_done
              (loop $scan_loop
                (br_if $scan_done (i32.ge_u (local.get $k) (local.get $len)))
                (local.set $cand (call $get_clit (i32.add (local.get $off) (local.get $k))))
                (if (i32.ne (call $eval_lit (local.get $cand)) (i32.const -1))
                  (then
                    ;; Swap slot 1 with slot k
                    (call $set_clit (i32.add (local.get $off) (i32.const 1)) (local.get $cand))
                    (call $set_clit (i32.add (local.get $off) (local.get $k)) (local.get $false_lit))

                    ;; Unlink $cur from false_lit's watch list
                    (if (i32.lt_s (local.get $prev) (i32.const 0))
                      (then (call $set_watch_head (local.get $false_lit) (local.get $nxt)))
                      (else (call $set_watch_next (local.get $prev) (local.get $nxt)))
                    )
                    ;; Prepend $cur to $cand's watch list
                    (call $set_watch_next (local.get $cur) (call $get_watch_head (local.get $cand)))
                    (call $set_watch_head (local.get $cand) (local.get $cur))

                    (local.set $found (i32.const 1))
                    (br $scan_done)
                  )
                )
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $scan_loop)
              )
            )

            (if (local.get $found)
              (then
                ;; $prev unchanged because $cur was removed from false_lit's list
                (local.set $cur (local.get $nxt))
                (br $wl_loop)
              )
            )

            ;; No replacement watch found: either conflict or unit clause forcing $other
            (if (i32.eq (call $eval_lit (local.get $other)) (i32.const -1))
              (then (return (i32.const 0))) ;; Conflict!
            )

            ;; Unit propagation: enqueue $other
            (drop (call $enqueue (local.get $other)))
            (local.set $prev (local.get $cur))
            (local.set $cur (local.get $nxt))
            (br $wl_loop)
          )
        )
        (br $prop_loop)
      )
    )
    (i32.const 1)
  )

  ;; Check if clause c is currently satisfied under VAL[]
  (func $clause_is_sat (param $c i32) (result i32)
    (local $off i32)
    (local $len i32)
    (local $i i32)
    (local.set $off (call $get_clause_off (local.get $c)))
    (local.set $len (call $get_clause_len (local.get $c)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (if (i32.eq (call $eval_lit (call $get_clit (i32.add (local.get $off) (local.get $i)))) (i32.const 1))
          (then (return (i32.const 1)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
    (i32.const 0)
  )

  ;; Count unsatisfied clauses containing literal $lit via its occurrence list
  ;; Returns: 0 if none, or count > 0 (also usable as Jeroslow-Wang-like occurrence score)
  (func $count_unsat_occ (param $lit i32) (result i32)
    (local $oid i32)
    (local $cnt i32)
    (local.set $oid (call $get_occ_head (local.get $lit)))
    (local.set $cnt (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.lt_s (local.get $oid) (i32.const 0)))
        (if (i32.eqz (call $clause_is_sat (call $get_occ_clause (local.get $oid))))
          (then (local.set $cnt (i32.add (local.get $cnt) (i32.const 1))))
        )
        (local.set $oid (call $get_occ_next (local.get $oid)))
        (br $loop)
      )
    )
    (local.get $cnt)
  )

  ;; Unwind assignment trail back to $mark
  (func $unwind_to (param $mark i32)
    (local $lit i32)
    (block $done
      (loop $loop
        (br_if $done (i32.le_u (global.get $trail_top) (local.get $mark)))
        (global.set $trail_top (i32.sub (global.get $trail_top) (i32.const 1)))
        (local.set $lit (call $get_trail (global.get $trail_top)))
        (call $set_val (i32.shr_u (local.get $lit) (i32.const 1)) (i32.const 0))
        (br $loop)
      )
    )
    (global.set $qhead (global.get $trail_top))
  )

  ;; Iterative non-recursive DPLL solver with unit propagation, pure-literal elimination,
  ;; and maximum-unsatisfied-occurrence (MOM/DLIS) branching heuristic.
  ;; Returns 1 if SAT, 0 if UNSAT.
  (func $solve (result i32)
    (local $v i32)
    (local $pos_cnt i32)
    (local $neg_cnt i32)
    (local $pure_found i32)
    (local $best_lit i32)
    (local $best_score i32)
    (local $score i32)
    (local $top i32)
    (local $flipped_lit i32)
    (local $mark i32)
    (local $backtracked i32)

    (if (global.get $init_unsat)
      (then (return (i32.const 0)))
    )

    (block $solve_exit
      (loop $main_loop
        ;; Step 1: Exhaustive unit propagation
        (if (i32.eqz (call $propagate))
          (then
            ;; Conflict: iteratively backtrack on decision stack
            (global.set $stat_backtracks (i32.add (global.get $stat_backtracks) (i32.const 1)))
            (local.set $backtracked (i32.const 0))
            (block $bt_done
              (loop $bt_loop
                (br_if $bt_done (i32.eqz (global.get $dec_top)))
                (local.set $top (i32.sub (global.get $dec_top) (i32.const 1)))
                (local.set $mark (call $get_dec_mark (local.get $top)))
                (call $unwind_to (local.get $mark))
                (if (i32.eqz (call $get_dec_tried (local.get $top)))
                  (then
                    ;; Flip this decision to its second branch (forced, no longer flippable)
                    (local.set $flipped_lit (i32.xor (call $get_dec_lit (local.get $top)) (i32.const 1)))
                    (call $set_dec_lit (local.get $top) (local.get $flipped_lit))
                    (call $set_dec_tried (local.get $top) (i32.const 1))
                    (drop (call $enqueue (local.get $flipped_lit)))
                    (local.set $backtracked (i32.const 1))
                    (br $bt_done)
                  )
                  (else
                    ;; Both branches exhausted -> pop frame and keep unwinding
                    (global.set $dec_top (local.get $top))
                    (br $bt_loop)
                  )
                )
              )
            )
            (if (i32.eqz (local.get $backtracked))
              (then (return (i32.const 0))) ;; UNSAT
            )
            (br $main_loop)
          )
        )

        ;; Step 2: Scan unassigned variables for pure literals and best DLIS decision literal
        (local.set $pure_found (i32.const 0))
        (local.set $best_lit (i32.const 0))
        (local.set $best_score (i32.const -1))
        (local.set $v (i32.const 1))
        (block $scan_v_done
          (loop $scan_v_loop
            (br_if $scan_v_done (i32.gt_u (local.get $v) (global.get $num_vars)))
            (if (i32.eqz (call $get_val (local.get $v)))
              (then
                (local.set $pos_cnt (call $count_unsat_occ (i32.shl (local.get $v) (i32.const 1))))
                (local.set $neg_cnt (call $count_unsat_occ (i32.or (i32.shl (local.get $v) (i32.const 1)) (i32.const 1))))

                ;; Pure-literal elimination:
                ;; If neg_cnt == 0 -> positive literal is pure (or don't-care if pos_cnt == 0)
                (if (i32.eqz (local.get $neg_cnt))
                  (then
                    (drop (call $enqueue (i32.shl (local.get $v) (i32.const 1))))
                    (global.set $stat_pure (i32.add (global.get $stat_pure) (i32.const 1)))
                    (local.set $pure_found (i32.const 1))
                  )
                  (else
                    (if (i32.eqz (local.get $pos_cnt))
                      (then
                        (drop (call $enqueue (i32.or (i32.shl (local.get $v) (i32.const 1)) (i32.const 1))))
                        (global.set $stat_pure (i32.add (global.get $stat_pure) (i32.const 1)))
                        (local.set $pure_found (i32.const 1))
                      )
                      (else
                        ;; Non-pure variable: score by max(pos_cnt, neg_cnt) + total (DLIS)
                        (local.set $score
                          (i32.add
                            (i32.add (local.get $pos_cnt) (local.get $neg_cnt))
                            (select (local.get $pos_cnt) (local.get $neg_cnt)
                              (i32.ge_u (local.get $pos_cnt) (local.get $neg_cnt)))
                          )
                        )
                        (if (i32.gt_s (local.get $score) (local.get $best_score))
                          (then
                            (local.set $best_score (local.get $score))
                            (local.set $best_lit
                              (select
                                (i32.shl (local.get $v) (i32.const 1))
                                (i32.or (i32.shl (local.get $v) (i32.const 1)) (i32.const 1))
                                (i32.ge_u (local.get $pos_cnt) (local.get $neg_cnt))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (local.set $v (i32.add (local.get $v) (i32.const 1)))
            (br $scan_v_loop)
          )
        )

        ;; If any pure literal was assigned, loop back to propagate before deciding
        (if (local.get $pure_found)
          (then (br $main_loop))
        )

        ;; If no unassigned non-pure variable remains, all clauses are satisfied -> SAT!
        (if (i32.eqz (local.get $best_lit))
          (then (return (i32.const 1)))
        )

        ;; Step 3: Push decision onto iterative decision stack and assign
        (local.set $top (global.get $dec_top))
        (call $set_dec_lit (local.get $top) (local.get $best_lit))
        (call $set_dec_mark (local.get $top) (global.get $trail_top))
        (call $set_dec_tried (local.get $top) (i32.const 0))
        (global.set $dec_top (i32.add (local.get $top) (i32.const 1)))
        (global.set $stat_decisions (i32.add (global.get $stat_decisions) (i32.const 1)))
        (drop (call $enqueue (local.get $best_lit)))
        (br $main_loop)
      )
    )
    (i32.const 0)
  )

  ;; Verify that every clause is satisfied under the current assignment VAL[]
  ;; Traps if a purported SAT model fails verification; returns packed model hash.
  (func $verify_model (result i64)
    (local $c i32)
    (local $v i32)
    (local $h i64)
    (local.set $c (i32.const 0))
    (block $chk_done
      (loop $chk_loop
        (br_if $chk_done (i32.ge_u (local.get $c) (global.get $num_clauses)))
        (if (i32.eqz (call $clause_is_sat (local.get $c)))
          (then (unreachable))
        )
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (br $chk_loop)
      )
    )
    ;; Hash the satisfying truth assignment
    (local.set $h (i64.const 0xcbf29ce484222325))
    (local.set $v (i32.const 1))
    (block $h_done
      (loop $h_loop
        (br_if $h_done (i32.gt_u (local.get $v) (global.get $num_vars)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.extend_i32_u (i32.add (call $get_val (local.get $v)) (i32.const 2))))
            (i64.const 0x100000001b3)
          )
        )
        (local.set $v (i32.add (local.get $v) (i32.const 1)))
        (br $h_loop)
      )
    )
    (local.get $h)
  )

  ;; ---- Deterministic PRNG (xorshift32) ----
  (func $rng_next (result i32)
    (local $x i32)
    (local.set $x (global.get $rng_state))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
    (global.set $rng_state (local.get $x))
    (local.get $x)
  )

  ;; ---- Formula builders ----

  ;; Build Pigeonhole Principle PHP(pigeons, holes): pigeons = holes + 1 (UNSAT)
  ;; Variable id for pigeon i in [0..p-1], hole j in [0..h-1]: 1 + i*h + j
  (func $build_php (param $p i32) (param $h i32)
    (local $i i32)
    (local $i2 i32)
    (local $j i32)
    (local $v1 i32)
    (local $v2 i32)

    (call $solver_reset (i32.mul (local.get $p) (local.get $h)))

    ;; At-least-one hole per pigeon: (x_{i,0} v x_{i,1} v ... v x_{i,h-1})
    (local.set $i (i32.const 0))
    (block $alo_done
      (loop $alo_loop
        (br_if $alo_done (i32.ge_u (local.get $i) (local.get $p)))
        (local.set $j (i32.const 0))
        (block $j_done
          (loop $j_loop
            (br_if $j_done (i32.ge_u (local.get $j) (local.get $h)))
            (local.set $v1 (i32.add (i32.const 1) (i32.add (i32.mul (local.get $i) (local.get $h)) (local.get $j))))
            (call $set_temp (local.get $j) (i32.shl (local.get $v1) (i32.const 1)))
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $j_loop)
          )
        )
        (call $add_clause (local.get $h))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $alo_loop)
      )
    )

    ;; At-most-one pigeon per hole: (~x_{i,j} v ~x_{i2,j}) for all j, i < i2
    (local.set $j (i32.const 0))
    (block $amo_j_done
      (loop $amo_j_loop
        (br_if $amo_j_done (i32.ge_u (local.get $j) (local.get $h)))
        (local.set $i (i32.const 0))
        (block $amo_i_done
          (loop $amo_i_loop
            (br_if $amo_i_done (i32.ge_u (local.get $i) (local.get $p)))
            (local.set $i2 (i32.add (local.get $i) (i32.const 1)))
            (block $amo_i2_done
              (loop $amo_i2_loop
                (br_if $amo_i2_done (i32.ge_u (local.get $i2) (local.get $p)))
                (local.set $v1 (i32.add (i32.const 1) (i32.add (i32.mul (local.get $i) (local.get $h)) (local.get $j))))
                (local.set $v2 (i32.add (i32.const 1) (i32.add (i32.mul (local.get $i2) (local.get $h)) (local.get $j))))
                (call $add_clause2
                  (i32.or (i32.shl (local.get $v1) (i32.const 1)) (i32.const 1))
                  (i32.or (i32.shl (local.get $v2) (i32.const 1)) (i32.const 1))
                )
                (local.set $i2 (i32.add (local.get $i2) (i32.const 1)))
                (br $amo_i2_loop)
              )
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $amo_i_loop)
          )
        )
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br $amo_j_loop)
      )
    )
  )

  ;; Build deterministic random 3-SAT formula with $n vars, $m clauses, and $seed
  (func $build_random_3sat (param $n i32) (param $m i32) (param $seed i32)
    (local $c i32)
    (local $v0 i32)
    (local $v1 i32)
    (local $v2 i32)
    (local $s0 i32)
    (local $s1 i32)
    (local $s2 i32)
    (local $r i32)

    (global.set $rng_state (local.get $seed))
    (call $solver_reset (local.get $n))

    (local.set $c (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $c) (local.get $m)))

        ;; Pick 3 distinct variables in 1..n
        (local.set $v0 (i32.add (i32.rem_u (call $rng_next) (local.get $n)) (i32.const 1)))
        (block $pick1
          (loop $p1_loop
            (local.set $v1 (i32.add (i32.rem_u (call $rng_next) (local.get $n)) (i32.const 1)))
            (br_if $pick1 (i32.ne (local.get $v1) (local.get $v0)))
            (br $p1_loop)
          )
        )
        (block $pick2
          (loop $p2_loop
            (local.set $v2 (i32.add (i32.rem_u (call $rng_next) (local.get $n)) (i32.const 1)))
            (br_if $pick2
              (i32.and
                (i32.ne (local.get $v2) (local.get $v0))
                (i32.ne (local.get $v2) (local.get $v1))
              )
            )
            (br $p2_loop)
          )
        )

        (local.set $r (call $rng_next))
        (local.set $s0 (i32.and (local.get $r) (i32.const 1)))
        (local.set $s1 (i32.and (i32.shr_u (local.get $r) (i32.const 1)) (i32.const 1)))
        (local.set $s2 (i32.and (i32.shr_u (local.get $r) (i32.const 2)) (i32.const 1)))

        (call $add_clause3
          (i32.or (i32.shl (local.get $v0) (i32.const 1)) (local.get $s0))
          (i32.or (i32.shl (local.get $v1) (i32.const 1)) (local.get $s1))
          (i32.or (i32.shl (local.get $v2) (i32.const 1)) (local.get $s2))
        )
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; Mix a 64-bit value into accumulator using SplitMix64-style mixing
  (func $mix64 (param $acc i64) (param $val i64) (result i64)
    (local $x i64)
    (local.set $x (i64.xor (local.get $acc) (i64.add (local.get $val) (i64.const 0x9e3779b97f4a7c15))))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31)))
  )

  ;; Fold current instance result + telemetry into running checksum
  (func $fold_result (param $acc i64) (param $sat i32) (result i64)
    (local $h i64)
    (local.set $h (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $sat))))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (global.get $stat_decisions))))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (global.get $stat_props))))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (global.get $stat_pure))))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (global.get $stat_backtracks))))
    (if (local.get $sat)
      (then
        (local.set $h (call $mix64 (local.get $h) (call $verify_model)))
      )
    )
    (local.get $h)
  )

  ;; Main exported benchmark entry point: pure, idempotent, zero imports
  (func (export "benchmark") (result i64)
    (local $acc i64)
    (local $sat i32)
    (local $idx i32)
    (local $n i32)
    (local $m i32)

    (local.set $acc (i64.const 0x243f6a8885a308d3))

    ;; 1. Pigeonhole Principle instances PHP(4,3), PHP(5,4), PHP(6,5) — all strictly UNSAT
    (call $build_php (i32.const 4) (i32.const 3))
    (local.set $sat (call $solve))
    (if (local.get $sat) (then (unreachable)))
    (local.set $acc (call $fold_result (local.get $acc) (local.get $sat)))

    (call $build_php (i32.const 5) (i32.const 4))
    (local.set $sat (call $solve))
    (if (local.get $sat) (then (unreachable)))
    (local.set $acc (call $fold_result (local.get $acc) (local.get $sat)))

    (call $build_php (i32.const 6) (i32.const 5))
    (local.set $sat (call $solve))
    (if (local.get $sat) (then (unreachable)))
    (local.set $acc (call $fold_result (local.get $acc) (local.get $sat)))

    ;; 2. Random 3-SAT suite across the phase transition (ratio ~4.0 to ~4.5), 24 instances
    (local.set $idx (i32.const 0))
    (block $r3_done
      (loop $r3_loop
        (br_if $r3_done (i32.ge_u (local.get $idx) (i32.const 24)))
        ;; Vary n in 28..42 and m/n around 4.1..4.4
        (local.set $n (i32.add (i32.const 28) (i32.rem_u (i32.mul (local.get $idx) (i32.const 5)) (i32.const 15))))
        (local.set $m
          (i32.div_u
            (i32.mul (local.get $n) (i32.add (i32.const 40) (i32.rem_u (local.get $idx) (i32.const 6))))
            (i32.const 10)
          )
        )
        (call $build_random_3sat
          (local.get $n)
          (local.get $m)
          (i32.add (i32.const 0x13579bdf) (i32.mul (local.get $idx) (i32.const 0x45d9f3b)))
        )
        (local.set $sat (call $solve))
        (local.set $acc (call $fold_result (local.get $acc) (local.get $sat)))
        (local.set $idx (i32.add (local.get $idx) (i32.const 1)))
        (br $r3_loop)
      )
    )

    ;; 3. Under-constrained random 3-SAT with pure-literal rich structure (ratio ~2.6), 8 instances
    (local.set $idx (i32.const 0))
    (block $r3p_done
      (loop $r3p_loop
        (br_if $r3p_done (i32.ge_u (local.get $idx) (i32.const 8)))
        (call $build_random_3sat
          (i32.const 48)
          (i32.const 125)
          (i32.add (i32.const 0x7a2b3c4d) (i32.mul (local.get $idx) (i32.const 0x9e3779b1)))
        )
        (local.set $sat (call $solve))
        (local.set $acc (call $fold_result (local.get $acc) (local.get $sat)))
        (local.set $idx (i32.add (local.get $idx) (i32.const 1)))
        (br $r3p_loop)
      )
    )

    (local.get $acc)
  )
)
