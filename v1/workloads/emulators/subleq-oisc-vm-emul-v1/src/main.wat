(module
  ;; ===========================================================================
  ;; SUBLEQ One-Instruction-Set Computer (OISC) VM — Pure Wasm 1.0 MVP
  ;;
  ;; Data structure:
  ;;   Linear memory (1 page = 64 KiB):
  ;;     [0 .. 32767]     : 8,192 signed 32-bit word SUBLEQ tape (word i @ i*4)
  ;;     [32768 .. 32791] : VM run statistics scratch (steps: i64, out_hash: i64, out_cnt: i64)
  ;;
  ;; Instruction encoding (3 consecutive signed 32-bit words at tape[pc..pc+2]):
  ;;   a = tape[pc], b = tape[pc+1], c = tape[pc+2]
  ;;   - If b == -1: emit tape[a] to output stream (folded into FNV-1a), pc = c (halt if c < 0)
  ;;   - Else: tape[b] = tape[b] - tape[a]; if tape[b] <= 0 then pc = c else pc = pc + 3
  ;;   - Halt when pc < 0, pc > 8189, a/b out of [0, 8191], or step budget reached.
  ;; ===========================================================================

  (memory (export "memory") 1)

  ;; ---------------------------------------------------------------------------
  ;; Tape helpers (pure Wasm 1.0 MVP — no bulk-memory instructions)
  ;; ---------------------------------------------------------------------------

  ;; Zero all 8,192 words (32,768 bytes) of the SUBLEQ tape
  (func $zero_tape
    (local $addr i32)
    (local.set $addr (i32.const 0))
    (loop $clr
      (i64.store (local.get $addr) (i64.const 0))
      (local.set $addr (i32.add (local.get $addr) (i32.const 8)))
      (br_if $clr (i32.lt_u (local.get $addr) (i32.const 32768)))
    )
  )

  ;; Write one signed 32-bit word to tape[idx]
  (func $tape_set (param $idx i32) (param $val i32)
    (i32.store (i32.shl (local.get $idx) (i32.const 2)) (local.get $val))
  )

  ;; Read one signed 32-bit word from tape[idx]
  (func $tape_get (param $idx i32) (result i32)
    (i32.load (i32.shl (local.get $idx) (i32.const 2)))
  )

  ;; Emit a 3-word SUBLEQ instruction (a, b, c) at word index $pc, returning $pc + 3
  (func $emit (param $pc i32) (param $a i32) (param $b i32) (param $c i32) (result i32)
    (local $byte_off i32)
    (local.set $byte_off (i32.shl (local.get $pc) (i32.const 2)))
    (i32.store offset=0 (local.get $byte_off) (local.get $a))
    (i32.store offset=4 (local.get $byte_off) (local.get $b))
    (i32.store offset=8 (local.get $byte_off) (local.get $c))
    (i32.add (local.get $pc) (i32.const 3))
  )

  ;; Emit a straight-line SUBLEQ instruction (a, b, pc + 3), returning pc + 3
  (func $emit_next (param $pc i32) (param $a i32) (param $b i32) (result i32)
    (call $emit
      (local.get $pc)
      (local.get $a)
      (local.get $b)
      (i32.add (local.get $pc) (i32.const 3))
    )
  )

  ;; FNV-1a 64-bit mixing of one i32 word
  (func $fnv_mix_i32 (param $h i64) (param $v i32) (result i64)
    (local.set $h
      (i64.mul
        (i64.xor (local.get $h) (i64.extend_i32_u (local.get $v)))
        (i64.const 1099511628211)
      )
    )
    (local.get $h)
  )

  ;; FNV-1a 64-bit mixing of one i64 word
  (func $fnv_mix_i64 (param $h i64) (param $v i64) (result i64)
    (local.set $h
      (i64.mul
        (i64.xor (local.get $h) (local.get $v))
        (i64.const 1099511628211)
      )
    )
    (local.get $h)
  )

  ;; Hash all 8,192 words of the tape into $h
  (func $hash_tape (param $h i64) (result i64)
    (local $addr i32)
    (local.set $addr (i32.const 0))
    (loop $hl
      (local.set $h
        (i64.mul
          (i64.xor (local.get $h) (i64.load (local.get $addr)))
          (i64.const 1099511628211)
        )
      )
      (local.set $addr (i32.add (local.get $addr) (i32.const 8)))
      (br_if $hl (i32.lt_u (local.get $addr) (i32.const 32768)))
    )
    (local.get $h)
  )

  ;; ---------------------------------------------------------------------------
  ;; Core SUBLEQ OISC execution loop
  ;; Runs starting at $start_pc for up to $max_steps instructions.
  ;; Writes (steps, out_hash, out_count) to memory [32768, 32776, 32784].
  ;; Returns final out_hash.
  ;; ---------------------------------------------------------------------------
  (func $run_vm (param $start_pc i32) (param $max_steps i64) (result i64)
    (local $pc i32)
    (local $pc_byte i32)
    (local $a i32)
    (local $b i32)
    (local $c i32)
    (local $va i32)
    (local $vb i32)
    (local $res i32)
    (local $steps i64)
    (local $out_hash i64)
    (local $out_cnt i64)

    (local.set $pc (local.get $start_pc))
    (local.set $steps (i64.const 0))
    (local.set $out_hash (i64.const -3750763034362895579)) ;; 14695981039346656037
    (local.set $out_cnt (i64.const 0))

    (block $halt
      (loop $step
        ;; Bounds check: 0 <= pc <= 8189 (fits 3 words in 8192-word tape)
        (br_if $halt (i32.lt_s (local.get $pc) (i32.const 0)))
        (br_if $halt (i32.gt_s (local.get $pc) (i32.const 8189)))
        ;; Budget check
        (br_if $halt (i64.ge_u (local.get $steps) (local.get $max_steps)))

        ;; Fetch operands (a, b, c)
        (local.set $pc_byte (i32.shl (local.get $pc) (i32.const 2)))
        (local.set $a (i32.load offset=0 (local.get $pc_byte)))
        (local.set $b (i32.load offset=4 (local.get $pc_byte)))
        (local.set $c (i32.load offset=8 (local.get $pc_byte)))

        ;; Validate source operand a in [0, 8191]
        (br_if $halt (i32.ge_u (local.get $a) (i32.const 8192)))

        (local.set $va (i32.load (i32.shl (local.get $a) (i32.const 2))))
        (local.set $steps (i64.add (local.get $steps) (i64.const 1)))

        ;; Check memory-mapped output port (b == -1)
        (if (i32.eq (local.get $b) (i32.const -1))
          (then
            (local.set $out_hash
              (i64.mul
                (i64.xor (local.get $out_hash) (i64.extend_i32_u (local.get $va)))
                (i64.const 1099511628211)
              )
            )
            (local.set $out_cnt (i64.add (local.get $out_cnt) (i64.const 1)))
            (local.set $pc (local.get $c))
            (br $step)
          )
        )

        ;; Validate destination operand b in [0, 8191]
        (br_if $halt (i32.ge_u (local.get $b) (i32.const 8192)))

        ;; Execute SUBLEQ: tape[b] = tape[b] - tape[a]
        (local.set $vb (i32.load (i32.shl (local.get $b) (i32.const 2))))
        (local.set $res (i32.sub (local.get $vb) (local.get $va)))
        (i32.store (i32.shl (local.get $b) (i32.const 2)) (local.get $res))

        ;; Branch if result <= 0 (signed), else advance pc += 3
        (if (i32.le_s (local.get $res) (i32.const 0))
          (then
            (local.set $pc (local.get $c))
          )
          (else
            (local.set $pc (i32.add (local.get $pc) (i32.const 3)))
          )
        )
        (br $step)
      )
    )

    ;; Record execution statistics in scratch area
    (i64.store (i32.const 32768) (local.get $steps))
    (i64.store (i32.const 32776) (local.get $out_hash))
    (i64.store (i32.const 32784) (local.get $out_cnt))
    (local.get $out_hash)
  )

  ;; ---------------------------------------------------------------------------
  ;; Program 1: Self-modifying indirect array prefix-sum over 512 signed ints
  ;;   Data registers at tape[512..519]
  ;;   Input array at tape[1024..1535]
  ;;   Output prefix-sum array at tape[2048..2559]
  ;; ---------------------------------------------------------------------------
  (func $run_prog_prefix_sum (param $h i64) (result i64)
    (local $pc i32)
    (local $p_src i32)
    (local $p_clr_a i32)
    (local $p_clr_b i32)
    (local $p_add_b i32)
    (local $i i32)
    (local $seed i32)
    (local $val i32)

    ;; Register word addresses:
    ;;   512 = Z (0), 513 = T, 514 = ACC, 515 = NEG_ACC,
    ;;   516 = ONE (1), 517 = NEG_ONE (-1), 518 = CNT (512)
    (call $zero_tape)
    (call $tape_set (i32.const 516) (i32.const 1))
    (call $tape_set (i32.const 517) (i32.const -1))
    (call $tape_set (i32.const 518) (i32.const 512))

    ;; Populate 512 signed integers in tape[1024..1535] via LCG
    (local.set $seed (i32.const 0x13579BDF))
    (local.set $i (i32.const 0))
    (loop $init_arr
      (local.set $seed
        (i32.add (i32.mul (local.get $seed) (i32.const 1664525)) (i32.const 1013904223))
      )
      ;; Signed range [-4096, 4095] so prefix sum stays well inside 32-bit signed
      (local.set $val (i32.sub (i32.and (i32.shr_u (local.get $seed) (i32.const 16)) (i32.const 8191)) (i32.const 4096)))
      (call $tape_set (i32.add (i32.const 1024) (local.get $i)) (local.get $val))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init_arr (i32.lt_u (local.get $i) (i32.const 512)))
    )

    ;; Assemble self-modifying SUBLEQ loop starting at pc = 0
    (local.set $pc (i32.const 0))

    ;; T = 0
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 513) (i32.const 513)))
    ;; [PATCHED_SRC]: T = -tape[1024 + i]
    (local.set $p_src (local.get $pc))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 1024) (i32.const 513)))
    ;; ACC = ACC - T = ACC + tape[1024 + i]
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 513) (i32.const 514)))
    ;; NEG_ACC = 0; NEG_ACC = -ACC
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 515) (i32.const 515)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 514) (i32.const 515)))
    ;; [PATCHED_CLR]: tape[2048 + i] = 0
    (local.set $p_clr_a (local.get $pc))
    (local.set $p_clr_b (i32.add (local.get $pc) (i32.const 1)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 2048) (i32.const 2048)))
    ;; [PATCHED_ADD]: tape[2048 + i] = -NEG_ACC = ACC
    (local.set $p_add_b (i32.add (local.get $pc) (i32.const 1)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 515) (i32.const 2048)))
    ;; Emit ACC via output port b = -1
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 514) (i32.const -1)))
    ;; Self-modify all 4 pointer operands by subtracting NEG_ONE (-1) -> +1
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 517) (local.get $p_src)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 517) (local.get $p_clr_a)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 517) (local.get $p_clr_b)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 517) (local.get $p_add_b)))
    ;; CNT -= ONE; if CNT <= 0 halt (-1)
    (local.set $pc (call $emit (local.get $pc) (i32.const 516) (i32.const 518) (i32.const -1)))
    ;; Unconditional jump to loop start (0)
    (local.set $pc (call $emit (local.get $pc) (i32.const 512) (i32.const 512) (i32.const 0)))

    ;; Execute VM
    (drop (call $run_vm (i32.const 0) (i64.const 500000)))
    ;; Verify all 512 prefix-sum outputs were emitted
    (if (i64.ne (i64.load (i32.const 32784)) (i64.const 512))
      (then (return (i64.const -11)))
    )

    ;; Fold VM stats + full 8K tape into checksum
    (local.set $h (call $fnv_mix_i64 (local.get $h) (i64.load (i32.const 32768))))
    (local.set $h (call $fnv_mix_i64 (local.get $h) (i64.load (i32.const 32776))))
    (local.set $h (call $fnv_mix_i64 (local.get $h) (i64.load (i32.const 32784))))
    (call $hash_tape (local.get $h))
  )

  ;; ---------------------------------------------------------------------------
  ;; Program 2: Self-modifying SUBLEQ Fibonacci + Nested Multiplication Loop
  ;;   Computes F(k) * (k + 3) for 35 steps using nested SUBLEQ addition loop,
  ;;   writing results indirectly to tape[3072..3106] and emitting each value.
  ;; ---------------------------------------------------------------------------
  (func $run_prog_fib_mul (param $h i64) (result i64)
    (local $pc i32)
    (local $outer_loop i32)
    (local $inner_loop i32)
    (local $inner_done_patch i32)
    (local $p_clr_a i32)
    (local $p_clr_b i32)
    (local $p_add_b i32)

    ;; Registers at tape[600..615]:
    ;;   600 = Z (0), 601 = ONE (1), 602 = NEG_ONE (-1), 603 = T,
    ;;   604 = F0 (0), 605 = F1 (1), 606 = NEXT, 607 = K (3),
    ;;   608 = OUTER_CNT (35), 609 = MUL_CNT, 610 = NEG_F1,
    ;;   611 = PROD, 612 = NEG_PROD
    (call $zero_tape)
    (call $tape_set (i32.const 601) (i32.const 1))
    (call $tape_set (i32.const 602) (i32.const -1))
    (call $tape_set (i32.const 604) (i32.const 0))
    (call $tape_set (i32.const 605) (i32.const 1))
    (call $tape_set (i32.const 607) (i32.const 3))
    (call $tape_set (i32.const 608) (i32.const 35))

    (local.set $pc (i32.const 0))
    (local.set $outer_loop (local.get $pc))

    ;; NEXT = F0 + F1: T = 0; T -= F0; T -= F1; NEXT = 0; NEXT -= T
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 603) (i32.const 603)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 604) (i32.const 603)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 605) (i32.const 603)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 606) (i32.const 606)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 603) (i32.const 606)))

    ;; F0 = F1
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 603) (i32.const 603)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 605) (i32.const 603)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 604) (i32.const 604)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 603) (i32.const 604)))

    ;; F1 = NEXT
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 603) (i32.const 603)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 606) (i32.const 603)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 605) (i32.const 605)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 603) (i32.const 605)))

    ;; Setup inner multiply: PROD = 0, MUL_CNT = K, NEG_F1 = -F1
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 611) (i32.const 611)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 603) (i32.const 603)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 607) (i32.const 603)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 609) (i32.const 609)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 603) (i32.const 609)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 610) (i32.const 610)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 605) (i32.const 610)))

    ;; INNER_LOOP: PROD += F1; MUL_CNT -= 1; branch if <= 0 to INNER_DONE
    (local.set $inner_loop (local.get $pc))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 610) (i32.const 611)))
    (local.set $inner_done_patch (i32.add (local.get $pc) (i32.const 2)))
    (local.set $pc (call $emit (local.get $pc) (i32.const 601) (i32.const 609) (i32.const 0)))
    (local.set $pc (call $emit (local.get $pc) (i32.const 600) (i32.const 600) (local.get $inner_loop)))

    ;; Patch INNER_DONE target to current $pc
    (call $tape_set (local.get $inner_done_patch) (local.get $pc))

    ;; NEG_PROD = -PROD
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 612) (i32.const 612)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 611) (i32.const 612)))

    ;; Self-modifying store into tape[3072 + step]
    (local.set $p_clr_a (local.get $pc))
    (local.set $p_clr_b (i32.add (local.get $pc) (i32.const 1)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 3072) (i32.const 3072)))
    (local.set $p_add_b (i32.add (local.get $pc) (i32.const 1)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 612) (i32.const 3072)))

    ;; Emit PROD via output port
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 611) (i32.const -1)))

    ;; Self-modify store pointers (+1) and increment K (+1)
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 602) (local.get $p_clr_a)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 602) (local.get $p_clr_b)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 602) (local.get $p_add_b)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 602) (i32.const 607)))

    ;; OUTER_CNT -= 1; halt if <= 0 else loop
    (local.set $pc (call $emit (local.get $pc) (i32.const 601) (i32.const 608) (i32.const -1)))
    (local.set $pc (call $emit (local.get $pc) (i32.const 600) (i32.const 600) (local.get $outer_loop)))

    ;; Execute VM
    (drop (call $run_vm (i32.const 0) (i64.const 500000)))
    ;; Verify 35th output: F(36) * 37 = 14930352 * 37 = 552423024
    (if (i32.ne (call $tape_get (i32.const 3106)) (i32.const 552423024))
      (then (return (i64.const -12)))
    )

    (local.set $h (call $fnv_mix_i64 (local.get $h) (i64.load (i32.const 32768))))
    (local.set $h (call $fnv_mix_i64 (local.get $h) (i64.load (i32.const 32776))))
    (local.set $h (call $fnv_mix_i64 (local.get $h) (i64.load (i32.const 32784))))
    (call $hash_tape (local.get $h))
  )

  ;; ---------------------------------------------------------------------------
  ;; Program 3: Self-modifying SUBLEQ Euclidean GCD over 512 positive pairs
  ;;   Pairs (x_i, y_i) at tape[4096..5119] (1024 words)
  ;;   GCD outputs written indirectly to tape[5120..5631] and emitted
  ;; ---------------------------------------------------------------------------
  (func $run_prog_gcd_table (param $h i64) (result i64)
    (local $pc i32)
    (local $outer_loop i32)
    (local $gcd_loop i32)
    (local $a_le_b_patch i32)
    (local $gcd_done_patch i32)
    (local $p_load_a i32)
    (local $p_load_b i32)
    (local $p_clr_a i32)
    (local $p_clr_b i32)
    (local $p_add_b i32)
    (local $i i32)
    (local $seed i32)
    (local $x i32)
    (local $y i32)

    ;; Registers at tape[700..712]:
    ;;   700 = Z (0), 701 = ONE (1), 702 = NEG_ONE (-1), 703 = NEG_TWO (-2),
    ;;   704 = T, 705 = NEG_T, 706 = A, 707 = B, 708 = NEG_B, 709 = CNT (512)
    (call $zero_tape)
    (call $tape_set (i32.const 701) (i32.const 1))
    (call $tape_set (i32.const 702) (i32.const -1))
    (call $tape_set (i32.const 703) (i32.const -2))
    (call $tape_set (i32.const 709) (i32.const 512))

    ;; Populate 512 positive pairs in tape[4096..5119]
    (local.set $seed (i32.const 0x2468ACE1))
    (local.set $i (i32.const 0))
    (loop $init_pairs
      (local.set $seed
        (i32.add (i32.mul (local.get $seed) (i32.const 1664525)) (i32.const 1013904223))
      )
      ;; Range [64, 4159] so subtraction GCD runs rich multi-step sequences
      (local.set $x (i32.add (i32.and (i32.shr_u (local.get $seed) (i32.const 16)) (i32.const 4095)) (i32.const 64)))
      (local.set $seed
        (i32.add (i32.mul (local.get $seed) (i32.const 1664525)) (i32.const 1013904223))
      )
      (local.set $y (i32.add (i32.and (i32.shr_u (local.get $seed) (i32.const 16)) (i32.const 4095)) (i32.const 64)))
      (call $tape_set (i32.add (i32.const 4096) (i32.shl (local.get $i) (i32.const 1))) (local.get $x))
      (call $tape_set (i32.add (i32.const 4097) (i32.shl (local.get $i) (i32.const 1))) (local.get $y))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init_pairs (i32.lt_u (local.get $i) (i32.const 512)))
    )

    (local.set $pc (i32.const 0))
    (local.set $outer_loop (local.get $pc))

    ;; Indirectly load A = tape[4096 + 2*i]
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 704) (i32.const 704)))
    (local.set $p_load_a (local.get $pc))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 4096) (i32.const 704)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 706) (i32.const 706)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 704) (i32.const 706)))

    ;; Indirectly load B = tape[4097 + 2*i]
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 704) (i32.const 704)))
    (local.set $p_load_b (local.get $pc))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 4097) (i32.const 704)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 707) (i32.const 707)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 704) (i32.const 707)))

    ;; GCD_LOOP: A -= B; if A <= 0 jump to A_LE_B else loop
    (local.set $gcd_loop (local.get $pc))
    (local.set $a_le_b_patch (i32.add (local.get $pc) (i32.const 2)))
    (local.set $pc (call $emit (local.get $pc) (i32.const 707) (i32.const 706) (i32.const 0)))
    (local.set $pc (call $emit (local.get $pc) (i32.const 700) (i32.const 700) (local.get $gcd_loop)))

    ;; A_LE_B: T = -A; if T <= 0 (meaning A == 0) jump to GCD_DONE
    (call $tape_set (local.get $a_le_b_patch) (local.get $pc))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 704) (i32.const 704)))
    (local.set $gcd_done_patch (i32.add (local.get $pc) (i32.const 2)))
    (local.set $pc (call $emit (local.get $pc) (i32.const 706) (i32.const 704) (i32.const 0)))

    ;; Restore A = A_cur + B, set B = T (= old_B - old_A)
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 708) (i32.const 708)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 707) (i32.const 708)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 708) (i32.const 706)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 705) (i32.const 705)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 704) (i32.const 705)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 707) (i32.const 707)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 705) (i32.const 707)))
    (local.set $pc (call $emit (local.get $pc) (i32.const 700) (i32.const 700) (local.get $gcd_loop)))

    ;; GCD_DONE: GCD is in B (707). Store indirectly to tape[5120 + i] and emit!
    (call $tape_set (local.get $gcd_done_patch) (local.get $pc))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 708) (i32.const 708)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 707) (i32.const 708)))
    (local.set $p_clr_a (local.get $pc))
    (local.set $p_clr_b (i32.add (local.get $pc) (i32.const 1)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 5120) (i32.const 5120)))
    (local.set $p_add_b (i32.add (local.get $pc) (i32.const 1)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 708) (i32.const 5120)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 707) (i32.const -1)))

    ;; Advance load pointers by +2 (subtract NEG_TWO) and store pointers by +1
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 703) (local.get $p_load_a)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 703) (local.get $p_load_b)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 702) (local.get $p_clr_a)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 702) (local.get $p_clr_b)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 702) (local.get $p_add_b)))

    ;; CNT -= 1; halt if <= 0 else loop
    (local.set $pc (call $emit (local.get $pc) (i32.const 701) (i32.const 709) (i32.const -1)))
    (local.set $pc (call $emit (local.get $pc) (i32.const 700) (i32.const 700) (local.get $outer_loop)))

    ;; Execute VM (generous step limit for 512 Euclidean GCDs)
    (drop (call $run_vm (i32.const 0) (i64.const 5000000)))
    ;; Verify all 512 GCD results were emitted
    (if (i64.ne (i64.load (i32.const 32784)) (i64.const 512))
      (then (return (i64.const -13)))
    )

    (local.set $h (call $fnv_mix_i64 (local.get $h) (i64.load (i32.const 32768))))
    (local.set $h (call $fnv_mix_i64 (local.get $h) (i64.load (i32.const 32776))))
    (local.set $h (call $fnv_mix_i64 (local.get $h) (i64.load (i32.const 32784))))
    (call $hash_tape (local.get $h))
  )

  ;; ---------------------------------------------------------------------------
  ;; Program 4: Self-modifying dual-pointer in-place array reversal (1024 words)
  ;;   Array at tape[6144..7167]; head advances +1, tail retreats -1 for 512 swaps
  ;; ---------------------------------------------------------------------------
  (func $run_prog_inplace_reverse (param $h i64) (result i64)
    (local $pc i32)
    (local $p_hd_rd i32)
    (local $p_hd_ca i32)
    (local $p_hd_cb i32)
    (local $p_hd_wr i32)
    (local $p_tl_rd i32)
    (local $p_tl_ca i32)
    (local $p_tl_cb i32)
    (local $p_tl_wr i32)
    (local $i i32)

    ;; Registers at tape[800..806]:
    ;;   800 = Z (0), 801 = ONE (1), 802 = NEG_ONE (-1),
    ;;   803 = NEG_L, 804 = NEG_R, 805 = CNT (512)
    (call $zero_tape)
    (call $tape_set (i32.const 801) (i32.const 1))
    (call $tape_set (i32.const 802) (i32.const -1))
    (call $tape_set (i32.const 805) (i32.const 512))

    ;; Initialize tape[6144..7167] with signed quadratic pattern
    (local.set $i (i32.const 0))
    (loop $init_rev
      (call $tape_set
        (i32.add (i32.const 6144) (local.get $i))
        (i32.sub
          (i32.mul (local.get $i) (i32.add (local.get $i) (i32.const 7)))
          (i32.const 262144)
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init_rev (i32.lt_u (local.get $i) (i32.const 1024)))
    )

    (local.set $pc (i32.const 0))
    ;; NEG_L = -tape[head]
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 803) (i32.const 803)))
    (local.set $p_hd_rd (local.get $pc))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 6144) (i32.const 803)))
    ;; NEG_R = -tape[tail]
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 804) (i32.const 804)))
    (local.set $p_tl_rd (local.get $pc))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 7167) (i32.const 804)))
    ;; tape[head] = -NEG_R (= old tape[tail])
    (local.set $p_hd_ca (local.get $pc))
    (local.set $p_hd_cb (i32.add (local.get $pc) (i32.const 1)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 6144) (i32.const 6144)))
    (local.set $p_hd_wr (i32.add (local.get $pc) (i32.const 1)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 804) (i32.const 6144)))
    ;; tape[tail] = -NEG_L (= old tape[head])
    (local.set $p_tl_ca (local.get $pc))
    (local.set $p_tl_cb (i32.add (local.get $pc) (i32.const 1)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 7167) (i32.const 7167)))
    (local.set $p_tl_wr (i32.add (local.get $pc) (i32.const 1)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 803) (i32.const 7167)))
    ;; Advance head pointers (+1 via subtracting NEG_ONE)
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 802) (local.get $p_hd_rd)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 802) (local.get $p_hd_ca)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 802) (local.get $p_hd_cb)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 802) (local.get $p_hd_wr)))
    ;; Retreat tail pointers (-1 via subtracting ONE)
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 801) (local.get $p_tl_rd)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 801) (local.get $p_tl_ca)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 801) (local.get $p_tl_cb)))
    (local.set $pc (call $emit_next (local.get $pc) (i32.const 801) (local.get $p_tl_wr)))
    ;; CNT -= 1; halt if <= 0 else loop to 0
    (local.set $pc (call $emit (local.get $pc) (i32.const 801) (i32.const 805) (i32.const -1)))
    (local.set $pc (call $emit (local.get $pc) (i32.const 800) (i32.const 800) (i32.const 0)))

    ;; Execute VM
    (drop (call $run_vm (i32.const 0) (i64.const 500000)))

    (local.set $h (call $fnv_mix_i64 (local.get $h) (i64.load (i32.const 32768))))
    (call $hash_tape (local.get $h))
  )

  ;; ---------------------------------------------------------------------------
  ;; Exported benchmark entry point (pure, idempotent, zero imports)
  ;; ---------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $h i64)
    (local.set $h (i64.const -3750763034362895579)) ;; FNV-1a 64-bit offset basis

    (local.set $h (call $run_prog_prefix_sum (local.get $h)))
    (local.set $h (call $run_prog_fib_mul (local.get $h)))
    (local.set $h (call $run_prog_gcd_table (local.get $h)))
    (local.set $h (call $run_prog_inplace_reverse (local.get $h)))

    ;; Final verification sanity check: tape[6144] must equal original tape[7167]
    ;; original[1023] = 1023 * 1030 - 262144 = 791546
    (if (i32.ne (call $tape_get (i32.const 6144)) (i32.const 791546))
      (then (return (i64.const -1)))
    )
    ;; original[0] = 0 * 7 - 262144 = -262144 must now be at tape[7167]
    (if (i32.ne (call $tape_get (i32.const 7167)) (i32.const -262144))
      (then (return (i64.const -2)))
    )

    (local.get $h)
  )
)
