(module
  (import "main" "memory" (memory $m0 1))

  ;; Tail-recursive linear probe over a PoP's resident isolate slot array (i32 tenant IDs).
  ;; Returns slot index >= 0 if found, or -1 if cold miss.
  (func $find_slot_rec (param $ptr i32) (param $n i32) (param $tid i32) (param $idx i32) (result i32)
    (if (i32.ge_s (local.get $idx) (local.get $n))
      (then (return (i32.const -1)))
    )
    (if (i32.eq (i32.load $m0 (i32.add (local.get $ptr) (i32.shl (local.get $idx) (i32.const 2)))) (local.get $tid))
      (then (return (local.get $idx)))
    )
    (return_call $find_slot_rec
      (local.get $ptr)
      (local.get $n)
      (local.get $tid)
      (i32.add (local.get $idx) (i32.const 1)))
  )

  (func (export "sched_find_slot_tail") (param $ptr i32) (param $n i32) (param $tid i32) (result i32)
    (return_call $find_slot_rec (local.get $ptr) (local.get $n) (local.get $tid) (i32.const 0))
  )

  ;; Tail-recursive multivalue candidate PoP scorer: returns (best_cand_idx, best_score)
  ;; Each candidate entry at $cand_ptr + idx*12: [pop_id: i32, free_mem: i32, warm_flag_i8: i32]
  (func $eval_cand_rec
    (param $cand_ptr i32) (param $n i32) (param $req_mem i32)
    (param $idx i32) (param $best_idx i32) (param $best_score i32)
    (result i32 i32)
    (local $base i32)
    (local $free_mem i32)
    (local $warm i32)
    (local $score i32)

    (if (i32.ge_s (local.get $idx) (local.get $n))
      (then (return (local.get $best_idx) (local.get $best_score)))
    )

    (local.set $base (i32.add (local.get $cand_ptr) (i32.mul (local.get $idx) (i32.const 12))))
    (local.set $free_mem (i32.load $m0 (i32.add (local.get $base) (i32.const 4))))
    (local.set $warm (i32.extend8_s (i32.load8_u $m0 (i32.add (local.get $base) (i32.const 8)))))

    ;; Score = warm bonus (+10000) + headroom fit bonus + locality decay (-idx*250)
    (local.set $score
      (i32.sub
        (i32.add
          (i32.mul (local.get $warm) (i32.const 10000))
          (select
            (i32.sub (i32.const 2048) (i32.shr_s (i32.sub (local.get $free_mem) (local.get $req_mem)) (i32.const 4)))
            (i32.const -5000)
            (i32.ge_s (local.get $free_mem) (local.get $req_mem))))
        (i32.mul (local.get $idx) (i32.const 250))))

    (if (i32.gt_s (local.get $score) (local.get $best_score))
      (then
        (return_call $eval_cand_rec
          (local.get $cand_ptr) (local.get $n) (local.get $req_mem)
          (i32.add (local.get $idx) (i32.const 1))
          (local.get $idx)
          (local.get $score))
      )
    )
    (return_call $eval_cand_rec
      (local.get $cand_ptr) (local.get $n) (local.get $req_mem)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $best_idx)
      (local.get $best_score))
  )

  (func (export "sched_select_pop_tail") (param $cand_ptr i32) (param $n i32) (param $req_mem i32) (result i32)
    (local $best_idx i32)
    (local $best_score i32)
    (call $eval_cand_rec (local.get $cand_ptr) (local.get $n) (local.get $req_mem) (i32.const 0) (i32.const 0) (i32.const -2147483648))
    (local.set $best_score)
    (local.set $best_idx)
    (i32.add (local.get $best_idx) (i32.shl (local.get $best_score) (i32.const 8)))
  )
)
