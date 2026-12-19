(module
  ;; ==========================================================================
  ;; Wasm 3.0 Immutable Rope String Engine
  ;; Features: WasmGC structs/arrays, subtyping, br_on_cast, br_on_null,
  ;;           array.new_data, array.copy, typed-function-references (call_ref)
  ;; ==========================================================================
  (rec
    ;; Mutable byte buffer backing immutable leaf slices
    (type $bytes (array (mut i8)))

    ;; Base immutable Rope node: total byte length and tree height (0 for Leaf)
    (type $rope (sub (struct
      (field $len i32)
      (field $depth i32)
    )))

    ;; Leaf node: immutable view buf[off .. off + len)
    (type $leaf (sub final $rope (struct
      (field $len i32)
      (field $depth i32)
      (field $buf (ref $bytes))
      (field $off i32)
    )))

    ;; Internal concatenation node
    (type $concat (sub final $rope (struct
      (field $len i32)
      (field $depth i32)
      (field $left (ref $rope))
      (field $right (ref $rope))
    )))

    ;; GC array of nullable rope references (rebalance forest & snapshot log)
    (type $rope_arr (array (mut (ref null $rope))))

    ;; Typed function reference for streaming byte folds
    (type $fold_fn (func (param i32) (param i32) (result i32)))
  )

  ;; Declare functions taken as typed function references
  (elem declare func $fnv_step $rot_mix_step)

  ;; Passive data segments for corpus text & search patterns (loaded via array.new_data)
  (data $corpus
    "fn rebalance_rope(node: Rope) -> Rope { let forest = [None; 28]; collect(node, &mut forest); merge(forest) }\n"
    "struct Concat { len: u32, depth: u32, left: Ref<Rope>, right: Ref<Rope> }\n"
    "struct Leaf { len: u32, depth: u32, buf: Ref<Array<i8>>, off: u32 }\n"
    "// Persistent text buffer supporting O(log n) split, insert, delete, substr, and zero-copy historical snapshots.\n"
    "let doc = concat(slice(header, 0, 48), insert(body, cursor, patch));\n"
    "assert_eq!(flatten(doc), flatten(rebalance_rope(doc)));\n"
    "const FNV_OFFSET_BASIS: u32 = 2166136261; const FNV_PRIME: u32 = 16777619;\n"
  )

  (data $patch_pool
    " [EDIT:v3-gc-slice] "
    "array.copy($dst,$src);"
    "/*balanced-concat*/"
    "fnv1a_fold(rope);"
    "snapshot::commit();"
    "split_at(idx) -> (L,R)"
    "leaf_coalesce(24);"
    "fibonacci_forest[k]"
  )

  (data $pat_rope "Rope")
  (data $pat_copy "copy")
  (data $pat_leaf "leaf")

  ;; ==========================================================================
  ;; Byte-fold callbacks (invoked via typed call_ref)
  ;; ==========================================================================
  (func $fnv_step (type $fold_fn) (param $h i32) (param $b i32) (result i32)
    (i32.mul
      (i32.xor (local.get $h) (local.get $b))
      (i32.const 16777619))
  )

  (func $rot_mix_step (type $fold_fn) (param $h i32) (param $b i32) (result i32)
    (i32.add
      (i32.rotl (local.get $h) (i32.const 5))
      (i32.xor (local.get $b) (i32.const 0x9e)))
  )

  ;; ==========================================================================
  ;; Deterministic PRNG helper (pure, takes/returns state)
  ;; ==========================================================================
  (func $xorshift32 (param $x i32) (result i32)
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5)))
  )

  ;; ==========================================================================
  ;; Leaf constructors from passive data segments via array.new_data
  ;; ==========================================================================
  (func $leaf_from_corpus (param $off i32) (param $len i32) (result (ref $rope))
    (struct.new $leaf
      (local.get $len)
      (i32.const 0)
      (array.new_data $bytes $corpus (local.get $off) (local.get $len))
      (i32.const 0))
  )

  (func $leaf_from_patch (param $off i32) (param $len i32) (result (ref $rope))
    (struct.new $leaf
      (local.get $len)
      (i32.const 0)
      (array.new_data $bytes $patch_pool (local.get $off) (local.get $len))
      (i32.const 0))
  )

  ;; ==========================================================================
  ;; Core Rope Concatenation with small-leaf coalescing via array.copy
  ;; ==========================================================================
  (func $max_i32 (param $a i32) (param $b i32) (result i32)
    (select (local.get $a) (local.get $b) (i32.ge_s (local.get $a) (local.get $b)))
  )

  ;; Raw concatenation without automatic rebalancing (used inside rebalance)
  (func $concat_raw (param $l (ref $rope)) (param $r (ref $rope)) (result (ref $rope))
    (local $ll (ref $leaf))
    (local $rl (ref $leaf))
    (local $llen i32)
    (local $rlen i32)
    (local $total i32)
    (local $merged (ref $bytes))

    (local.set $llen (struct.get $rope $len (local.get $l)))
    (local.set $rlen (struct.get $rope $len (local.get $r)))
    (local.set $total (i32.add (local.get $llen) (local.get $rlen)))

    ;; Coalesce two adjacent small leaves (<= 24 bytes combined) via array.copy
    (if (i32.le_u (local.get $total) (i32.const 24))
      (then
        (block $not_both_leaves
          (block $is_left_leaf (result (ref $leaf))
            (br_on_cast $is_left_leaf (ref $rope) (ref $leaf) (local.get $l))
            (drop)
            (br $not_both_leaves)
          )
          (local.set $ll)
          (block $is_right_leaf (result (ref $leaf))
            (br_on_cast $is_right_leaf (ref $rope) (ref $leaf) (local.get $r))
            (drop)
            (br $not_both_leaves)
          )
          (local.set $rl)

          (local.set $merged (array.new_default $bytes (local.get $total)))
          (array.copy $bytes $bytes
            (local.get $merged) (i32.const 0)
            (struct.get $leaf $buf (local.get $ll))
            (struct.get $leaf $off (local.get $ll))
            (local.get $llen))
          (array.copy $bytes $bytes
            (local.get $merged) (local.get $llen)
            (struct.get $leaf $buf (local.get $rl))
            (struct.get $leaf $off (local.get $rl))
            (local.get $rlen))
          (return (struct.new $leaf
            (local.get $total)
            (i32.const 0)
            (local.get $merged)
            (i32.const 0)))
        )
      )
    )

    (struct.new $concat
      (local.get $total)
      (i32.add
        (call $max_i32
          (struct.get $rope $depth (local.get $l))
          (struct.get $rope $depth (local.get $r)))
        (i32.const 1))
      (local.get $l)
      (local.get $r))
  )

  ;; Nullable-safe concat with automatic rebalancing when depth > 14
  (func $concat_opt (param $l (ref null $rope)) (param $r (ref null $rope)) (result (ref null $rope))
    (local $ln (ref $rope))
    (local $rn (ref $rope))
    (local $res (ref $rope))

    (block $l_null
      (local.set $ln (br_on_null $l_null (local.get $l)))
      (block $r_null
        (local.set $rn (br_on_null $r_null (local.get $r)))
        (local.set $res (call $concat_raw (local.get $ln) (local.get $rn)))
        (if (i32.gt_s (struct.get $rope $depth (local.get $res)) (i32.const 14))
          (then
            (local.set $res (call $rebalance (local.get $res)))
          )
        )
        (return (local.get $res))
      )
      (return (local.get $ln))
    )
    (local.get $r)
  )

  ;; Non-null concat helper
  (func $concat (param $l (ref $rope)) (param $r (ref $rope)) (result (ref $rope))
    (local $res (ref $rope))
    (local.set $res (call $concat_raw (local.get $l) (local.get $r)))
    (if (i32.gt_s (struct.get $rope $depth (local.get $res)) (i32.const 14))
      (then
        (local.set $res (call $rebalance (local.get $res)))
      )
    )
    (local.get $res)
  )

  ;; ==========================================================================
  ;; Boehm-Atkinson-Plass Fibonacci Rope Rebalancing
  ;; ==========================================================================
  ;; Returns Fib(n + 2): fib_bound(0)=1, fib_bound(1)=2, fib_bound(2)=3, fib_bound(3)=5...
  (func $fib_bound (param $slot i32) (result i32)
    (local $a i32)
    (local $b i32)
    (local $t i32)
    (local $i i32)
    (local.set $a (i32.const 1))
    (local.set $b (i32.const 2))
    (loop $lp
      (if (i32.lt_s (local.get $i) (local.get $slot))
        (then
          (local.set $t (i32.add (local.get $a) (local.get $b)))
          (local.set $a (local.get $b))
          (local.set $b (local.get $t))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
    (local.get $a)
  )

  ;; Insert one leaf into the Fibonacci forest maintaining exact left-to-right order
  (func $forest_insert (param $forest (ref $rope_arr)) (param $leaf_node (ref $rope))
    (local $len i32)
    (local $slot i32)
    (local $i i32)
    (local $acc (ref null $rope))
    (local $cur (ref null $rope))
    (local $cur_nn (ref $rope))
    (local $acc_nn (ref $rope))
    (local $acc_len i32)

    (local.set $len (struct.get $rope $len (local.get $leaf_node)))

    ;; Find target slot where fib_bound(slot) <= len < fib_bound(slot + 1)
    (local.set $slot (i32.const 0))
    (loop $find_slot
      (if (i32.and
            (i32.lt_s (local.get $slot) (i32.const 27))
            (i32.ge_u (local.get $len) (call $fib_bound (i32.add (local.get $slot) (i32.const 1)))))
        (then
          (local.set $slot (i32.add (local.get $slot) (i32.const 1)))
          (br $find_slot)
        )
      )
    )

    ;; Merge all occupied slots 0..slot from right (0) to left (slot)
    (local.set $i (i32.const 0))
    (loop $drain
      (if (i32.le_s (local.get $i) (local.get $slot))
        (then
          (block $empty_slot
            (local.set $cur_nn
              (br_on_null $empty_slot (array.get $rope_arr (local.get $forest) (local.get $i))))
            (array.set $rope_arr (local.get $forest) (local.get $i) (ref.null $rope))
            (block $acc_was_null
              (local.set $acc_nn (br_on_null $acc_was_null (local.get $acc)))
              (local.set $acc (call $concat_raw (local.get $cur_nn) (local.get $acc_nn)))
              (br $empty_slot)
            )
            (local.set $acc (local.get $cur_nn))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $drain)
        )
      )
    )

    ;; Append the new rightmost leaf
    (local.set $acc_nn
      (block $done_append (result (ref $rope))
        (block $acc_empty
          (br $done_append
            (call $concat_raw
              (br_on_null $acc_empty (local.get $acc))
              (local.get $leaf_node)))
        )
        (local.get $leaf_node)
      ))

    ;; Bubble up into the proper Fibonacci slot
    (local.set $i (local.get $slot))
    (loop $bubble
      (local.set $acc_len (struct.get $rope $len (local.get $acc_nn)))
      (block $slot_vacant
        (local.set $cur_nn
          (br_on_null $slot_vacant (array.get $rope_arr (local.get $forest) (local.get $i))))
        (array.set $rope_arr (local.get $forest) (local.get $i) (ref.null $rope))
        (local.set $acc_nn (call $concat_raw (local.get $cur_nn) (local.get $acc_nn)))
        (local.set $acc_len (struct.get $rope $len (local.get $acc_nn)))
      )
      (if (i32.and
            (i32.lt_s (local.get $i) (i32.const 27))
            (i32.ge_u (local.get $acc_len) (call $fib_bound (i32.add (local.get $i) (i32.const 1)))))
        (then
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $bubble)
        )
      )
      ;; If slot i was somehow still occupied (cannot happen after clear), store now
      (array.set $rope_arr (local.get $forest) (local.get $i) (local.get $acc_nn))
    )
  )

  ;; Recursively collect all leaves in-order into the Fibonacci forest
  (func $rebalance_collect (param $forest (ref $rope_arr)) (param $node (ref $rope))
    (local $c (ref $concat))
    (local $lf (ref $leaf))
    (local.set $lf
      (block $is_leaf (result (ref $leaf))
        (br_on_cast $is_leaf (ref $rope) (ref $leaf) (local.get $node))
        (local.set $c (ref.cast (ref $concat)))
        (call $rebalance_collect (local.get $forest) (struct.get $concat $left (local.get $c)))
        (call $rebalance_collect (local.get $forest) (struct.get $concat $right (local.get $c)))
        (return)
      ))
    (call $forest_insert (local.get $forest) (local.get $lf))
  )

  ;; Rebalance an entire rope into an AVL/Fibonacci-balanced tree
  (func $rebalance (param $root (ref $rope)) (result (ref $rope))
    (local $forest (ref $rope_arr))
    (local $res (ref null $rope))
    (local $res_nn (ref $rope))
    (local $cur_nn (ref $rope))
    (local $i i32)

    (local.set $forest (array.new_default $rope_arr (i32.const 28)))
    (call $rebalance_collect (local.get $forest) (local.get $root))

    (local.set $i (i32.const 0))
    (loop $merge
      (if (i32.lt_s (local.get $i) (i32.const 28))
        (then
          (block $skip
            (local.set $cur_nn
              (br_on_null $skip (array.get $rope_arr (local.get $forest) (local.get $i))))
            (block $first
              (local.set $res_nn (br_on_null $first (local.get $res)))
              (local.set $res (call $concat_raw (local.get $cur_nn) (local.get $res_nn)))
              (br $skip)
            )
            (local.set $res (local.get $cur_nn))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $merge)
        )
      )
    )
    (ref.as_non_null (local.get $res))
  )

  ;; ==========================================================================
  ;; O(log n) Split, Substr, Insert, Delete, and CharAt
  ;; ==========================================================================
  (func $split (param $node (ref $rope)) (param $idx i32) (result (ref null $rope) (ref null $rope))
    (local $len i32)
    (local $lf (ref $leaf))
    (local $ct (ref $concat))
    (local $llen i32)
    (local $s1 (ref null $rope))
    (local $s2 (ref null $rope))

    (local.set $len (struct.get $rope $len (local.get $node)))
    (if (i32.le_s (local.get $idx) (i32.const 0))
      (then (return (ref.null $rope) (local.get $node)))
    )
    (if (i32.ge_s (local.get $idx) (local.get $len))
      (then (return (local.get $node) (ref.null $rope)))
    )

    (block $is_leaf (result (ref $leaf))
      (br_on_cast $is_leaf (ref $rope) (ref $leaf) (local.get $node))
      (local.set $ct (ref.cast (ref $concat)))
      (local.set $llen (struct.get $rope $len (struct.get $concat $left (local.get $ct))))
      (if (i32.eq (local.get $idx) (local.get $llen))
        (then
          (return
            (struct.get $concat $left (local.get $ct))
            (struct.get $concat $right (local.get $ct)))
        )
      )
      (if (i32.lt_s (local.get $idx) (local.get $llen))
        (then
          (call $split (struct.get $concat $left (local.get $ct)) (local.get $idx))
          (local.set $s2)
          (local.set $s1)
          (return
            (local.get $s1)
            (call $concat_opt (local.get $s2) (struct.get $concat $right (local.get $ct))))
        )
      )
      (call $split
        (struct.get $concat $right (local.get $ct))
        (i32.sub (local.get $idx) (local.get $llen)))
      (local.set $s2)
      (local.set $s1)
      (return
        (call $concat_opt (struct.get $concat $left (local.get $ct)) (local.get $s1))
        (local.get $s2))
    )
    (local.set $lf)
    (return
      (struct.new $leaf
        (local.get $idx)
        (i32.const 0)
        (struct.get $leaf $buf (local.get $lf))
        (struct.get $leaf $off (local.get $lf)))
      (struct.new $leaf
        (i32.sub (local.get $len) (local.get $idx))
        (i32.const 0)
        (struct.get $leaf $buf (local.get $lf))
        (i32.add (struct.get $leaf $off (local.get $lf)) (local.get $idx))))
  )

  (func $insert (param $doc (ref $rope)) (param $idx i32) (param $ins (ref $rope)) (result (ref $rope))
    (local $l (ref null $rope))
    (local $r (ref null $rope))
    (call $split (local.get $doc) (local.get $idx))
    (local.set $r)
    (local.set $l)
    (ref.as_non_null
      (call $concat_opt
        (call $concat_opt (local.get $l) (local.get $ins))
        (local.get $r)))
  )

  (func $delete (param $doc (ref $rope)) (param $start i32) (param $del_len i32) (result (ref $rope))
    (local $l (ref null $rope))
    (local $rest (ref null $rope))
    (local $rest_nn (ref $rope))
    (local $mid (ref null $rope))
    (local $r (ref null $rope))
    (local $res (ref null $rope))

    (if (i32.le_s (local.get $del_len) (i32.const 0))
      (then (return (local.get $doc)))
    )
    (call $split (local.get $doc) (local.get $start))
    (local.set $rest)
    (local.set $l)
    (block $no_rest
      (local.set $rest_nn (br_on_null $no_rest (local.get $rest)))
      (call $split (local.get $rest_nn) (local.get $del_len))
      (local.set $r)
      (local.set $mid)
      (local.set $res (call $concat_opt (local.get $l) (local.get $r)))
      (block $empty_result
        (return (br_on_null $empty_result (local.get $res)))
      )
      (return (local.get $doc))
    )
    (local.get $doc)
  )

  (func $substr (param $doc (ref $rope)) (param $start i32) (param $slen i32) (result (ref null $rope))
    (local $l (ref null $rope))
    (local $rest (ref null $rope))
    (local $rest_nn (ref $rope))
    (local $mid (ref null $rope))
    (local $r (ref null $rope))

    (call $split (local.get $doc) (local.get $start))
    (local.set $rest)
    (local.set $l)
    (block $none
      (local.set $rest_nn (br_on_null $none (local.get $rest)))
      (call $split (local.get $rest_nn) (local.get $slen))
      (local.set $r)
      (local.set $mid)
      (return (local.get $mid))
    )
    (ref.null $rope)
  )

  (func $char_at (param $node (ref $rope)) (param $idx i32) (result i32)
    (local $cur (ref $rope))
    (local $lf (ref $leaf))
    (local $ct (ref $concat))
    (local $llen i32)

    (local.set $cur (local.get $node))
    (loop $walk
      (block $is_leaf (result (ref $leaf))
        (br_on_cast $is_leaf (ref $rope) (ref $leaf) (local.get $cur))
        (local.set $ct (ref.cast (ref $concat)))
        (local.set $llen (struct.get $rope $len (struct.get $concat $left (local.get $ct))))
        (if (i32.lt_s (local.get $idx) (local.get $llen))
          (then
            (local.set $cur (struct.get $concat $left (local.get $ct)))
          )
          (else
            (local.set $idx (i32.sub (local.get $idx) (local.get $llen)))
            (local.set $cur (struct.get $concat $right (local.get $ct)))
          )
        )
        (br $walk)
      )
      (local.set $lf)
      (return
        (array.get_u $bytes
          (struct.get $leaf $buf (local.get $lf))
          (i32.add (struct.get $leaf $off (local.get $lf)) (local.get $idx))))
    )
    (i32.const 0)
  )

  ;; ==========================================================================
  ;; Flatten Rope to Contiguous (array (mut i8)) via array.copy
  ;; ==========================================================================
  (func $flatten_into (param $node (ref $rope)) (param $dst (ref $bytes)) (param $dst_off i32)
    (local $lf (ref $leaf))
    (local $ct (ref $concat))
    (local $llen i32)

    (block $is_leaf (result (ref $leaf))
      (br_on_cast $is_leaf (ref $rope) (ref $leaf) (local.get $node))
      (local.set $ct (ref.cast (ref $concat)))
      (local.set $llen (struct.get $rope $len (struct.get $concat $left (local.get $ct))))
      (call $flatten_into (struct.get $concat $left (local.get $ct)) (local.get $dst) (local.get $dst_off))
      (call $flatten_into
        (struct.get $concat $right (local.get $ct))
        (local.get $dst)
        (i32.add (local.get $dst_off) (local.get $llen)))
      (return)
    )
    (local.set $lf)
    (array.copy $bytes $bytes
      (local.get $dst)
      (local.get $dst_off)
      (struct.get $leaf $buf (local.get $lf))
      (struct.get $leaf $off (local.get $lf))
      (struct.get $leaf $len (local.get $lf)))
  )

  (func $flatten (param $node (ref $rope)) (result (ref $bytes))
    (local $out (ref $bytes))
    (local.set $out (array.new_default $bytes (struct.get $rope $len (local.get $node))))
    (call $flatten_into (local.get $node) (local.get $out) (i32.const 0))
    (local.get $out)
  )

  ;; ==========================================================================
  ;; Streaming Byte Fold using Typed Function References (call_ref)
  ;; ==========================================================================
  (func $fold_rope (param $node (ref $rope)) (param $acc i32) (param $cb (ref $fold_fn)) (result i32)
    (local $lf (ref $leaf))
    (local $ct (ref $concat))
    (local $buf (ref $bytes))
    (local $off i32)
    (local $end i32)

    (block $is_leaf (result (ref $leaf))
      (br_on_cast $is_leaf (ref $rope) (ref $leaf) (local.get $node))
      (local.set $ct (ref.cast (ref $concat)))
      (local.set $acc (call $fold_rope (struct.get $concat $left (local.get $ct)) (local.get $acc) (local.get $cb)))
      (return (call $fold_rope (struct.get $concat $right (local.get $ct)) (local.get $acc) (local.get $cb)))
    )
    (local.set $lf)
    (local.set $buf (struct.get $leaf $buf (local.get $lf)))
    (local.set $off (struct.get $leaf $off (local.get $lf)))
    (local.set $end (i32.add (local.get $off) (struct.get $leaf $len (local.get $lf))))
    (loop $bytes_lp
      (if (i32.lt_u (local.get $off) (local.get $end))
        (then
          (local.set $acc
            (call_ref $fold_fn
              (local.get $acc)
              (array.get_u $bytes (local.get $buf) (local.get $off))
              (local.get $cb)))
          (local.set $off (i32.add (local.get $off) (i32.const 1)))
          (br $bytes_lp)
        )
      )
    )
    (local.get $acc)
  )

  ;; Hash a flat byte array via call_ref (to verify flatten == fold_rope)
  (func $fold_bytes (param $buf (ref $bytes)) (param $acc i32) (param $cb (ref $fold_fn)) (result i32)
    (local $i i32)
    (local $n i32)
    (local.set $n (array.len (local.get $buf)))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (local.set $acc
            (call_ref $fold_fn
              (local.get $acc)
              (array.get_u $bytes (local.get $buf) (local.get $i))
              (local.get $cb)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
    (local.get $acc)
  )

  ;; Count occurrences of a pattern in a flattened byte array
  (func $count_matches (param $hay (ref $bytes)) (param $pat (ref $bytes)) (result i32)
    (local $hlen i32)
    (local $plen i32)
    (local $limit i32)
    (local $i i32)
    (local $j i32)
    (local $cnt i32)

    (local.set $hlen (array.len (local.get $hay)))
    (local.set $plen (array.len (local.get $pat)))
    (if (i32.or (i32.eq (local.get $plen) (i32.const 0)) (i32.gt_u (local.get $plen) (local.get $hlen)))
      (then (return (i32.const 0)))
    )
    (local.set $limit (i32.sub (local.get $hlen) (local.get $plen)))
    (loop $outer
      (if (i32.le_u (local.get $i) (local.get $limit))
        (then
          (local.set $j (i32.const 0))
          (block $mismatch
            (loop $inner
              (if (i32.lt_u (local.get $j) (local.get $plen))
                (then
                  (br_if $mismatch
                    (i32.ne
                      (array.get_u $bytes (local.get $hay) (i32.add (local.get $i) (local.get $j)))
                      (array.get_u $bytes (local.get $pat) (local.get $j))))
                  (local.set $j (i32.add (local.get $j) (i32.const 1)))
                  (br $inner)
                )
              )
            )
            (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $outer)
        )
      )
    )
    (local.get $cnt)
  )

  ;; Count total nodes in the rope tree
  (func $node_count (param $node (ref $rope)) (result i32)
    (local $ct (ref $concat))
    (block $is_leaf (result (ref $leaf))
      (br_on_cast $is_leaf (ref $rope) (ref $leaf) (local.get $node))
      (local.set $ct (ref.cast (ref $concat)))
      (return
        (i32.add
          (i32.const 1)
          (i32.add
            (call $node_count (struct.get $concat $left (local.get $ct)))
            (call $node_count (struct.get $concat $right (local.get $ct))))))
    )
    (drop)
    (i32.const 1)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Deterministic, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $doc (ref $rope))
    (local $bal (ref $rope))
    (local $snaps (ref $rope_arr))
    (local $snap_nn (ref $rope))
    (local $sub (ref null $rope))
    (local $sub_nn (ref $rope))
    (local $flat (ref $bytes))
    (local $p1 (ref $bytes))
    (local $p2 (ref $bytes))
    (local $p3 (ref $bytes))
    (local $rng i32)
    (local $iter i32)
    (local $op i32)
    (local $pos i32)
    (local $len i32)
    (local $patch_idx i32)
    (local $patch_off i32)
    (local $patch_len i32)
    (local $h i32)
    (local $h1 i32)
    (local $h2 i32)
    (local $q i32)

    ;; Build initial document from corpus chunks via array.new_data + concat
    (local.set $doc (call $leaf_from_corpus (i32.const 0) (i32.const 109)))
    (local.set $doc (call $concat (local.get $doc) (call $leaf_from_corpus (i32.const 109) (i32.const 74))))
    (local.set $doc (call $concat (local.get $doc) (call $leaf_from_corpus (i32.const 183) (i32.const 68))))
    (local.set $doc (call $concat (local.get $doc) (call $leaf_from_corpus (i32.const 251) (i32.const 112))))
    (local.set $doc (call $concat (local.get $doc) (call $leaf_from_corpus (i32.const 363) (i32.const 69))))
    (local.set $doc (call $concat (local.get $doc) (call $leaf_from_corpus (i32.const 432) (i32.const 56))))
    (local.set $doc (call $concat (local.get $doc) (call $leaf_from_corpus (i32.const 488) (i32.const 73))))

    ;; Retain 16 immutable historical snapshots across the edit session
    (local.set $snaps (array.new_default $rope_arr (i32.const 16)))
    (array.set $rope_arr (local.get $snaps) (i32.const 0) (local.get $doc))

    (local.set $rng (i32.const 0x243f6a88))
    (local.set $h (i32.const 2166136261))

    ;; Execute 640 deterministic rope editing operations
    (local.set $iter (i32.const 0))
    (loop $edit_loop
      (if (i32.lt_u (local.get $iter) (i32.const 640))
        (then
          (local.set $rng (call $xorshift32 (local.get $rng)))
          (local.set $len (struct.get $rope $len (local.get $doc)))
          (local.set $op (i32.and (local.get $rng) (i32.const 7)))

          (if (i32.lt_u (local.get $op) (i32.const 3))
            (then
              ;; INSERT a patch slice at pseudo-random position
              (local.set $rng (call $xorshift32 (local.get $rng)))
              (local.set $pos (i32.rem_u (local.get $rng) (i32.add (local.get $len) (i32.const 1))))
              (local.set $patch_idx (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 7)))
              (local.set $patch_off (i32.mul (local.get $patch_idx) (i32.const 19)))
              (local.set $patch_len (i32.add (i32.const 11) (i32.and (local.get $rng) (i32.const 7))))
              ;; Cap total document size to ~6 KiB so edits stay bounded and fast
              (if (i32.lt_u (local.get $len) (i32.const 6144))
                (then
                  (local.set $doc
                    (call $insert
                      (local.get $doc)
                      (local.get $pos)
                      (call $leaf_from_patch (local.get $patch_off) (local.get $patch_len))))
                )
                (else
                  (local.set $doc (call $delete (local.get $doc) (local.get $pos) (i32.const 48)))
                )
              )
            )
            (else
              (if (i32.lt_u (local.get $op) (i32.const 5))
                (then
                  ;; DELETE a slice when document is large enough
                  (if (i32.gt_u (local.get $len) (i32.const 256))
                    (then
                      (local.set $rng (call $xorshift32 (local.get $rng)))
                      (local.set $pos (i32.rem_u (local.get $rng) (i32.sub (local.get $len) (i32.const 32))))
                      (local.set $patch_len (i32.add (i32.const 8) (i32.and (i32.shr_u (local.get $rng) (i32.const 5)) (i32.const 31))))
                      (local.set $doc (call $delete (local.get $doc) (local.get $pos) (local.get $patch_len)))
                    )
                  )
                )
                (else
                  (if (i32.eq (local.get $op) (i32.const 5))
                    (then
                      ;; SUBSTR + copy-paste splice (duplicate a substring elsewhere)
                      (if (i32.and (i32.gt_u (local.get $len) (i32.const 96)) (i32.lt_u (local.get $len) (i32.const 5600)))
                        (then
                          (local.set $rng (call $xorshift32 (local.get $rng)))
                          (local.set $pos (i32.rem_u (local.get $rng) (i32.sub (local.get $len) (i32.const 40))))
                          (local.set $patch_len (i32.add (i32.const 12) (i32.and (local.get $rng) (i32.const 31))))
                          (local.set $sub (call $substr (local.get $doc) (local.get $pos) (local.get $patch_len)))
                          (block $no_sub
                            (local.set $sub_nn (br_on_null $no_sub (local.get $sub)))
                            (local.set $rng (call $xorshift32 (local.get $rng)))
                            (local.set $pos (i32.rem_u (local.get $rng) (i32.add (local.get $len) (i32.const 1))))
                            (local.set $doc (call $insert (local.get $doc) (local.get $pos) (local.get $sub_nn)))
                          )
                        )
                      )
                    )
                    (else
                      ;; Spot char_at queries + occasional explicit rebalance
                      (local.set $q (i32.const 0))
                      (loop $spot_q
                        (if (i32.lt_u (local.get $q) (i32.const 8))
                          (then
                            (local.set $rng (call $xorshift32 (local.get $rng)))
                            (local.set $pos (i32.rem_u (local.get $rng) (local.get $len)))
                            (local.set $h
                              (call $fnv_step (local.get $h) (call $char_at (local.get $doc) (local.get $pos))))
                            (local.set $q (i32.add (local.get $q) (i32.const 1)))
                            (br $spot_q)
                          )
                        )
                      )
                      (if (i32.eq (local.get $op) (i32.const 7))
                        (then
                          (local.set $doc (call $rebalance (local.get $doc)))
                        )
                      )
                    )
                  )
                )
              )
            )
          )

          ;; Periodically capture immutable snapshot
          (if (i32.eq (i32.rem_u (local.get $iter) (i32.const 40)) (i32.const 39))
            (then
              (array.set $rope_arr
                (local.get $snaps)
                (i32.and (i32.div_u (local.get $iter) (i32.const 40)) (i32.const 15))
                (local.get $doc))
            )
          )

          (local.set $iter (i32.add (local.get $iter) (i32.const 1)))
          (br $edit_loop)
        )
      )
    )

    ;; Verify rebalance preserves byte-for-byte content and flatten matches fold_rope
    (local.set $bal (call $rebalance (local.get $doc)))
    (local.set $h1 (call $fold_rope (local.get $doc) (i32.const 2166136261) (ref.func $fnv_step)))
    (local.set $h2 (call $fold_rope (local.get $bal) (i32.const 2166136261) (ref.func $fnv_step)))
    (if (i32.ne (local.get $h1) (local.get $h2)) (then (unreachable)))
    (local.set $flat (call $flatten (local.get $bal)))
    (if (i32.ne (local.get $h2) (call $fold_bytes (local.get $flat) (i32.const 2166136261) (ref.func $fnv_step)))
      (then (unreachable)))

    ;; Mix tree invariants and flattened hash
    (local.set $h (call $fnv_step (local.get $h) (local.get $h1)))
    (local.set $h (call $fnv_step (local.get $h) (struct.get $rope $len (local.get $bal))))
    (local.set $h (call $fnv_step (local.get $h) (struct.get $rope $depth (local.get $bal))))
    (local.set $h (call $fnv_step (local.get $h) (call $node_count (local.get $bal))))

    ;; Search flattened final document for known substrings
    (local.set $p1 (array.new_data $bytes $pat_rope (i32.const 0) (i32.const 4)))
    (local.set $p2 (array.new_data $bytes $pat_copy (i32.const 0) (i32.const 4)))
    (local.set $p3 (array.new_data $bytes $pat_leaf (i32.const 0) (i32.const 4)))
    (local.set $h (call $fnv_step (local.get $h) (call $count_matches (local.get $flat) (local.get $p1))))
    (local.set $h (call $fnv_step (local.get $h) (call $count_matches (local.get $flat) (local.get $p2))))
    (local.set $h (call $fnv_step (local.get $h) (call $count_matches (local.get $flat) (local.get $p3))))

    ;; Fold & flatten all 16 historical immutable snapshots via second call_ref callback
    (local.set $iter (i32.const 0))
    (loop $snap_loop
      (if (i32.lt_u (local.get $iter) (i32.const 16))
        (then
          (block $null_snap
            (local.set $snap_nn
              (br_on_null $null_snap (array.get $rope_arr (local.get $snaps) (local.get $iter))))
            (local.set $h
              (call $fold_rope (local.get $snap_nn) (local.get $h) (ref.func $rot_mix_step)))
            (local.set $flat (call $flatten (local.get $snap_nn)))
            (local.set $h
              (call $fnv_step (local.get $h)
                (call $fold_bytes (local.get $flat) (i32.const 2166136261) (ref.func $fnv_step))))
          )
          (local.set $iter (i32.add (local.get $iter) (i32.const 1)))
          (br $snap_loop)
        )
      )
    )

    (local.get $h)
  )
)
