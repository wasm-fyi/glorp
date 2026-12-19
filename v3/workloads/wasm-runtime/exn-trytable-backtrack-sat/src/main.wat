(module
  ;; ==========================================================================
  ;; exn-trytable-backtrack-sat
  ;; Handcrafted Wasm 3.0 backtracking SAT (DPLL + Conflict-Directed Backjumping
  ;; + Luby-style restarts) & N-Queens solver exercising:
  ;;   - try_table with catch, catch_ref, catch_all, catch_all_ref
  ;;   - throw and throw_ref (non-chronological multi-level unwind)
  ;;   - return_call (tail-call unit propagation, restart loop, column scan)
  ;; ==========================================================================

  (memory (export "memory") 2)

  ;; Exception Tags
  (tag $conflict (param i32 i32))       ;; (backjump_level, dep_mask)
  (tag $solution_found (param i32))     ;; (verified_solution_hash)
  (tag $restart_signal)                 ;; zero-payload restart trigger (catch_all)
  (tag $queen_deadend (param i32 i32))  ;; (row, avail_mask)

  ;; Memory Layout Constants
  ;; 0..63      : assign[64] (i8: 0=unassigned, 1=true, -1=false)
  ;; 64..319    : dep_mask[64] (i32: bitmask of decision levels)
  ;; 320..575   : trail[64] (i32: assigned var stack)
  ;; 576..639   : polarity[64] (i8: 1 or -1)
  ;; 1024..16383: clauses[512] * 16 bytes = [len, lit0, lit1, lit2]
  ;; 16384..16511: queens_board[32] (i32)

  ;; Global Solver State (fully reset at start of benchmark)
  (global $num_vars (mut i32) (i32.const 0))
  (global $num_clauses (mut i32) (i32.const 0))
  (global $trail_len (mut i32) (i32.const 0))
  (global $conflicts_in_slice (mut i32) (i32.const 0))
  (global $conflict_budget (mut i32) (i32.const 32))
  (global $total_conflicts (mut i32) (i32.const 0))
  (global $total_backjumps (mut i32) (i32.const 0))
  (global $total_restarts (mut i32) (i32.const 0))
  (global $total_propagations (mut i32) (i32.const 0))
  (global $rng (mut i32) (i32.const 0))
  (global $nq_solutions (mut i32) (i32.const 0))
  (global $nq_deadends (mut i32) (i32.const 0))
  (global $nq_hash (mut i32) (i32.const 0))

  ;; ==========================================================================
  ;; Utilities: PRNG, FNV-1a Hash, Clause Builder, Trail Management
  ;; ==========================================================================
  (func $next_u32 (result i32)
    (local $x i32)
    (local.set $x (global.get $rng))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
    (global.set $rng (local.get $x))
    (local.get $x)
  )

  (func $fnv_mix (param $h i32) (param $v i32) (result i32)
    (i32.mul (i32.xor (local.get $h) (local.get $v)) (i32.const 16777619))
  )

  ;; Highest set bit index in non-zero i32 (0 if mask == 0)
  (func $highest_bit (param $mask i32) (result i32)
    (if (result i32) (i32.eqz (local.get $mask))
      (then (i32.const 0))
      (else (i32.sub (i32.const 31) (i32.clz (local.get $mask))))
    )
  )

  (func $reset_cnf (param $nvars i32)
    (local $i i32)
    (global.set $num_vars (local.get $nvars))
    (global.set $num_clauses (i32.const 0))
    (global.set $trail_len (i32.const 0))
    (local.set $i (i32.const 0))
    (loop $lp
      (i32.store8 (local.get $i) (i32.const 0))                         ;; assign[i] = 0
      (i32.store (i32.add (i32.const 64) (i32.shl (local.get $i) (i32.const 2))) (i32.const 0))
      (i32.store8 (i32.add (i32.const 576) (local.get $i)) (i32.const 1)) ;; polarity = +1
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $lp (i32.lt_u (local.get $i) (i32.const 64)))
    )
  )

  (func $add_clause2 (param $l0 i32) (param $l1 i32)
    (local $off i32)
    (local.set $off (i32.add (i32.const 1024) (i32.shl (global.get $num_clauses) (i32.const 4))))
    (i32.store (local.get $off) (i32.const 2))
    (i32.store (i32.add (local.get $off) (i32.const 4)) (local.get $l0))
    (i32.store (i32.add (local.get $off) (i32.const 8)) (local.get $l1))
    (i32.store (i32.add (local.get $off) (i32.const 12)) (i32.const 0))
    (global.set $num_clauses (i32.add (global.get $num_clauses) (i32.const 1)))
  )

  (func $add_clause3 (param $l0 i32) (param $l1 i32) (param $l2 i32)
    (local $off i32)
    (local.set $off (i32.add (i32.const 1024) (i32.shl (global.get $num_clauses) (i32.const 4))))
    (i32.store (local.get $off) (i32.const 3))
    (i32.store (i32.add (local.get $off) (i32.const 4)) (local.get $l0))
    (i32.store (i32.add (local.get $off) (i32.const 8)) (local.get $l1))
    (i32.store (i32.add (local.get $off) (i32.const 12)) (local.get $l2))
    (global.set $num_clauses (i32.add (global.get $num_clauses) (i32.const 1)))
  )

  ;; Evaluate literal: returns 1 (true), -1 (false), 0 (unassigned)
  (func $eval_lit (param $lit i32) (result i32)
    (local $v i32)
    (local $a i32)
    (if (i32.gt_s (local.get $lit) (i32.const 0))
      (then
        (local.set $a (i32.load8_s (local.get $lit)))
        (return (local.get $a))
      )
    )
    (local.set $v (i32.sub (i32.const 0) (local.get $lit)))
    (local.set $a (i32.load8_s (local.get $v)))
    (i32.sub (i32.const 0) (local.get $a))
  )

  (func $lit_var (param $lit i32) (result i32)
    (if (result i32) (i32.gt_s (local.get $lit) (i32.const 0))
      (then (local.get $lit))
      (else (i32.sub (i32.const 0) (local.get $lit)))
    )
  )

  (func $assign_var (param $v i32) (param $val i32) (param $dep i32)
    (local $tl i32)
    (i32.store8 (local.get $v) (local.get $val))
    (i32.store (i32.add (i32.const 64) (i32.shl (local.get $v) (i32.const 2))) (local.get $dep))
    (local.set $tl (global.get $trail_len))
    (i32.store (i32.add (i32.const 320) (i32.shl (local.get $tl) (i32.const 2))) (local.get $v))
    (global.set $trail_len (i32.add (local.get $tl) (i32.const 1)))
  )

  (func $undo_trail (param $target_len i32)
    (local $tl i32)
    (local $v i32)
    (local.set $tl (global.get $trail_len))
    (block $done
      (loop $lp
        (br_if $done (i32.le_u (local.get $tl) (local.get $target_len)))
        (local.set $tl (i32.sub (local.get $tl) (i32.const 1)))
        (local.set $v (i32.load (i32.add (i32.const 320) (i32.shl (local.get $tl) (i32.const 2)))))
        (i32.store8 (local.get $v) (i32.const 0))
        (i32.store (i32.add (i32.const 64) (i32.shl (local.get $v) (i32.const 2))) (i32.const 0))
        (br $lp)
      )
    )
    (global.set $trail_len (local.get $target_len))
  )

  ;; Verify all clauses are satisfied by current assignment and compute model hash
  (func $verify_and_hash_model (result i32)
    (local $ci i32)
    (local $off i32)
    (local $len i32)
    (local $k i32)
    (local $sat i32)
    (local $h i32)
    (local $v i32)

    (local.set $ci (i32.const 0))
    (block $c_done
      (loop $c_lp
        (br_if $c_done (i32.ge_u (local.get $ci) (global.get $num_clauses)))
        (local.set $off (i32.add (i32.const 1024) (i32.shl (local.get $ci) (i32.const 4))))
        (local.set $len (i32.load (local.get $off)))
        (local.set $sat (i32.const 0))
        (local.set $k (i32.const 0))
        (block $k_done
          (loop $k_lp
            (br_if $k_done (i32.ge_u (local.get $k) (local.get $len)))
            (if (i32.eq
                  (call $eval_lit (i32.load (i32.add (local.get $off) (i32.shl (i32.add (local.get $k) (i32.const 1)) (i32.const 2)))))
                  (i32.const 1))
              (then
                (local.set $sat (i32.const 1))
                (br $k_done)
              )
            )
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $k_lp)
          )
        )
        (if (i32.eqz (local.get $sat)) (then (unreachable)))
        (local.set $ci (i32.add (local.get $ci) (i32.const 1)))
        (br $c_lp)
      )
    )

    ;; Hash verified assignment vector
    (local.set $h (i32.const 2166136261))
    (local.set $v (i32.const 1))
    (block $v_done
      (loop $v_lp
        (br_if $v_done (i32.gt_u (local.get $v) (global.get $num_vars)))
        (local.set $h (call $fnv_mix (local.get $h) (i32.add (i32.load8_s (local.get $v)) (i32.const 2))))
        (local.set $v (i32.add (local.get $v) (i32.const 1)))
        (br $v_lp)
      )
    )
    (local.get $h)
  )

  ;; ==========================================================================
  ;; Tail-Recursive Unit Propagation (throws $conflict or $restart_signal)
  ;; ==========================================================================
  (func $unit_propagate
    (local $ci i32)
    (local $off i32)
    (local $len i32)
    (local $k i32)
    (local $lit i32)
    (local $ev i32)
    (local $unassigned_cnt i32)
    (local $unit_lit i32)
    (local $sat i32)
    (local $dep_union i32)
    (local $v i32)
    (local $val i32)
    (local $changed i32)
    (local $bj_lvl i32)

    (local.set $changed (i32.const 0))
    (local.set $ci (i32.const 0))

    (block $c_done
      (loop $c_lp
        (br_if $c_done (i32.ge_u (local.get $ci) (global.get $num_clauses)))
        (local.set $off (i32.add (i32.const 1024) (i32.shl (local.get $ci) (i32.const 4))))
        (local.set $len (i32.load (local.get $off)))
        (local.set $sat (i32.const 0))
        (local.set $unassigned_cnt (i32.const 0))
        (local.set $unit_lit (i32.const 0))
        (local.set $dep_union (i32.const 0))
        (local.set $k (i32.const 0))

        (block $k_done
          (loop $k_lp
            (br_if $k_done (i32.ge_u (local.get $k) (local.get $len)))
            (local.set $lit (i32.load (i32.add (local.get $off) (i32.shl (i32.add (local.get $k) (i32.const 1)) (i32.const 2)))))
            (local.set $ev (call $eval_lit (local.get $lit)))
            (if (i32.eq (local.get $ev) (i32.const 1))
              (then
                (local.set $sat (i32.const 1))
                (br $k_done)
              )
            )
            (if (i32.eqz (local.get $ev))
              (then
                (local.set $unassigned_cnt (i32.add (local.get $unassigned_cnt) (i32.const 1)))
                (local.set $unit_lit (local.get $lit))
              )
              (else
                ;; Falsified literal: accumulate its decision-level dependency mask
                (local.set $v (call $lit_var (local.get $lit)))
                (local.set $dep_union
                  (i32.or (local.get $dep_union)
                    (i32.load (i32.add (i32.const 64) (i32.shl (local.get $v) (i32.const 2))))))
              )
            )
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $k_lp)
          )
        )

        (if (i32.eqz (local.get $sat))
          (then
            ;; Conflict detected: all literals in clause are false!
            (if (i32.eqz (local.get $unassigned_cnt))
              (then
                (global.set $total_conflicts (i32.add (global.get $total_conflicts) (i32.const 1)))
                (global.set $conflicts_in_slice (i32.add (global.get $conflicts_in_slice) (i32.const 1)))
                ;; Trigger restart if slice budget exhausted (caught by catch_all at driver)
                (if (i32.ge_u (global.get $conflicts_in_slice) (global.get $conflict_budget))
                  (then (throw $restart_signal))
                )
                (local.set $bj_lvl (call $highest_bit (local.get $dep_union)))
                (throw $conflict (local.get $bj_lvl) (local.get $dep_union))
              )
            )
            ;; Unit clause: force assignment and record antecedent dependency union
            (if (i32.eq (local.get $unassigned_cnt) (i32.const 1))
              (then
                (local.set $v (call $lit_var (local.get $unit_lit)))
                (local.set $val
                  (if (result i32) (i32.gt_s (local.get $unit_lit) (i32.const 0))
                    (then (i32.const 1))
                    (else (i32.const -1))))
                (call $assign_var (local.get $v) (local.get $val) (local.get $dep_union))
                (global.set $total_propagations (i32.add (global.get $total_propagations) (i32.const 1)))
                (local.set $changed (i32.const 1))
              )
            )
          )
        )

        (local.set $ci (i32.add (local.get $ci) (i32.const 1)))
        (br $c_lp)
      )
    )

    ;; Tail-call fixpoint loop if any unit propagation happened
    (if (local.get $changed)
      (then (return_call $unit_propagate))
    )
  )

  ;; Select next unassigned variable using MOMS (most occurrences in shortest unsatisfied clauses)
  (func $pick_branch_var (result i32)
    (local $best_v i32)
    (local $best_score i32)
    (local $v i32)
    (local $score i32)
    (local $ci i32)
    (local $off i32)
    (local $len i32)
    (local $k i32)
    (local $lit i32)
    (local $ev i32)
    (local $sat i32)
    (local $has_v i32)

    (local.set $best_v (i32.const 0))
    (local.set $best_score (i32.const -1))
    (local.set $v (i32.const 1))

    (block $v_done
      (loop $v_lp
        (br_if $v_done (i32.gt_u (local.get $v) (global.get $num_vars)))
        (if (i32.eqz (i32.load8_s (local.get $v)))
          (then
            (local.set $score (i32.const 0))
            (local.set $ci (i32.const 0))
            (block $c_done
              (loop $c_lp
                (br_if $c_done (i32.ge_u (local.get $ci) (global.get $num_clauses)))
                (local.set $off (i32.add (i32.const 1024) (i32.shl (local.get $ci) (i32.const 4))))
                (local.set $len (i32.load (local.get $off)))
                (local.set $sat (i32.const 0))
                (local.set $has_v (i32.const 0))
                (local.set $k (i32.const 0))
                (block $k_done
                  (loop $k_lp
                    (br_if $k_done (i32.ge_u (local.get $k) (local.get $len)))
                    (local.set $lit (i32.load (i32.add (local.get $off) (i32.shl (i32.add (local.get $k) (i32.const 1)) (i32.const 2)))))
                    (local.set $ev (call $eval_lit (local.get $lit)))
                    (if (i32.eq (local.get $ev) (i32.const 1))
                      (then
                        (local.set $sat (i32.const 1))
                        (br $k_done)
                      )
                    )
                    (if (i32.eq (call $lit_var (local.get $lit)) (local.get $v))
                      (then (local.set $has_v (i32.const 1)))
                    )
                    (local.set $k (i32.add (local.get $k) (i32.const 1)))
                    (br $k_lp)
                  )
                )
                (if (i32.and (i32.eqz (local.get $sat)) (local.get $has_v))
                  (then
                    (local.set $score
                      (i32.add (local.get $score)
                        (if (result i32) (i32.eq (local.get $len) (i32.const 2))
                          (then (i32.const 3))
                          (else (i32.const 1)))))
                  )
                )
                (local.set $ci (i32.add (local.get $ci) (i32.const 1)))
                (br $c_lp)
              )
            )
            (if (i32.gt_s (local.get $score) (local.get $best_score))
              (then
                (local.set $best_score (local.get $score))
                (local.set $best_v (local.get $v))
              )
            )
          )
        )
        (local.set $v (i32.add (local.get $v) (i32.const 1)))
        (br $v_lp)
      )
    )
    (local.get $best_v)
  )

  ;; ==========================================================================
  ;; Recursive DPLL + Conflict-Directed Backjumping Node
  ;; Exercises nested try_table (catch_ref, catch_all_ref) + throw + throw_ref
  ;; ==========================================================================
  (func $dpll_search (param $level i32)
    (local $v i32)
    (local $pol i32)
    (local $saved_trail i32)
    (local $my_bit i32)
    (local $bj1 i32)
    (local $mask1 i32)
    (local $bj2 i32)
    (local $mask2 i32)
    (local $merged i32)
    (local $exn1 exnref)
    (local $exn2 exnref)
    (local $any_exn exnref)
    (local $model_hash i32)

    ;; Unit propagate first (any level-0/current conflict propagates upward)
    (call $unit_propagate)

    ;; Pick branching variable; if none left, formula is SAT!
    (local.set $v (call $pick_branch_var))
    (if (i32.eqz (local.get $v))
      (then
        (local.set $model_hash (call $verify_and_hash_model))
        (throw $solution_found (local.get $model_hash))
      )
    )

    (local.set $saved_trail (global.get $trail_len))
    (local.set $my_bit (i32.shl (i32.const 1) (local.get $level)))
    (local.set $pol (i32.load8_s (i32.add (i32.const 576) (local.get $v))))

    ;; --- Branch 1: assign v = pol ---
    (block $after_b1
      (block $b1_other (result exnref)
        (block $b1_conflict (result i32 i32 exnref)
          (try_table
            (catch_ref $conflict $b1_conflict)
            (catch_all_ref $b1_other)
            (call $assign_var (local.get $v) (local.get $pol) (local.get $my_bit))
            (call $dpll_search (i32.add (local.get $level) (i32.const 1)))
            (unreachable)
          )
          (unreachable)
        )
        ;; Caught $conflict (bj1, mask1, exn1) via catch_ref
        (local.set $exn1)
        (local.set $mask1)
        (local.set $bj1)
        (call $undo_trail (local.get $saved_trail))

        ;; Non-chronological backjump: if conflict does not depend on this level,
        ;; re-throw exact exnref via throw_ref to unwind directly to bj1!
        (if (i32.lt_u (local.get $bj1) (local.get $level))
          (then
            (global.set $total_backjumps (i32.add (global.get $total_backjumps) (i32.const 1)))
            (throw_ref (local.get $exn1))
          )
        )
        (br $after_b1)
      )
      ;; Caught $solution_found or $restart_signal via catch_all_ref:
      ;; clean up trail and propagate via throw_ref!
      (local.set $any_exn)
      (call $undo_trail (local.get $saved_trail))
      (throw_ref (local.get $any_exn))
    )

    ;; --- Branch 2: flip polarity assign v = -pol ---
    (block $after_b2
      (block $b2_other (result exnref)
        (block $b2_conflict (result i32 i32 exnref)
          (try_table
            (catch_ref $conflict $b2_conflict)
            (catch_all_ref $b2_other)
            (call $assign_var (local.get $v) (i32.sub (i32.const 0) (local.get $pol)) (local.get $my_bit))
            (call $dpll_search (i32.add (local.get $level) (i32.const 1)))
            (unreachable)
          )
          (unreachable)
        )
        ;; Caught $conflict (bj2, mask2, exn2) via catch_ref
        (local.set $exn2)
        (local.set $mask2)
        (local.set $bj2)
        (call $undo_trail (local.get $saved_trail))

        ;; If branch 2 conflict does not involve this level, backjump immediately
        (if (i32.lt_u (local.get $bj2) (local.get $level))
          (then
            (global.set $total_backjumps (i32.add (global.get $total_backjumps) (i32.const 1)))
            (throw_ref (local.get $exn2))
          )
        )

        ;; Both branches failed at $level: resolve conflict masks by stripping $my_bit
        (local.set $merged
          (i32.and (i32.or (local.get $mask1) (local.get $mask2))
                   (i32.xor (local.get $my_bit) (i32.const -1))))
        (throw $conflict (call $highest_bit (local.get $merged)) (local.get $merged))
      )
      ;; Clean unwind via catch_all_ref + throw_ref
      (local.set $any_exn)
      (call $undo_trail (local.get $saved_trail))
      (throw_ref (local.get $any_exn))
    )
    (unreachable)
  )

  ;; Top-level SAT driver with catch ($solution_found, $conflict) + catch_all ($restart_signal)
  ;; Uses tail-call (return_call) to restart search with flipped polarities and enlarged budget!
  (func $solve_sat_driver (param $budget i32) (param $attempt i32) (result i32)
    (local $i i32)
    (local $hash i32)
    (local $bj i32)
    (local $mask i32)

    (call $undo_trail (i32.const 0))
    (global.set $conflicts_in_slice (i32.const 0))
    (global.set $conflict_budget (local.get $budget))

    (block $on_restart
      (block $on_unsat (result i32 i32)
        (block $on_sat (result i32)
          (try_table
            (catch $solution_found $on_sat)
            (catch $conflict $on_unsat)
            (catch_all $on_restart)
            (call $dpll_search (i32.const 1))
            (unreachable)
          )
          (unreachable)
        )
        ;; SAT: return (hash | 1)
        (local.set $hash)
        (return (i32.or (local.get $hash) (i32.const 1)))
      )
      ;; UNSAT: caught root $conflict (bj=0, mask)
      (local.set $mask)
      (local.set $bj)
      (return (i32.and (i32.xor (i32.const 0x5A700000) (global.get $total_conflicts)) (i32.const -2)))
    )

    ;; Caught $restart_signal via catch_all: flip alternating polarities & tail-call retry!
    (global.set $total_restarts (i32.add (global.get $total_restarts) (i32.const 1)))
    (local.set $i (i32.const 1))
    (block $p_done
      (loop $p_lp
        (br_if $p_done (i32.gt_u (local.get $i) (global.get $num_vars)))
        (if (i32.eqz (i32.and (i32.add (local.get $i) (local.get $attempt)) (i32.const 1)))
          (then
            (i32.store8 (i32.add (i32.const 576) (local.get $i))
              (i32.sub (i32.const 0) (i32.load8_s (i32.add (i32.const 576) (local.get $i)))))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $p_lp)
      )
    )
    (return_call $solve_sat_driver
      (i32.add (local.get $budget) (i32.shr_u (local.get $budget) (i32.const 1)))
      (i32.add (local.get $attempt) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; SAT Instance Generators (PHP UNSAT, Graph 3-Coloring, Phase-Transition 3-SAT)
  ;; ==========================================================================

  ;; Pigeonhole Principle PHP(pigeons, holes) — UNSAT when pigeons > holes
  (func $gen_php (param $pigeons i32) (param $holes i32)
    (local $i i32)
    (local $j i32)
    (local $k i32)
    (local $v1 i32)
    (local $v2 i32)
    (local $off i32)

    (call $reset_cnf (i32.mul (local.get $pigeons) (local.get $holes)))

    ;; Each pigeon i must be in at least one hole (clause of size $holes <= 3 for PHP(4,3))
    (local.set $i (i32.const 0))
    (block $p_done
      (loop $p_lp
        (br_if $p_done (i32.ge_u (local.get $i) (local.get $pigeons)))
        (if (i32.eq (local.get $holes) (i32.const 3))
          (then
            (local.set $v1 (i32.add (i32.mul (local.get $i) (i32.const 3)) (i32.const 1)))
            (call $add_clause3 (local.get $v1) (i32.add (local.get $v1) (i32.const 1)) (i32.add (local.get $v1) (i32.const 2)))
          )
          (else
            ;; For holes == 4, Tseitin-split 4-clause (a | b | c | d) using auxiliary var!
            ;; Auxiliary vars start at pigeons*holes + 1
            (local.set $v1 (i32.add (i32.mul (local.get $i) (i32.const 4)) (i32.const 1)))
            (local.set $v2 (i32.add (i32.mul (local.get $pigeons) (i32.const 4)) (i32.add (local.get $i) (i32.const 1))))
            (call $add_clause3 (local.get $v1) (i32.add (local.get $v1) (i32.const 1)) (local.get $v2))
            (call $add_clause3 (i32.sub (i32.const 0) (local.get $v2)) (i32.add (local.get $v1) (i32.const 2)) (i32.add (local.get $v1) (i32.const 3)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $p_lp)
      )
    )
    (if (i32.eq (local.get $holes) (i32.const 4))
      (then (global.set $num_vars (i32.add (i32.mul (local.get $pigeons) (i32.const 4)) (local.get $pigeons))))
    )

    ;; No two pigeons i < k share hole j
    (local.set $j (i32.const 0))
    (block $h_done
      (loop $h_lp
        (br_if $h_done (i32.ge_u (local.get $j) (local.get $holes)))
        (local.set $i (i32.const 0))
        (block $i_done
          (loop $i_lp
            (br_if $i_done (i32.ge_u (local.get $i) (local.get $pigeons)))
            (local.set $k (i32.add (local.get $i) (i32.const 1)))
            (block $k_done
              (loop $k_lp
                (br_if $k_done (i32.ge_u (local.get $k) (local.get $pigeons)))
                (local.set $v1 (i32.add (i32.add (i32.mul (local.get $i) (local.get $holes)) (local.get $j)) (i32.const 1)))
                (local.set $v2 (i32.add (i32.add (i32.mul (local.get $k) (local.get $holes)) (local.get $j)) (i32.const 1)))
                (call $add_clause2 (i32.sub (i32.const 0) (local.get $v1)) (i32.sub (i32.const 0) (local.get $v2)))
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $k_lp)
              )
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $i_lp)
          )
        )
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br $h_lp)
      )
    )
  )

  ;; Helper: add edge constraint for 3-coloring (vertices 0..nv-1)
  (func $add_color_edge (param $u i32) (param $v i32)
    (local $c i32)
    (local $a i32)
    (local $b i32)
    (local.set $c (i32.const 0))
    (loop $lp
      (local.set $a (i32.add (i32.add (i32.mul (local.get $u) (i32.const 3)) (local.get $c)) (i32.const 1)))
      (local.set $b (i32.add (i32.add (i32.mul (local.get $v) (i32.const 3)) (local.get $c)) (i32.const 1)))
      (call $add_clause2 (i32.sub (i32.const 0) (local.get $a)) (i32.sub (i32.const 0) (local.get $b)))
      (local.set $c (i32.add (local.get $c) (i32.const 1)))
      (br_if $lp (i32.lt_u (local.get $c) (i32.const 3)))
    )
  )

  ;; Graph 3-Coloring CNF (if add_k4 != 0, adds K4 clique making it UNSAT!)
  (func $gen_graph_3col (param $nv i32) (param $add_k4 i32)
    (local $u i32)
    (local $b i32)
    (call $reset_cnf (i32.mul (local.get $nv) (i32.const 3)))

    ;; Each vertex has exactly one of 3 colors
    (local.set $u (i32.const 0))
    (block $v_done
      (loop $v_lp
        (br_if $v_done (i32.ge_u (local.get $u) (local.get $nv)))
        (local.set $b (i32.add (i32.mul (local.get $u) (i32.const 3)) (i32.const 1)))
        (call $add_clause3 (local.get $b) (i32.add (local.get $b) (i32.const 1)) (i32.add (local.get $b) (i32.const 2)))
        (call $add_clause2 (i32.sub (i32.const 0) (local.get $b)) (i32.sub (i32.const 0) (i32.add (local.get $b) (i32.const 1))))
        (call $add_clause2 (i32.sub (i32.const 0) (local.get $b)) (i32.sub (i32.const 0) (i32.add (local.get $b) (i32.const 2))))
        (call $add_clause2 (i32.sub (i32.const 0) (i32.add (local.get $b) (i32.const 1))) (i32.sub (i32.const 0) (i32.add (local.get $b) (i32.const 2))))
        (local.set $u (i32.add (local.get $u) (i32.const 1)))
        (br $v_lp)
      )
    )

    ;; Cycle + chords (3-colorable)
    (local.set $u (i32.const 0))
    (block $e_done
      (loop $e_lp
        (br_if $e_done (i32.ge_u (local.get $u) (local.get $nv)))
        (call $add_color_edge (local.get $u) (i32.rem_u (i32.add (local.get $u) (i32.const 1)) (local.get $nv)))
        (local.set $u (i32.add (local.get $u) (i32.const 1)))
        (br $e_lp)
      )
    )
    (call $add_color_edge (i32.const 0) (i32.const 2))
    (call $add_color_edge (i32.const 1) (i32.const 4))
    (call $add_color_edge (i32.const 2) (i32.const 5))
    (call $add_color_edge (i32.const 3) (i32.const 6))
    (call $add_color_edge (i32.const 4) (i32.const 7))

    ;; Optionally embed a K4 clique on {0, 1, 2, 3} -> guaranteed UNSAT
    (if (local.get $add_k4)
      (then
        (call $add_color_edge (i32.const 0) (i32.const 3))
        (call $add_color_edge (i32.const 1) (i32.const 3))
      )
    )
  )

  ;; Deterministic random 3-SAT generator near phase transition
  (func $gen_rand_3sat (param $nvars i32) (param $nclauses i32)
    (local $i i32)
    (local $v0 i32)
    (local $v1 i32)
    (local $v2 i32)
    (local $r i32)

    (call $reset_cnf (local.get $nvars))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $nclauses)))
        (local.set $r (call $next_u32))
        (local.set $v0 (i32.add (i32.rem_u (local.get $r) (local.get $nvars)) (i32.const 1)))
        (local.set $v1 (i32.add (i32.rem_u (i32.shr_u (local.get $r) (i32.const 7)) (local.get $nvars)) (i32.const 1)))
        (if (i32.eq (local.get $v1) (local.get $v0))
          (then (local.set $v1 (i32.add (i32.rem_u (local.get $v0) (local.get $nvars)) (i32.const 1))))
        )
        (local.set $v2 (i32.add (i32.rem_u (i32.shr_u (local.get $r) (i32.const 14)) (local.get $nvars)) (i32.const 1)))
        (if (i32.or (i32.eq (local.get $v2) (local.get $v0)) (i32.eq (local.get $v2) (local.get $v1)))
          (then (local.set $v2 (i32.add (i32.rem_u (i32.add (local.get $v1) (i32.const 1)) (local.get $nvars)) (i32.const 1))))
        )
        ;; Apply random signs
        (if (i32.and (local.get $r) (i32.const 0x100000)) (then (local.set $v0 (i32.sub (i32.const 0) (local.get $v0)))))
        (if (i32.and (local.get $r) (i32.const 0x200000)) (then (local.set $v1 (i32.sub (i32.const 0) (local.get $v1)))))
        (if (i32.and (local.get $r) (i32.const 0x400000)) (then (local.set $v2 (i32.sub (i32.const 0) (local.get $v2)))))
        (call $add_clause3 (local.get $v0) (local.get $v1) (local.get $v2))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; ==========================================================================
  ;; N-Queens Backtracking Solver using try_table, throw, throw_ref & return_call
  ;; ==========================================================================
  (func $hash_queens_board (param $n i32) (result i32)
    (local $r i32)
    (local $h i32)
    (local.set $h (i32.const 2166136261))
    (local.set $r (i32.const 0))
    (loop $lp
      (local.set $h
        (call $fnv_mix (local.get $h)
          (i32.load (i32.add (i32.const 16384) (i32.shl (local.get $r) (i32.const 2))))))
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (br_if $lp (i32.lt_u (local.get $r) (local.get $n)))
    )
    (local.get $h)
  )

  ;; Tail-recursive horizontal column explorer for N-Queens row
  (func $nq_try_cols (param $row i32) (param $n i32) (param $cols i32) (param $d1 i32) (param $d2 i32) (param $avail i32) (param $stop_first i32)
    (local $bit i32)
    (local $col i32)
    (local $dead_row i32)
    (local $dead_mask i32)
    (local $exn exnref)
    (local $any_exn exnref)

    ;; No more candidate columns at this row
    (if (i32.eqz (local.get $avail))
      (then (return))
    )

    ;; Extract lowest available column bit
    (local.set $bit (i32.and (local.get $avail) (i32.sub (i32.const 0) (local.get $avail))))
    (local.set $col (i32.ctz (local.get $bit)))
    (i32.store (i32.add (i32.const 16384) (i32.shl (local.get $row) (i32.const 2))) (local.get $col))

    ;; Explore child row wrapped in try_table (catch_ref $queen_deadend + catch_all_ref)
    (block $next_col
      (block $on_other (result exnref)
        (block $on_dead (result i32 i32 exnref)
          (try_table
            (catch_ref $queen_deadend $on_dead)
            (catch_all_ref $on_other)
            (call $nq_place_row
              (i32.add (local.get $row) (i32.const 1))
              (local.get $n)
              (i32.or (local.get $cols) (local.get $bit))
              (i32.shl (i32.or (local.get $d1) (local.get $bit)) (i32.const 1))
              (i32.shr_u (i32.or (local.get $d2) (local.get $bit)) (i32.const 1))
              (local.get $stop_first))
            (br $next_col)
          )
          (unreachable)
        )
        ;; Caught $queen_deadend via catch_ref
        (local.set $exn)
        (local.set $dead_mask)
        (local.set $dead_row)
        (global.set $nq_deadends (i32.add (global.get $nq_deadends) (i32.const 1)))
        ;; If deadend occurred deeper than immediate child and mask == 0xFFFF, propagate via throw_ref
        (if (i32.eq (local.get $dead_mask) (i32.const 0xFFFF))
          (then (throw_ref (local.get $exn)))
        )
        (br $next_col)
      )
      ;; Propagate $solution_found upward via throw_ref after clearing cell
      (local.set $any_exn)
      (i32.store (i32.add (i32.const 16384) (i32.shl (local.get $row) (i32.const 2))) (i32.const -1))
      (throw_ref (local.get $any_exn))
    )

    ;; Tail-call next available column in the same row
    (return_call $nq_try_cols
      (local.get $row)
      (local.get $n)
      (local.get $cols)
      (local.get $d1)
      (local.get $d2)
      (i32.xor (local.get $avail) (local.get $bit))
      (local.get $stop_first))
  )

  (func $nq_place_row (param $row i32) (param $n i32) (param $cols i32) (param $d1 i32) (param $d2 i32) (param $stop_first i32)
    (local $full i32)
    (local $avail i32)
    (local $h i32)

    ;; Base case: full valid N-Queens board
    (if (i32.eq (local.get $row) (local.get $n))
      (then
        (global.set $nq_solutions (i32.add (global.get $nq_solutions) (i32.const 1)))
        (local.set $h (call $hash_queens_board (local.get $n)))
        (global.set $nq_hash (call $fnv_mix (global.get $nq_hash) (local.get $h)))
        (if (local.get $stop_first)
          (then (throw $solution_found (local.get $h)))
        )
        (return)
      )
    )

    (local.set $full (i32.sub (i32.shl (i32.const 1) (local.get $n)) (i32.const 1)))
    (local.set $avail
      (i32.and (local.get $full)
               (i32.xor (i32.or (local.get $cols) (i32.or (local.get $d1) (local.get $d2))) (i32.const -1))))

    ;; Dead-end row: throw $queen_deadend to unwind to parent try_table
    (if (i32.eqz (local.get $avail))
      (then (throw $queen_deadend (local.get $row) (local.get $cols)))
    )

    (return_call $nq_try_cols (local.get $row) (local.get $n) (local.get $cols) (local.get $d1) (local.get $d2) (local.get $avail) (local.get $stop_first))
  )

  (func $run_nqueens (param $n i32) (param $stop_first i32) (result i32)
    (local $h i32)
    (global.set $nq_solutions (i32.const 0))
    (global.set $nq_deadends (i32.const 0))
    (global.set $nq_hash (i32.const 2166136261))

    (block $done
      (block $on_any
        (block $on_found (result i32)
          (try_table
            (catch $solution_found $on_found)
            (catch_all $on_any)
            (call $nq_place_row (i32.const 0) (local.get $n) (i32.const 0) (i32.const 0) (i32.const 0) (local.get $stop_first))
            (br $done)
          )
          (unreachable)
        )
        (local.set $h)
        (global.set $nq_hash (call $fnv_mix (global.get $nq_hash) (local.get $h)))
        (br $done)
      )
      (global.set $nq_hash (call $fnv_mix (global.get $nq_hash) (i32.const 0xDEAD)))
    )
    (call $fnv_mix
      (call $fnv_mix (global.get $nq_hash) (global.get $nq_solutions))
      (global.get $nq_deadends))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure & Idempotent)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $acc i32)
    (local $i i32)
    (local $res i32)

    ;; Reset all mutable globals for strict idempotence
    (global.set $rng (i32.const 0x2468ACE1))
    (global.set $total_conflicts (i32.const 0))
    (global.set $total_backjumps (i32.const 0))
    (global.set $total_restarts (i32.const 0))
    (global.set $total_propagations (i32.const 0))

    (local.set $acc (i32.const 2166136261))

    ;; 1. Pigeonhole Principle PHP(4,3) [UNSAT]
    (call $gen_php (i32.const 4) (i32.const 3))
    (local.set $acc (call $fnv_mix (local.get $acc) (call $solve_sat_driver (i32.const 16) (i32.const 0))))

    ;; 2. Pigeonhole Principle PHP(5,4) with Tseitin split [UNSAT, triggers restarts + deep CBJ]
    (call $gen_php (i32.const 5) (i32.const 4))
    (local.set $acc (call $fnv_mix (local.get $acc) (call $solve_sat_driver (i32.const 24) (i32.const 0))))

    ;; 3. Graph 3-Coloring (8-vertex 3-colorable -> SAT)
    (call $gen_graph_3col (i32.const 8) (i32.const 0))
    (local.set $acc (call $fnv_mix (local.get $acc) (call $solve_sat_driver (i32.const 20) (i32.const 0))))

    ;; 4. Graph 3-Coloring with embedded K4 clique (-> UNSAT)
    (call $gen_graph_3col (i32.const 8) (i32.const 1))
    (local.set $acc (call $fnv_mix (local.get $acc) (call $solve_sat_driver (i32.const 20) (i32.const 0))))

    ;; 5. Suite of 24 phase-transition random 3-SAT instances (n=18..21, m=76..90)
    (local.set $i (i32.const 0))
    (block $s_done
      (loop $s_lp
        (br_if $s_done (i32.ge_u (local.get $i) (i32.const 24)))
        (call $gen_rand_3sat
          (i32.add (i32.const 18) (i32.and (local.get $i) (i32.const 3)))
          (i32.add (i32.const 76) (i32.mul (i32.and (local.get $i) (i32.const 3)) (i32.const 4))))
        (local.set $res (call $solve_sat_driver (i32.const 24) (i32.const 0)))
        (local.set $acc (call $fnv_mix (local.get $acc) (local.get $res)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $s_lp)
      )
    )

    ;; 6. N-Queens All-Solutions (N=8 -> 92 solutions, N=9 -> 352 solutions)
    (local.set $acc (call $fnv_mix (local.get $acc) (call $run_nqueens (i32.const 8) (i32.const 0))))
    (local.set $acc (call $fnv_mix (local.get $acc) (call $run_nqueens (i32.const 9) (i32.const 0))))

    ;; 7. N-Queens First-Solution deep unwind (N=11, throws $solution_found through 11 catch_all_ref frames)
    (local.set $acc (call $fnv_mix (local.get $acc) (call $run_nqueens (i32.const 11) (i32.const 1))))

    ;; Fold SAT solver CBJ / restart / propagation telemetry
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $total_conflicts)))
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $total_backjumps)))
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $total_restarts)))
    (local.set $acc (call $fnv_mix (local.get $acc) (global.get $total_propagations)))

    (local.get $acc)
  )
)
