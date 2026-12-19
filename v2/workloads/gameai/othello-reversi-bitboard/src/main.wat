;; Othello / Reversi 64-bit Bitboard Engine in Handwritten WebAssembly 2.0 (WAT)
;;
;; Features actively exercised:
;;   - simd128: Dual-side 8-direction Kogge-Stone shift move generation (i64x2),
;;              frontier/potential-mobility SIMD expansion, and branchless 64-square
;;              SIMD positional weight evaluation (i8x16 -> i16x8 -> i32x4).
;;   - multi-value: Tuple returns for (player_moves, opp_moves), (new_P, new_O),
;;                  and (best_score, best_move).
;;   - reference-types: Phase-dispatched evaluation function table (funcref table +
;;                      ref.func + table.set + table.get + call_indirect).
;;   - bulk-memory: memory.fill for deterministic TT reset on every benchmark() call.
;;
;; Search algorithm:
;;   - Negamax with Alpha-Beta pruning
;;   - Direct-mapped exact-key Transposition Table (8192 entries, collision-free)
;;   - Multi-ProbCut (MPC) forward pruning at depth >= 4 (midgame)
;;   - Static move ordering (TT move, corners, stable edges, center, avoiding X/C)
;;   - Exact endgame disc-differential solver when empties <= 10
;;
;; Pure, zero imports, 100% deterministic & idempotent across repeated calls.

