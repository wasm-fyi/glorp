(module
  ;; Primary wasm32 linear memory imported from Rust crate (merged via wasm-merge)
  (import "main" "memory" (memory $mem0 1))

  ;; Dedicated Wasm 3.0 Memory64 arena (16 pages = 1 MiB) storing compressed r-index tables:
  ;;   0x00000: header (n, num_runs, C[0..6], char_runs_off[0..7])
  ;;   0x00100: table 0 - run_start[r]     (u32 x 16384)
  ;;   0x10100: table 1 - run_len[r]       (u32 x 16384)
  ;;   0x20100: table 2 - run_char_rank[r] (u32 x 16384)
  ;;   0x30100: table 3 - sa_start[r]      (u32 x 16384)
  ;;   0x40100: table 4 - sa_end[r]        (u32 x 16384)
  ;;   0x50100: table 5 - threshold[r]     (u32 x 16384)
  ;;   0x60100: table 6 - char_runs[r]     (u32 x 16384)
  ;;   0x70100: table 7 - phi_keys[r]      (u32 x 16384)
  ;;   0x80100: table 8 - phi_vals[r]      (u32 x 16384)
  ;;   0x90100: run_char[r]                (u8  x 16384)
  (memory $ridx_mem i64 16)

  (global $RUN_START_BASE     i64 (i64.const 0x00100))
  (global $RUN_LEN_BASE       i64 (i64.const 0x10100))
  (global $RUN_CHAR_RANK_BASE i64 (i64.const 0x20100))
  (global $SA_START_BASE      i64 (i64.const 0x30100))
  (global $SA_END_BASE        i64 (i64.const 0x40100))
  (global $THRESHOLD_BASE     i64 (i64.const 0x50100))
  (global $CHAR_RUNS_BASE     i64 (i64.const 0x60100))
  (global $PHI_KEYS_BASE      i64 (i64.const 0x70100))
  (global $PHI_VALS_BASE      i64 (i64.const 0x80100))
  (global $RUN_CHAR_BASE      i64 (i64.const 0x90100))

  ;; Bulk-memory zero-reset for idempotency across benchmark invocations
  (func (export "ridx_m64_reset")
    (memory.fill $ridx_mem (i64.const 0) (i32.const 0) (i64.const 0x95000))
  )

  ;; Helper: load u32 from $ridx_mem at (base + idx * 4)
  (func $load_u32 (param $base i64) (param $idx i32) (result i32)
    (i32.load $ridx_mem
      (i64.add (local.get $base) (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 2))))
  )

  ;; Helper: load u8 from $ridx_mem at (base + idx)
  (func $load_u8 (param $base i64) (param $idx i32) (result i32)
    (i32.load8_u $ridx_mem
      (i64.add (local.get $base) (i64.extend_i32_u (local.get $idx))))
  )

  ;; Upload header: n, num_runs, C[0..6] (24 B), char_runs_off[0..7] (28 B)
  (func (export "ridx_m64_upload_header")
    (param $n i32) (param $num_runs i32) (param $c_ptr i32) (param $off_ptr i32)
    (local $i i32)
    (i32.store $ridx_mem (i64.const 0) (local.get $n))
    (i32.store $ridx_mem (i64.const 4) (local.get $num_runs))
    ;; Copy C[0..6]
    (local.set $i (i32.const 0))
    (block $done_c
      (loop $lp_c
        (br_if $done_c (i32.ge_u (local.get $i) (i32.const 6)))
        (i32.store $ridx_mem
          (i64.add (i64.const 8) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 2)))
          (i32.load $mem0 (i32.add (local.get $c_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_c)
      )
    )
    ;; Copy char_runs_off[0..7]
    (local.set $i (i32.const 0))
    (block $done_o
      (loop $lp_o
        (br_if $done_o (i32.ge_u (local.get $i) (i32.const 7)))
        (i32.store $ridx_mem
          (i64.add (i64.const 32) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 2)))
          (i32.load $mem0 (i32.add (local.get $off_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_o)
      )
    )
  )

  ;; Upload a u32 table (table_id 0..8) from $mem0 into $ridx_mem
  (func (export "ridx_m64_upload_u32_table")
    (param $table_id i32) (param $src_ptr i32) (param $count i32)
    (local $base i64)
    (local $i i32)
    (local.set $base
      (i64.add
        (i64.const 0x00100)
        (i64.shl (i64.extend_i32_u (local.get $table_id)) (i64.const 16))))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (i32.store $ridx_mem
          (i64.add (local.get $base) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 2)))
          (i32.load $mem0 (i32.add (local.get $src_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Upload run_char u8 table from $mem0 into $ridx_mem
  (func (export "ridx_m64_upload_u8_table")
    (param $src_ptr i32) (param $count i32)
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (i32.store8 $ridx_mem
          (i64.add (global.get $RUN_CHAR_BASE) (i64.extend_i32_u (local.get $i)))
          (i32.load8_u $mem0 (i32.add (local.get $src_ptr) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Tail-recursive binary search: largest run index j in [lo, hi) with run_start[j] <= pos
  (func $find_run_tail (param $lo i32) (param $hi i32) (param $pos i32) (result i32)
    (local $mid i32)
    (local $rs i32)
    (if (i32.ge_u (i32.add (local.get $lo) (i32.const 1)) (local.get $hi))
      (then (return (local.get $lo))))
    (local.set $mid (i32.add (local.get $lo) (i32.shr_u (i32.sub (local.get $hi) (local.get $lo)) (i32.const 1))))
    (local.set $rs (call $load_u32 (global.get $RUN_START_BASE) (local.get $mid)))
    (if (i32.le_u (local.get $rs) (local.get $pos))
      (then (return_call $find_run_tail (local.get $mid) (local.get $hi) (local.get $pos)))
      (else (return_call $find_run_tail (local.get $lo) (local.get $mid) (local.get $pos))))
  )

  ;; Tail-recursive upper_bound over char_runs[lo..hi):
  ;; returns first index idx in [lo, hi] such that run_start[char_runs[idx]] > pos.
  (func $crun_upper_bound_tail (param $lo i32) (param $hi i32) (param $pos i32) (result i32)
    (local $mid i32)
    (local $run_j i32)
    (local $rs i32)
    (if (i32.ge_u (local.get $lo) (local.get $hi))
      (then (return (local.get $lo))))
    (local.set $mid (i32.add (local.get $lo) (i32.shr_u (i32.sub (local.get $hi) (local.get $lo)) (i32.const 1))))
    (local.set $run_j (call $load_u32 (global.get $CHAR_RUNS_BASE) (local.get $mid)))
    (local.set $rs (call $load_u32 (global.get $RUN_START_BASE) (local.get $run_j)))
    (if (i32.le_u (local.get $rs) (local.get $pos))
      (then (return_call $crun_upper_bound_tail (i32.add (local.get $mid) (i32.const 1)) (local.get $hi) (local.get $pos)))
      (else (return_call $crun_upper_bound_tail (local.get $lo) (local.get $mid) (local.get $pos))))
  )

  ;; Tail-recursive lower_bound over char_runs[lo..hi):
  ;; returns first index idx in [lo, hi] such that run_start[char_runs[idx]] >= pos.
  (func $crun_lower_bound_tail (param $lo i32) (param $hi i32) (param $pos i32) (result i32)
    (local $mid i32)
    (local $run_j i32)
    (local $rs i32)
    (if (i32.ge_u (local.get $lo) (local.get $hi))
      (then (return (local.get $lo))))
    (local.set $mid (i32.add (local.get $lo) (i32.shr_u (i32.sub (local.get $hi) (local.get $lo)) (i32.const 1))))
    (local.set $run_j (call $load_u32 (global.get $CHAR_RUNS_BASE) (local.get $mid)))
    (local.set $rs (call $load_u32 (global.get $RUN_START_BASE) (local.get $run_j)))
    (if (i32.lt_u (local.get $rs) (local.get $pos))
      (then (return_call $crun_lower_bound_tail (i32.add (local.get $mid) (i32.const 1)) (local.get $hi) (local.get $pos)))
      (else (return_call $crun_lower_bound_tail (local.get $lo) (local.get $mid) (local.get $pos))))
  )

  ;; Exact rank(ch, pos): count of occurrences of `ch` in BWT[0..pos)
  (func $rank_c (param $ch i32) (param $pos i32) (result i32)
    (local $c_lo i32)
    (local $c_hi i32)
    (local $idx i32)
    (local $j i32)
    (local $rs i32)
    (local $rl i32)
    (local $rr i32)
    (local $off i32)
    (if (i32.eqz (local.get $pos))
      (then (return (i32.const 0))))
    (local.set $c_lo (call $load_u32 (i64.const 32) (local.get $ch)))
    (local.set $c_hi (call $load_u32 (i64.const 32) (i32.add (local.get $ch) (i32.const 1))))
    (if (i32.ge_u (local.get $c_lo) (local.get $c_hi))
      (then (return (i32.const 0))))
    ;; Find first c-run with run_start >= pos; predecessor idx - 1 has run_start < pos
    (local.set $idx (call $crun_lower_bound_tail (local.get $c_lo) (local.get $c_hi) (local.get $pos)))
    (if (i32.le_u (local.get $idx) (local.get $c_lo))
      (then (return (i32.const 0))))
    (local.set $j (call $load_u32 (global.get $CHAR_RUNS_BASE) (i32.sub (local.get $idx) (i32.const 1))))
    (local.set $rs (call $load_u32 (global.get $RUN_START_BASE) (local.get $j)))
    (local.set $rl (call $load_u32 (global.get $RUN_LEN_BASE) (local.get $j)))
    (local.set $rr (call $load_u32 (global.get $RUN_CHAR_RANK_BASE) (local.get $j)))
    (local.set $off (i32.sub (local.get $pos) (local.get $rs)))
    (if (i32.ge_u (local.get $off) (local.get $rl))
      (then (return (i32.add (local.get $rr) (local.get $rl)))))
    (i32.add (local.get $rr) (local.get $off))
  )

  (func (export "ridx_m64_rank") (param $ch i32) (param $pos i32) (result i32)
    (return_call $rank_c (local.get $ch) (local.get $pos))
  )

  ;; Exact LF(bwt_pos) using memory64 RLE runs
  (func (export "ridx_m64_lf") (param $bwt_pos i32) (result i32)
    (local $num_runs i32)
    (local $j i32)
    (local $ch i32)
    (local $c_base i32)
    (local $rr i32)
    (local $rs i32)
    (local.set $num_runs (i32.load $ridx_mem (i64.const 4)))
    (local.set $j (call $find_run_tail (i32.const 0) (local.get $num_runs) (local.get $bwt_pos)))
    (local.set $ch (call $load_u8 (global.get $RUN_CHAR_BASE) (local.get $j)))
    (local.set $c_base (call $load_u32 (i64.const 8) (local.get $ch)))
    (local.set $rr (call $load_u32 (global.get $RUN_CHAR_RANK_BASE) (local.get $j)))
    (local.set $rs (call $load_u32 (global.get $RUN_START_BASE) (local.get $j)))
    (i32.add (i32.add (local.get $c_base) (local.get $rr)) (i32.sub (local.get $bwt_pos) (local.get $rs)))
  )

  ;; MONI Matching-Statistics step in memory64:
  ;; Given current BWT pos and query char `ch`:
  ;; - If BWT[bwt_pos] == ch: stores new_bwt_pos to out[0], returns 1 (direct LF)
  ;; - Else: uses MONI threshold between surrounding ch-runs to select optimal
  ;;   run boundary, performs LF, stores (new_bwt_pos, new_sa) to out[0..1], returns 2.
  ;; - If ch does not exist in BWT: returns 0.
  (func (export "ridx_m64_moni_step")
    (param $bwt_pos i32) (param $ch i32) (param $out_ptr i32) (result i32)
    (local $n i32)
    (local $num_runs i32)
    (local $j i32)
    (local $cur_ch i32)
    (local $c_base i32)
    (local $c_lo i32)
    (local $c_hi i32)
    (local $idx i32)
    (local $prev_run i32)
    (local $next_run i32)
    (local $use_prev i32)
    (local $new_pos i32)
    (local $picked_sa i32)
    (local $new_sa i32)

    (local.set $n (i32.load $ridx_mem (i64.const 0)))
    (local.set $num_runs (i32.load $ridx_mem (i64.const 4)))
    (local.set $j (call $find_run_tail (i32.const 0) (local.get $num_runs) (local.get $bwt_pos)))
    (local.set $cur_ch (call $load_u8 (global.get $RUN_CHAR_BASE) (local.get $j)))
    (local.set $c_base (call $load_u32 (i64.const 8) (local.get $ch)))

    ;; Case 1: direct LF match without jump
    (if (i32.eq (local.get $cur_ch) (local.get $ch))
      (then
        (local.set $new_pos
          (i32.add
            (i32.add (local.get $c_base) (call $load_u32 (global.get $RUN_CHAR_RANK_BASE) (local.get $j)))
            (i32.sub (local.get $bwt_pos) (call $load_u32 (global.get $RUN_START_BASE) (local.get $j)))))
        (i32.store $mem0 (local.get $out_ptr) (local.get $new_pos))
        (return (i32.const 1))
      )
    )

    ;; Case 2: threshold-guided jump to preceding or succeeding ch-run boundary
    (local.set $c_lo (call $load_u32 (i64.const 32) (local.get $ch)))
    (local.set $c_hi (call $load_u32 (i64.const 32) (i32.add (local.get $ch) (i32.const 1))))
    (if (i32.ge_u (local.get $c_lo) (local.get $c_hi))
      (then (return (i32.const 0))))

    (local.set $idx (call $crun_upper_bound_tail (local.get $c_lo) (local.get $c_hi) (local.get $bwt_pos)))
    (if (i32.le_u (local.get $idx) (local.get $c_lo))
      (then (local.set $use_prev (i32.const 0)))
      (else
        (if (i32.ge_u (local.get $idx) (local.get $c_hi))
          (then (local.set $use_prev (i32.const 1)))
          (else
            (local.set $next_run (call $load_u32 (global.get $CHAR_RUNS_BASE) (local.get $idx)))
            (local.set $use_prev
              (i32.lt_u (local.get $bwt_pos) (call $load_u32 (global.get $THRESHOLD_BASE) (local.get $next_run))))
          )
        )
      )
    )

    (if (local.get $use_prev)
      (then
        (local.set $prev_run (call $load_u32 (global.get $CHAR_RUNS_BASE) (i32.sub (local.get $idx) (i32.const 1))))
        (local.set $new_pos
          (i32.sub
            (i32.add
              (i32.add (local.get $c_base) (call $load_u32 (global.get $RUN_CHAR_RANK_BASE) (local.get $prev_run)))
              (call $load_u32 (global.get $RUN_LEN_BASE) (local.get $prev_run)))
            (i32.const 1)))
        (local.set $picked_sa (call $load_u32 (global.get $SA_END_BASE) (local.get $prev_run)))
      )
      (else
        (local.set $next_run (call $load_u32 (global.get $CHAR_RUNS_BASE) (local.get $idx)))
        (local.set $new_pos
          (i32.add (local.get $c_base) (call $load_u32 (global.get $RUN_CHAR_RANK_BASE) (local.get $next_run))))
        (local.set $picked_sa (call $load_u32 (global.get $SA_START_BASE) (local.get $next_run)))
      )
    )

    (local.set $new_sa
      (select
        (i32.sub (local.get $n) (i32.const 1))
        (i32.sub (local.get $picked_sa) (i32.const 1))
        (i32.eqz (local.get $picked_sa))))

    (i32.store $mem0 (local.get $out_ptr) (local.get $new_pos))
    (i32.store $mem0 (i32.add (local.get $out_ptr) (i32.const 4)) (local.get $new_sa))
    (i32.const 2)
  )

  ;; Exact backward search step maintaining SA[l] using O(r) run-boundary samples:
  ;; Writes (new_l, new_r, new_sa_l) to out_ptr[0..2]; returns 1 if non-empty else 0.
  (func (export "ridx_m64_backward_step")
    (param $l i32) (param $r_excl i32) (param $ch i32) (param $sa_l i32) (param $out_ptr i32)
    (result i32)
    (local $n i32)
    (local $num_runs i32)
    (local $c_base i32)
    (local $new_l i32)
    (local $new_r i32)
    (local $j i32)
    (local $picked_sa i32)
    (local $c_lo i32)
    (local $c_hi i32)
    (local $idx i32)
    (local $run_j i32)
    (local $new_sa_l i32)

    (local.set $c_base (call $load_u32 (i64.const 8) (local.get $ch)))
    (local.set $new_l (i32.add (local.get $c_base) (call $rank_c (local.get $ch) (local.get $l))))
    (local.set $new_r (i32.add (local.get $c_base) (call $rank_c (local.get $ch) (local.get $r_excl))))
    (if (i32.ge_u (local.get $new_l) (local.get $new_r))
      (then (return (i32.const 0))))

    (local.set $n (i32.load $ridx_mem (i64.const 0)))
    (local.set $num_runs (i32.load $ridx_mem (i64.const 4)))
    (local.set $j (call $find_run_tail (i32.const 0) (local.get $num_runs) (local.get $l)))

    (if (i32.eq (call $load_u8 (global.get $RUN_CHAR_BASE) (local.get $j)) (local.get $ch))
      (then
        (local.set $picked_sa (local.get $sa_l))
      )
      (else
        (local.set $c_lo (call $load_u32 (i64.const 32) (local.get $ch)))
        (local.set $c_hi (call $load_u32 (i64.const 32) (i32.add (local.get $ch) (i32.const 1))))
        (local.set $idx (call $crun_upper_bound_tail (local.get $c_lo) (local.get $c_hi) (local.get $l)))
        (local.set $run_j (call $load_u32 (global.get $CHAR_RUNS_BASE) (local.get $idx)))
        (local.set $picked_sa (call $load_u32 (global.get $SA_START_BASE) (local.get $run_j)))
      )
    )

    (local.set $new_sa_l
      (select
        (i32.sub (local.get $n) (i32.const 1))
        (i32.sub (local.get $picked_sa) (i32.const 1))
        (i32.eqz (local.get $picked_sa))))

    (i32.store $mem0 (local.get $out_ptr) (local.get $new_l))
    (i32.store $mem0 (i32.add (local.get $out_ptr) (i32.const 4)) (local.get $new_r))
    (i32.store $mem0 (i32.add (local.get $out_ptr) (i32.const 8)) (local.get $new_sa_l))
    (i32.const 1)
  )

  ;; Tail-recursive predecessor binary search in sorted phi_keys[lo..hi):
  ;; returns largest index k in [lo, hi) with phi_keys[k] <= sa_pos.
  (func $phi_pred_tail (param $lo i32) (param $hi i32) (param $sa_pos i32) (result i32)
    (local $mid i32)
    (local $key i32)
    (if (i32.ge_u (i32.add (local.get $lo) (i32.const 1)) (local.get $hi))
      (then (return (local.get $lo))))
    (local.set $mid (i32.add (local.get $lo) (i32.shr_u (i32.sub (local.get $hi) (local.get $lo)) (i32.const 1))))
    (local.set $key (call $load_u32 (global.get $PHI_KEYS_BASE) (local.get $mid)))
    (if (i32.le_u (local.get $key) (local.get $sa_pos))
      (then (return_call $phi_pred_tail (local.get $mid) (local.get $hi) (local.get $sa_pos)))
      (else (return_call $phi_pred_tail (local.get $lo) (local.get $mid) (local.get $sa_pos))))
  )

  ;; Exact Phi^{-1}(sa_pos): returns SA[ISA[sa_pos] + 1] in O(log r) time and O(r) space
  (func $phi_inv (param $sa_pos i32) (result i32)
    (local $num_runs i32)
    (local $k i32)
    (local $key i32)
    (local $val i32)
    (local.set $num_runs (i32.load $ridx_mem (i64.const 4)))
    (local.set $k (call $phi_pred_tail (i32.const 0) (local.get $num_runs) (local.get $sa_pos)))
    (local.set $key (call $load_u32 (global.get $PHI_KEYS_BASE) (local.get $k)))
    (local.set $val (call $load_u32 (global.get $PHI_VALS_BASE) (local.get $k)))
    (i32.add (local.get $val) (i32.sub (local.get $sa_pos) (local.get $key)))
  )

  ;; Tail-recursive Phi^{-1} locator enumerating `rem` suffix-array positions into $mem0[out_ptr]
  (func $locate_tail
    (param $cur_sa i32) (param $rem i32) (param $out_ptr i32) (param $acc i32)
    (result i32)
    (local $next_sa i32)
    (if (i32.eqz (local.get $rem))
      (then (return (local.get $acc))))
    (i32.store $mem0 (local.get $out_ptr) (local.get $cur_sa))
    (local.set $acc
      (i32.xor
        (i32.mul (local.get $acc) (i32.const 16777619))
        (i32.add (local.get $cur_sa) (i32.const 0x9e3779b9))))
    (if (i32.eq (local.get $rem) (i32.const 1))
      (then (return (local.get $acc))))
    (local.set $next_sa (call $phi_inv (local.get $cur_sa)))
    (return_call $locate_tail
      (local.get $next_sa)
      (i32.sub (local.get $rem) (i32.const 1))
      (i32.add (local.get $out_ptr) (i32.const 4))
      (local.get $acc))
  )

  (func (export "ridx_m64_locate_batch")
    (param $sa_first i32) (param $count i32) (param $out_ptr i32) (result i32)
    (return_call $locate_tail (local.get $sa_first) (local.get $count) (local.get $out_ptr) (i32.const 0x811c9dc5))
  )
)
