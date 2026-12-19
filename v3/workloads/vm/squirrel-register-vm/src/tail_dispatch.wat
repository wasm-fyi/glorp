(module
  (import "main" "memory" (memory $mem 1))
  (import "main" "sq_exec_slow" (func $sq_exec_slow (param i32 i32)))

  ;; Typed function reference for Squirrel 32-bit register opcode handlers
  (type $op_fn (func (param i32 i32) (result i32)))

  ;; Indirect opcode dispatch table (48 slots) + typed funcref entry table
  (table $op_indirect 48 funcref)
  (table $entry_refs 2 (ref null $op_fn))

  ;; SqDispatchCtx offsets:
  ;;   0: pc, 4: base, 8: code_ptr, 12: code_len, 16: regs_ptr,
  ;;   20: halted, 24: dispatch_count, 28: tailcall_count
  ;; SqReg (16 bytes): 0: tag (i32), 4: pad (i32), 8: payload (i64)

  (func $reg_addr (param $ctx i32) (param $reg i32) (result i32)
    (i32.add
      (i32.load (i32.add (local.get $ctx) (i32.const 16)))
      (i32.shl
        (i32.add (i32.load (i32.add (local.get $ctx) (i32.const 4))) (local.get $reg))
        (i32.const 4)
      )
    )
  )

  ;; Tail-dispatch to the next instruction using return_call_indirect
  (func $dispatch_next (param $ctx i32) (result i32)
    (local $pc i32)
    (local $code_len i32)
    (local $insn i32)
    (local $op i32)
    (local $r0 i32)
    (if (i32.ne (i32.load (i32.add (local.get $ctx) (i32.const 20))) (i32.const 0))
      (then
        (local.set $r0 (call $reg_addr (local.get $ctx) (i32.const 0)))
        (return (i32.wrap_i64 (i64.load (i32.add (local.get $r0) (i32.const 8)))))
      )
    )
    (local.set $pc (i32.load (local.get $ctx)))
    (local.set $code_len (i32.load (i32.add (local.get $ctx) (i32.const 12))))
    (if (i32.ge_u (local.get $pc) (local.get $code_len))
      (then
        (i32.store (i32.add (local.get $ctx) (i32.const 20)) (i32.const 1))
        (local.set $r0 (call $reg_addr (local.get $ctx) (i32.const 0)))
        (return (i32.wrap_i64 (i64.load (i32.add (local.get $r0) (i32.const 8)))))
      )
    )
    (local.set $insn
      (i32.load (i32.add (i32.load (i32.add (local.get $ctx) (i32.const 8))) (i32.shl (local.get $pc) (i32.const 2))))
    )
    (i32.store (local.get $ctx) (i32.add (local.get $pc) (i32.const 1)))
    (i32.store
      (i32.add (local.get $ctx) (i32.const 24))
      (i32.add (i32.load (i32.add (local.get $ctx) (i32.const 24))) (i32.const 1))
    )
    (local.set $op (i32.and (local.get $insn) (i32.const 0xff)))
    (if (i32.ge_u (local.get $op) (i32.const 43))
      (then (local.set $op (i32.const 42)))
    )
    (return_call_indirect $op_indirect (type $op_fn)
      (local.get $ctx) (local.get $insn) (local.get $op)
    )
  )

  ;; Entry handler invoked via typed function reference (return_call_ref)
  (func $op_entry (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_LOADINT (0): R[a0] = Int(s16)
  (func $op_loadint (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $dst i32)
    (local $imm i32)
    (local.set $dst (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 8)) (i32.const 0xff))))
    (local.set $imm (i32.shr_s (local.get $insn) (i32.const 16)))
    (i32.store (local.get $dst) (i32.const 1))
    (i64.store (i32.add (local.get $dst) (i32.const 8)) (i64.extend_i32_s (local.get $imm)))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_LOADBOOL (1): R[a0] = Bool(a1 != 0)
  (func $op_loadbool (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $dst i32)
    (local $b i32)
    (local.set $dst (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 8)) (i32.const 0xff))))
    (local.set $b (i32.ne (i32.and (i32.shr_u (local.get $insn) (i32.const 16)) (i32.const 0xff)) (i32.const 0)))
    (i32.store (local.get $dst) (i32.const 3))
    (i64.store (i32.add (local.get $dst) (i32.const 8)) (i64.extend_i32_u (local.get $b)))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_MOVE (4): R[a0] = R[a1]
  (func $op_move (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $dst i32)
    (local $src i32)
    (local.set $dst (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 8)) (i32.const 0xff))))
    (local.set $src (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 16)) (i32.const 0xff))))
    (i64.store (local.get $dst) (i64.load (local.get $src)))
    (i64.store (i32.add (local.get $dst) (i32.const 8)) (i64.load (i32.add (local.get $src) (i32.const 8))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_ADD (6): int fast path, else slow path (float / metamethod)
  (func $op_add (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $dst i32)
    (local $lhs i32)
    (local $rhs i32)
    (local.set $lhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 16)) (i32.const 0xff))))
    (local.set $rhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 24)) (i32.const 0xff))))
    (if (i32.and
          (i32.eq (i32.load (local.get $lhs)) (i32.const 1))
          (i32.eq (i32.load (local.get $rhs)) (i32.const 1)))
      (then
        (local.set $dst (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 8)) (i32.const 0xff))))
        (i32.store (local.get $dst) (i32.const 1))
        (i64.store
          (i32.add (local.get $dst) (i32.const 8))
          (i64.extend_i32_s
            (i32.add
              (i32.wrap_i64 (i64.load (i32.add (local.get $lhs) (i32.const 8))))
              (i32.wrap_i64 (i64.load (i32.add (local.get $rhs) (i32.const 8))))
            )
          )
        )
        (return_call $dispatch_next (local.get $ctx))
      )
    )
    (call $sq_exec_slow (local.get $ctx) (local.get $insn))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_SUB (7)
  (func $op_sub (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $dst i32)
    (local $lhs i32)
    (local $rhs i32)
    (local.set $lhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 16)) (i32.const 0xff))))
    (local.set $rhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 24)) (i32.const 0xff))))
    (if (i32.and
          (i32.eq (i32.load (local.get $lhs)) (i32.const 1))
          (i32.eq (i32.load (local.get $rhs)) (i32.const 1)))
      (then
        (local.set $dst (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 8)) (i32.const 0xff))))
        (i32.store (local.get $dst) (i32.const 1))
        (i64.store
          (i32.add (local.get $dst) (i32.const 8))
          (i64.extend_i32_s
            (i32.sub
              (i32.wrap_i64 (i64.load (i32.add (local.get $lhs) (i32.const 8))))
              (i32.wrap_i64 (i64.load (i32.add (local.get $rhs) (i32.const 8))))
            )
          )
        )
        (return_call $dispatch_next (local.get $ctx))
      )
    )
    (call $sq_exec_slow (local.get $ctx) (local.get $insn))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_MUL (8)
  (func $op_mul (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $dst i32)
    (local $lhs i32)
    (local $rhs i32)
    (local.set $lhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 16)) (i32.const 0xff))))
    (local.set $rhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 24)) (i32.const 0xff))))
    (if (i32.and
          (i32.eq (i32.load (local.get $lhs)) (i32.const 1))
          (i32.eq (i32.load (local.get $rhs)) (i32.const 1)))
      (then
        (local.set $dst (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 8)) (i32.const 0xff))))
        (i32.store (local.get $dst) (i32.const 1))
        (i64.store
          (i32.add (local.get $dst) (i32.const 8))
          (i64.extend_i32_s
            (i32.mul
              (i32.wrap_i64 (i64.load (i32.add (local.get $lhs) (i32.const 8))))
              (i32.wrap_i64 (i64.load (i32.add (local.get $rhs) (i32.const 8))))
            )
          )
        )
        (return_call $dispatch_next (local.get $ctx))
      )
    )
    (call $sq_exec_slow (local.get $ctx) (local.get $insn))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_BXOR (11)
  (func $op_bxor (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $dst i32)
    (local $lhs i32)
    (local $rhs i32)
    (local.set $lhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 16)) (i32.const 0xff))))
    (local.set $rhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 24)) (i32.const 0xff))))
    (local.set $dst (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 8)) (i32.const 0xff))))
    (i32.store (local.get $dst) (i32.const 1))
    (i64.store
      (i32.add (local.get $dst) (i32.const 8))
      (i64.extend_i32_s
        (i32.xor
          (i32.wrap_i64 (i64.load (i32.add (local.get $lhs) (i32.const 8))))
          (i32.wrap_i64 (i64.load (i32.add (local.get $rhs) (i32.const 8))))
        )
      )
    )
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_BAND (12)
  (func $op_band (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $dst i32)
    (local $lhs i32)
    (local $rhs i32)
    (local.set $lhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 16)) (i32.const 0xff))))
    (local.set $rhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 24)) (i32.const 0xff))))
    (local.set $dst (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 8)) (i32.const 0xff))))
    (i32.store (local.get $dst) (i32.const 1))
    (i64.store
      (i32.add (local.get $dst) (i32.const 8))
      (i64.extend_i32_s
        (i32.and
          (i32.wrap_i64 (i64.load (i32.add (local.get $lhs) (i32.const 8))))
          (i32.wrap_i64 (i64.load (i32.add (local.get $rhs) (i32.const 8))))
        )
      )
    )
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_EQ (13): fast int compare
  (func $op_eq (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $dst i32)
    (local $lhs i32)
    (local $rhs i32)
    (local.set $lhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 16)) (i32.const 0xff))))
    (local.set $rhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 24)) (i32.const 0xff))))
    (if (i32.and
          (i32.eq (i32.load (local.get $lhs)) (i32.const 1))
          (i32.eq (i32.load (local.get $rhs)) (i32.const 1)))
      (then
        (local.set $dst (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 8)) (i32.const 0xff))))
        (i32.store (local.get $dst) (i32.const 3))
        (i64.store
          (i32.add (local.get $dst) (i32.const 8))
          (i64.extend_i32_u
            (i64.eq
              (i64.load (i32.add (local.get $lhs) (i32.const 8)))
              (i64.load (i32.add (local.get $rhs) (i32.const 8)))
            )
          )
        )
        (return_call $dispatch_next (local.get $ctx))
      )
    )
    (call $sq_exec_slow (local.get $ctx) (local.get $insn))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_LT (14): fast int compare
  (func $op_lt (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $dst i32)
    (local $lhs i32)
    (local $rhs i32)
    (local.set $lhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 16)) (i32.const 0xff))))
    (local.set $rhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 24)) (i32.const 0xff))))
    (if (i32.and
          (i32.eq (i32.load (local.get $lhs)) (i32.const 1))
          (i32.eq (i32.load (local.get $rhs)) (i32.const 1)))
      (then
        (local.set $dst (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 8)) (i32.const 0xff))))
        (i32.store (local.get $dst) (i32.const 3))
        (i64.store
          (i32.add (local.get $dst) (i32.const 8))
          (i64.extend_i32_u
            (i64.lt_s
              (i64.load (i32.add (local.get $lhs) (i32.const 8)))
              (i64.load (i32.add (local.get $rhs) (i32.const 8)))
            )
          )
        )
        (return_call $dispatch_next (local.get $ctx))
      )
    )
    (call $sq_exec_slow (local.get $ctx) (local.get $insn))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_LE (15): fast int compare
  (func $op_le (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $dst i32)
    (local $lhs i32)
    (local $rhs i32)
    (local.set $lhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 16)) (i32.const 0xff))))
    (local.set $rhs (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 24)) (i32.const 0xff))))
    (if (i32.and
          (i32.eq (i32.load (local.get $lhs)) (i32.const 1))
          (i32.eq (i32.load (local.get $rhs)) (i32.const 1)))
      (then
        (local.set $dst (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 8)) (i32.const 0xff))))
        (i32.store (local.get $dst) (i32.const 3))
        (i64.store
          (i32.add (local.get $dst) (i32.const 8))
          (i64.extend_i32_u
            (i64.le_s
              (i64.load (i32.add (local.get $lhs) (i32.const 8)))
              (i64.load (i32.add (local.get $rhs) (i32.const 8)))
            )
          )
        )
        (return_call $dispatch_next (local.get $ctx))
      )
    )
    (call $sq_exec_slow (local.get $ctx) (local.get $insn))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_JMP (16): pc += s16
  (func $op_jmp (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $off i32)
    (local.set $off (i32.shr_s (local.get $insn) (i32.const 16)))
    (i32.store (local.get $ctx) (i32.add (i32.load (local.get $ctx)) (local.get $off)))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_JZ (17): jump if R[a0] is falsy (Null, Bool(0), Int(0))
  (func $op_jz (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $cond i32)
    (local $tag i32)
    (local $falsy i32)
    (local.set $cond (call $reg_addr (local.get $ctx) (i32.and (i32.shr_u (local.get $insn) (i32.const 8)) (i32.const 0xff))))
    (local.set $tag (i32.load (local.get $cond)))
    (local.set $falsy (i32.const 0))
    (if (i32.eq (local.get $tag) (i32.const 0))
      (then (local.set $falsy (i32.const 1)))
      (else
        (if (i32.or (i32.eq (local.get $tag) (i32.const 1)) (i32.eq (local.get $tag) (i32.const 3)))
          (then
            (if (i64.eq (i64.load (i32.add (local.get $cond) (i32.const 8))) (i64.const 0))
              (then (local.set $falsy (i32.const 1)))
            )
          )
        )
      )
    )
    (if (local.get $falsy)
      (then
        (i32.store
          (local.get $ctx)
          (i32.add (i32.load (local.get $ctx)) (i32.shr_s (local.get $insn) (i32.const 16)))
        )
      )
    )
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; Slow-path opcode handler for heap/table/class/closure/generator/GC/return ops
  (func $op_slow (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (call $sq_exec_slow (local.get $ctx) (local.get $insn))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; OP_HALT (42)
  (func $op_halt (type $op_fn) (param $ctx i32) (param $insn i32) (result i32)
    (local $r0 i32)
    (i32.store (i32.add (local.get $ctx) (i32.const 20)) (i32.const 1))
    (local.set $r0 (call $reg_addr (local.get $ctx) (i32.const 0)))
    (i32.wrap_i64 (i64.load (i32.add (local.get $r0) (i32.const 8))))
  )

  (elem (table $entry_refs) (i32.const 0) (ref $op_fn)
    (ref.func $op_entry)
    (ref.func $op_halt)
  )

  (elem (table $op_indirect) (i32.const 0) funcref
    (ref.func $op_loadint)   ;; 0
    (ref.func $op_loadbool)  ;; 1
    (ref.func $op_slow)      ;; 2
    (ref.func $op_slow)      ;; 3
    (ref.func $op_move)      ;; 4
    (ref.func $op_slow)      ;; 5
    (ref.func $op_add)       ;; 6
    (ref.func $op_sub)       ;; 7
    (ref.func $op_mul)       ;; 8
    (ref.func $op_slow)      ;; 9
    (ref.func $op_slow)      ;; 10
    (ref.func $op_bxor)      ;; 11
    (ref.func $op_band)      ;; 12
    (ref.func $op_eq)        ;; 13
    (ref.func $op_lt)        ;; 14
    (ref.func $op_le)        ;; 15
    (ref.func $op_jmp)       ;; 16
    (ref.func $op_jz)        ;; 17
    (ref.func $op_slow)      ;; 18
    (ref.func $op_slow)      ;; 19
    (ref.func $op_slow)      ;; 20
    (ref.func $op_slow)      ;; 21
    (ref.func $op_slow)      ;; 22
    (ref.func $op_slow)      ;; 23
    (ref.func $op_slow)      ;; 24
    (ref.func $op_slow)      ;; 25
    (ref.func $op_slow)      ;; 26
    (ref.func $op_slow)      ;; 27
    (ref.func $op_slow)      ;; 28
    (ref.func $op_slow)      ;; 29
    (ref.func $op_slow)      ;; 30
    (ref.func $op_slow)      ;; 31
    (ref.func $op_slow)      ;; 32
    (ref.func $op_slow)      ;; 33
    (ref.func $op_slow)      ;; 34
    (ref.func $op_slow)      ;; 35
    (ref.func $op_slow)      ;; 36
    (ref.func $op_slow)      ;; 37
    (ref.func $op_slow)      ;; 38
    (ref.func $op_slow)      ;; 39
    (ref.func $op_slow)      ;; 40
    (ref.func $op_slow)      ;; 41
    (ref.func $op_halt)      ;; 42
  )

  (func (export "sq_vm_run") (param $ctx i32) (result i32)
    (return_call_ref $op_fn
      (local.get $ctx)
      (i32.const 0)
      (ref.as_non_null (table.get $entry_refs (i32.const 0)))
    )
  )
)