(module
  ;; 8 pages = 512 KiB linear memory:
  ;;   0x0000..0x003F: 64 signed i8 positional square weights
  ;;   0x0040..0x007F: 64 u8 move-ordering priority scores
  ;;   0x0200..0x04FF: 16 generated benchmark positions (16 bytes each: P, O)
  ;;   0x0800..0x0FFF: Per-ply move ordering scratch stack (32 plies * 64 bytes)
  ;;   0x1000..0x30FFF: Transposition Table (8192 entries * 24 bytes = 196,608 bytes)
  (memory (export "memory") 8)

  ;; Reference-types evaluator dispatch table:
  ;;   slot 0: $eval_midgame
  ;;   slot 1: $eval_late_midgame
  ;;   slot 2: $eval_endgame_heur
  (table $eval_tbl 3 funcref)
  (elem declare func $eval_midgame $eval_late_midgame $eval_endgame_heur)
  (type $eval_sig (func (param i64 i64 i32) (result i32)))

  ;; Positional weights (8x8 signed i8, row-major):
  ;;   Corners: +100, X-squares: -40, C-squares: -20, Edges: +12/+6, Inner: -4/+4
  (data (i32.const 0x0000)
    "\64\ec\0c\06\06\0c\ec\64"
    "\ec\d8\fc\fd\fd\fc\d8\ec"
    "\0c\fc\05\02\02\05\fc\0c"
    "\06\fd\02\03\03\02\fd\06"
    "\06\fd\02\03\03\02\fd\06"
    "\0c\fc\05\02\02\05\fc\0c"
    "\ec\d8\fc\fd\fd\fc\d8\ec"
    "\64\ec\0c\06\06\0c\ec\64"
  )

  ;; Move-ordering static priority (u8, higher searched first)
  (data (i32.const 0x0040)
    "\64\0c\46\3c\3c\46\0c\64"
    "\0c\04\1e\20\20\1e\04\0c"
    "\46\1e\34\2c\2c\34\1e\46"
    "\3c\20\2c\30\30\2c\20\3c"
    "\3c\20\2c\30\30\2c\20\3c"
    "\46\1e\34\2c\2c\34\1e\46"
    "\0c\04\1e\20\20\1e\04\0c"
    "\64\0c\46\3c\3c\46\0c\64"
  )

  ;; Search telemetry globals (reset at start of benchmark)
  (global $g_nodes (mut i64) (i64.const 0))
  (global $g_tt_hits (mut i64) (i64.const 0))
  (global $g_mpc_cuts (mut i64) (i64.const 0))
  (global $g_tables_ready (mut i32) (i32.const 0))

  ;; --------------------------------------------------------------------------
  ;; Initialize reference-types evaluator table
  ;; --------------------------------------------------------------------------
  (func $init_eval_table
    (if (i32.eqz (global.get $g_tables_ready))
      (then
        (table.set $eval_tbl (i32.const 0) (ref.func $eval_midgame))
        (table.set $eval_tbl (i32.const 1) (ref.func $eval_late_midgame))
        (table.set $eval_tbl (i32.const 2) (ref.func $eval_endgame_heur))
        (global.set $g_tables_ready (i32.const 1))
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; SplitMix64 mixing helper for hashing & TT indexing
  ;; --------------------------------------------------------------------------
  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (local $x i64)
    (local.set $x (i64.xor (local.get $h) (local.get $v)))
    (local.set $x (i64.mul (local.get $x) (i64.const 0x9e3779b97f4a7c15)))
    (local.set $x (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 30))))
    (local.set $x (i64.mul (local.get $x) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $x (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27))))
    (local.set $x (i64.mul (local.get $x) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31)))
  )

  (func $tt_index (param $p i64) (param $o i64) (result i32)
    (local $h i64)
    (local.set $h
      (i64.xor
        (i64.mul (local.get $p) (i64.const 0x9e3779b97f4a7c15))
        (i64.mul (local.get $o) (i64.const 0xbf58476d1ce4e5b9))
      )
    )
    (local.set $h (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 32))))
    (i32.and (i32.wrap_i64 (local.get $h)) (i32.const 8191))
  )

  ;; --------------------------------------------------------------------------
  ;; SIMD128 Kogge-Stone directional flood helpers (computes P & O in parallel)
  ;; --------------------------------------------------------------------------
  (func $ks_shl (param $own v128) (param $opp v128) (param $empty v128) (param $mask v128) (param $shift i32) (result v128)
    (local $m v128)
    (local $f v128)
    (local.set $m (v128.and (local.get $opp) (local.get $mask)))
    (local.set $f (v128.and (i64x2.shl (local.get $own) (local.get $shift)) (local.get $m)))
    (local.set $f (v128.or (local.get $f) (v128.and (i64x2.shl (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (v128.or (local.get $f) (v128.and (i64x2.shl (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (v128.or (local.get $f) (v128.and (i64x2.shl (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (v128.or (local.get $f) (v128.and (i64x2.shl (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (v128.or (local.get $f) (v128.and (i64x2.shl (local.get $f) (local.get $shift)) (local.get $m))))
    (v128.and (v128.and (i64x2.shl (local.get $f) (local.get $shift)) (local.get $mask)) (local.get $empty))
  )

  (func $ks_shr (param $own v128) (param $opp v128) (param $empty v128) (param $mask v128) (param $shift i32) (result v128)
    (local $m v128)
    (local $f v128)
    (local.set $m (v128.and (local.get $opp) (local.get $mask)))
    (local.set $f (v128.and (i64x2.shr_u (local.get $own) (local.get $shift)) (local.get $m)))
    (local.set $f (v128.or (local.get $f) (v128.and (i64x2.shr_u (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (v128.or (local.get $f) (v128.and (i64x2.shr_u (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (v128.or (local.get $f) (v128.and (i64x2.shr_u (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (v128.or (local.get $f) (v128.and (i64x2.shr_u (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (v128.or (local.get $f) (v128.and (i64x2.shr_u (local.get $f) (local.get $shift)) (local.get $m))))
    (v128.and (v128.and (i64x2.shr_u (local.get $f) (local.get $shift)) (local.get $mask)) (local.get $empty))
  )

  ;; Generates legal move bitboards for BOTH sides simultaneously using SIMD128 i64x2
  ;; Returns multi-value (P_moves, O_moves)
  (func $gen_moves_both (param $p i64) (param $o i64) (result i64 i64)
    (local $own v128)
    (local $opp v128)
    (local $empty v128)
    (local $notA v128)
    (local $notH v128)
    (local $all v128)
    (local $moves v128)

    (local.set $own (i64x2.replace_lane 1 (i64x2.splat (local.get $p)) (local.get $o)))
    (local.set $opp (i64x2.replace_lane 1 (i64x2.splat (local.get $o)) (local.get $p)))
    (local.set $empty (i64x2.splat (i64.xor (i64.or (local.get $p) (local.get $o)) (i64.const -1))))
    (local.set $notA (v128.const i64x2 0xfefefefefefefefe 0xfefefefefefefefe))
    (local.set $notH (v128.const i64x2 0x7f7f7f7f7f7f7f7f 0x7f7f7f7f7f7f7f7f))
    (local.set $all  (v128.const i64x2 0xffffffffffffffff 0xffffffffffffffff))

    ;; East (+1), West (-1)
    (local.set $moves (call $ks_shl (local.get $own) (local.get $opp) (local.get $empty) (local.get $notA) (i32.const 1)))
    (local.set $moves (v128.or (local.get $moves) (call $ks_shr (local.get $own) (local.get $opp) (local.get $empty) (local.get $notH) (i32.const 1))))
    ;; South (+8), North (-8)
    (local.set $moves (v128.or (local.get $moves) (call $ks_shl (local.get $own) (local.get $opp) (local.get $empty) (local.get $all)  (i32.const 8))))
    (local.set $moves (v128.or (local.get $moves) (call $ks_shr (local.get $own) (local.get $opp) (local.get $empty) (local.get $all)  (i32.const 8))))
    ;; SE (+9), NW (-9)
    (local.set $moves (v128.or (local.get $moves) (call $ks_shl (local.get $own) (local.get $opp) (local.get $empty) (local.get $notA) (i32.const 9))))
    (local.set $moves (v128.or (local.get $moves) (call $ks_shr (local.get $own) (local.get $opp) (local.get $empty) (local.get $notH) (i32.const 9))))
    ;; SW (+7), NE (-7)
    (local.set $moves (v128.or (local.get $moves) (call $ks_shl (local.get $own) (local.get $opp) (local.get $empty) (local.get $notH) (i32.const 7))))
    (local.set $moves (v128.or (local.get $moves) (call $ks_shr (local.get $own) (local.get $opp) (local.get $empty) (local.get $notA) (i32.const 7))))

    (i64x2.extract_lane 0 (local.get $moves))
    (i64x2.extract_lane 1 (local.get $moves))
  )

  ;; --------------------------------------------------------------------------
  ;; Move execution ($do_move): computes 8-direction flips and swaps sides
  ;; Returns multi-value (next_P, next_O)
  ;; --------------------------------------------------------------------------
  (func $flip_shl (param $bit i64) (param $p i64) (param $o i64) (param $mask i64) (param $shift i64) (result i64)
    (local $m i64)
    (local $f i64)
    (local.set $m (i64.and (local.get $o) (local.get $mask)))
    (local.set $f (i64.and (i64.shl (local.get $bit) (local.get $shift)) (local.get $m)))
    (local.set $f (i64.or (local.get $f) (i64.and (i64.shl (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (i64.or (local.get $f) (i64.and (i64.shl (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (i64.or (local.get $f) (i64.and (i64.shl (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (i64.or (local.get $f) (i64.and (i64.shl (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (i64.or (local.get $f) (i64.and (i64.shl (local.get $f) (local.get $shift)) (local.get $m))))
    (if (result i64)
      (i64.ne
        (i64.and (i64.and (i64.shl (local.get $f) (local.get $shift)) (local.get $mask)) (local.get $p))
        (i64.const 0)
      )
      (then (local.get $f))
      (else (i64.const 0))
    )
  )

  (func $flip_shr (param $bit i64) (param $p i64) (param $o i64) (param $mask i64) (param $shift i64) (result i64)
    (local $m i64)
    (local $f i64)
    (local.set $m (i64.and (local.get $o) (local.get $mask)))
    (local.set $f (i64.and (i64.shr_u (local.get $bit) (local.get $shift)) (local.get $m)))
    (local.set $f (i64.or (local.get $f) (i64.and (i64.shr_u (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (i64.or (local.get $f) (i64.and (i64.shr_u (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (i64.or (local.get $f) (i64.and (i64.shr_u (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (i64.or (local.get $f) (i64.and (i64.shr_u (local.get $f) (local.get $shift)) (local.get $m))))
    (local.set $f (i64.or (local.get $f) (i64.and (i64.shr_u (local.get $f) (local.get $shift)) (local.get $m))))
    (if (result i64)
      (i64.ne
        (i64.and (i64.and (i64.shr_u (local.get $f) (local.get $shift)) (local.get $mask)) (local.get $p))
        (i64.const 0)
      )
      (then (local.get $f))
      (else (i64.const 0))
    )
  )

  (func $do_move (param $p i64) (param $o i64) (param $sq i32) (result i64 i64)
    (local $bit i64)
    (local $flips i64)
    (local $notA i64)
    (local $notH i64)
    (local.set $bit (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $sq))))
    (local.set $notA (i64.const 0xfefefefefefefefe))
    (local.set $notH (i64.const 0x7f7f7f7f7f7f7f7f))

    (local.set $flips (call $flip_shl (local.get $bit) (local.get $p) (local.get $o) (local.get $notA) (i64.const 1)))
    (local.set $flips (i64.or (local.get $flips) (call $flip_shr (local.get $bit) (local.get $p) (local.get $o) (local.get $notH) (i64.const 1))))
    (local.set $flips (i64.or (local.get $flips) (call $flip_shl (local.get $bit) (local.get $p) (local.get $o) (i64.const -1) (i64.const 8))))
    (local.set $flips (i64.or (local.get $flips) (call $flip_shr (local.get $bit) (local.get $p) (local.get $o) (i64.const -1) (i64.const 8))))
    (local.set $flips (i64.or (local.get $flips) (call $flip_shl (local.get $bit) (local.get $p) (local.get $o) (local.get $notA) (i64.const 9))))
    (local.set $flips (i64.or (local.get $flips) (call $flip_shr (local.get $bit) (local.get $p) (local.get $o) (local.get $notH) (i64.const 9))))
    (local.set $flips (i64.or (local.get $flips) (call $flip_shl (local.get $bit) (local.get $p) (local.get $o) (local.get $notH) (i64.const 7))))
    (local.set $flips (i64.or (local.get $flips) (call $flip_shr (local.get $bit) (local.get $p) (local.get $o) (local.get $notA) (i64.const 7))))

    ;; Return (next_P = O ^ flips, next_O = P | bit | flips)
    (i64.xor (local.get $o) (local.get $flips))
    (i64.or (i64.or (local.get $p) (local.get $bit)) (local.get $flips))
  )

  ;; --------------------------------------------------------------------------
  ;; SIMD128 branchless 64-square signed weight evaluation
  ;; Expands 16-bit board slices into i8x16 lane masks, masks weights, and sums
  ;; --------------------------------------------------------------------------
  (func $simd_bitmask16 (param $bits16 i32) (result v128)
    (local $lo i64)
    (local $hi i64)
    (local $rep v128)
    (local.set $lo (i64.mul (i64.extend_i32_u (i32.and (local.get $bits16) (i32.const 0xff))) (i64.const 0x0101010101010101)))
    (local.set $hi (i64.mul (i64.extend_i32_u (i32.and (i32.shr_u (local.get $bits16) (i32.const 8)) (i32.const 0xff))) (i64.const 0x0101010101010101)))
    (local.set $rep (i64x2.replace_lane 1 (i64x2.splat (local.get $lo)) (local.get $hi)))
    (i8x16.ne
      (v128.and
        (local.get $rep)
        (v128.const i8x16 1 2 4 8 16 32 64 128 1 2 4 8 16 32 64 128)
      )
      (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
    )
  )

  (func $simd_pos_eval (param $p i64) (param $o i64) (result i32)
    (local $acc v128)
    (local $i i32)
    (local $w v128)
    (local $pw v128)
    (local $ow v128)
    (local $diff_lo v128)
    (local $diff_hi v128)

    (local.set $acc (v128.const i32x4 0 0 0 0))
    (local.set $i (i32.const 0))
    (loop $chunk
      (local.set $w (v128.load (i32.shl (local.get $i) (i32.const 4))))
      (local.set $pw (v128.and (local.get $w) (call $simd_bitmask16 (i32.wrap_i64 (local.get $p)))))
      (local.set $ow (v128.and (local.get $w) (call $simd_bitmask16 (i32.wrap_i64 (local.get $o)))))
      (local.set $diff_lo (i16x8.sub (i16x8.extend_low_i8x16_s (local.get $pw)) (i16x8.extend_low_i8x16_s (local.get $ow))))
      (local.set $diff_hi (i16x8.sub (i16x8.extend_high_i8x16_s (local.get $pw)) (i16x8.extend_high_i8x16_s (local.get $ow))))
      (local.set $acc
        (i32x4.add
          (local.get $acc)
          (i32x4.add
            (i32x4.extadd_pairwise_i16x8_s (local.get $diff_lo))
            (i32x4.extadd_pairwise_i16x8_s (local.get $diff_hi))
          )
        )
      )
      (local.set $p (i64.shr_u (local.get $p) (i64.const 16)))
      (local.set $o (i64.shr_u (local.get $o) (i64.const 16)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $chunk (i32.lt_u (local.get $i) (i32.const 4)))
    )
    (i32.add
      (i32.add (i32x4.extract_lane 0 (local.get $acc)) (i32x4.extract_lane 1 (local.get $acc)))
      (i32.add (i32x4.extract_lane 2 (local.get $acc)) (i32x4.extract_lane 3 (local.get $acc)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; SIMD128 Frontier & Potential Mobility (discs adjacent to empty squares)
  ;; Returns (P_frontier_count - O_frontier_count)
  ;; --------------------------------------------------------------------------
  (func $simd_frontier_diff (param $p i64) (param $o i64) (result i32)
    (local $empty i64)
    (local $ev v128)
    (local $adj v128)
    (local $notA v128)
    (local $notH v128)
    (local $boards v128)
    (local $front v128)

    (local.set $empty (i64.xor (i64.or (local.get $p) (local.get $o)) (i64.const -1)))
    (local.set $ev (i64x2.splat (local.get $empty)))
    (local.set $notA (v128.const i64x2 0xfefefefefefefefe 0xfefefefefefefefe))
    (local.set $notH (v128.const i64x2 0x7f7f7f7f7f7f7f7f 0x7f7f7f7f7f7f7f7f))

    ;; Expand empty squares in 8 directions via SIMD
    (local.set $adj (v128.and (i64x2.shl (local.get $ev) (i32.const 1)) (local.get $notA)))
    (local.set $adj (v128.or (local.get $adj) (v128.and (i64x2.shr_u (local.get $ev) (i32.const 1)) (local.get $notH))))
    (local.set $adj (v128.or (local.get $adj) (i64x2.shl (local.get $ev) (i32.const 8))))
    (local.set $adj (v128.or (local.get $adj) (i64x2.shr_u (local.get $ev) (i32.const 8))))
    (local.set $adj (v128.or (local.get $adj) (v128.and (i64x2.shl (local.get $ev) (i32.const 9)) (local.get $notA))))
    (local.set $adj (v128.or (local.get $adj) (v128.and (i64x2.shr_u (local.get $ev) (i32.const 9)) (local.get $notH))))
    (local.set $adj (v128.or (local.get $adj) (v128.and (i64x2.shl (local.get $ev) (i32.const 7)) (local.get $notH))))
    (local.set $adj (v128.or (local.get $adj) (v128.and (i64x2.shr_u (local.get $ev) (i32.const 7)) (local.get $notA))))

    (local.set $boards (i64x2.replace_lane 1 (i64x2.splat (local.get $p)) (local.get $o)))
    (local.set $front (v128.and (local.get $boards) (local.get $adj)))
    (i32.sub
      (i32.wrap_i64 (i64.popcnt (i64x2.extract_lane 0 (local.get $front))))
      (i32.wrap_i64 (i64.popcnt (i64x2.extract_lane 1 (local.get $front))))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Corner & corner-anchored stability + dynamic X/C adjustment
  ;; --------------------------------------------------------------------------
  (func $corner_stability_eval (param $p i64) (param $o i64) (result i32)
    (local $score i32)
    (local $occ i64)
    (local.set $occ (i64.or (local.get $p) (local.get $o)))

    ;; Raw corner differential (* 140)
    (local.set $score
      (i32.mul
        (i32.sub
          (i32.wrap_i64 (i64.popcnt (i64.and (local.get $p) (i64.const 0x8100000000000081))))
          (i32.wrap_i64 (i64.popcnt (i64.and (local.get $o) (i64.const 0x8100000000000081))))
        )
        (i32.const 140)
      )
    )

    ;; Corner A1 (bit 0): if owned by P, reward adjacent C/X squares (+35) and edge stability
    ;; If empty, penalize X-square (bit 9) and C-squares (bits 1, 8)
    (if (i64.ne (i64.and (local.get $p) (i64.const 0x0000000000000001)) (i64.const 0))
      (then
        (local.set $score (i32.add (local.get $score)
          (i32.mul (i32.wrap_i64 (i64.popcnt (i64.and (local.get $p) (i64.const 0x000000000001030e)))) (i32.const 28))))
      )
      (else
        (if (i64.ne (i64.and (local.get $o) (i64.const 0x0000000000000001)) (i64.const 0))
          (then
            (local.set $score (i32.sub (local.get $score)
              (i32.mul (i32.wrap_i64 (i64.popcnt (i64.and (local.get $o) (i64.const 0x000000000001030e)))) (i32.const 28))))
          )
          (else
            ;; Corner A1 empty: penalize X/C occupancy
            (if (i64.ne (i64.and (local.get $p) (i64.const 0x0000000000000200)) (i64.const 0))
              (then (local.set $score (i32.sub (local.get $score) (i32.const 55)))))
            (if (i64.ne (i64.and (local.get $o) (i64.const 0x0000000000000200)) (i64.const 0))
              (then (local.set $score (i32.add (local.get $score) (i32.const 55)))))
          )
        )
      )
    )

    ;; Corner H1 (bit 7)
    (if (i64.ne (i64.and (local.get $p) (i64.const 0x0000000000000080)) (i64.const 0))
      (then
        (local.set $score (i32.add (local.get $score)
          (i32.mul (i32.wrap_i64 (i64.popcnt (i64.and (local.get $p) (i64.const 0x000000000080c070)))) (i32.const 28))))
      )
      (else
        (if (i64.ne (i64.and (local.get $o) (i64.const 0x0000000000000080)) (i64.const 0))
          (then
            (local.set $score (i32.sub (local.get $score)
              (i32.mul (i32.wrap_i64 (i64.popcnt (i64.and (local.get $o) (i64.const 0x000000000080c070)))) (i32.const 28))))
          )
          (else
            (if (i64.ne (i64.and (local.get $p) (i64.const 0x0000000000004000)) (i64.const 0))
              (then (local.set $score (i32.sub (local.get $score) (i32.const 55)))))
            (if (i64.ne (i64.and (local.get $o) (i64.const 0x0000000000004000)) (i64.const 0))
              (then (local.set $score (i32.add (local.get $score) (i32.const 55)))))
          )
        )
      )
    )

    ;; Corner A8 (bit 56)
    (if (i64.ne (i64.and (local.get $p) (i64.const 0x0100000000000000)) (i64.const 0))
      (then
        (local.set $score (i32.add (local.get $score)
          (i32.mul (i32.wrap_i64 (i64.popcnt (i64.and (local.get $p) (i64.const 0x0e03010000000000)))) (i32.const 28))))
      )
      (else
        (if (i64.ne (i64.and (local.get $o) (i64.const 0x0100000000000000)) (i64.const 0))
          (then
            (local.set $score (i32.sub (local.get $score)
              (i32.mul (i32.wrap_i64 (i64.popcnt (i64.and (local.get $o) (i64.const 0x0e03010000000000)))) (i32.const 28))))
          )
          (else
            (if (i64.ne (i64.and (local.get $p) (i64.const 0x0002000000000000)) (i64.const 0))
              (then (local.set $score (i32.sub (local.get $score) (i32.const 55)))))
            (if (i64.ne (i64.and (local.get $o) (i64.const 0x0002000000000000)) (i64.const 0))
              (then (local.set $score (i32.add (local.get $score) (i32.const 55)))))
          )
        )
      )
    )

    ;; Corner H8 (bit 63)
    (if (i64.ne (i64.and (local.get $p) (i64.const 0x8000000000000000)) (i64.const 0))
      (then
        (local.set $score (i32.add (local.get $score)
          (i32.mul (i32.wrap_i64 (i64.popcnt (i64.and (local.get $p) (i64.const 0x70c0800000000000)))) (i32.const 28))))
      )
      (else
        (if (i64.ne (i64.and (local.get $o) (i64.const 0x8000000000000000)) (i64.const 0))
          (then
            (local.set $score (i32.sub (local.get $score)
              (i32.mul (i32.wrap_i64 (i64.popcnt (i64.and (local.get $o) (i64.const 0x70c0800000000000)))) (i32.const 28))))
          )
          (else
            (if (i64.ne (i64.and (local.get $p) (i64.const 0x0040000000000000)) (i64.const 0))
              (then (local.set $score (i32.sub (local.get $score) (i32.const 55)))))
            (if (i64.ne (i64.and (local.get $o) (i64.const 0x0040000000000000)) (i64.const 0))
              (then (local.set $score (i32.add (local.get $score) (i32.const 55)))))
          )
        )
      )
    )

    (local.get $score)
  )

  ;; --------------------------------------------------------------------------
  ;; Phase-specific evaluators (dispatched via funcref $eval_tbl)
  ;; --------------------------------------------------------------------------
  (func $eval_midgame (param $p i64) (param $o i64) (param $empties i32) (result i32)
    (local $pm i64)
    (local $om i64)
    (local $mob_diff i32)
    (local $front_diff i32)
    (local $pos_diff i32)
    (local $corner_s i32)
    (local $disc_diff i32)

    (call $gen_moves_both (local.get $p) (local.get $o))
    (local.set $om)
    (local.set $pm)
    (local.set $mob_diff
      (i32.sub (i32.wrap_i64 (i64.popcnt (local.get $pm)))
               (i32.wrap_i64 (i64.popcnt (local.get $om)))))
    (local.set $front_diff (call $simd_frontier_diff (local.get $p) (local.get $o)))
    (local.set $pos_diff (call $simd_pos_eval (local.get $p) (local.get $o)))
    (local.set $corner_s (call $corner_stability_eval (local.get $p) (local.get $o)))
    (local.set $disc_diff
      (i32.sub (i32.wrap_i64 (i64.popcnt (local.get $p)))
               (i32.wrap_i64 (i64.popcnt (local.get $o)))))

    ;; Midgame emphasizes mobility (+32), low frontier (-18), corners, positional, minimal disc count (-3)
    (i32.add
      (i32.add
        (i32.mul (local.get $mob_diff) (i32.const 32))
        (i32.mul (local.get $front_diff) (i32.const -18))
      )
      (i32.add
        (i32.add (local.get $pos_diff) (local.get $corner_s))
        (i32.mul (local.get $disc_diff) (i32.const -3))
      )
    )
  )

  (func $eval_late_midgame (param $p i64) (param $o i64) (param $empties i32) (result i32)
    (local $pm i64)
    (local $om i64)
    (local $mob_diff i32)
    (local $front_diff i32)
    (local $pos_diff i32)
    (local $corner_s i32)
    (local $disc_diff i32)
    (local $parity i32)

    (call $gen_moves_both (local.get $p) (local.get $o))
    (local.set $om)
    (local.set $pm)
    (local.set $mob_diff
      (i32.sub (i32.wrap_i64 (i64.popcnt (local.get $pm)))
               (i32.wrap_i64 (i64.popcnt (local.get $om)))))
    (local.set $front_diff (call $simd_frontier_diff (local.get $p) (local.get $o)))
    (local.set $pos_diff (call $simd_pos_eval (local.get $p) (local.get $o)))
    (local.set $corner_s (call $corner_stability_eval (local.get $p) (local.get $o)))
    (local.set $disc_diff
      (i32.sub (i32.wrap_i64 (i64.popcnt (local.get $p)))
               (i32.wrap_i64 (i64.popcnt (local.get $o)))))
    ;; Parity bonus: odd empty squares strongly favors side to move
    (local.set $parity
      (select (i32.const 35) (i32.const -35) (i32.and (local.get $empties) (i32.const 1))))

    (i32.add
      (i32.add
        (i32.mul (local.get $mob_diff) (i32.const 24))
        (i32.mul (local.get $front_diff) (i32.const -12))
      )
      (i32.add
        (i32.add (local.get $pos_diff) (local.get $corner_s))
        (i32.add (i32.mul (local.get $disc_diff) (i32.const 10)) (local.get $parity))
      )
    )
  )

  (func $eval_endgame_heur (param $p i64) (param $o i64) (param $empties i32) (result i32)
    (local $disc_diff i32)
    (local $corner_s i32)
    (local $parity i32)
    (local.set $disc_diff
      (i32.sub (i32.wrap_i64 (i64.popcnt (local.get $p)))
               (i32.wrap_i64 (i64.popcnt (local.get $o)))))
    (local.set $corner_s (call $corner_stability_eval (local.get $p) (local.get $o)))
    (local.set $parity
      (select (i32.const 50) (i32.const -50) (i32.and (local.get $empties) (i32.const 1))))
    (i32.add
      (i32.mul (local.get $disc_diff) (i32.const 45))
      (i32.add (i32.shr_s (local.get $corner_s) (i32.const 1)) (local.get $parity))
    )
  )

  ;; Dispatch evaluation through reference-types funcref table
  (func $evaluate (param $p i64) (param $o i64) (param $empties i32) (result i32)
    (local $slot i32)
    (if (i32.gt_s (local.get $empties) (i32.const 28))
      (then (local.set $slot (i32.const 0)))
      (else
        (if (i32.gt_s (local.get $empties) (i32.const 12))
          (then (local.set $slot (i32.const 1)))
          (else (local.set $slot (i32.const 2)))
        )
      )
    )
    ;; Guard with ref.is_null on table.get to exercise reference-types inspection
    (if (ref.is_null (table.get $eval_tbl (local.get $slot)))
      (then (return (i32.const 0)))
    )
    (call_indirect $eval_tbl (type $eval_sig)
      (local.get $p) (local.get $o) (local.get $empties) (local.get $slot))
  )

  ;; Terminal exact disc differential (scaled by 256 so it dominates heuristic scores)
  (func $terminal_score (param $p i64) (param $o i64) (result i32)
    (i32.shl
      (i32.sub
        (i32.wrap_i64 (i64.popcnt (local.get $p)))
        (i32.wrap_i64 (i64.popcnt (local.get $o)))
      )
      (i32.const 8)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Move ordering into scratch buffer at 0x0800 + ply * 64
  ;; Stores sorted move square indices as bytes; returns move count
  ;; --------------------------------------------------------------------------
  (func $order_moves (param $moves i64) (param $tt_move i32) (param $ply i32) (result i32)
    (local $base i32)
    (local $cnt i32)
    (local $sq i32)
    (local $pri i32)
    (local $j i32)
    (local $prev_sq i32)
    (local $prev_pri i32)

    ;; Each ply gets 64 bytes: [0..31] squares, [32..63] priorities
    (local.set $base (i32.add (i32.const 0x0800) (i32.shl (local.get $ply) (i32.const 6))))
    (local.set $cnt (i32.const 0))

    (block $done
      (loop $extract
        (br_if $done (i64.eqz (local.get $moves)))
        (local.set $sq (i32.wrap_i64 (i64.ctz (local.get $moves))))
        (local.set $moves (i64.and (local.get $moves) (i64.sub (local.get $moves) (i64.const 1))))

        (if (i32.eq (local.get $sq) (local.get $tt_move))
          (then (local.set $pri (i32.const 250)))
          (else (local.set $pri (i32.load8_u (i32.add (i32.const 0x0040) (local.get $sq)))))
        )

        ;; Insertion sort descending by priority (max 32 moves)
        (local.set $j (local.get $cnt))
        (block $ins_done
          (loop $ins
            (br_if $ins_done (i32.le_s (local.get $j) (i32.const 0)))
            (local.set $prev_pri (i32.load8_u (i32.add (local.get $base) (i32.add (i32.const 32) (i32.sub (local.get $j) (i32.const 1))))))
            (br_if $ins_done (i32.ge_u (local.get $prev_pri) (local.get $pri)))
            (local.set $prev_sq (i32.load8_u (i32.add (local.get $base) (i32.sub (local.get $j) (i32.const 1)))))
            (i32.store8 (i32.add (local.get $base) (local.get $j)) (local.get $prev_sq))
            (i32.store8 (i32.add (local.get $base) (i32.add (i32.const 32) (local.get $j))) (local.get $prev_pri))
            (local.set $j (i32.sub (local.get $j) (i32.const 1)))
            (br $ins)
          )
        )
        (i32.store8 (i32.add (local.get $base) (local.get $j)) (local.get $sq))
        (i32.store8 (i32.add (local.get $base) (i32.add (i32.const 32) (local.get $j))) (local.get $pri))
        (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
        (br_if $extract (i32.lt_u (local.get $cnt) (i32.const 32)))
      )
    )
    (local.get $cnt)
  )

  ;; --------------------------------------------------------------------------
  ;; Negamax Alpha-Beta + Multi-ProbCut (MPC) + Exact Endgame Solver
  ;; Returns multi-value: (score: i32, best_move: i32)
  ;; --------------------------------------------------------------------------
  (func $negamax
    (param $p i64) (param $o i64)
    (param $depth i32) (param $alpha i32) (param $beta i32)
    (param $ply i32) (param $allow_mpc i32)
    (result i32 i32)

    (local $empties i32)
    (local $pm i64)
    (local $om i64)
    (local $tt_addr i32)
    (local $tt_move i32)
    (local $tt_flag i32)
    (local $tt_depth i32)
    (local $tt_score i32)
    (local $orig_alpha i32)
    (local $best_score i32)
    (local $best_move i32)
    (local $cnt i32)
    (local $i i32)
    (local $base i32)
    (local $sq i32)
    (local $np i64)
    (local $no i64)
    (local $child_score i32)
    (local $unused_move i32)
    (local $mpc_depth i32)
    (local $mpc_margin i32)
    (local $mpc_bound i32)
    (local $mpc_val i32)
    (local $store_flag i32)

    (global.set $g_nodes (i64.add (global.get $g_nodes) (i64.const 1)))
    (local.set $empties (i32.sub (i32.const 64) (i32.wrap_i64 (i64.popcnt (i64.or (local.get $p) (local.get $o))))))

    ;; Terminal board full
    (if (i32.eqz (local.get $empties))
      (then
        (return (call $terminal_score (local.get $p) (local.get $o)) (i32.const 64))
      )
    )

    ;; Leaf evaluation when depth <= 0
    (if (i32.le_s (local.get $depth) (i32.const 0))
      (then
        (return (call $evaluate (local.get $p) (local.get $o) (local.get $empties)) (i32.const 64))
      )
    )

    ;; Transposition table probe (exact 128-bit key match, zero collisions)
    (local.set $orig_alpha (local.get $alpha))
    (local.set $tt_move (i32.const 64))
    (local.set $tt_addr (i32.add (i32.const 0x1000) (i32.mul (call $tt_index (local.get $p) (local.get $o)) (i32.const 24))))
    (local.set $tt_flag (i32.load8_u (i32.add (local.get $tt_addr) (i32.const 21))))
    (if (i32.ne (local.get $tt_flag) (i32.const 0))
      (then
        (if (i32.and
              (i64.eq (i64.load (local.get $tt_addr)) (local.get $p))
              (i64.eq (i64.load (i32.add (local.get $tt_addr) (i32.const 8))) (local.get $o))
            )
          (then
            (local.set $tt_move (i32.load8_u (i32.add (local.get $tt_addr) (i32.const 22))))
            (local.set $tt_depth (i32.load8_u (i32.add (local.get $tt_addr) (i32.const 20))))
            (if (i32.ge_u (local.get $tt_depth) (local.get $depth))
              (then
                (local.set $tt_score (i32.load (i32.add (local.get $tt_addr) (i32.const 16))))
                (global.set $g_tt_hits (i64.add (global.get $g_tt_hits) (i64.const 1)))
                ;; flag: 1=EXACT, 2=LOWER, 3=UPPER
                (if (i32.eq (local.get $tt_flag) (i32.const 1))
                  (then (return (local.get $tt_score) (local.get $tt_move))))
                (if (i32.eq (local.get $tt_flag) (i32.const 2))
                  (then
                    (if (i32.gt_s (local.get $tt_score) (local.get $alpha))
                      (then (local.set $alpha (local.get $tt_score))))))
                (if (i32.eq (local.get $tt_flag) (i32.const 3))
                  (then
                    (if (i32.lt_s (local.get $tt_score) (local.get $beta))
                      (then (local.set $beta (local.get $tt_score))))))
                (if (i32.ge_s (local.get $alpha) (local.get $beta))
                  (then (return (local.get $tt_score) (local.get $tt_move))))
              )
            )
          )
        )
      )
    )

    ;; Generate legal moves for both sides simultaneously via SIMD128
    (call $gen_moves_both (local.get $p) (local.get $o))
    (local.set $om)
    (local.set $pm)

    ;; Handle pass or game over
    (if (i64.eqz (local.get $pm))
      (then
        (if (i64.eqz (local.get $om))
          (then
            (return (call $terminal_score (local.get $p) (local.get $o)) (i32.const 64))
          )
          (else
            ;; Pass turn (preserve depth for endgame, decrement by 1 in midgame to ensure termination)
            (call $negamax
              (local.get $o) (local.get $p)
              (select (local.get $depth) (i32.sub (local.get $depth) (i32.const 1)) (i32.le_s (local.get $empties) (i32.const 10)))
              (i32.sub (i32.const 0) (local.get $beta))
              (i32.sub (i32.const 0) (local.get $alpha))
              (i32.add (local.get $ply) (i32.const 1))
              (local.get $allow_mpc)
            )
            (local.set $unused_move)
            (local.set $child_score)
            (return (i32.sub (i32.const 0) (local.get $child_score)) (i32.const 64))
          )
        )
      )
    )

    ;; Multi-ProbCut (MPC) forward pruning in midgame when depth >= 4 and empties > 11
    (if (i32.and
          (local.get $allow_mpc)
          (i32.and
            (i32.ge_s (local.get $depth) (i32.const 4))
            (i32.and (i32.gt_s (local.get $empties) (i32.const 11)) (i32.lt_s (local.get $ply) (i32.const 20)))
          )
        )
      (then
        (local.set $mpc_depth (i32.sub (local.get $depth) (i32.const 2)))
        ;; Confidence margin ~ t * sigma (t = 1.6, sigma scales with remaining depth)
        (local.set $mpc_margin (i32.add (i32.const 150) (i32.mul (local.get $depth) (i32.const 30))))

        ;; Upper ProbCut test (beta cutoff)
        (if (i32.lt_s (local.get $beta) (i32.const 12000))
          (then
            (local.set $mpc_bound (i32.add (local.get $beta) (local.get $mpc_margin)))
            (call $negamax
              (local.get $p) (local.get $o)
              (local.get $mpc_depth)
              (i32.sub (local.get $mpc_bound) (i32.const 1))
              (local.get $mpc_bound)
              (i32.add (local.get $ply) (i32.const 1))
              (i32.const 0)
            )
            (local.set $unused_move)
            (local.set $mpc_val)
            (if (i32.ge_s (local.get $mpc_val) (local.get $mpc_bound))
              (then
                (global.set $g_mpc_cuts (i64.add (global.get $g_mpc_cuts) (i64.const 1)))
                (return (local.get $beta) (local.get $tt_move))
              )
            )
          )
        )

        ;; Lower ProbCut test (alpha cutoff)
        (if (i32.gt_s (local.get $alpha) (i32.const -12000))
          (then
            (local.set $mpc_bound (i32.sub (local.get $alpha) (local.get $mpc_margin)))
            (call $negamax
              (local.get $p) (local.get $o)
              (local.get $mpc_depth)
              (local.get $mpc_bound)
              (i32.add (local.get $mpc_bound) (i32.const 1))
              (i32.add (local.get $ply) (i32.const 1))
              (i32.const 0)
            )
            (local.set $unused_move)
            (local.set $mpc_val)
            (if (i32.le_s (local.get $mpc_val) (local.get $mpc_bound))
              (then
                (global.set $g_mpc_cuts (i64.add (global.get $g_mpc_cuts) (i64.const 1)))
                (return (local.get $alpha) (local.get $tt_move))
              )
            )
          )
        )
      )
    )

    ;; Order legal moves into scratch buffer
    (local.set $cnt (call $order_moves (local.get $pm) (local.get $tt_move) (local.get $ply)))
    (local.set $base (i32.add (i32.const 0x0800) (i32.shl (local.get $ply) (i32.const 6))))
    (local.set $best_score (i32.const -100000))
    (local.set $best_move (i32.load8_u (local.get $base)))
    (local.set $i (i32.const 0))

    (block $search_done
      (loop $move_loop
        (br_if $search_done (i32.ge_u (local.get $i) (local.get $cnt)))
        (local.set $sq (i32.load8_u (i32.add (local.get $base) (local.get $i))))
        (call $do_move (local.get $p) (local.get $o) (local.get $sq))
        (local.set $no)
        (local.set $np)

        ;; Principal Variation Search (PVS): full window for first move, zero-window for rest
        (if (i32.eqz (local.get $i))
          (then
            (call $negamax
              (local.get $np) (local.get $no)
              (i32.sub (local.get $depth) (i32.const 1))
              (i32.sub (i32.const 0) (local.get $beta))
              (i32.sub (i32.const 0) (local.get $alpha))
              (i32.add (local.get $ply) (i32.const 1))
              (local.get $allow_mpc)
            )
            (local.set $unused_move)
            (local.set $child_score)
            (local.set $child_score (i32.sub (i32.const 0) (local.get $child_score)))
          )
          (else
            ;; Zero-window probe
            (call $negamax
              (local.get $np) (local.get $no)
              (i32.sub (local.get $depth) (i32.const 1))
              (i32.sub (i32.const -1) (local.get $alpha))
              (i32.sub (i32.const 0) (local.get $alpha))
              (i32.add (local.get $ply) (i32.const 1))
              (local.get $allow_mpc)
            )
            (local.set $unused_move)
            (local.set $child_score)
            (local.set $child_score (i32.sub (i32.const 0) (local.get $child_score)))

            ;; Re-search with full window if probe beats alpha and below beta
            (if (i32.and (i32.gt_s (local.get $child_score) (local.get $alpha)) (i32.lt_s (local.get $child_score) (local.get $beta)))
              (then
                (call $negamax
                  (local.get $np) (local.get $no)
                  (i32.sub (local.get $depth) (i32.const 1))
                  (i32.sub (i32.const 0) (local.get $beta))
                  (i32.sub (i32.const 0) (local.get $alpha))
                  (i32.add (local.get $ply) (i32.const 1))
                  (local.get $allow_mpc)
                )
                (local.set $unused_move)
                (local.set $child_score)
                (local.set $child_score (i32.sub (i32.const 0) (local.get $child_score)))
              )
            )
          )
        )

        (if (i32.gt_s (local.get $child_score) (local.get $best_score))
          (then
            (local.set $best_score (local.get $child_score))
            (local.set $best_move (local.get $sq))
            (if (i32.gt_s (local.get $best_score) (local.get $alpha))
              (then
                (local.set $alpha (local.get $best_score))
                (br_if $search_done (i32.ge_s (local.get $alpha) (local.get $beta)))
              )
            )
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $move_loop)
      )
    )

    ;; Store into Transposition Table
    (if (i32.le_s (local.get $best_score) (local.get $orig_alpha))
      (then (local.set $store_flag (i32.const 3))) ;; UPPER
      (else
        (if (i32.ge_s (local.get $best_score) (local.get $beta))
          (then (local.set $store_flag (i32.const 2))) ;; LOWER
          (else (local.set $store_flag (i32.const 1))) ;; EXACT
        )
      )
    )
    (i64.store (local.get $tt_addr) (local.get $p))
    (i64.store (i32.add (local.get $tt_addr) (i32.const 8)) (local.get $o))
    (i32.store (i32.add (local.get $tt_addr) (i32.const 16)) (local.get $best_score))
    (i32.store8 (i32.add (local.get $tt_addr) (i32.const 20)) (local.get $depth))
    (i32.store8 (i32.add (local.get $tt_addr) (i32.const 21)) (local.get $store_flag))
    (i32.store8 (i32.add (local.get $tt_addr) (i32.const 22)) (local.get $best_move))

    (local.get $best_score)
    (local.get $best_move)
  )

  ;; --------------------------------------------------------------------------
  ;; Generate a legal reachable Othello position by playing $plies moves from
  ;; the standard initial 4-disc position using a deterministic seeded policy
  ;; Returns multi-value (P, O)
  ;; --------------------------------------------------------------------------
  (func $generate_position (param $seed i64) (param $plies i32) (result i64 i64)
    (local $p i64)
    (local $o i64)
    (local $pm i64)
    (local $om i64)
    (local $step i32)
    (local $cnt i32)
    (local $pick i32)
    (local $sq i32)
    (local $k i32)
    (local $tmp i64)

    ;; Standard Othello starting position: D5/E4 for P, D4/E5 for O
    (local.set $p (i64.const 0x0000000810000000))
    (local.set $o (i64.const 0x0000001008000000))
    (local.set $step (i32.const 0))

    (block $gen_done
      (loop $gen_loop
        (br_if $gen_done (i32.ge_s (local.get $step) (local.get $plies)))
        (call $gen_moves_both (local.get $p) (local.get $o))
        (local.set $om)
        (local.set $pm)

        (if (i64.eqz (local.get $pm))
          (then
            (br_if $gen_done (i64.eqz (local.get $om)))
            ;; Pass turn
            (local.set $tmp (local.get $p))
            (local.set $p (local.get $o))
            (local.set $o (local.get $tmp))
          )
          (else
            ;; Select move via deterministic SplitMix64 stream biased toward ordered moves
            (local.set $cnt (call $order_moves (local.get $pm) (i32.const 64) (i32.const 0)))
            (local.set $seed (call $mix64 (local.get $seed) (i64.extend_i32_u (local.get $step))))
            (local.set $pick (i32.rem_u (i32.wrap_i64 (local.get $seed)) (local.get $cnt)))
            ;; Mix positional play with exploration (every even ply picks among top-3)
            (if (i32.and (local.get $step) (i32.const 1))
              (then
                (local.set $k (select (i32.const 3) (local.get $cnt) (i32.gt_u (local.get $cnt) (i32.const 3))))
                (local.set $pick (i32.rem_u (local.get $pick) (local.get $k)))
              )
            )
            (local.set $sq (i32.load8_u (i32.add (i32.const 0x0800) (local.get $pick))))
            (call $do_move (local.get $p) (local.get $o) (local.get $sq))
            (local.set $o)
            (local.set $p)
          )
        )
        (local.set $step (i32.add (local.get $step) (i32.const 1)))
        (br $gen_loop)
      )
    )
    (local.get $p)
    (local.get $o)
  )

  ;; --------------------------------------------------------------------------
  ;; Iterative deepening search wrapper for a position up to $max_depth
  ;; Returns multi-value (score, best_move)
  ;; --------------------------------------------------------------------------
  (func $solve_position (param $p i64) (param $o i64) (param $max_depth i32) (param $use_mpc i32) (result i32 i32)
    (local $d i32)
    (local $score i32)
    (local $mv i32)
    (local.set $d (i32.const 2))
    (local.set $score (i32.const 0))
    (local.set $mv (i32.const 64))

    (loop $id
      (call $negamax
        (local.get $p) (local.get $o)
        (local.get $d)
        (i32.const -50000) (i32.const 50000)
        (i32.const 0)
        (local.get $use_mpc)
      )
      (local.set $mv)
      (local.set $score)
      (local.set $d (i32.add (local.get $d) (i32.const 1)))
      (br_if $id (i32.le_s (local.get $d) (local.get $max_depth)))
    )
    (local.get $score)
    (local.get $mv)
  )

  ;; --------------------------------------------------------------------------
  ;; Exported benchmark(): Pure, idempotent, zero-import Othello solver suite
  ;;   1. Resets TT (bulk-memory memory.fill) and counters
  ;;   2. Solves 8 midgame positions (depths 6-7 with Multi-ProbCut)
  ;;   3. Solves 4 endgame positions exactly (9-11 empties to terminal disc diff)
  ;;   4. Runs a 6-ply self-play PV rollout from a rich midgame position
  ;;   Returns deterministic u64 checksum
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $checksum i64)
    (local $idx i32)
    (local $p i64)
    (local $o i64)
    (local $score i32)
    (local $mv i32)
    (local $empties i32)
    (local $plies i32)
    (local $depth i32)
    (local $ply i32)
    (local $pm i64)
    (local $om i64)

    (call $init_eval_table)

    ;; Reset Transposition Table (196,608 bytes at 0x1000) using bulk-memory fill
    (memory.fill (i32.const 0x1000) (i32.const 0) (i32.const 196608))
    (global.set $g_nodes (i64.const 0))
    (global.set $g_tt_hits (i64.const 0))
    (global.set $g_mpc_cuts (i64.const 0))

    (local.set $checksum (i64.const 0xcbf29ce484222325))

    ;; Part 1: 8 Midgame positions (18..42 plies played -> 42..18 empties), depth 6-7 + MPC
    (local.set $idx (i32.const 0))
    (loop $mid_loop
      (local.set $plies (i32.add (i32.const 18) (i32.mul (local.get $idx) (i32.const 3))))
      (call $generate_position
        (i64.add (i64.const 0x13579bdf2468ace0) (i64.mul (i64.extend_i32_u (local.get $idx)) (i64.const 0x9e3779b97f4a7c15)))
        (local.get $plies)
      )
      (local.set $o)
      (local.set $p)

      ;; Depth 7 for first 4, depth 6 for next 4, with MPC enabled
      (local.set $depth (select (i32.const 7) (i32.const 6) (i32.lt_u (local.get $idx) (i32.const 4))))
      (call $solve_position (local.get $p) (local.get $o) (local.get $depth) (i32.const 1))
      (local.set $mv)
      (local.set $score)

      (local.set $checksum (call $mix64 (local.get $checksum) (local.get $p)))
      (local.set $checksum (call $mix64 (local.get $checksum) (local.get $o)))
      (local.set $checksum (call $mix64 (local.get $checksum) (i64.extend_i32_s (local.get $score))))
      (local.set $checksum (call $mix64 (local.get $checksum) (i64.extend_i32_u (local.get $mv))))

      (local.set $idx (i32.add (local.get $idx) (i32.const 1)))
      (br_if $mid_loop (i32.lt_u (local.get $idx) (i32.const 8)))
    )

    ;; Part 2: 4 Exact Endgame solves (49..52 plies played -> ~8..11 empties solved to terminal)
    (local.set $idx (i32.const 0))
    (loop $end_loop
      (local.set $plies (i32.add (i32.const 49) (local.get $idx)))
      (call $generate_position
        (i64.add (i64.const 0xfeedfacecafebeef) (i64.mul (i64.extend_i32_u (local.get $idx)) (i64.const 0x517cc1b727220a95)))
        (local.get $plies)
      )
      (local.set $o)
      (local.set $p)
      (local.set $empties (i32.sub (i32.const 64) (i32.wrap_i64 (i64.popcnt (i64.or (local.get $p) (local.get $o))))))
      ;; Exact solver: depth = empties + 2, MPC disabled so result is mathematically exact
      (call $solve_position (local.get $p) (local.get $o) (i32.add (local.get $empties) (i32.const 2)) (i32.const 0))
      (local.set $mv)
      (local.set $score)

      (local.set $checksum (call $mix64 (local.get $checksum) (local.get $p)))
      (local.set $checksum (call $mix64 (local.get $checksum) (local.get $o)))
      (local.set $checksum (call $mix64 (local.get $checksum) (i64.extend_i32_s (local.get $score))))
      (local.set $checksum (call $mix64 (local.get $checksum) (i64.extend_i32_u (local.get $mv))))

      (local.set $idx (i32.add (local.get $idx) (i32.const 1)))
      (br_if $end_loop (i32.lt_u (local.get $idx) (i32.const 4)))
    )

    ;; Part 3: 6-ply self-play tactical rollout from a 26-ply midgame position
    (call $generate_position (i64.const 0xabcdef0123456789) (i32.const 26))
    (local.set $o)
    (local.set $p)
    (local.set $ply (i32.const 0))
    (block $roll_done
      (loop $roll_loop
        (br_if $roll_done (i32.ge_u (local.get $ply) (i32.const 6)))
        (call $solve_position (local.get $p) (local.get $o) (i32.const 6) (i32.const 1))
        (local.set $mv)
        (local.set $score)
        (local.set $checksum (call $mix64 (local.get $checksum) (i64.extend_i32_s (local.get $score))))
        (local.set $checksum (call $mix64 (local.get $checksum) (i64.extend_i32_u (local.get $mv))))

        (if (i32.lt_u (local.get $mv) (i32.const 64))
          (then
            (call $do_move (local.get $p) (local.get $o) (local.get $mv))
            (local.set $o)
            (local.set $p)
          )
          (else
            ;; Pass turn if no legal moves
            (call $gen_moves_both (local.get $p) (local.get $o))
            (local.set $om)
            (local.set $pm)
            (br_if $roll_done (i64.eqz (local.get $om)))
            (local.set $pm (local.get $p))
            (local.set $p (local.get $o))
            (local.set $o (local.get $pm))
          )
        )
        (local.set $ply (i32.add (local.get $ply) (i32.const 1)))
        (br $roll_loop)
      )
    )

    ;; Fold search telemetry (node count, TT hits, MPC cutoffs) into checksum
    (local.set $checksum (call $mix64 (local.get $checksum) (global.get $g_nodes)))
    (local.set $checksum (call $mix64 (local.get $checksum) (global.get $g_tt_hits)))
    (local.set $checksum (call $mix64 (local.get $checksum) (global.get $g_mpc_cuts)))
    (local.get $checksum)
  )
)
