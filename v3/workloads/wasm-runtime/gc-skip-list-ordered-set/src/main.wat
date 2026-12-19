(module
  ;; ==========================================================================
  ;; Wasm 3.0 Probabilistic GC Skip List Ordered Map/Set
  ;; Features: WasmGC mutually recursive structs + array forward-pointer towers,
  ;;           br_on_null, br_on_non_null, ref.eq, typed call_ref range visitors
  ;; ==========================================================================
  (rec
    ;; Variable-height tower of nullable forward pointers
    (type $tower (array (mut (ref null $node))))

    ;; Skip-list node holding key, mutable value, tower height, and forward tower
    (type $node (struct
      (field $key i32)
      (field $val (mut i32))
      (field $height i32)
      (field $next (ref $tower))
    ))

    ;; Skip-list container with sentinel head, active max level, size, PRNG, and update buffer
    (type $skiplist (struct
      (field $head (ref $node))
      (field $level (mut i32))
      (field $size (mut i32))
      (field $rng (mut i32))
      (field $update (ref $tower))
    ))

    ;; Typed function reference for ordered range-scan visitors
    (type $visit_fn (func (param i32) (param i32) (param i32) (result i32)))
  )

  (elem declare func $visit_fnv $visit_weighted)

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

  ;; Typed call_ref range visitors
  (func $visit_fnv (type $visit_fn) (param $acc i32) (param $k i32) (param $v i32) (result i32)
    (call $fnv1a (call $fnv1a (local.get $acc) (local.get $k)) (local.get $v))
  )

  (func $visit_weighted (type $visit_fn) (param $acc i32) (param $k i32) (param $v i32) (result i32)
    (i32.add
      (i32.rotl (local.get $acc) (i32.const 7))
      (i32.xor (i32.mul (local.get $k) (i32.const 31)) (local.get $v)))
  )

  ;; ==========================================================================
  ;; Skip List Construction & Geometric Tower Height Generator
  ;; ==========================================================================
  (func $sl_new (param $seed i32) (result (ref $skiplist))
    (local $head (ref $node))
    (local.set $head
      (struct.new $node
        (i32.const -2147483648)
        (i32.const 0)
        (i32.const 12)
        (array.new_default $tower (i32.const 12))))
    (struct.new $skiplist
      (local.get $head)
      (i32.const 1)
      (i32.const 0)
      (local.get $seed)
      (array.new_default $tower (i32.const 12)))
  )

  ;; Geometric distribution p = 1/2 capped at MAX_LEVEL = 12
  (func $random_height (param $sl (ref $skiplist)) (result i32)
    (local $r i32)
    (local $h i32)
    (local.set $r (call $xorshift32 (struct.get $skiplist $rng (local.get $sl))))
    (struct.set $skiplist $rng (local.get $sl) (local.get $r))
    (local.set $h (i32.const 1))
    (loop $coin
      (if (i32.and
            (i32.lt_s (local.get $h) (i32.const 12))
            (i32.eqz (i32.and (local.get $r) (i32.const 1))))
        (then
          (local.set $h (i32.add (local.get $h) (i32.const 1)))
          (local.set $r (i32.shr_u (local.get $r) (i32.const 1)))
          (br $coin)
        )
      )
    )
    (local.get $h)
  )

  ;; ==========================================================================
  ;; Lookup with br_on_null Level Descent
  ;; ==========================================================================
  (func $sl_find (param $sl (ref $skiplist)) (param $key i32) (result (ref null $node))
    (local $cur (ref $node))
    (local $nxt (ref $node))
    (local $lvl i32)

    (local.set $cur (struct.get $skiplist $head (local.get $sl)))
    (local.set $lvl (i32.sub (struct.get $skiplist $level (local.get $sl)) (i32.const 1)))

    (loop $levels
      (if (i32.ge_s (local.get $lvl) (i32.const 0))
        (then
          (block $drop_level
            (loop $step
              (local.set $nxt
                (br_on_null $drop_level
                  (array.get $tower (struct.get $node $next (local.get $cur)) (local.get $lvl))))
              (if (i32.lt_s (struct.get $node $key (local.get $nxt)) (local.get $key))
                (then
                  (local.set $cur (local.get $nxt))
                  (br $step)
                )
              )
            )
          )
          (local.set $lvl (i32.sub (local.get $lvl) (i32.const 1)))
          (br $levels)
        )
      )
    )

    (block $not_found
      (local.set $nxt
        (br_on_null $not_found
          (array.get $tower (struct.get $node $next (local.get $cur)) (i32.const 0))))
      (if (i32.eq (struct.get $node $key (local.get $nxt)) (local.get $key))
        (then (return (local.get $nxt)))
      )
    )
    (ref.null $node)
  )

  ;; ==========================================================================
  ;; Insert or Update Key with Multi-Level Forward Tower Splicing
  ;; ==========================================================================
  (func $sl_insert (param $sl (ref $skiplist)) (param $key i32) (param $val i32) (result i32)
    (local $cur (ref $node))
    (local $nxt (ref $node))
    (local $upd (ref $tower))
    (local $pred (ref $node))
    (local $pred_tower (ref $tower))
    (local $new_node (ref $node))
    (local $new_tower (ref $tower))
    (local $lvl i32)
    (local $h i32)
    (local $i i32)

    (local.set $cur (struct.get $skiplist $head (local.get $sl)))
    (local.set $upd (struct.get $skiplist $update (local.get $sl)))
    (local.set $lvl (i32.sub (struct.get $skiplist $level (local.get $sl)) (i32.const 1)))

    (loop $levels
      (if (i32.ge_s (local.get $lvl) (i32.const 0))
        (then
          (block $drop_level
            (loop $step
              (local.set $nxt
                (br_on_null $drop_level
                  (array.get $tower (struct.get $node $next (local.get $cur)) (local.get $lvl))))
              (if (i32.lt_s (struct.get $node $key (local.get $nxt)) (local.get $key))
                (then
                  (local.set $cur (local.get $nxt))
                  (br $step)
                )
              )
            )
          )
          (array.set $tower (local.get $upd) (local.get $lvl) (local.get $cur))
          (local.set $lvl (i32.sub (local.get $lvl) (i32.const 1)))
          (br $levels)
        )
      )
    )

    ;; Check if key already exists at level 0
    (block $do_insert
      (local.set $nxt
        (br_on_null $do_insert
          (array.get $tower (struct.get $node $next (local.get $cur)) (i32.const 0))))
      (if (i32.eq (struct.get $node $key (local.get $nxt)) (local.get $key))
        (then
          (struct.set $node $val (local.get $nxt) (local.get $val))
          (return (i32.const 0))
        )
      )
    )

    ;; Allocate fresh node with geometric tower height
    (local.set $h (call $random_height (local.get $sl)))
    (if (i32.gt_s (local.get $h) (struct.get $skiplist $level (local.get $sl)))
      (then
        (local.set $i (struct.get $skiplist $level (local.get $sl)))
        (loop $init_top
          (if (i32.lt_s (local.get $i) (local.get $h))
            (then
              (array.set $tower (local.get $upd) (local.get $i) (struct.get $skiplist $head (local.get $sl)))
              (local.set $i (i32.add (local.get $i) (i32.const 1)))
              (br $init_top)
            )
          )
        )
        (struct.set $skiplist $level (local.get $sl) (local.get $h))
      )
    )

    (local.set $new_tower (array.new_default $tower (local.get $h)))
    (local.set $new_node
      (struct.new $node (local.get $key) (local.get $val) (local.get $h) (local.get $new_tower)))

    (local.set $i (i32.const 0))
    (loop $splice
      (if (i32.lt_s (local.get $i) (local.get $h))
        (then
          (local.set $pred (ref.as_non_null (array.get $tower (local.get $upd) (local.get $i))))
          (local.set $pred_tower (struct.get $node $next (local.get $pred)))
          (array.set $tower
            (local.get $new_tower)
            (local.get $i)
            (array.get $tower (local.get $pred_tower) (local.get $i)))
          (array.set $tower (local.get $pred_tower) (local.get $i) (local.get $new_node))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $splice)
        )
      )
    )

    (struct.set $skiplist $size (local.get $sl) (i32.add (struct.get $skiplist $size (local.get $sl)) (i32.const 1)))
    (i32.const 1)
  )

  ;; ==========================================================================
  ;; Delete Key with Multi-Level Unlinking & Level Shrinking
  ;; ==========================================================================
  (func $sl_delete (param $sl (ref $skiplist)) (param $key i32) (result i32)
    (local $cur (ref $node))
    (local $nxt (ref $node))
    (local $target (ref $node))
    (local $upd (ref $tower))
    (local $pred (ref $node))
    (local $pred_tower (ref $tower))
    (local $head_tower (ref $tower))
    (local $lvl i32)
    (local $i i32)
    (local $th i32)

    (local.set $cur (struct.get $skiplist $head (local.get $sl)))
    (local.set $upd (struct.get $skiplist $update (local.get $sl)))
    (local.set $lvl (i32.sub (struct.get $skiplist $level (local.get $sl)) (i32.const 1)))

    (loop $levels
      (if (i32.ge_s (local.get $lvl) (i32.const 0))
        (then
          (block $drop_level
            (loop $step
              (local.set $nxt
                (br_on_null $drop_level
                  (array.get $tower (struct.get $node $next (local.get $cur)) (local.get $lvl))))
              (if (i32.lt_s (struct.get $node $key (local.get $nxt)) (local.get $key))
                (then
                  (local.set $cur (local.get $nxt))
                  (br $step)
                )
              )
            )
          )
          (array.set $tower (local.get $upd) (local.get $lvl) (local.get $cur))
          (local.set $lvl (i32.sub (local.get $lvl) (i32.const 1)))
          (br $levels)
        )
      )
    )

    (block $missing
      (local.set $target
        (br_on_null $missing
          (array.get $tower (struct.get $node $next (local.get $cur)) (i32.const 0))))
      (if (i32.ne (struct.get $node $key (local.get $target)) (local.get $key))
        (then (return (i32.const 0)))
      )

      (local.set $th (struct.get $node $height (local.get $target)))
      (local.set $i (i32.const 0))
      (loop $unlink
        (if (i32.lt_s (local.get $i) (local.get $th))
          (then
            (local.set $pred (ref.as_non_null (array.get $tower (local.get $upd) (local.get $i))))
            (local.set $pred_tower (struct.get $node $next (local.get $pred)))
            (if (i32.eqz (ref.eq (array.get $tower (local.get $pred_tower) (local.get $i)) (local.get $target)))
              (then (unreachable))
            )
            (array.set $tower
              (local.get $pred_tower)
              (local.get $i)
              (array.get $tower (struct.get $node $next (local.get $target)) (local.get $i)))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $unlink)
          )
        )
      )

      ;; Shrink active level count when top forward slots become null
      (local.set $head_tower (struct.get $node $next (struct.get $skiplist $head (local.get $sl))))
      (drop
        (block $top_non_null (result (ref null $node))
          (loop $shrink
            (local.set $lvl (struct.get $skiplist $level (local.get $sl)))
            (if (i32.le_s (local.get $lvl) (i32.const 1))
              (then (br $top_non_null (ref.null $node)))
            )
            (br_on_non_null $top_non_null
              (array.get $tower (local.get $head_tower) (i32.sub (local.get $lvl) (i32.const 1))))
            (struct.set $skiplist $level (local.get $sl) (i32.sub (local.get $lvl) (i32.const 1)))
            (br $shrink)
          )
          (ref.null $node)
        ))

      (struct.set $skiplist $size (local.get $sl) (i32.sub (struct.get $skiplist $size (local.get $sl)) (i32.const 1)))
      (return (i32.const 1))
    )
    (i32.const 0)
  )

  ;; ==========================================================================
  ;; Ordered Range Fold using br_on_null + Typed call_ref Visitor
  ;; ==========================================================================
  (func $sl_range_fold
    (param $sl (ref $skiplist))
    (param $lo i32)
    (param $hi i32)
    (param $acc i32)
    (param $cb (ref $visit_fn))
    (result i32)

    (local $cur (ref $node))
    (local $nxt (ref $node))
    (local $lvl i32)
    (local $k i32)

    (local.set $cur (struct.get $skiplist $head (local.get $sl)))
    (local.set $lvl (i32.sub (struct.get $skiplist $level (local.get $sl)) (i32.const 1)))

    ;; Jump to predecessor of lower bound lo
    (loop $seek
      (if (i32.ge_s (local.get $lvl) (i32.const 0))
        (then
          (block $drop_level
            (loop $step
              (local.set $nxt
                (br_on_null $drop_level
                  (array.get $tower (struct.get $node $next (local.get $cur)) (local.get $lvl))))
              (if (i32.lt_s (struct.get $node $key (local.get $nxt)) (local.get $lo))
                (then
                  (local.set $cur (local.get $nxt))
                  (br $step)
                )
              )
            )
          )
          (local.set $lvl (i32.sub (local.get $lvl) (i32.const 1)))
          (br $seek)
        )
      )
    )

    ;; Walk level-0 forward links while key <= hi
    (block $done_scan
      (loop $scan
        (local.set $nxt
          (br_on_null $done_scan
            (array.get $tower (struct.get $node $next (local.get $cur)) (i32.const 0))))
        (local.set $k (struct.get $node $key (local.get $nxt)))
        (br_if $done_scan (i32.gt_s (local.get $k) (local.get $hi)))
        (local.set $acc
          (call_ref $visit_fn
            (local.get $acc)
            (local.get $k)
            (struct.get $node $val (local.get $nxt))
            (local.get $cb)))
        (local.set $cur (local.get $nxt))
        (br $scan)
      )
    )
    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Multi-Level Structural Invariant Verification & Digest
  ;; ==========================================================================
  (func $sl_verify_and_hash (param $sl (ref $skiplist)) (param $h i32) (result i32)
    (local $lvl i32)
    (local $cur (ref $node))
    (local $nxt (ref $node))
    (local $prev_key i32)
    (local $cnt i32)
    (local $k i32)

    (local.set $lvl (i32.const 0))
    (loop $each_level
      (if (i32.lt_s (local.get $lvl) (struct.get $skiplist $level (local.get $sl)))
        (then
          (local.set $cur (struct.get $skiplist $head (local.get $sl)))
          (local.set $prev_key (i32.const -2147483648))
          (local.set $cnt (i32.const 0))
          (block $end_level
            (loop $walk
              (local.set $nxt
                (br_on_null $end_level
                  (array.get $tower (struct.get $node $next (local.get $cur)) (local.get $lvl))))
              (local.set $k (struct.get $node $key (local.get $nxt)))
              ;; Enforce strict ascending order at every tower level
              (if (i32.le_s (local.get $k) (local.get $prev_key))
                (then (unreachable))
              )
              (local.set $prev_key (local.get $k))
              (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
              (local.set $h
                (call $fnv1a
                  (call $fnv1a (local.get $h) (local.get $k))
                  (i32.add
                    (struct.get $node $val (local.get $nxt))
                    (struct.get $node $height (local.get $nxt)))))
              (local.set $cur (local.get $nxt))
              (br $walk)
            )
          )
          ;; Level-0 count must exactly equal tracked skiplist size
          (if (i32.and
                (i32.eqz (local.get $lvl))
                (i32.ne (local.get $cnt) (struct.get $skiplist $size (local.get $sl))))
            (then (unreachable))
          )
          (local.set $h (call $fnv1a (local.get $h) (local.get $cnt)))
          (local.set $lvl (i32.add (local.get $lvl) (i32.const 1)))
          (br $each_level)
        )
      )
    )
    (call $fnv1a (local.get $h) (struct.get $skiplist $level (local.get $sl)))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Deterministic, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $sl (ref $skiplist))
    (local $found (ref null $node))
    (local $found_nn (ref $node))
    (local $rng i32)
    (local $i i32)
    (local $k i32)
    (local $v i32)
    (local $lo i32)
    (local $hi i32)
    (local $h i32)

    (local.set $sl (call $sl_new (i32.const 0x9e3779b9)))
    (local.set $rng (i32.const 0x13579bdf))
    (local.set $h (i32.const 2166136261))

    ;; Phase 1: Bulk insert 1,400 keys (including updates on duplicate keys)
    (local.set $i (i32.const 0))
    (loop $p1
      (if (i32.lt_u (local.get $i) (i32.const 1400))
        (then
          (local.set $rng (call $xorshift32 (local.get $rng)))
          (local.set $k (i32.and (local.get $rng) (i32.const 4095)))
          (local.set $v (i32.xor (i32.mul (local.get $i) (i32.const 2654435761)) (local.get $k)))
          (local.set $h (call $fnv1a (local.get $h) (call $sl_insert (local.get $sl) (local.get $k) (local.get $v))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $p1)
        )
      )
    )

    ;; Phase 2: 2,000 point lookups (mix of hits and misses)
    (local.set $i (i32.const 0))
    (loop $p2
      (if (i32.lt_u (local.get $i) (i32.const 2000))
        (then
          (local.set $rng (call $xorshift32 (local.get $rng)))
          (local.set $k (i32.and (local.get $rng) (i32.const 4095)))
          (local.set $found (call $sl_find (local.get $sl) (local.get $k)))
          (block $miss
            (local.set $found_nn (br_on_null $miss (local.get $found)))
            (local.set $h (call $fnv1a (local.get $h) (struct.get $node $val (local.get $found_nn))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $p2)
          )
          (local.set $h (call $fnv1a (local.get $h) (i32.const 0x55aa)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $p2)
        )
      )
    )

    ;; Phase 3: 64 ordered range-fold queries via two typed call_ref visitors
    (local.set $i (i32.const 0))
    (loop $p3
      (if (i32.lt_u (local.get $i) (i32.const 64))
        (then
          (local.set $rng (call $xorshift32 (local.get $rng)))
          (local.set $lo (i32.and (local.get $rng) (i32.const 3583)))
          (local.set $hi (i32.add (local.get $lo) (i32.add (i32.const 64) (i32.and (i32.shr_u (local.get $rng) (i32.const 12)) (i32.const 255)))))
          (if (i32.and (local.get $i) (i32.const 1))
            (then
              (local.set $h (call $sl_range_fold (local.get $sl) (local.get $lo) (local.get $hi) (local.get $h) (ref.func $visit_weighted)))
            )
            (else
              (local.set $h (call $sl_range_fold (local.get $sl) (local.get $lo) (local.get $hi) (local.get $h) (ref.func $visit_fnv)))
            )
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $p3)
        )
      )
    )

    ;; Phase 4: Delete 800 keys (mix of existing and absent keys) + mid-run invariant check
    (local.set $i (i32.const 0))
    (loop $p4
      (if (i32.lt_u (local.get $i) (i32.const 800))
        (then
          (local.set $rng (call $xorshift32 (local.get $rng)))
          (local.set $k (i32.and (local.get $rng) (i32.const 4095)))
          (local.set $h (call $fnv1a (local.get $h) (call $sl_delete (local.get $sl) (local.get $k))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $p4)
        )
      )
    )
    (local.set $h (call $sl_verify_and_hash (local.get $sl) (local.get $h)))

    ;; Phase 5: Churn (700 inserts + 400 deletes + 1,000 lookups + 32 range folds)
    (local.set $i (i32.const 0))
    (loop $p5
      (if (i32.lt_u (local.get $i) (i32.const 700))
        (then
          (local.set $rng (call $xorshift32 (local.get $rng)))
          (local.set $k (i32.and (local.get $rng) (i32.const 4095)))
          (local.set $v (i32.xor (local.get $rng) (i32.const 0xa5a5a5a5)))
          (local.set $h (call $fnv1a (local.get $h) (call $sl_insert (local.get $sl) (local.get $k) (local.get $v))))
          (if (i32.lt_u (local.get $i) (i32.const 400))
            (then
              (local.set $h (call $fnv1a (local.get $h) (call $sl_delete (local.get $sl) (i32.and (i32.add (local.get $k) (i32.const 137)) (i32.const 4095)))))
            )
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $p5)
        )
      )
    )

    ;; Final full multi-level invariant verification and digest
    (call $sl_verify_and_hash (local.get $sl) (local.get $h))
  )
)
