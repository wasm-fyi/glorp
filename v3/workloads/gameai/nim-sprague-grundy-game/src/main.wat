(module
  ;; ===========================================================================
  ;; Impartial Game Sprague-Grundy Nimber Solver (Wasm 3.0 WAT)
  ;;
  ;; Uses Wasm 3.0 features:
  ;;   - gc: struct/array types for DAG nodes, memo tables, compound positions
  ;;   - typed-function-references: polymorphic rule dispatch via call_ref
  ;;   - tail-call: return_call for mex bitset scanning, XOR-zero move search,
  ;;     and Grundy table evaluation
  ;;
  ;; Solves 4 classic impartial combinatorial game families:
  ;;   0) Subtraction game S = {1, 3, 4, 7}
  ;;   1) Kayles (remove 1 or 2 adjacent pins, splitting into subgames)
  ;;   2) Grundy's game (split heap into two strictly unequal heaps)
  ;;   3) Procedural acyclic DAG game (256 states, variable out-degree)
  ;; Then evaluates 128 compound disjunctive-sum games across all 4 families,
  ;; computing exact nim-sums and identifying winning XOR-zero moves.
  ;; ===========================================================================

  ;; GC array and struct types
  (type $I32Arr (array (mut i32)))
  (type $DagNode (struct
    (field $id i32)
    (field $edges (ref $I32Arr))
    (field $grundy (mut i32))
  ))
  (type $DagArr (array (mut (ref null $DagNode))))

  (type $GameTable (struct
    (field $kind i32)
    (field $size i32)
    (field $memo (ref $I32Arr))
  ))

  (type $CompoundPos (struct
    (field $kinds (ref $I32Arr))
    (field $states (ref $I32Arr))
    (field $nim_sum (mut i32))
    (field $win_comp (mut i32))
    (field $win_move (mut i32))
  ))

  ;; Typed function reference for computing Grundy(n) given memo table
  (type $GrundyRule (func (param i32 (ref $I32Arr)) (result i32)))
  ;; Typed function reference for finding a winning move from state n with target nimber
  (type $WinMoveRule (func (param i32 i32 (ref $I32Arr)) (result i32)))

  ;; Function reference tables
  (table $grundy_rules 3 (ref null $GrundyRule))
  (elem (table $grundy_rules) (i32.const 0) (ref $GrundyRule)
    (ref.func $rule_subtraction)
    (ref.func $rule_kayles)
    (ref.func $rule_grundy_split)
  )

  (table $win_rules 3 (ref null $WinMoveRule))
  (elem (table $win_rules) (i32.const 0) (ref $WinMoveRule)
    (ref.func $win_subtraction)
    (ref.func $win_kayles)
    (ref.func $win_grundy_split)
  )

  ;; ---------------------------------------------------------------------------
  ;; Tail-recursive mex (minimum excluded value) on a 128-bit bitset (lo, hi)
  ;; ---------------------------------------------------------------------------
  (func $mex_scan_tail (param $bits i64) (param $idx i32) (result i32)
    (if (i64.eqz (i64.and (local.get $bits) (i64.const 1)))
      (then (return (local.get $idx)))
    )
    (return_call $mex_scan_tail
      (i64.shr_u (local.get $bits) (i64.const 1))
      (i32.add (local.get $idx) (i32.const 1)))
  )

  (func $mex128 (param $lo i64) (param $hi i64) (result i32)
    (if (i64.ne (local.get $lo) (i64.const -1))
      (then (return_call $mex_scan_tail (local.get $lo) (i32.const 0)))
    )
    (return_call $mex_scan_tail (local.get $hi) (i32.const 64))
  )

  ;; Helper: set bit k in (lo, hi) -> returns updated (lo, hi) via multi-value
  (func $bitset_set (param $lo i64) (param $hi i64) (param $k i32) (result i64 i64)
    (if (i32.lt_u (local.get $k) (i32.const 64))
      (then
        (return
          (i64.or (local.get $lo) (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $k))))
          (local.get $hi))
      )
    )
    (if (i32.lt_u (local.get $k) (i32.const 128))
      (then
        (return
          (local.get $lo)
          (i64.or (local.get $hi) (i64.shl (i64.const 1) (i64.extend_i32_u (i32.sub (local.get $k) (i32.const 64))))))
      )
    )
    (return (local.get $lo) (local.get $hi))
  )

  ;; ---------------------------------------------------------------------------
  ;; Rule 0: Subtraction game with take-set S = {1, 3, 4, 7}
  ;; ---------------------------------------------------------------------------
  (func $rule_subtraction (type $GrundyRule) (param $n i32) (param $memo (ref $I32Arr)) (result i32)
    (local $lo i64)
    (local $hi i64)
    (local $g i32)
    (local.set $lo (i64.const 0))
    (local.set $hi (i64.const 0))

    (if (i32.ge_s (local.get $n) (i32.const 1))
      (then
        (local.set $g (array.get $I32Arr (local.get $memo) (i32.sub (local.get $n) (i32.const 1))))
        (call $bitset_set (local.get $lo) (local.get $hi) (local.get $g))
        (local.set $hi)
        (local.set $lo)
      )
    )
    (if (i32.ge_s (local.get $n) (i32.const 3))
      (then
        (local.set $g (array.get $I32Arr (local.get $memo) (i32.sub (local.get $n) (i32.const 3))))
        (call $bitset_set (local.get $lo) (local.get $hi) (local.get $g))
        (local.set $hi)
        (local.set $lo)
      )
    )
    (if (i32.ge_s (local.get $n) (i32.const 4))
      (then
        (local.set $g (array.get $I32Arr (local.get $memo) (i32.sub (local.get $n) (i32.const 4))))
        (call $bitset_set (local.get $lo) (local.get $hi) (local.get $g))
        (local.set $hi)
        (local.set $lo)
      )
    )
    (if (i32.ge_s (local.get $n) (i32.const 7))
      (then
        (local.set $g (array.get $I32Arr (local.get $memo) (i32.sub (local.get $n) (i32.const 7))))
        (call $bitset_set (local.get $lo) (local.get $hi) (local.get $g))
        (local.set $hi)
        (local.set $lo)
      )
    )
    (return_call $mex128 (local.get $lo) (local.get $hi))
  )

  (func $win_subtraction (type $WinMoveRule) (param $n i32) (param $target i32) (param $memo (ref $I32Arr)) (result i32)
    (if (i32.ge_s (local.get $n) (i32.const 1))
      (then
        (if (i32.eq (array.get $I32Arr (local.get $memo) (i32.sub (local.get $n) (i32.const 1))) (local.get $target))
          (then (return (i32.sub (local.get $n) (i32.const 1))))
        )
      )
    )
    (if (i32.ge_s (local.get $n) (i32.const 3))
      (then
        (if (i32.eq (array.get $I32Arr (local.get $memo) (i32.sub (local.get $n) (i32.const 3))) (local.get $target))
          (then (return (i32.sub (local.get $n) (i32.const 3))))
        )
      )
    )
    (if (i32.ge_s (local.get $n) (i32.const 4))
      (then
        (if (i32.eq (array.get $I32Arr (local.get $memo) (i32.sub (local.get $n) (i32.const 4))) (local.get $target))
          (then (return (i32.sub (local.get $n) (i32.const 4))))
        )
      )
    )
    (if (i32.ge_s (local.get $n) (i32.const 7))
      (then
        (if (i32.eq (array.get $I32Arr (local.get $memo) (i32.sub (local.get $n) (i32.const 7))) (local.get $target))
          (then (return (i32.sub (local.get $n) (i32.const 7))))
        )
      )
    )
    (i32.const -1)
  )

  ;; ---------------------------------------------------------------------------
  ;; Rule 1: Kayles (remove 1 or 2 adjacent pins -> split into a + b)
  ;; ---------------------------------------------------------------------------
  (func $rule_kayles (type $GrundyRule) (param $n i32) (param $memo (ref $I32Arr)) (result i32)
    (local $lo i64)
    (local $hi i64)
    (local $a i32)
    (local $b i32)
    (local $g i32)
    (local.set $lo (i64.const 0))
    (local.set $hi (i64.const 0))

    ;; Remove 1 pin: splits n into (a, n - 1 - a) for a = 0 .. (n-1)/2
    (if (i32.ge_s (local.get $n) (i32.const 1))
      (then
        (local.set $a (i32.const 0))
        (block $d1
          (loop $l1
            (local.set $b (i32.sub (i32.sub (local.get $n) (i32.const 1)) (local.get $a)))
            (br_if $d1 (i32.gt_s (local.get $a) (local.get $b)))
            (local.set $g
              (i32.xor
                (array.get $I32Arr (local.get $memo) (local.get $a))
                (array.get $I32Arr (local.get $memo) (local.get $b))))
            (call $bitset_set (local.get $lo) (local.get $hi) (local.get $g))
            (local.set $hi)
            (local.set $lo)
            (local.set $a (i32.add (local.get $a) (i32.const 1)))
            (br $l1)
          )
        )
      )
    )

    ;; Remove 2 adjacent pins: splits n into (a, n - 2 - a) for a = 0 .. (n-2)/2
    (if (i32.ge_s (local.get $n) (i32.const 2))
      (then
        (local.set $a (i32.const 0))
        (block $d2
          (loop $l2
            (local.set $b (i32.sub (i32.sub (local.get $n) (i32.const 2)) (local.get $a)))
            (br_if $d2 (i32.gt_s (local.get $a) (local.get $b)))
            (local.set $g
              (i32.xor
                (array.get $I32Arr (local.get $memo) (local.get $a))
                (array.get $I32Arr (local.get $memo) (local.get $b))))
            (call $bitset_set (local.get $lo) (local.get $hi) (local.get $g))
            (local.set $hi)
            (local.set $lo)
            (local.set $a (i32.add (local.get $a) (i32.const 1)))
            (br $l2)
          )
        )
      )
    )
    (return_call $mex128 (local.get $lo) (local.get $hi))
  )

  (func $win_kayles (type $WinMoveRule) (param $n i32) (param $target i32) (param $memo (ref $I32Arr)) (result i32)
    (local $a i32)
    (local $b i32)
    (local $g i32)
    (if (i32.ge_s (local.get $n) (i32.const 1))
      (then
        (local.set $a (i32.const 0))
        (block $d1
          (loop $l1
            (local.set $b (i32.sub (i32.sub (local.get $n) (i32.const 1)) (local.get $a)))
            (br_if $d1 (i32.gt_s (local.get $a) (local.get $b)))
            (local.set $g
              (i32.xor
                (array.get $I32Arr (local.get $memo) (local.get $a))
                (array.get $I32Arr (local.get $memo) (local.get $b))))
            (if (i32.eq (local.get $g) (local.get $target))
              (then (return (i32.or (i32.shl (i32.const 1) (i32.const 16)) (i32.or (i32.shl (local.get $a) (i32.const 8)) (local.get $b)))))
            )
            (local.set $a (i32.add (local.get $a) (i32.const 1)))
            (br $l1)
          )
        )
      )
    )
    (if (i32.ge_s (local.get $n) (i32.const 2))
      (then
        (local.set $a (i32.const 0))
        (block $d2
          (loop $l2
            (local.set $b (i32.sub (i32.sub (local.get $n) (i32.const 2)) (local.get $a)))
            (br_if $d2 (i32.gt_s (local.get $a) (local.get $b)))
            (local.set $g
              (i32.xor
                (array.get $I32Arr (local.get $memo) (local.get $a))
                (array.get $I32Arr (local.get $memo) (local.get $b))))
            (if (i32.eq (local.get $g) (local.get $target))
              (then (return (i32.or (i32.shl (i32.const 2) (i32.const 16)) (i32.or (i32.shl (local.get $a) (i32.const 8)) (local.get $b)))))
            )
            (local.set $a (i32.add (local.get $a) (i32.const 1)))
            (br $l2)
          )
        )
      )
    )
    (i32.const -1)
  )

  ;; ---------------------------------------------------------------------------
  ;; Rule 2: Grundy's Game (split heap n into strictly unequal a < b, a+b=n)
  ;; ---------------------------------------------------------------------------
  (func $rule_grundy_split (type $GrundyRule) (param $n i32) (param $memo (ref $I32Arr)) (result i32)
    (local $lo i64)
    (local $hi i64)
    (local $a i32)
    (local $b i32)
    (local $g i32)
    (local.set $lo (i64.const 0))
    (local.set $hi (i64.const 0))

    (local.set $a (i32.const 1))
    (block $done
      (loop $lp
        (local.set $b (i32.sub (local.get $n) (local.get $a)))
        (br_if $done (i32.ge_s (local.get $a) (local.get $b)))
        (local.set $g
          (i32.xor
            (array.get $I32Arr (local.get $memo) (local.get $a))
            (array.get $I32Arr (local.get $memo) (local.get $b))))
        (call $bitset_set (local.get $lo) (local.get $hi) (local.get $g))
        (local.set $hi)
        (local.set $lo)
        (local.set $a (i32.add (local.get $a) (i32.const 1)))
        (br $lp)
      )
    )
    (return_call $mex128 (local.get $lo) (local.get $hi))
  )

  (func $win_grundy_split (type $WinMoveRule) (param $n i32) (param $target i32) (param $memo (ref $I32Arr)) (result i32)
    (local $a i32)
    (local $b i32)
    (local $g i32)
    (local.set $a (i32.const 1))
    (block $done
      (loop $lp
        (local.set $b (i32.sub (local.get $n) (local.get $a)))
        (br_if $done (i32.ge_s (local.get $a) (local.get $b)))
        (local.set $g
          (i32.xor
            (array.get $I32Arr (local.get $memo) (local.get $a))
            (array.get $I32Arr (local.get $memo) (local.get $b))))
        (if (i32.eq (local.get $g) (local.get $target))
          (then (return (i32.or (i32.shl (local.get $a) (i32.const 8)) (local.get $b))))
        )
        (local.set $a (i32.add (local.get $a) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.const -1)
  )

  ;; ---------------------------------------------------------------------------
  ;; Populate a GameTable via tail-recursive fill using call_ref $GrundyRule
  ;; ---------------------------------------------------------------------------
  (func $fill_table_tail (param $idx i32) (param $limit i32) (param $fn (ref $GrundyRule)) (param $memo (ref $I32Arr))
    (if (i32.ge_s (local.get $idx) (local.get $limit))
      (then (return))
    )
    (array.set $I32Arr
      (local.get $memo)
      (local.get $idx)
      (call_ref $GrundyRule (local.get $idx) (local.get $memo) (local.get $fn)))
    (return_call $fill_table_tail
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $limit)
      (local.get $fn)
      (local.get $memo))
  )

  (func $build_game_table (param $kind i32) (param $size i32) (result (ref $GameTable))
    (local $memo (ref $I32Arr))
    (local $fn (ref $GrundyRule))
    (local.set $memo (array.new $I32Arr (i32.const 0) (local.get $size)))
    (local.set $fn (ref.as_non_null (table.get $grundy_rules (local.get $kind))))
    (call $fill_table_tail (i32.const 0) (local.get $size) (local.get $fn) (local.get $memo))
    (struct.new $GameTable (local.get $kind) (local.get $size) (local.get $memo))
  )

  ;; ---------------------------------------------------------------------------
  ;; Deterministic SplitMix64 step
  ;; ---------------------------------------------------------------------------
  (func $splitmix (param $s i64) (result i64 i64)
    (local $ns i64)
    (local $z i64)
    (local.set $ns (i64.add (local.get $s) (i64.const 0x9e3779b97f4a7c15)))
    (local.set $z (local.get $ns))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (local.set $z (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31))))
    (return (local.get $ns) (local.get $z))
  )

  ;; ---------------------------------------------------------------------------
  ;; Build a 256-node impartial game DAG (all edges go u -> v with v < u)
  ;; ---------------------------------------------------------------------------
  (func $build_dag (param $num_nodes i32) (param $seed i64) (result (ref $DagArr))
    (local $nodes (ref $DagArr))
    (local $u i32)
    (local $deg i32)
    (local $edges (ref $I32Arr))
    (local $e i32)
    (local $v i32)
    (local $r i64)

    (local.set $nodes (array.new $DagArr (ref.null $DagNode) (local.get $num_nodes)))
    (local.set $u (i32.const 0))
    (block $done_u
      (loop $lp_u
        (br_if $done_u (i32.ge_s (local.get $u) (local.get $num_nodes)))
        (local.set $edges
          (if (result (ref $I32Arr)) (i32.eqz (local.get $u))
            (then
              (array.new $I32Arr (i32.const 0) (i32.const 0))
            )
            (else
              (call $splitmix (local.get $seed))
              (local.set $r)
              (local.set $seed)
              ;; out-degree in 1..8 capped at u
              (local.set $deg (i32.add (i32.wrap_i64 (i64.and (local.get $r) (i64.const 7))) (i32.const 1)))
              (if (i32.gt_s (local.get $deg) (local.get $u))
                (then (local.set $deg (local.get $u)))
              )
              (local.set $edges (array.new $I32Arr (i32.const 0) (local.get $deg)))
              (local.set $e (i32.const 0))
              (block $done_e
                (loop $lp_e
                  (br_if $done_e (i32.ge_s (local.get $e) (local.get $deg)))
                  (call $splitmix (local.get $seed))
                  (local.set $r)
                  (local.set $seed)
                  ;; Pick destination v in [max(0, u - 28), u - 1] to create rich nimber DAG
                  (local.set $v (i32.rem_u (i32.wrap_i64 (local.get $r)) (local.get $u)))
                  (if (i32.gt_s (local.get $u) (i32.const 28))
                    (then
                      (if (i64.eqz (i64.and (local.get $r) (i64.const 0x100)))
                        (then
                          (local.set $v
                            (i32.sub (local.get $u)
                              (i32.add (i32.rem_u (i32.wrap_i64 (i64.shr_u (local.get $r) (i64.const 16))) (i32.const 28)) (i32.const 1))))
                        )
                      )
                    )
                  )
                  (array.set $I32Arr (local.get $edges) (local.get $e) (local.get $v))
                  (local.set $e (i32.add (local.get $e) (i32.const 1)))
                  (br $lp_e)
                )
              )
              (local.get $edges)
            )
          )
        )
        (array.set $DagArr
          (local.get $nodes)
          (local.get $u)
          (struct.new $DagNode (local.get $u) (local.get $edges) (i32.const -1)))
        (local.set $u (i32.add (local.get $u) (i32.const 1)))
        (br $lp_u)
      )
    )
    (local.get $nodes)
  )

  ;; Memoized DFS Grundy solver on $DagArr
  (func $dag_grundy (param $nodes (ref $DagArr)) (param $u i32) (result i32)
    (local $node (ref $DagNode))
    (local $cached i32)
    (local $edges (ref $I32Arr))
    (local $len i32)
    (local $i i32)
    (local $lo i64)
    (local $hi i64)
    (local $g i32)

    (local.set $node (ref.as_non_null (array.get $DagArr (local.get $nodes) (local.get $u))))
    (local.set $cached (struct.get $DagNode $grundy (local.get $node)))
    (if (i32.ge_s (local.get $cached) (i32.const 0))
      (then (return (local.get $cached)))
    )

    (local.set $edges (struct.get $DagNode $edges (local.get $node)))
    (local.set $len (array.len (local.get $edges)))
    (local.set $lo (i64.const 0))
    (local.set $hi (i64.const 0))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $len)))
        (local.set $g (call $dag_grundy (local.get $nodes) (array.get $I32Arr (local.get $edges) (local.get $i))))
        (call $bitset_set (local.get $lo) (local.get $hi) (local.get $g))
        (local.set $hi)
        (local.set $lo)
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.set $g (call $mex128 (local.get $lo) (local.get $hi)))
    (struct.set $DagNode $grundy (local.get $node) (local.get $g))
    (local.get $g)
  )

  (func $win_dag (param $nodes (ref $DagArr)) (param $u i32) (param $target i32) (result i32)
    (local $node (ref $DagNode))
    (local $edges (ref $I32Arr))
    (local $len i32)
    (local $i i32)
    (local $v i32)
    (local.set $node (ref.as_non_null (array.get $DagArr (local.get $nodes) (local.get $u))))
    (local.set $edges (struct.get $DagNode $edges (local.get $node)))
    (local.set $len (array.len (local.get $edges)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $len)))
        (local.set $v (array.get $I32Arr (local.get $edges) (local.get $i)))
        (if (i32.eq (struct.get $DagNode $grundy (ref.as_non_null (array.get $DagArr (local.get $nodes) (local.get $v)))) (local.get $target))
          (then (return (local.get $v)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.const -1)
  )

  ;; ---------------------------------------------------------------------------
  ;; Tail-recursive winning XOR-zero move finder across compound game components
  ;; ---------------------------------------------------------------------------
  (func $find_win_move_tail
    (param $pos (ref $CompoundPos))
    (param $comp i32)
    (param $nim_sum i32)
    (param $t_sub (ref $GameTable))
    (param $t_kay (ref $GameTable))
    (param $t_gdy (ref $GameTable))
    (param $dag (ref $DagArr))
    (result i32)
    (local $kinds (ref $I32Arr))
    (local $states (ref $I32Arr))
    (local $kind i32)
    (local $st i32)
    (local $cur_g i32)
    (local $target i32)
    (local $mv i32)
    (local $memo (ref $I32Arr))
    (local $wfn (ref $WinMoveRule))

    (local.set $kinds (struct.get $CompoundPos $kinds (local.get $pos)))
    (if (i32.ge_s (local.get $comp) (array.len (local.get $kinds)))
      (then (return (i32.const -1)))
    )

    (local.set $states (struct.get $CompoundPos $states (local.get $pos)))
    (local.set $kind (array.get $I32Arr (local.get $kinds) (local.get $comp)))
    (local.set $st (array.get $I32Arr (local.get $states) (local.get $comp)))

    (if (i32.eq (local.get $kind) (i32.const 3))
      (then
        (local.set $cur_g (struct.get $DagNode $grundy (ref.as_non_null (array.get $DagArr (local.get $dag) (local.get $st)))))
        (local.set $target (i32.xor (local.get $nim_sum) (local.get $cur_g)))
        (if (i32.lt_s (local.get $target) (local.get $cur_g))
          (then
            (local.set $mv (call $win_dag (local.get $dag) (local.get $st) (local.get $target)))
            (if (i32.ge_s (local.get $mv) (i32.const 0))
              (then
                (struct.set $CompoundPos $win_comp (local.get $pos) (local.get $comp))
                (struct.set $CompoundPos $win_move (local.get $pos) (local.get $mv))
                (return (local.get $comp))
              )
            )
          )
        )
      )
      (else
        (local.set $memo
          (if (result (ref $I32Arr)) (i32.eq (local.get $kind) (i32.const 0))
            (then (struct.get $GameTable $memo (local.get $t_sub)))
            (else
              (if (result (ref $I32Arr)) (i32.eq (local.get $kind) (i32.const 1))
                (then (struct.get $GameTable $memo (local.get $t_kay)))
                (else (struct.get $GameTable $memo (local.get $t_gdy)))
              )
            )
          )
        )
        (local.set $cur_g (array.get $I32Arr (local.get $memo) (local.get $st)))
        (local.set $target (i32.xor (local.get $nim_sum) (local.get $cur_g)))
        (if (i32.lt_s (local.get $target) (local.get $cur_g))
          (then
            (local.set $wfn (ref.as_non_null (table.get $win_rules (local.get $kind))))
            (local.set $mv (call_ref $WinMoveRule (local.get $st) (local.get $target) (local.get $memo) (local.get $wfn)))
            (if (i32.ge_s (local.get $mv) (i32.const 0))
              (then
                (struct.set $CompoundPos $win_comp (local.get $pos) (local.get $comp))
                (struct.set $CompoundPos $win_move (local.get $pos) (local.get $mv))
                (return (local.get $comp))
              )
            )
          )
        )
      )
    )

    (return_call $find_win_move_tail
      (local.get $pos)
      (i32.add (local.get $comp) (i32.const 1))
      (local.get $nim_sum)
      (local.get $t_sub)
      (local.get $t_kay)
      (local.get $t_gdy)
      (local.get $dag))
  )

  ;; FNV-1a 64-bit mix
  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211))
  )

  ;; ---------------------------------------------------------------------------
  ;; Exported pure idempotent benchmark() -> u64
  ;; ---------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $t_sub (ref $GameTable))
    (local $t_kay (ref $GameTable))
    (local $t_gdy (ref $GameTable))
    (local $dag (ref $DagArr))
    (local $h i64)
    (local $seed i64)
    (local $r i64)
    (local $i i32)
    (local $g i32)
    (local $round i32)
    (local $num_comp i32)
    (local $kinds (ref $I32Arr))
    (local $states (ref $I32Arr))
    (local $c i32)
    (local $k i32)
    (local $st i32)
    (local $nim i32)
    (local $pos (ref $CompoundPos))
    (local $found i32)

    (local.set $h (i64.const 14695981039346656037))
    (local.set $seed (i64.const 0x51a9c3d7e4b208f1))

    ;; 1. Compute exact Grundy tables for Subtraction(256), Kayles(192), Grundy's Game(192)
    (local.set $t_sub (call $build_game_table (i32.const 0) (i32.const 256)))
    (local.set $t_kay (call $build_game_table (i32.const 1) (i32.const 192)))
    (local.set $t_gdy (call $build_game_table (i32.const 2) (i32.const 192)))

    ;; Hash Grundy tables
    (local.set $i (i32.const 0))
    (block $d_sub
      (loop $l_sub
        (br_if $d_sub (i32.ge_s (local.get $i) (i32.const 256)))
        (local.set $h (call $fnv_mix (local.get $h)
          (i64.extend_i32_u (array.get $I32Arr (struct.get $GameTable $memo (local.get $t_sub)) (local.get $i)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l_sub)
      )
    )
    (local.set $i (i32.const 0))
    (block $d_kg
      (loop $l_kg
        (br_if $d_kg (i32.ge_s (local.get $i) (i32.const 192)))
        (local.set $h (call $fnv_mix (local.get $h)
          (i64.extend_i32_u (array.get $I32Arr (struct.get $GameTable $memo (local.get $t_kay)) (local.get $i)))))
        (local.set $h (call $fnv_mix (local.get $h)
          (i64.extend_i32_u (array.get $I32Arr (struct.get $GameTable $memo (local.get $t_gdy)) (local.get $i)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l_kg)
      )
    )

    ;; 2. Build & solve 256-node impartial game DAG with memoized DFS
    (local.set $dag (call $build_dag (i32.const 256) (i64.const 0xdeadbeefcafebabe)))
    (local.set $i (i32.const 255))
    (block $d_dag
      (loop $l_dag
        (br_if $d_dag (i32.lt_s (local.get $i) (i32.const 0)))
        (local.set $g (call $dag_grundy (local.get $dag) (local.get $i)))
        (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $g))))
        (local.set $i (i32.sub (local.get $i) (i32.const 1)))
        (br $l_dag)
      )
    )

    ;; 3. Evaluate 512 compound disjunctive-sum games (5..8 components each)
    ;;    Compute exact Sprague-Grundy nim-sum and find winning XOR-zero move
    (local.set $round (i32.const 0))
    (block $d_rnd
      (loop $l_rnd
        (br_if $d_rnd (i32.ge_s (local.get $round) (i32.const 512)))
        (call $splitmix (local.get $seed))
        (local.set $r)
        (local.set $seed)
        (local.set $num_comp (i32.add (i32.wrap_i64 (i64.and (local.get $r) (i64.const 3))) (i32.const 5)))
        (local.set $kinds (array.new $I32Arr (i32.const 0) (local.get $num_comp)))
        (local.set $states (array.new $I32Arr (i32.const 0) (local.get $num_comp)))
        (local.set $nim (i32.const 0))

        (local.set $c (i32.const 0))
        (block $d_c
          (loop $l_c
            (br_if $d_c (i32.ge_s (local.get $c) (local.get $num_comp)))
            (call $splitmix (local.get $seed))
            (local.set $r)
            (local.set $seed)
            (local.set $k (i32.wrap_i64 (i64.and (local.get $r) (i64.const 3))))
            (array.set $I32Arr (local.get $kinds) (local.get $c) (local.get $k))

            (if (i32.eq (local.get $k) (i32.const 0))
              (then
                (local.set $st (i32.rem_u (i32.wrap_i64 (i64.shr_u (local.get $r) (i64.const 8))) (i32.const 256)))
                (local.set $g (array.get $I32Arr (struct.get $GameTable $memo (local.get $t_sub)) (local.get $st)))
              )
              (else
                (if (i32.eq (local.get $k) (i32.const 1))
                  (then
                    (local.set $st (i32.rem_u (i32.wrap_i64 (i64.shr_u (local.get $r) (i64.const 8))) (i32.const 192)))
                    (local.set $g (array.get $I32Arr (struct.get $GameTable $memo (local.get $t_kay)) (local.get $st)))
                  )
                  (else
                    (if (i32.eq (local.get $k) (i32.const 2))
                      (then
                        (local.set $st (i32.rem_u (i32.wrap_i64 (i64.shr_u (local.get $r) (i64.const 8))) (i32.const 192)))
                        (local.set $g (array.get $I32Arr (struct.get $GameTable $memo (local.get $t_gdy)) (local.get $st)))
                      )
                      (else
                        (local.set $st (i32.rem_u (i32.wrap_i64 (i64.shr_u (local.get $r) (i64.const 8))) (i32.const 256)))
                        (local.set $g (struct.get $DagNode $grundy (ref.as_non_null (array.get $DagArr (local.get $dag) (local.get $st)))))
                      )
                    )
                  )
                )
              )
            )
            (array.set $I32Arr (local.get $states) (local.get $c) (local.get $st))
            (local.set $nim (i32.xor (local.get $nim) (local.get $g)))
            (local.set $c (i32.add (local.get $c) (i32.const 1)))
            (br $l_c)
          )
        )

        (local.set $pos (struct.new $CompoundPos (local.get $kinds) (local.get $states) (local.get $nim) (i32.const -1) (i32.const -1)))
        (if (i32.ne (local.get $nim) (i32.const 0))
          (then
            (local.set $found
              (call $find_win_move_tail
                (local.get $pos) (i32.const 0) (local.get $nim)
                (local.get $t_sub) (local.get $t_kay) (local.get $t_gdy) (local.get $dag)))
            (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_s (local.get $found))))
          )
        )
        (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (struct.get $CompoundPos $nim_sum (local.get $pos)))))
        (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_s (struct.get $CompoundPos $win_comp (local.get $pos)))))
        (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_s (struct.get $CompoundPos $win_move (local.get $pos)))))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $l_rnd)
      )
    )

    (local.get $h)
  )
)
