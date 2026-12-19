(module
  ;; ==========================================================================
  ;; dlx-sudoku-kakuro-solver: Generalized Dancing Links (Algorithm X) solver
  ;; for 16x16 Hexadoku (Sudoku) and Kakuro cross-sum constraint puzzles.
  ;;
  ;; Wasm 3.0 Features Actively Exercised:
  ;;   - gc: Toroidal doubly-linked DLX matrix ($Node, $Col subtype of $Node),
  ;;         GC arrays ($ColArr, $IntArr) with zero linear memory!
  ;;   - typed-function-references: Pluggable column-selection heuristics
  ;;         ($pick_mrv_col, $pick_kakuro_col) & solution decoders invoked
  ;;         directly via `call_ref`.
  ;;   - exceptions: Fast search unwind via `tag $exn_solved` + `try_table`
  ;;         and dead-column branch pruning via `tag $exn_dead_col`.
  ;; ==========================================================================

  (rec
    ;; Base toroidal doubly-linked node in the exact-cover matrix
    (type $Node (sub (struct
      (field $L (mut (ref null $Node)))
      (field $R (mut (ref null $Node)))
      (field $U (mut (ref null $Node)))
      (field $D (mut (ref null $Node)))
      (field $C (mut (ref null $Col)))
      (field $row_id i32)
    )))
    ;; Column header subtype inheriting all toroidal links + column metadata
    (type $Col (sub $Node (struct
      (field $L (mut (ref null $Node)))
      (field $R (mut (ref null $Node)))
      (field $U (mut (ref null $Node)))
      (field $D (mut (ref null $Node)))
      (field $C (mut (ref null $Col)))
      (field $row_id i32)
      (field $size (mut i32))
      (field $id i32)
      (field $priority i32)
    )))
  )

  (type $ColArr (array (mut (ref null $Col))))
  (type $IntArr (array (mut i32)))

  ;; Typed function reference signatures for pluggable DLX heuristics & verifiers
  (type $ColPicker (func (param (ref $Col)) (result (ref $Col))))
  (type $SolDecoder (func (param (ref $IntArr) i32) (result i64)))

  ;; Declare functions referenced via ref.func
  (elem declare func $pick_mrv_col $pick_kakuro_col $decode_sudoku $decode_kakuro)

  ;; Wasm 3.0 exception tags for immediate solution unwind & dead-column pruning
  (tag $exn_solved (param i64))
  (tag $exn_dead_col (param i32))

  ;; Mutable telemetry & RNG state (reset on every benchmark() call for idempotency)
  (global $rng (mut i64) (i64.const 0))
  (global $dlx_steps (mut i64) (i64.const 0))
  (global $dlx_prunes (mut i64) (i64.const 0))
  (global $dlx_covers (mut i64) (i64.const 0))

  ;; Current active Kakuro metadata for verification callback
  (global $k_num_cells (mut i32) (i32.const 0))
  (global $k_num_cages (mut i32) (i32.const 0))
  (global $k_cage_cells (mut (ref null $IntArr)) (ref.null $IntArr))
  (global $k_cage_lens (mut (ref null $IntArr)) (ref.null $IntArr))
  (global $k_cage_sums (mut (ref null $IntArr)) (ref.null $IntArr))

  ;; --------------------------------------------------------------------------
  ;; Deterministic SplitMix64 PRNG + FNV-1a mixer
  ;; --------------------------------------------------------------------------
  (func $next_u64 (result i64)
    (local $z i64)
    (local.set $z (i64.add (global.get $rng) (i64.const 0x9e3779b97f4a7c15)))
    (global.set $rng (local.get $z))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211))
  )

  ;; --------------------------------------------------------------------------
  ;; WasmGC DLX Toroidal Matrix Construction Helpers
  ;; --------------------------------------------------------------------------
  (func $make_col (param $id i32) (param $prio i32) (result (ref $Col))
    (local $c (ref $Col))
    (local.set $c
      (struct.new $Col
        (ref.null $Node)
        (ref.null $Node)
        (ref.null $Node)
        (ref.null $Node)
        (ref.null $Col)
        (i32.const -1)
        (i32.const 0)
        (local.get $id)
        (local.get $prio)
      ))
    (struct.set $Col $L (local.get $c) (local.get $c))
    (struct.set $Col $R (local.get $c) (local.get $c))
    (struct.set $Col $U (local.get $c) (local.get $c))
    (struct.set $Col $D (local.get $c) (local.get $c))
    (struct.set $Col $C (local.get $c) (local.get $c))
    (local.get $c)
  )

  ;; Builds root + $ncols column headers linked circularly left-to-right
  (func $init_dlx (param $ncols i32) (param $prio_cutoff i32) (result (ref $Col) (ref $ColArr))
    (local $root (ref $Col))
    (local $cols (ref $ColArr))
    (local $i i32)
    (local $c (ref $Col))
    (local $prev (ref $Node))
    (local $prio i32)

    (local.set $root (call $make_col (i32.const -1) (i32.const 0)))
    (local.set $cols (array.new $ColArr (ref.null $Col) (local.get $ncols)))
    (local.set $prev (local.get $root))

    (local.set $i (i32.const 0))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $ncols))
        (then
          (local.set $prio
            (select (i32.const 1) (i32.const 0) (i32.lt_u (local.get $i) (local.get $prio_cutoff))))
          (local.set $c (call $make_col (local.get $i) (local.get $prio)))
          (array.set $ColArr (local.get $cols) (local.get $i) (local.get $c))
          ;; Insert $c between $prev and $root
          (struct.set $Node $R (local.get $prev) (local.get $c))
          (struct.set $Col $L (local.get $c) (local.get $prev))
          (struct.set $Col $R (local.get $c) (local.get $root))
          (struct.set $Col $L (local.get $root) (local.get $c))
          (local.set $prev (local.get $c))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
    (local.get $root)
    (local.get $cols)
  )

  ;; Append a node in column $col_idx and link horizontally after $row_first (if non-null)
  (func $append_node
    (param $cols (ref $ColArr))
    (param $col_idx i32)
    (param $row_id i32)
    (param $row_first (ref null $Node))
    (result (ref $Node))
    (local $col (ref $Col))
    (local $up (ref $Node))
    (local $n (ref $Node))
    (local $first (ref $Node))
    (local $last (ref $Node))

    (local.set $col (ref.as_non_null (array.get $ColArr (local.get $cols) (local.get $col_idx))))
    (local.set $up (ref.as_non_null (struct.get $Col $U (local.get $col))))

    (local.set $n
      (struct.new $Node
        (ref.null $Node)
        (ref.null $Node)
        (local.get $up)
        (local.get $col)
        (local.get $col)
        (local.get $row_id)
      ))

    ;; Vertical insertion above $col
    (struct.set $Node $D (local.get $up) (local.get $n))
    (struct.set $Col $U (local.get $col) (local.get $n))
    (struct.set $Col $size (local.get $col) (i32.add (struct.get $Col $size (local.get $col)) (i32.const 1)))

    ;; Horizontal circular insertion
    (if (result (ref $Node)) (ref.is_null (local.get $row_first))
      (then
        (struct.set $Node $L (local.get $n) (local.get $n))
        (struct.set $Node $R (local.get $n) (local.get $n))
        (local.get $n)
      )
      (else
        (local.set $first (ref.as_non_null (local.get $row_first)))
        (local.set $last (ref.as_non_null (struct.get $Node $L (local.get $first))))
        (struct.set $Node $R (local.get $last) (local.get $n))
        (struct.set $Node $L (local.get $n) (local.get $last))
        (struct.set $Node $R (local.get $n) (local.get $first))
        (struct.set $Node $L (local.get $first) (local.get $n))
        (local.get $first)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Knuth Dancing Links: Cover & Uncover Operations
  ;; --------------------------------------------------------------------------
  (func $cover (param $c (ref $Col))
    (local $i (ref $Node))
    (local $j (ref $Node))
    (local $jc (ref $Col))
    (local $l (ref $Node))
    (local $r (ref $Node))
    (local $u (ref $Node))
    (local $d (ref $Node))

    (global.set $dlx_covers (i64.add (global.get $dlx_covers) (i64.const 1)))

    ;; Remove $c from header list
    (local.set $r (ref.as_non_null (struct.get $Col $R (local.get $c))))
    (local.set $l (ref.as_non_null (struct.get $Col $L (local.get $c))))
    (struct.set $Node $L (local.get $r) (local.get $l))
    (struct.set $Node $R (local.get $l) (local.get $r))

    ;; For each row $i down $c
    (local.set $i (ref.as_non_null (struct.get $Col $D (local.get $c))))
    (loop $rows
      (if (i32.eqz (ref.eq (local.get $i) (local.get $c)))
        (then
          ;; For each node $j right of $i
          (local.set $j (ref.as_non_null (struct.get $Node $R (local.get $i))))
          (loop $nodes
            (if (i32.eqz (ref.eq (local.get $j) (local.get $i)))
              (then
                (local.set $d (ref.as_non_null (struct.get $Node $D (local.get $j))))
                (local.set $u (ref.as_non_null (struct.get $Node $U (local.get $j))))
                (struct.set $Node $U (local.get $d) (local.get $u))
                (struct.set $Node $D (local.get $u) (local.get $d))
                (local.set $jc (ref.as_non_null (struct.get $Node $C (local.get $j))))
                (struct.set $Col $size (local.get $jc) (i32.sub (struct.get $Col $size (local.get $jc)) (i32.const 1)))
                (local.set $j (ref.as_non_null (struct.get $Node $R (local.get $j))))
                (br $nodes)
              )
            )
          )
          (local.set $i (ref.as_non_null (struct.get $Node $D (local.get $i))))
          (br $rows)
        )
      )
    )
  )

  (func $uncover (param $c (ref $Col))
    (local $i (ref $Node))
    (local $j (ref $Node))
    (local $jc (ref $Col))
    (local $l (ref $Node))
    (local $r (ref $Node))
    (local $u (ref $Node))
    (local $d (ref $Node))

    ;; Restore rows in exact reverse order (upwards from $c.U)
    (local.set $i (ref.as_non_null (struct.get $Col $U (local.get $c))))
    (loop $rows
      (if (i32.eqz (ref.eq (local.get $i) (local.get $c)))
        (then
          ;; Restore nodes leftwards from $i.L
          (local.set $j (ref.as_non_null (struct.get $Node $L (local.get $i))))
          (loop $nodes
            (if (i32.eqz (ref.eq (local.get $j) (local.get $i)))
              (then
                (local.set $jc (ref.as_non_null (struct.get $Node $C (local.get $j))))
                (struct.set $Col $size (local.get $jc) (i32.add (struct.get $Col $size (local.get $jc)) (i32.const 1)))
                (local.set $d (ref.as_non_null (struct.get $Node $D (local.get $j))))
                (local.set $u (ref.as_non_null (struct.get $Node $U (local.get $j))))
                (struct.set $Node $U (local.get $d) (local.get $j))
                (struct.set $Node $D (local.get $u) (local.get $j))
                (local.set $j (ref.as_non_null (struct.get $Node $L (local.get $j))))
                (br $nodes)
              )
            )
          )
          (local.set $i (ref.as_non_null (struct.get $Node $U (local.get $i))))
          (br $rows)
        )
      )
    )

    ;; Reinsert $c into header list
    (local.set $r (ref.as_non_null (struct.get $Col $R (local.get $c))))
    (local.set $l (ref.as_non_null (struct.get $Col $L (local.get $c))))
    (struct.set $Node $L (local.get $r) (local.get $c))
    (struct.set $Node $R (local.get $l) (local.get $c))
  )

  ;; --------------------------------------------------------------------------
  ;; Typed-Function-Reference Column Heuristics ($ColPicker)
  ;; Throws $exn_dead_col immediately if any unsatisfied column has size == 0
  ;; --------------------------------------------------------------------------
  (func $pick_mrv_col (type $ColPicker) (param $root (ref $Col)) (result (ref $Col))
    (local $cur (ref $Node))
    (local $col (ref $Col))
    (local $best (ref $Col))
    (local $best_sz i32)
    (local $sz i32)

    (local.set $cur (ref.as_non_null (struct.get $Col $R (local.get $root))))
    (local.set $best (ref.cast (ref $Col) (local.get $cur)))
    (local.set $best_sz (struct.get $Col $size (local.get $best)))
    (if (i32.eqz (local.get $best_sz))
      (then (throw $exn_dead_col (struct.get $Col $id (local.get $best))))
    )
    (if (i32.eq (local.get $best_sz) (i32.const 1))
      (then (return (local.get $best)))
    )

    (local.set $cur (ref.as_non_null (struct.get $Node $R (local.get $cur))))
    (loop $scan
      (if (i32.eqz (ref.eq (local.get $cur) (local.get $root)))
        (then
          (local.set $col (ref.cast (ref $Col) (local.get $cur)))
          (local.set $sz (struct.get $Col $size (local.get $col)))
          (if (i32.eqz (local.get $sz))
            (then (throw $exn_dead_col (struct.get $Col $id (local.get $col))))
          )
          (if (i32.lt_s (local.get $sz) (local.get $best_sz))
            (then
              (local.set $best (local.get $col))
              (local.set $best_sz (local.get $sz))
              (if (i32.eq (local.get $best_sz) (i32.const 1))
                (then (return (local.get $best)))
              )
            )
          )
          (local.set $cur (ref.as_non_null (struct.get $Node $R (local.get $cur))))
          (br $scan)
        )
      )
    )
    (local.get $best)
  )

  ;; Kakuro-aware heuristic: MRV with priority tie-break toward cage columns
  (func $pick_kakuro_col (type $ColPicker) (param $root (ref $Col)) (result (ref $Col))
    (local $cur (ref $Node))
    (local $col (ref $Col))
    (local $best (ref $Col))
    (local $best_score i32)
    (local $sz i32)
    (local $score i32)

    (local.set $cur (ref.as_non_null (struct.get $Col $R (local.get $root))))
    (local.set $best (ref.cast (ref $Col) (local.get $cur)))
    (local.set $sz (struct.get $Col $size (local.get $best)))
    (if (i32.eqz (local.get $sz))
      (then (throw $exn_dead_col (struct.get $Col $id (local.get $best))))
    )
    (local.set $best_score
      (i32.sub (i32.shl (local.get $sz) (i32.const 1)) (struct.get $Col $priority (local.get $best))))

    (local.set $cur (ref.as_non_null (struct.get $Node $R (local.get $cur))))
    (loop $scan
      (if (i32.eqz (ref.eq (local.get $cur) (local.get $root)))
        (then
          (local.set $col (ref.cast (ref $Col) (local.get $cur)))
          (local.set $sz (struct.get $Col $size (local.get $col)))
          (if (i32.eqz (local.get $sz))
            (then (throw $exn_dead_col (struct.get $Col $id (local.get $col))))
          )
          (local.set $score
            (i32.sub (i32.shl (local.get $sz) (i32.const 1)) (struct.get $Col $priority (local.get $col))))
          (if (i32.lt_s (local.get $score) (local.get $best_score))
            (then
              (local.set $best (local.get $col))
              (local.set $best_score (local.get $score))
              (if (i32.le_s (local.get $best_score) (i32.const 1))
                (then (return (local.get $best)))
              )
            )
          )
          (local.set $cur (ref.as_non_null (struct.get $Node $R (local.get $cur))))
          (br $scan)
        )
      )
    )
    (local.get $best)
  )

  ;; --------------------------------------------------------------------------
  ;; Recursive DLX Search using call_ref ($ColPicker / $SolDecoder) & try_table
  ;; --------------------------------------------------------------------------
  (func $dlx_search
    (param $root (ref $Col))
    (param $sol (ref $IntArr))
    (param $depth i32)
    (param $picker (ref $ColPicker))
    (param $decoder (ref $SolDecoder))
    (local $col_opt (ref null $Col))
    (local $col (ref $Col))
    (local $r (ref $Node))
    (local $j (ref $Node))
    (local $dead_id i32)

    (global.set $dlx_steps (i64.add (global.get $dlx_steps) (i64.const 1)))

    ;; Base case: empty matrix => exact cover found! Unwind immediately via $exn_solved
    (if (ref.eq (struct.get $Col $R (local.get $root)) (local.get $root))
      (then
        (throw $exn_solved (call_ref $SolDecoder (local.get $sol) (local.get $depth) (local.get $decoder)))
      )
    )

    ;; Choose column via pluggable typed function reference, catching 0-size dead columns
    (block $has_col
      (local.set $dead_id
        (block $dead (result i32)
          (try_table (catch $exn_dead_col $dead)
            (local.set $col_opt (call_ref $ColPicker (local.get $root) (local.get $picker)))
            (br $has_col)
          )
          (i32.const -1)
        )
      )
      ;; Dead column caught -> prune branch cleanly
      (global.set $dlx_prunes (i64.add (global.get $dlx_prunes) (i64.const 1)))
      (return)
    )
    (local.set $col (ref.as_non_null (local.get $col_opt)))

    (call $cover (local.get $col))

    (local.set $r (ref.as_non_null (struct.get $Col $D (local.get $col))))
    (loop $try_rows
      (if (i32.eqz (ref.eq (local.get $r) (local.get $col)))
        (then
          (array.set $IntArr (local.get $sol) (local.get $depth) (struct.get $Node $row_id (local.get $r)))

          ;; Cover all other columns in row $r
          (local.set $j (ref.as_non_null (struct.get $Node $R (local.get $r))))
          (loop $cov_row
            (if (i32.eqz (ref.eq (local.get $j) (local.get $r)))
              (then
                (call $cover (ref.as_non_null (struct.get $Node $C (local.get $j))))
                (local.set $j (ref.as_non_null (struct.get $Node $R (local.get $j))))
                (br $cov_row)
              )
            )
          )

          (call $dlx_search
            (local.get $root)
            (local.get $sol)
            (i32.add (local.get $depth) (i32.const 1))
            (local.get $picker)
            (local.get $decoder))

          ;; Uncover row $r in reverse order
          (local.set $j (ref.as_non_null (struct.get $Node $L (local.get $r))))
          (loop $uncov_row
            (if (i32.eqz (ref.eq (local.get $j) (local.get $r)))
              (then
                (call $uncover (ref.as_non_null (struct.get $Node $C (local.get $j))))
                (local.set $j (ref.as_non_null (struct.get $Node $L (local.get $j))))
                (br $uncov_row)
              )
            )
          )

          (local.set $r (ref.as_non_null (struct.get $Node $D (local.get $r))))
          (br $try_rows)
        )
      )
    )

    (call $uncover (local.get $col))
  )

  ;; Top-level solver driver catching $exn_solved
  (func $dlx_solve
    (param $root (ref $Col))
    (param $max_depth i32)
    (param $picker (ref $ColPicker))
    (param $decoder (ref $SolDecoder))
    (result i64)
    (local $sol (ref $IntArr))
    (local.set $sol (array.new $IntArr (i32.const 0) (local.get $max_depth)))

    (block $solved (result i64)
      (try_table (catch $exn_solved $solved)
        (call $dlx_search (local.get $root) (local.get $sol) (i32.const 0) (local.get $picker) (local.get $decoder))
      )
      ;; Every puzzle in the benchmark suite is guaranteed satisfiable
      (unreachable)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Solution Verifier & Checksum Callbacks ($SolDecoder)
  ;; --------------------------------------------------------------------------

  ;; Decodes & rigorously verifies 16x16 Hexadoku solution (all 16 rows, 16 cols, 16 4x4 boxes = 0xFFFF)
  (func $decode_sudoku (type $SolDecoder) (param $sol (ref $IntArr)) (param $depth i32) (result i64)
    (local $grid (ref $IntArr))
    (local $row_m (ref $IntArr))
    (local $col_m (ref $IntArr))
    (local $box_m (ref $IntArr))
    (local $i i32)
    (local $rid i32)
    (local $r i32)
    (local $c i32)
    (local $v i32)
    (local $b i32)
    (local $bit i32)
    (local $h i64)

    (if (i32.ne (local.get $depth) (i32.const 256))
      (then (unreachable))
    )

    (local.set $grid (array.new $IntArr (i32.const -1) (i32.const 256)))
    (local.set $row_m (array.new $IntArr (i32.const 0) (i32.const 16)))
    (local.set $col_m (array.new $IntArr (i32.const 0) (i32.const 16)))
    (local.set $box_m (array.new $IntArr (i32.const 0) (i32.const 16)))

    (local.set $i (i32.const 0))
    (loop $fill
      (if (i32.lt_u (local.get $i) (i32.const 256))
        (then
          (local.set $rid (array.get $IntArr (local.get $sol) (local.get $i)))
          (local.set $r (i32.and (i32.shr_u (local.get $rid) (i32.const 8)) (i32.const 15)))
          (local.set $c (i32.and (i32.shr_u (local.get $rid) (i32.const 4)) (i32.const 15)))
          (local.set $v (i32.and (local.get $rid) (i32.const 15)))
          (local.set $b (i32.add (i32.and (local.get $r) (i32.const 12)) (i32.shr_u (local.get $c) (i32.const 2))))
          (local.set $bit (i32.shl (i32.const 1) (local.get $v)))

          (array.set $IntArr (local.get $grid) (i32.add (i32.shl (local.get $r) (i32.const 4)) (local.get $c)) (local.get $v))
          (array.set $IntArr (local.get $row_m) (local.get $r) (i32.or (array.get $IntArr (local.get $row_m) (local.get $r)) (local.get $bit)))
          (array.set $IntArr (local.get $col_m) (local.get $c) (i32.or (array.get $IntArr (local.get $col_m) (local.get $c)) (local.get $bit)))
          (array.set $IntArr (local.get $box_m) (local.get $b) (i32.or (array.get $IntArr (local.get $box_m) (local.get $b)) (local.get $bit)))

          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $fill)
        )
      )
    )

    ;; Verify every row, column, and 4x4 box contains all 16 symbols (0..15)
    (local.set $i (i32.const 0))
    (loop $chk
      (if (i32.lt_u (local.get $i) (i32.const 16))
        (then
          (if (i32.ne (array.get $IntArr (local.get $row_m) (local.get $i)) (i32.const 0xFFFF)) (then (unreachable)))
          (if (i32.ne (array.get $IntArr (local.get $col_m) (local.get $i)) (i32.const 0xFFFF)) (then (unreachable)))
          (if (i32.ne (array.get $IntArr (local.get $box_m) (local.get $i)) (i32.const 0xFFFF)) (then (unreachable)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $chk)
        )
      )
    )

    ;; Hash the verified 256-cell grid
    (local.set $h (i64.const 14695981039346656037))
    (local.set $i (i32.const 0))
    (loop $hash
      (if (i32.lt_u (local.get $i) (i32.const 256))
        (then
          (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (array.get $IntArr (local.get $grid) (local.get $i)))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $hash)
        )
      )
    )
    (local.get $h)
  )

  ;; Decodes & rigorously verifies Kakuro cross-sum solution:
  ;; Every cell gets a consistent digit 1..9, every cage has distinct digits summing to target!
  (func $decode_kakuro (type $SolDecoder) (param $sol (ref $IntArr)) (param $depth i32) (result i64)
    (local $ncells i32)
    (local $ncages i32)
    (local $c_cells (ref $IntArr))
    (local $c_lens (ref $IntArr))
    (local $c_sums (ref $IntArr))
    (local $vals (ref $IntArr))
    (local $i i32)
    (local $rid i32)
    (local $g i32)
    (local $len i32)
    (local $k i32)
    (local $cell i32)
    (local $d i32)
    (local $sum i32)
    (local $mask i32)
    (local $bit i32)
    (local $h i64)

    (local.set $ncells (global.get $k_num_cells))
    (local.set $ncages (global.get $k_num_cages))
    (local.set $c_cells (ref.as_non_null (global.get $k_cage_cells)))
    (local.set $c_lens (ref.as_non_null (global.get $k_cage_lens)))
    (local.set $c_sums (ref.as_non_null (global.get $k_cage_sums)))
    (local.set $vals (array.new $IntArr (i32.const 0) (local.get $ncells)))

    (if (i32.ne (local.get $depth) (local.get $ncages))
      (then (unreachable))
    )

    ;; row_id encodes: (cage_idx << 16) | (d3 << 12) | (d2 << 8) | (d1 << 4) | d0
    (local.set $i (i32.const 0))
    (loop $unpack
      (if (i32.lt_u (local.get $i) (local.get $depth))
        (then
          (local.set $rid (array.get $IntArr (local.get $sol) (local.get $i)))
          (local.set $g (i32.shr_u (local.get $rid) (i32.const 16)))
          (local.set $len (array.get $IntArr (local.get $c_lens) (local.get $g)))
          (local.set $k (i32.const 0))
          (loop $cells_lp
            (if (i32.lt_u (local.get $k) (local.get $len))
              (then
                (local.set $cell (array.get $IntArr (local.get $c_cells) (i32.add (i32.shl (local.get $g) (i32.const 2)) (local.get $k))))
                (local.set $d (i32.and (i32.shr_u (local.get $rid) (i32.shl (local.get $k) (i32.const 2))) (i32.const 15)))
                (if (i32.or (i32.lt_s (local.get $d) (i32.const 1)) (i32.gt_s (local.get $d) (i32.const 9)))
                  (then (unreachable))
                )
                (if (i32.eqz (array.get $IntArr (local.get $vals) (local.get $cell)))
                  (then (array.set $IntArr (local.get $vals) (local.get $cell) (local.get $d)))
                  (else
                    (if (i32.ne (array.get $IntArr (local.get $vals) (local.get $cell)) (local.get $d))
                      (then (unreachable))
                    )
                  )
                )
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $cells_lp)
              )
            )
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $unpack)
        )
      )
    )

    ;; Verify every cage's sum and distinct-digit constraint
    (local.set $g (i32.const 0))
    (loop $vcages
      (if (i32.lt_u (local.get $g) (local.get $ncages))
        (then
          (local.set $len (array.get $IntArr (local.get $c_lens) (local.get $g)))
          (local.set $sum (i32.const 0))
          (local.set $mask (i32.const 0))
          (local.set $k (i32.const 0))
          (loop $vc
            (if (i32.lt_u (local.get $k) (local.get $len))
              (then
                (local.set $cell (array.get $IntArr (local.get $c_cells) (i32.add (i32.shl (local.get $g) (i32.const 2)) (local.get $k))))
                (local.set $d (array.get $IntArr (local.get $vals) (local.get $cell)))
                (if (i32.eqz (local.get $d)) (then (unreachable)))
                (local.set $bit (i32.shl (i32.const 1) (local.get $d)))
                (if (i32.and (local.get $mask) (local.get $bit)) (then (unreachable)))
                (local.set $mask (i32.or (local.get $mask) (local.get $bit)))
                (local.set $sum (i32.add (local.get $sum) (local.get $d)))
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $vc)
              )
            )
          )
          (if (i32.ne (local.get $sum) (array.get $IntArr (local.get $c_sums) (local.get $g)))
            (then (unreachable))
          )
          (local.set $g (i32.add (local.get $g) (i32.const 1)))
          (br $vcages)
        )
      )
    )

    ;; Hash verified cell values
    (local.set $h (i64.const 14695981039346656037))
    (local.set $i (i32.const 0))
    (loop $hk
      (if (i32.lt_u (local.get $i) (local.get $ncells))
        (then
          (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (array.get $IntArr (local.get $vals) (local.get $i)))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $hk)
        )
      )
    )
    (local.get $h)
  )

  ;; --------------------------------------------------------------------------
  ;; Part 1: 16x16 Hexadoku Generator & Exact-Cover Builder (1,024 columns)
  ;; --------------------------------------------------------------------------
  (func $shuffle_range (param $arr (ref $IntArr)) (param $base i32) (param $len i32)
    (local $i i32)
    (local $j i32)
    (local $tmp i32)
    (local.set $i (i32.sub (local.get $len) (i32.const 1)))
    (loop $lp
      (if (i32.gt_s (local.get $i) (i32.const 0))
        (then
          (local.set $j (i32.wrap_i64 (i64.rem_u (call $next_u64) (i64.extend_i32_u (i32.add (local.get $i) (i32.const 1))))))
          (local.set $tmp (array.get $IntArr (local.get $arr) (i32.add (local.get $base) (local.get $i))))
          (array.set $IntArr (local.get $arr) (i32.add (local.get $base) (local.get $i))
            (array.get $IntArr (local.get $arr) (i32.add (local.get $base) (local.get $j))))
          (array.set $IntArr (local.get $arr) (i32.add (local.get $base) (local.get $j)) (local.get $tmp))
          (local.set $i (i32.sub (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
  )

  (func $solve_hexadoku16 (param $clue_pct i32) (result i64)
    (local $rperm (ref $IntArr))
    (local $cperm (ref $IntArr))
    (local $vperm (ref $IntArr))
    (local $clues (ref $IntArr))
    (local $root (ref $Col))
    (local $cols (ref $ColArr))
    (local $i i32)
    (local $r i32)
    (local $c i32)
    (local $v i32)
    (local $b i32)
    (local $sym i32)
    (local $rid i32)
    (local $first (ref null $Node))

    (local.set $rperm (array.new $IntArr (i32.const 0) (i32.const 16)))
    (local.set $cperm (array.new $IntArr (i32.const 0) (i32.const 16)))
    (local.set $vperm (array.new $IntArr (i32.const 0) (i32.const 16)))
    (local.set $clues (array.new $IntArr (i32.const -1) (i32.const 256)))

    (local.set $i (i32.const 0))
    (loop $init_p
      (if (i32.lt_u (local.get $i) (i32.const 16))
        (then
          (array.set $IntArr (local.get $rperm) (local.get $i) (local.get $i))
          (array.set $IntArr (local.get $cperm) (local.get $i) (local.get $i))
          (array.set $IntArr (local.get $vperm) (local.get $i) (local.get $i))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $init_p)
        )
      )
    )

    ;; Permute rows within each 4-row band, cols within each 4-col stack, and all 16 symbols
    (call $shuffle_range (local.get $rperm) (i32.const 0) (i32.const 4))
    (call $shuffle_range (local.get $rperm) (i32.const 4) (i32.const 4))
    (call $shuffle_range (local.get $rperm) (i32.const 8) (i32.const 4))
    (call $shuffle_range (local.get $rperm) (i32.const 12) (i32.const 4))
    (call $shuffle_range (local.get $cperm) (i32.const 0) (i32.const 4))
    (call $shuffle_range (local.get $cperm) (i32.const 4) (i32.const 4))
    (call $shuffle_range (local.get $cperm) (i32.const 8) (i32.const 4))
    (call $shuffle_range (local.get $cperm) (i32.const 12) (i32.const 4))
    (call $shuffle_range (local.get $vperm) (i32.const 0) (i32.const 16))

    ;; Synthesize valid 16x16 Hexadoku solution and mask out cells to leave a hard puzzle
    (local.set $r (i32.const 0))
    (loop $mr
      (if (i32.lt_u (local.get $r) (i32.const 16))
        (then
          (local.set $c (i32.const 0))
          (loop $mc
            (if (i32.lt_u (local.get $c) (i32.const 16))
              (then
                (if (i32.lt_u (i32.wrap_i64 (i64.rem_u (call $next_u64) (i64.const 100))) (local.get $clue_pct))
                  (then
                    (local.set $i (array.get $IntArr (local.get $rperm) (local.get $r)))
                    (local.set $sym
                      (array.get $IntArr (local.get $vperm)
                        (i32.and
                          (i32.add
                            (i32.add
                              (i32.shl (i32.and (local.get $i) (i32.const 3)) (i32.const 2))
                              (i32.shr_u (local.get $i) (i32.const 2)))
                            (array.get $IntArr (local.get $cperm) (local.get $c)))
                          (i32.const 15))))
                    (array.set $IntArr (local.get $clues)
                      (i32.add (i32.shl (local.get $r) (i32.const 4)) (local.get $c))
                      (local.get $sym))
                  )
                )
                (local.set $c (i32.add (local.get $c) (i32.const 1)))
                (br $mc)
              )
            )
          )
          (local.set $r (i32.add (local.get $r) (i32.const 1)))
          (br $mr)
        )
      )
    )

    ;; Build 1,024-column exact-cover matrix:
    ;;   [0..255]: cell (r,c)
    ;;   [256..511]: row-val (r,v)
    ;;   [512..767]: col-val (c,v)
    ;;   [768..1023]: box-val (b,v)
    (call $init_dlx (i32.const 1024) (i32.const 256))
    (local.set $cols)
    (local.set $root)

    (local.set $r (i32.const 0))
    (loop $br
      (if (i32.lt_u (local.get $r) (i32.const 16))
        (then
          (local.set $c (i32.const 0))
          (loop $bc
            (if (i32.lt_u (local.get $c) (i32.const 16))
              (then
                (local.set $sym (array.get $IntArr (local.get $clues) (i32.add (i32.shl (local.get $r) (i32.const 4)) (local.get $c))))
                (local.set $b (i32.add (i32.and (local.get $r) (i32.const 12)) (i32.shr_u (local.get $c) (i32.const 2))))
                (local.set $v (i32.const 0))
                (loop $bv
                  (if (i32.lt_u (local.get $v) (i32.const 16))
                    (then
                      (if (i32.or (i32.lt_s (local.get $sym) (i32.const 0)) (i32.eq (local.get $sym) (local.get $v)))
                        (then
                          (local.set $rid (i32.or (i32.or (i32.shl (local.get $r) (i32.const 8)) (i32.shl (local.get $c) (i32.const 4))) (local.get $v)))
                          (local.set $first (ref.null $Node))
                          (local.set $first (call $append_node (local.get $cols) (i32.add (i32.shl (local.get $r) (i32.const 4)) (local.get $c)) (local.get $rid) (local.get $first)))
                          (local.set $first (call $append_node (local.get $cols) (i32.add (i32.const 256) (i32.add (i32.shl (local.get $r) (i32.const 4)) (local.get $v))) (local.get $rid) (local.get $first)))
                          (local.set $first (call $append_node (local.get $cols) (i32.add (i32.const 512) (i32.add (i32.shl (local.get $c) (i32.const 4)) (local.get $v))) (local.get $rid) (local.get $first)))
                          (local.set $first (call $append_node (local.get $cols) (i32.add (i32.const 768) (i32.add (i32.shl (local.get $b) (i32.const 4)) (local.get $v))) (local.get $rid) (local.get $first)))
                        )
                      )
                      (local.set $v (i32.add (local.get $v) (i32.const 1)))
                      (br $bv)
                    )
                  )
                )
                (local.set $c (i32.add (local.get $c) (i32.const 1)))
                (br $bc)
              )
            )
          )
          (local.set $r (i32.add (local.get $r) (i32.const 1)))
          (br $br)
        )
      )
    )

    (call $dlx_solve (local.get $root) (i32.const 260) (ref.func $pick_mrv_col) (ref.func $decode_sudoku))
  )

  ;; --------------------------------------------------------------------------
  ;; Part 2: Generalized Kakuro Exact-Cover Builder & Solver
  ;;
  ;; Exact-cover encoding (100% primary columns):
  ;;   - Columns [0 .. ncages-1]: one column per horizontal or vertical cage.
  ;;   - Columns [ncages + cell*9 + (d-1)]: 9 columns per white cell (d in 1..9).
  ;;   - Horizontal cage row for tuple (d_0..d_{L-1}):
  ;;       covers CAGE(g) and CELL_VAL(cell_k, d_k) for each k in 0..L-1.
  ;;   - Vertical cage row for tuple (d_0..d_{L-1}):
  ;;       covers CAGE(g) and CELL_VAL(cell_k, d) for ALL d != d_k in 1..9.
  ;;   Exact cover holds <=> every cage picks a valid distinct-digit tuple
  ;;   summing to its clue AND every intersecting H/V cage agrees on its digit!
  ;; --------------------------------------------------------------------------
  (func $add_kakuro_row
    (param $cols (ref $ColArr))
    (param $ncages i32)
    (param $g i32)
    (param $is_vert i32)
    (param $len i32)
    (param $c0 i32) (param $c1 i32) (param $c2 i32) (param $c3 i32)
    (param $d0 i32) (param $d1 i32) (param $d2 i32) (param $d3 i32)
    (local $rid i32)
    (local $first (ref null $Node))
    (local $k i32)
    (local $cell i32)
    (local $dig i32)
    (local $d i32)
    (local $base i32)

    (local.set $rid
      (i32.or
        (i32.shl (local.get $g) (i32.const 16))
        (i32.or
          (i32.or (local.get $d0) (i32.shl (local.get $d1) (i32.const 4)))
          (i32.or (i32.shl (local.get $d2) (i32.const 8)) (i32.shl (local.get $d3) (i32.const 12))))))

    ;; Cover cage column
    (local.set $first (call $append_node (local.get $cols) (local.get $g) (local.get $rid) (ref.null $Node)))

    (local.set $k (i32.const 0))
    (loop $klp
      (if (i32.lt_u (local.get $k) (local.get $len))
        (then
          ;; Select k-th cell & digit
          (if (i32.eq (local.get $k) (i32.const 0))
            (then (local.set $cell (local.get $c0)) (local.set $dig (local.get $d0)))
            (else
              (if (i32.eq (local.get $k) (i32.const 1))
                (then (local.set $cell (local.get $c1)) (local.set $dig (local.get $d1)))
                (else
                  (if (i32.eq (local.get $k) (i32.const 2))
                    (then (local.set $cell (local.get $c2)) (local.set $dig (local.get $d2)))
                    (else (local.set $cell (local.get $c3)) (local.set $dig (local.get $d3)))
                  )
                )
              )
            )
          )

          (local.set $base (i32.add (local.get $ncages) (i32.mul (local.get $cell) (i32.const 9))))
          (if (i32.eqz (local.get $is_vert))
            (then
              ;; Horizontal cage covers only the chosen digit
              (local.set $first
                (call $append_node (local.get $cols)
                  (i32.add (local.get $base) (i32.sub (local.get $dig) (i32.const 1)))
                  (local.get $rid) (local.get $first)))
            )
            (else
              ;; Vertical cage covers all 8 complementary digits
              (local.set $d (i32.const 1))
              (loop $comp
                (if (i32.le_s (local.get $d) (i32.const 9))
                  (then
                    (if (i32.ne (local.get $d) (local.get $dig))
                      (then
                        (local.set $first
                          (call $append_node (local.get $cols)
                            (i32.add (local.get $base) (i32.sub (local.get $d) (i32.const 1)))
                            (local.get $rid) (local.get $first)))
                      )
                    )
                    (local.set $d (i32.add (local.get $d) (i32.const 1)))
                    (br $comp)
                  )
                )
              )
            )
          )
          (local.set $k (i32.add (local.get $k) (i32.const 1)))
          (br $klp)
        )
      )
    )
  )

  ;; Generates all distinct-digit tuples in 1..9 of length $len (2..4) summing to $target
  (func $emit_cage_tuples
    (param $cols (ref $ColArr))
    (param $ncages i32)
    (param $g i32)
    (param $is_vert i32)
    (param $len i32)
    (param $target i32)
    (param $c0 i32) (param $c1 i32) (param $c2 i32) (param $c3 i32)
    (local $d0 i32) (local $d1 i32) (local $d2 i32) (local $d3 i32)

    (if (i32.eq (local.get $len) (i32.const 2))
      (then
        (local.set $d0 (i32.const 1))
        (loop $l2_0
          (if (i32.le_s (local.get $d0) (i32.const 9))
            (then
              (local.set $d1 (i32.sub (local.get $target) (local.get $d0)))
              (if (i32.and (i32.and (i32.ge_s (local.get $d1) (i32.const 1)) (i32.le_s (local.get $d1) (i32.const 9)))
                           (i32.ne (local.get $d1) (local.get $d0)))
                (then
                  (call $add_kakuro_row (local.get $cols) (local.get $ncages) (local.get $g) (local.get $is_vert) (i32.const 2)
                    (local.get $c0) (local.get $c1) (i32.const 0) (i32.const 0)
                    (local.get $d0) (local.get $d1) (i32.const 0) (i32.const 0))
                )
              )
              (local.set $d0 (i32.add (local.get $d0) (i32.const 1)))
              (br $l2_0)
            )
          )
        )
        (return)
      )
    )

    (if (i32.eq (local.get $len) (i32.const 3))
      (then
        (local.set $d0 (i32.const 1))
        (loop $l3_0
          (if (i32.le_s (local.get $d0) (i32.const 9))
            (then
              (local.set $d1 (i32.const 1))
              (loop $l3_1
                (if (i32.le_s (local.get $d1) (i32.const 9))
                  (then
                    (if (i32.ne (local.get $d1) (local.get $d0))
                      (then
                        (local.set $d2 (i32.sub (local.get $target) (i32.add (local.get $d0) (local.get $d1))))
                        (if (i32.and
                              (i32.and (i32.ge_s (local.get $d2) (i32.const 1)) (i32.le_s (local.get $d2) (i32.const 9)))
                              (i32.and (i32.ne (local.get $d2) (local.get $d0)) (i32.ne (local.get $d2) (local.get $d1))))
                          (then
                            (call $add_kakuro_row (local.get $cols) (local.get $ncages) (local.get $g) (local.get $is_vert) (i32.const 3)
                              (local.get $c0) (local.get $c1) (local.get $c2) (i32.const 0)
                              (local.get $d0) (local.get $d1) (local.get $d2) (i32.const 0))
                          )
                        )
                      )
                    )
                    (local.set $d1 (i32.add (local.get $d1) (i32.const 1)))
                    (br $l3_1)
                  )
                )
              )
              (local.set $d0 (i32.add (local.get $d0) (i32.const 1)))
              (br $l3_0)
            )
          )
        )
        (return)
      )
    )

    ;; Length 4
    (local.set $d0 (i32.const 1))
    (loop $l4_0
      (if (i32.le_s (local.get $d0) (i32.const 9))
        (then
          (local.set $d1 (i32.const 1))
          (loop $l4_1
            (if (i32.le_s (local.get $d1) (i32.const 9))
              (then
                (if (i32.ne (local.get $d1) (local.get $d0))
                  (then
                    (local.set $d2 (i32.const 1))
                    (loop $l4_2
                      (if (i32.le_s (local.get $d2) (i32.const 9))
                        (then
                          (if (i32.and (i32.ne (local.get $d2) (local.get $d0)) (i32.ne (local.get $d2) (local.get $d1)))
                            (then
                              (local.set $d3 (i32.sub (local.get $target) (i32.add (i32.add (local.get $d0) (local.get $d1)) (local.get $d2))))
                              (if (i32.and
                                    (i32.and (i32.ge_s (local.get $d3) (i32.const 1)) (i32.le_s (local.get $d3) (i32.const 9)))
                                    (i32.and (i32.ne (local.get $d3) (local.get $d0))
                                             (i32.and (i32.ne (local.get $d3) (local.get $d1)) (i32.ne (local.get $d3) (local.get $d2)))))
                                (then
                                  (call $add_kakuro_row (local.get $cols) (local.get $ncages) (local.get $g) (local.get $is_vert) (i32.const 4)
                                    (local.get $c0) (local.get $c1) (local.get $c2) (local.get $c3)
                                    (local.get $d0) (local.get $d1) (local.get $d2) (local.get $d3))
                                )
                              )
                            )
                          )
                          (local.set $d2 (i32.add (local.get $d2) (i32.const 1)))
                          (br $l4_2)
                        )
                      )
                    )
                  )
                )
                (local.set $d1 (i32.add (local.get $d1) (i32.const 1)))
                (br $l4_1)
              )
            )
          )
          (local.set $d0 (i32.add (local.get $d0) (i32.const 1)))
          (br $l4_0)
        )
      )
    )
  )

  ;; Helper to register a cage into metadata + exact-cover matrix
  (func $reg_cage
    (param $cols (ref $ColArr)) (param $ncages i32)
    (param $g i32) (param $is_vert i32) (param $len i32) (param $sum i32)
    (param $c0 i32) (param $c1 i32) (param $c2 i32) (param $c3 i32)
    (local $cc (ref $IntArr))
    (local $base i32)

    (local.set $cc (ref.as_non_null (global.get $k_cage_cells)))
    (local.set $base (i32.shl (local.get $g) (i32.const 2)))
    (array.set $IntArr (local.get $cc) (local.get $base) (local.get $c0))
    (array.set $IntArr (local.get $cc) (i32.add (local.get $base) (i32.const 1)) (local.get $c1))
    (array.set $IntArr (local.get $cc) (i32.add (local.get $base) (i32.const 2)) (local.get $c2))
    (array.set $IntArr (local.get $cc) (i32.add (local.get $base) (i32.const 3)) (local.get $c3))
    (array.set $IntArr (ref.as_non_null (global.get $k_cage_lens)) (local.get $g) (local.get $len))
    (array.set $IntArr (ref.as_non_null (global.get $k_cage_sums)) (local.get $g) (local.get $sum))

    (call $emit_cage_tuples (local.get $cols) (local.get $ncages) (local.get $g) (local.get $is_vert)
      (local.get $len) (local.get $sum) (local.get $c0) (local.get $c1) (local.get $c2) (local.get $c3))
  )

  ;; Kakuro Puzzle 1: 5x5 Cross-Sum Board (17 white cells, 12 cages, 165 columns)
  (func $solve_kakuro_5x5 (result i64)
    (local $root (ref $Col))
    (local $cols (ref $ColArr))
    (local $ncells i32)
    (local $ncages i32)

    (local.set $ncells (i32.const 17))
    (local.set $ncages (i32.const 12))
    (global.set $k_num_cells (local.get $ncells))
    (global.set $k_num_cages (local.get $ncages))
    (global.set $k_cage_cells (array.new $IntArr (i32.const 0) (i32.mul (local.get $ncages) (i32.const 4))))
    (global.set $k_cage_lens (array.new $IntArr (i32.const 0) (local.get $ncages)))
    (global.set $k_cage_sums (array.new $IntArr (i32.const 0) (local.get $ncages)))

    ;; Cell numbering (0..16):
    ;; Row 0:  .   0   1   .   .
    ;; Row 1:  2   3   4   5   .
    ;; Row 2:  6   7   .   8   9
    ;; Row 3:  .  10  11  12  13
    ;; Row 4:  .   .  14  15  16
    (call $init_dlx (i32.add (local.get $ncages) (i32.mul (local.get $ncells) (i32.const 9))) (local.get $ncages))
    (local.set $cols)
    (local.set $root)

    ;; Horizontal cages (0..5)
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 0) (i32.const 0) (i32.const 2) (i32.const 16) (i32.const 0)  (i32.const 1)  (i32.const 0)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 1) (i32.const 0) (i32.const 4) (i32.const 23) (i32.const 2)  (i32.const 3)  (i32.const 4)  (i32.const 5))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 2) (i32.const 0) (i32.const 2) (i32.const 7)  (i32.const 6)  (i32.const 7)  (i32.const 0)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 3) (i32.const 0) (i32.const 2) (i32.const 12) (i32.const 8)  (i32.const 9)  (i32.const 0)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 4) (i32.const 0) (i32.const 4) (i32.const 22) (i32.const 10) (i32.const 11) (i32.const 12) (i32.const 13))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 5) (i32.const 0) (i32.const 3) (i32.const 9)  (i32.const 14) (i32.const 15) (i32.const 16) (i32.const 0))

    ;; Vertical cages (6..11)
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 6)  (i32.const 1) (i32.const 2) (i32.const 13) (i32.const 2)  (i32.const 6)  (i32.const 0)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 7)  (i32.const 1) (i32.const 4) (i32.const 18) (i32.const 0)  (i32.const 3)  (i32.const 7)  (i32.const 10))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 8)  (i32.const 1) (i32.const 2) (i32.const 11) (i32.const 1)  (i32.const 4)  (i32.const 0)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 9)  (i32.const 1) (i32.const 2) (i32.const 9)  (i32.const 11) (i32.const 14) (i32.const 0)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 10) (i32.const 1) (i32.const 4) (i32.const 19) (i32.const 5)  (i32.const 8)  (i32.const 12) (i32.const 15))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 11) (i32.const 1) (i32.const 3) (i32.const 19) (i32.const 9)  (i32.const 13) (i32.const 16) (i32.const 0))

    (call $dlx_solve (local.get $root) (i32.const 16) (ref.func $pick_kakuro_col) (ref.func $decode_kakuro))
  )

  ;; Kakuro Puzzle 2: 6x6 Cross-Sum Board (26 white cells, 18 cages, 252 columns)
  (func $solve_kakuro_6x6 (result i64)
    (local $root (ref $Col))
    (local $cols (ref $ColArr))
    (local $ncells i32)
    (local $ncages i32)

    (local.set $ncells (i32.const 26))
    (local.set $ncages (i32.const 18))
    (global.set $k_num_cells (local.get $ncells))
    (global.set $k_num_cages (local.get $ncages))
    (global.set $k_cage_cells (array.new $IntArr (i32.const 0) (i32.mul (local.get $ncages) (i32.const 4))))
    (global.set $k_cage_lens (array.new $IntArr (i32.const 0) (local.get $ncages)))
    (global.set $k_cage_sums (array.new $IntArr (i32.const 0) (local.get $ncages)))

    ;; Cell numbering (0..25):
    ;; r0:  .   0   1   .   2   3
    ;; r1:  4   5   6   .   7   8
    ;; r2:  9  10   .  11  12  13
    ;; r3: 14  15  16  17   .   .
    ;; r4:  .   .  18  19  20  21
    ;; r5:  .   .  22  23  24  25
    (call $init_dlx (i32.add (local.get $ncages) (i32.mul (local.get $ncells) (i32.const 9))) (local.get $ncages))
    (local.set $cols)
    (local.set $root)

    ;; Horizontal cages (0..8)
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 0) (i32.const 0) (i32.const 2) (i32.const 11) (i32.const 0)  (i32.const 1)  (i32.const 0)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 1) (i32.const 0) (i32.const 2) (i32.const 14) (i32.const 2)  (i32.const 3)  (i32.const 0)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 2) (i32.const 0) (i32.const 3) (i32.const 17) (i32.const 4)  (i32.const 5)  (i32.const 6)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 3) (i32.const 0) (i32.const 2) (i32.const 9)  (i32.const 7)  (i32.const 8)  (i32.const 0)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 4) (i32.const 0) (i32.const 2) (i32.const 7)  (i32.const 9)  (i32.const 10) (i32.const 0)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 5) (i32.const 0) (i32.const 3) (i32.const 16) (i32.const 11) (i32.const 12) (i32.const 13) (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 6) (i32.const 0) (i32.const 4) (i32.const 20) (i32.const 14) (i32.const 15) (i32.const 16) (i32.const 17))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 7) (i32.const 0) (i32.const 4) (i32.const 24) (i32.const 18) (i32.const 19) (i32.const 20) (i32.const 21))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 8) (i32.const 0) (i32.const 4) (i32.const 18) (i32.const 22) (i32.const 23) (i32.const 24) (i32.const 25))

    ;; Vertical cages (9..17)
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 9)  (i32.const 1) (i32.const 3) (i32.const 17) (i32.const 4)  (i32.const 9)  (i32.const 14) (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 10) (i32.const 1) (i32.const 4) (i32.const 16) (i32.const 0)  (i32.const 5)  (i32.const 10) (i32.const 15))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 11) (i32.const 1) (i32.const 2) (i32.const 12) (i32.const 1)  (i32.const 6)  (i32.const 0)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 12) (i32.const 1) (i32.const 3) (i32.const 15) (i32.const 16) (i32.const 18) (i32.const 22) (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 13) (i32.const 1) (i32.const 4) (i32.const 18) (i32.const 11) (i32.const 17) (i32.const 19) (i32.const 23))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 14) (i32.const 1) (i32.const 3) (i32.const 24) (i32.const 2)  (i32.const 7)  (i32.const 12) (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 15) (i32.const 1) (i32.const 2) (i32.const 6)  (i32.const 20) (i32.const 24) (i32.const 0)  (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 16) (i32.const 1) (i32.const 3) (i32.const 11) (i32.const 3)  (i32.const 8)  (i32.const 13) (i32.const 0))
    (call $reg_cage (local.get $cols) (local.get $ncages) (i32.const 17) (i32.const 1) (i32.const 2) (i32.const 17) (i32.const 21) (i32.const 25) (i32.const 0)  (i32.const 0))

    (call $dlx_solve (local.get $root) (i32.const 24) (ref.func $pick_kakuro_col) (ref.func $decode_kakuro))
  )

  ;; --------------------------------------------------------------------------
  ;; Exported Benchmark Entry Point (pure, idempotent, zero imports)
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $acc i64)

    ;; Reset all mutable state for strict idempotency
    (global.set $rng (i64.const 0xD1A750D0C0161601))
    (global.set $dlx_steps (i64.const 0))
    (global.set $dlx_prunes (i64.const 0))
    (global.set $dlx_covers (i64.const 0))

    (local.set $acc (i64.const 14695981039346656037))

    ;; Solve 3 distinct 16x16 Hexadoku exact-cover instances (1,024 columns each)
    (local.set $acc (call $mix64 (local.get $acc) (call $solve_hexadoku16 (i32.const 44))))
    (local.set $acc (call $mix64 (local.get $acc) (call $solve_hexadoku16 (i32.const 40))))
    (local.set $acc (call $mix64 (local.get $acc) (call $solve_hexadoku16 (i32.const 38))))

    ;; Solve 5x5 and 6x6 Kakuro cross-sum exact-cover instances
    (local.set $acc (call $mix64 (local.get $acc) (call $solve_kakuro_5x5)))
    (local.set $acc (call $mix64 (local.get $acc) (call $solve_kakuro_6x6)))

    ;; Fold DLX search telemetry into final checksum
    (local.set $acc (call $mix64 (local.get $acc) (global.get $dlx_steps)))
    (local.set $acc (call $mix64 (local.get $acc) (global.get $dlx_prunes)))
    (local.set $acc (call $mix64 (local.get $acc) (global.get $dlx_covers)))
    (local.get $acc)
  )
)
