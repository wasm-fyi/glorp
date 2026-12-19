(module
  (import "env" "memory" (memory $mem0 1))
  (memory $eh_mem 1)

  ;; Wasm 3.0 Exception Tags
  (tag $tag_io (param i32 i32))     ;; tag 1: (code, fd)
  (tag $tag_bounds (param i32))     ;; tag 2: (index)
  (tag $tag_div0 (param i32))       ;; tag 3: (pc)
  (tag $tag_user (param i32))       ;; tag 4: (err)

  (global $trace_len (mut i32) (i32.const 0))
  (global $acc (mut i32) (i32.const 0))

  ;; Offsets inside $eh_mem (memory 1):
  ;;   0..4095: exception/landing-pad trace log (tag, pc, payload, depth)
  (func (export "eh_mem_reset")
    (global.set $trace_len (i32.const 0))
    (global.set $acc (i32.const 0))
    (memory.fill $eh_mem (i32.const 0) (i32.const 0) (i32.const 4096))
  )

  (func $log_eh (param $ev i32) (param $a i32) (param $b i32)
    (local $slot i32)
    (local $off i32)
    (local.set $slot (global.get $trace_len))
    (if (i32.lt_u (local.get $slot) (i32.const 256))
      (then
        (local.set $off (i32.shl (local.get $slot) (i32.const 4)))
        (i32.store $eh_mem (local.get $off) (local.get $ev))
        (i32.store $eh_mem (i32.add (local.get $off) (i32.const 4)) (local.get $a))
        (i32.store $eh_mem (i32.add (local.get $off) (i32.const 8)) (local.get $b))
        (i32.store $eh_mem (i32.add (local.get $off) (i32.const 12)) (global.get $acc))
        (global.set $trace_len (i32.add (local.get $slot) (i32.const 1)))
      )
    )
  )

  ;; LoweredInsn layout (12 bytes):
  ;;   +0: u8 op, +1: u8 tag, +2: i16 flags, +4: i32 arg0, +8: i32 arg1
  ;; LandingPad layout (92 bytes):
  ;;   +0: id, +4: body_pc, +8: body_len, +12: finally_pc, +16: finally_len, +20: num_clauses
  ;;   +24 + k*12: CatchClause (u8 tag, u8 is_catch_ref, u8 is_catch_all, u8 pad, i32 h_pc, i32 h_len)

  (func $run_range (param $insns i32) (param $pads i32) (param $pc i32) (param $len i32) (param $depth i32)
    (local $i i32)
    (local $ptr i32)
    (local $op i32)
    (local $tag i32)
    (local $flags i32)
    (local $arg0 i32)
    (local $arg1 i32)

    (if (i32.gt_s (local.get $depth) (i32.const 16)) (then (return)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $len)))
        (local.set $ptr (i32.add (local.get $insns) (i32.mul (i32.add (local.get $pc) (local.get $i)) (i32.const 12))))
        (local.set $op (i32.load8_u $mem0 (local.get $ptr)))
        (local.set $tag (i32.load8_u $mem0 (i32.add (local.get $ptr) (i32.const 1))))
        (local.set $flags (i32.load16_s $mem0 (i32.add (local.get $ptr) (i32.const 2))))
        (local.set $arg0 (i32.load $mem0 (i32.add (local.get $ptr) (i32.const 4))))
        (local.set $arg1 (i32.load $mem0 (i32.add (local.get $ptr) (i32.const 8))))

        ;; WOP_ACC_ADD = 1
        (if (i32.eq (local.get $op) (i32.const 1))
          (then
            (global.set $acc (i32.add (global.get $acc) (local.get $arg0)))
          )
        )
        ;; WOP_ACC_MUL = 2
        (if (i32.eq (local.get $op) (i32.const 2))
          (then
            (global.set $acc (i32.mul (global.get $acc) (local.get $arg0)))
          )
        )
        ;; WOP_THROW = 3 -> native Wasm 3.0 throw!
        (if (i32.eq (local.get $op) (i32.const 3))
          (then
            (call $log_eh (i32.const 1) (local.get $tag) (local.get $arg0))
            (if (i32.eq (local.get $tag) (i32.const 1))
              (then (throw $tag_io (local.get $arg0) (local.get $arg1)))
            )
            (if (i32.eq (local.get $tag) (i32.const 2))
              (then (throw $tag_bounds (local.get $arg0)))
            )
            (if (i32.eq (local.get $tag) (i32.const 3))
              (then (throw $tag_div0 (local.get $arg0)))
            )
            (throw $tag_user (local.get $arg0))
          )
        )
        ;; WOP_TRY_ENTER = 4 -> native Wasm 3.0 try_table with catch / catch_ref / catch_all_ref + finally + throw_ref!
        (if (i32.eq (local.get $op) (i32.const 4))
          (then
            (call $exec_try_pad (local.get $insns) (local.get $pads) (local.get $arg0) (i32.add (local.get $depth) (i32.const 1)))
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Execute a lowered try/catch/finally landing pad using Wasm 3.0 try_table + catch_ref + catch_all_ref + throw_ref
  (func $exec_try_pad (param $insns i32) (param $pads i32) (param $pad_id i32) (param $depth i32)
    (local $pad_ptr i32)
    (local $body_pc i32)
    (local $body_len i32)
    (local $fin_pc i32)
    (local $fin_len i32)
    (local $ncl i32)
    (local $k i32)
    (local $cl_ptr i32)
    (local $cl_tag i32)
    (local $cl_ref i32)
    (local $handled i32)
    (local $ex exnref)
    (local $p0 i32)
    (local $p1 i32)
    (local $caught_tag i32)

    (local.set $pad_ptr (i32.add (local.get $pads) (i32.mul (local.get $pad_id) (i32.const 72))))
    (local.set $body_pc (i32.load $mem0 (i32.add (local.get $pad_ptr) (i32.const 4))))
    (local.set $body_len (i32.load $mem0 (i32.add (local.get $pad_ptr) (i32.const 8))))
    (local.set $fin_pc (i32.load $mem0 (i32.add (local.get $pad_ptr) (i32.const 12))))
    (local.set $fin_len (i32.load $mem0 (i32.add (local.get $pad_ptr) (i32.const 16))))
    (local.set $ncl (i32.load $mem0 (i32.add (local.get $pad_ptr) (i32.const 20))))

    (local.set $caught_tag (i32.const 0))

    ;; Outer finally wrapper using catch_all_ref + throw_ref
    (block $on_finally_ex (result exnref)
      (try_table (catch_all_ref $on_finally_ex)
        ;; Inner try_table dispatching typed exception tags
        (block $after_inner
          (block $dispatch_catch
            (block $on_user (result i32 exnref)
              (block $on_div0 (result i32 exnref)
                (block $on_bounds (result i32 exnref)
                  (block $on_io (result i32 i32 exnref)
                    (try_table
                      (catch_ref $tag_io $on_io)
                      (catch_ref $tag_bounds $on_bounds)
                      (catch_ref $tag_div0 $on_div0)
                      (catch_ref $tag_user $on_user)
                      (call $run_range (local.get $insns) (local.get $pads) (local.get $body_pc) (local.get $body_len) (local.get $depth))
                    )
                    (br $after_inner)
                  )
                  ;; $tag_io (p0, p1, exnref)
                  (local.set $ex)
                  (local.set $p1)
                  (local.set $p0)
                  (local.set $caught_tag (i32.const 1))
                  (br $dispatch_catch)
                )
                ;; $tag_bounds (p0, exnref)
                (local.set $ex)
                (local.set $p0)
                (local.set $p1 (i32.const 0))
                (local.set $caught_tag (i32.const 2))
                (br $dispatch_catch)
              )
              ;; $tag_div0 (p0, exnref)
              (local.set $ex)
              (local.set $p0)
              (local.set $p1 (i32.const 0))
              (local.set $caught_tag (i32.const 3))
              (br $dispatch_catch)
            )
            ;; $tag_user (p0, exnref)
            (local.set $ex)
            (local.set $p0)
            (local.set $p1 (i32.const 0))
            (local.set $caught_tag (i32.const 4))
          )

          ;; Dispatch caught exception against lowered landing-pad catch clauses
          (local.set $handled (i32.const 0))
          (local.set $k (i32.const 0))
          (block $cl_done
            (loop $cl_lp
              (br_if $cl_done (i32.ge_s (local.get $k) (local.get $ncl)))
              (local.set $cl_ptr (i32.add (local.get $pad_ptr) (i32.add (i32.const 24) (i32.mul (local.get $k) (i32.const 12)))))
              (local.set $cl_tag (i32.load8_u $mem0 (local.get $cl_ptr)))
              (local.set $cl_ref (i32.load8_u $mem0 (i32.add (local.get $cl_ptr) (i32.const 1))))
              (if (i32.or (i32.eq (local.get $cl_tag) (local.get $caught_tag)) (i32.eq (local.get $cl_tag) (i32.const 255)))
                (then
                  (call $log_eh (i32.const 2) (local.get $caught_tag) (local.get $p0))
                  (global.set $acc (i32.add (global.get $acc) (local.get $p0)))
                  (call $run_range
                    (local.get $insns)
                    (local.get $pads)
                    (i32.load $mem0 (i32.add (local.get $cl_ptr) (i32.const 4)))
                    (i32.load $mem0 (i32.add (local.get $cl_ptr) (i32.const 8)))
                    (local.get $depth))
                  (local.set $handled (i32.const 1))
                  ;; If clause requests rethrow via exnref, rethrow preserved exnref!
                  (if (local.get $cl_ref)
                    (then
                      (call $log_eh (i32.const 3) (local.get $caught_tag) (local.get $pad_id))
                      (throw_ref (local.get $ex))
                    )
                  )
                  (br $cl_done)
                )
              )
              (local.set $k (i32.add (local.get $k) (i32.const 1)))
              (br $cl_lp)
            )
          )
          ;; Unhandled in this try_table -> rethrow exnref to outer landing pad!
          (if (i32.eqz (local.get $handled))
            (then
              (call $log_eh (i32.const 4) (local.get $caught_tag) (local.get $pad_id))
              (throw_ref (local.get $ex))
            )
          )
        )
        ;; Normal / handled exit -> run finally block
        (if (i32.gt_s (local.get $fin_len) (i32.const 0))
          (then
            (call $log_eh (i32.const 5) (local.get $pad_id) (i32.const 0))
            (call $run_range (local.get $insns) (local.get $pads) (local.get $fin_pc) (local.get $fin_len) (local.get $depth))
          )
        )
        (return)
      )
      (unreachable)
    )
    ;; Exception escaping inner try_table -> run finally cleanup in $eh_mem, then throw_ref!
    (local.set $ex)
    (if (i32.gt_s (local.get $fin_len) (i32.const 0))
      (then
        (call $log_eh (i32.const 6) (local.get $pad_id) (i32.const 1))
        (call $run_range (local.get $insns) (local.get $pads) (local.get $fin_pc) (local.get $fin_len) (local.get $depth))
      )
    )
    (throw_ref (local.get $ex))
  )

  (func (export "eh_exec_lowered") (param $insns i32) (param $num_insns i32) (param $pads i32) (param $num_pads i32) (result i32)
    (local $top_ex exnref)
    (block $uncaught (result exnref)
      (try_table (catch_all_ref $uncaught)
        (call $run_range (local.get $insns) (local.get $pads) (i32.const 0) (local.get $num_insns) (i32.const 0))
        (return (global.get $acc))
      )
      (unreachable)
    )
    (local.set $top_ex)
    (call $log_eh (i32.const 9) (i32.const 0) (i32.const 0))
    (global.get $acc)
  )

  (func (export "eh_trace_digest") (result i32)
    (local $n i32)
    (local $i i32)
    (local $h i32)
    (local.set $n (global.get $trace_len))
    (local.set $h (i32.const 0x811c9dc5))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.shl (local.get $n) (i32.const 2))))
        (local.set $h
          (i32.mul
            (i32.xor (local.get $h) (i32.load $eh_mem (i32.shl (local.get $i) (i32.const 2))))
            (i32.const 16777619)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.xor (local.get $h) (local.get $n))
  )
)
