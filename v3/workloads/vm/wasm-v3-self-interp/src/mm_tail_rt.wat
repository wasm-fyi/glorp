(module
  ;; Memory 0: host Nim linear memory (OpEntry streams, value stack, locals, InterpCtx)
  (import "env" "memory" (memory $host_mem 1))
  (import "env" "nim_exec_complex" (func $nim_exec_complex (param i32 i32)))

  ;; Memory 1 (multi-memory): completely isolated guest WebAssembly linear memory bank!
  (memory $guest_mem 4 16)
  (global $guest_pages (mut i32) (i32.const 1))

  ;; Typed function signature for tail-call opcode handlers
  (type $vm_op_t (func (param i32) (param i32) (result i32)))
  (table $op_tbl 24 funcref)

  ;; --- Multi-memory guest memory management exports ---
  (func (export "guest_mem_reset") (param $init_pages i32)
    (global.set $guest_pages (local.get $init_pages))
    (memory.fill $guest_mem (i32.const 0) (i32.const 0) (i32.const 131072))
  )

  (func (export "guest_mem_size") (result i32)
    (global.get $guest_pages)
  )

  (func (export "guest_mem_grow") (param $delta i32) (result i32)
    (local $old i32)
    (local $newp i32)
    (local $phys i32)
    (local.set $old (global.get $guest_pages))
    (local.set $newp (i32.add (local.get $old) (local.get $delta)))
    (if (i32.gt_u (local.get $newp) (i32.const 16))
      (then (return (i32.const -1)))
    )
    (local.set $phys (memory.size $guest_mem))
    (if (i32.gt_u (local.get $newp) (local.get $phys))
      (then
        (if (i32.eq (memory.grow $guest_mem (i32.sub (local.get $newp) (local.get $phys))) (i32.const -1))
          (then (return (i32.const -1)))
        )
      )
    )
    (if (i32.gt_s (local.get $delta) (i32.const 0))
      (then
        (memory.fill $guest_mem
          (i32.shl (local.get $old) (i32.const 16))
          (i32.const 0)
          (i32.shl (local.get $delta) (i32.const 16))
        )
      )
    )
    (global.set $guest_pages (local.get $newp))
    (local.get $old)
  )

  (func (export "guest_mem_init_from_host") (param $dst_guest i32) (param $src_host i32) (param $len i32)
    (memory.copy $guest_mem $host_mem (local.get $dst_guest) (local.get $src_host) (local.get $len))
  )

  (func (export "guest_mem_copy") (param $dst i32) (param $src i32) (param $len i32)
    (memory.copy $guest_mem $guest_mem (local.get $dst) (local.get $src) (local.get $len))
  )

  (func (export "guest_mem_fill") (param $dst i32) (param $val i32) (param $len i32)
    (memory.fill $guest_mem (local.get $dst) (local.get $val) (local.get $len))
  )

  (func (export "guest_mem_digest") (param $len i32) (result i64)
    (local $i i32)
    (local $h i64)
    (local.set $h (i64.const 0xcbf29ce484222325))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load8_u $guest_mem (local.get $i)))
            (i64.const 0x100000001b3)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  ;; --- Stack & Locals Helpers (operating on $host_mem) ---
  ;; InterpCtx offsets:
  ;;   0: pc, 4: code_len, 8: code_ptr, 12: sp, 16: stack_ptr, 20: locals_ptr,
  ;;   24: halted, 28: op_count, 32: tail_dispatches
  ;; OpEntry (16 bytes): 0: op (u32), 4: imm1 (i32), 8: imm2 (i64)

  (func $push64 (param $ctx i32) (param $v i64)
    (local $sp i32)
    (local $addr i32)
    (local.set $sp (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 12))))
    (local.set $addr
      (i32.add
        (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 16)))
        (i32.shl (local.get $sp) (i32.const 3))
      )
    )
    (i64.store $host_mem (local.get $addr) (local.get $v))
    (i32.store $host_mem (i32.add (local.get $ctx) (i32.const 12)) (i32.add (local.get $sp) (i32.const 1)))
  )

  (func $pop64 (param $ctx i32) (result i64)
    (local $sp i32)
    (local.set $sp (i32.sub (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 12))) (i32.const 1)))
    (i32.store $host_mem (i32.add (local.get $ctx) (i32.const 12)) (local.get $sp))
    (i64.load $host_mem
      (i32.add
        (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 16)))
        (i32.shl (local.get $sp) (i32.const 3))
      )
    )
  )

  (func $peek64 (param $ctx i32) (result i64)
    (local $sp i32)
    (local.set $sp (i32.sub (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 12))) (i32.const 1)))
    (i64.load $host_mem
      (i32.add
        (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 16)))
        (i32.shl (local.get $sp) (i32.const 3))
      )
    )
  )

  ;; Tail-dispatch loop using return_call_indirect
  (func $dispatch_next (param $ctx i32) (result i32)
    (local $pc i32)
    (local $entry i32)
    (local $op i32)
    (if (i32.ne (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 24))) (i32.const 0))
      (then (return (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 24)))))
    )
    (local.set $pc (i32.load $host_mem (local.get $ctx)))
    (if (i32.ge_u (local.get $pc) (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 4))))
      (then
        (i32.store $host_mem (i32.add (local.get $ctx) (i32.const 24)) (i32.const 1))
        (return (i32.const 1))
      )
    )
    (local.set $entry
      (i32.add
        (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 8)))
        (i32.shl (local.get $pc) (i32.const 4))
      )
    )
    (i32.store $host_mem (local.get $ctx) (i32.add (local.get $pc) (i32.const 1)))
    (i32.store $host_mem
      (i32.add (local.get $ctx) (i32.const 28))
      (i32.add (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 28))) (i32.const 1))
    )
    (i32.store $host_mem
      (i32.add (local.get $ctx) (i32.const 32))
      (i32.add (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 32))) (i32.const 1))
    )
    (local.set $op (i32.load $host_mem (local.get $entry)))
    (if (i32.ge_u (local.get $op) (i32.const 24))
      (then (local.set $op (i32.const 23)))
    )
    (return_call_indirect $op_tbl (type $vm_op_t) (local.get $ctx) (local.get $entry) (local.get $op))
  )

  ;; 0: OP_NOP
  (func $h_nop (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 1: OP_I32_CONST
  (func $h_i32_const (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.load $host_mem (i32.add (local.get $e) (i32.const 4)))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 2: OP_I64_CONST
  (func $h_i64_const (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (call $push64 (local.get $ctx) (i64.load $host_mem (i32.add (local.get $e) (i32.const 8))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 3: OP_LOCAL_GET
  (func $h_local_get (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $idx i32)
    (local.set $idx (i32.load $host_mem (i32.add (local.get $e) (i32.const 4))))
    (call $push64 (local.get $ctx)
      (i64.load $host_mem
        (i32.add
          (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 20)))
          (i32.shl (local.get $idx) (i32.const 3))
        )
      )
    )
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 4: OP_LOCAL_SET
  (func $h_local_set (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $idx i32)
    (local.set $idx (i32.load $host_mem (i32.add (local.get $e) (i32.const 4))))
    (i64.store $host_mem
      (i32.add
        (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 20)))
        (i32.shl (local.get $idx) (i32.const 3))
      )
      (call $pop64 (local.get $ctx))
    )
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 5: OP_LOCAL_TEE
  (func $h_local_tee (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $idx i32)
    (local.set $idx (i32.load $host_mem (i32.add (local.get $e) (i32.const 4))))
    (i64.store $host_mem
      (i32.add
        (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 20)))
        (i32.shl (local.get $idx) (i32.const 3))
      )
      (call $peek64 (local.get $ctx))
    )
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 6: OP_DROP
  (func $h_drop (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (i32.store $host_mem
      (i32.add (local.get $ctx) (i32.const 12))
      (i32.sub (i32.load $host_mem (i32.add (local.get $ctx) (i32.const 12))) (i32.const 1))
    )
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 7: OP_I32_ADD
  (func $h_i32_add (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $b i32)
    (local $a i32)
    (local.set $b (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (local.set $a (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.add (local.get $a) (local.get $b))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 8: OP_I32_SUB
  (func $h_i32_sub (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $b i32)
    (local $a i32)
    (local.set $b (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (local.set $a (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.sub (local.get $a) (local.get $b))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 9: OP_I32_MUL
  (func $h_i32_mul (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $b i32)
    (local $a i32)
    (local.set $b (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (local.set $a (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.mul (local.get $a) (local.get $b))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 10: OP_I32_AND
  (func $h_i32_and (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $b i32)
    (local $a i32)
    (local.set $b (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (local.set $a (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.and (local.get $a) (local.get $b))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 11: OP_I32_OR
  (func $h_i32_or (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $b i32)
    (local $a i32)
    (local.set $b (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (local.set $a (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.or (local.get $a) (local.get $b))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 12: OP_I32_XOR
  (func $h_i32_xor (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $b i32)
    (local $a i32)
    (local.set $b (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (local.set $a (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.xor (local.get $a) (local.get $b))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 13: OP_I32_SHL
  (func $h_i32_shl (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $b i32)
    (local $a i32)
    (local.set $b (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (local.set $a (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.shl (local.get $a) (local.get $b))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 14: OP_I32_CMP (subop in imm1: 0=eqz, 1=eq, 2=lt_s, 3=le_s, 4=ge_s, 5=ne, 6=lt_u, 7=gt_s)
  (func $h_i32_cmp (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $sub i32)
    (local $b i32)
    (local $a i32)
    (local $res i32)
    (local.set $sub (i32.load $host_mem (i32.add (local.get $e) (i32.const 4))))
    (if (i32.eq (local.get $sub) (i32.const 0))
      (then
        (local.set $a (i32.wrap_i64 (call $pop64 (local.get $ctx))))
        (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.eqz (local.get $a))))
        (return_call $dispatch_next (local.get $ctx))
      )
    )
    (local.set $b (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (local.set $a (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (local.set $res (i32.const 0))
    (if (i32.eq (local.get $sub) (i32.const 1)) (then (local.set $res (i32.eq (local.get $a) (local.get $b)))))
    (if (i32.eq (local.get $sub) (i32.const 2)) (then (local.set $res (i32.lt_s (local.get $a) (local.get $b)))))
    (if (i32.eq (local.get $sub) (i32.const 3)) (then (local.set $res (i32.le_s (local.get $a) (local.get $b)))))
    (if (i32.eq (local.get $sub) (i32.const 4)) (then (local.set $res (i32.ge_s (local.get $a) (local.get $b)))))
    (if (i32.eq (local.get $sub) (i32.const 5)) (then (local.set $res (i32.ne (local.get $a) (local.get $b)))))
    (if (i32.eq (local.get $sub) (i32.const 6)) (then (local.set $res (i32.lt_u (local.get $a) (local.get $b)))))
    (if (i32.eq (local.get $sub) (i32.const 7)) (then (local.set $res (i32.gt_s (local.get $a) (local.get $b)))))
    (call $push64 (local.get $ctx) (i64.extend_i32_u (local.get $res)))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 15: OP_I64_ALU (subop in imm1: 0=add, 1=sub, 2=mul, 3=xor, 4=ext_s, 5=ext_u, 6=wrap)
  (func $h_i64_alu (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $sub i32)
    (local $b i64)
    (local $a i64)
    (local.set $sub (i32.load $host_mem (i32.add (local.get $e) (i32.const 4))))
    (if (i32.eq (local.get $sub) (i32.const 4))
      (then
        (call $push64 (local.get $ctx) (i64.extend_i32_s (i32.wrap_i64 (call $pop64 (local.get $ctx)))))
        (return_call $dispatch_next (local.get $ctx))
      )
    )
    (if (i32.eq (local.get $sub) (i32.const 5))
      (then
        (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.wrap_i64 (call $pop64 (local.get $ctx)))))
        (return_call $dispatch_next (local.get $ctx))
      )
    )
    (if (i32.eq (local.get $sub) (i32.const 6))
      (then
        (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.wrap_i64 (call $pop64 (local.get $ctx)))))
        (return_call $dispatch_next (local.get $ctx))
      )
    )
    (local.set $b (call $pop64 (local.get $ctx)))
    (local.set $a (call $pop64 (local.get $ctx)))
    (if (i32.eq (local.get $sub) (i32.const 0)) (then (call $push64 (local.get $ctx) (i64.add (local.get $a) (local.get $b)))))
    (if (i32.eq (local.get $sub) (i32.const 1)) (then (call $push64 (local.get $ctx) (i64.sub (local.get $a) (local.get $b)))))
    (if (i32.eq (local.get $sub) (i32.const 2)) (then (call $push64 (local.get $ctx) (i64.mul (local.get $a) (local.get $b)))))
    (if (i32.eq (local.get $sub) (i32.const 3)) (then (call $push64 (local.get $ctx) (i64.xor (local.get $a) (local.get $b)))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 16: OP_LOAD32 from $guest_mem (memory bank 1!)
  (func $h_load32 (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $addr i32)
    (local.set $addr
      (i32.add
        (i32.wrap_i64 (call $pop64 (local.get $ctx)))
        (i32.load $host_mem (i32.add (local.get $e) (i32.const 4)))
      )
    )
    (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.load $guest_mem (local.get $addr))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 17: OP_LOAD8_U from $guest_mem (memory bank 1!)
  (func $h_load8_u (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $addr i32)
    (local.set $addr
      (i32.add
        (i32.wrap_i64 (call $pop64 (local.get $ctx)))
        (i32.load $host_mem (i32.add (local.get $e) (i32.const 4)))
      )
    )
    (call $push64 (local.get $ctx) (i64.extend_i32_u (i32.load8_u $guest_mem (local.get $addr))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 18: OP_STORE32 to $guest_mem (memory bank 1!)
  (func $h_store32 (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $val i32)
    (local $addr i32)
    (local.set $val (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (local.set $addr
      (i32.add
        (i32.wrap_i64 (call $pop64 (local.get $ctx)))
        (i32.load $host_mem (i32.add (local.get $e) (i32.const 4)))
      )
    )
    (i32.store $guest_mem (local.get $addr) (local.get $val))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 19: OP_STORE8 to $guest_mem (memory bank 1!)
  (func $h_store8 (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (local $val i32)
    (local $addr i32)
    (local.set $val (i32.wrap_i64 (call $pop64 (local.get $ctx))))
    (local.set $addr
      (i32.add
        (i32.wrap_i64 (call $pop64 (local.get $ctx)))
        (i32.load $host_mem (i32.add (local.get $e) (i32.const 4)))
      )
    )
    (i32.store8 $guest_mem (local.get $addr) (local.get $val))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 20: OP_JMP (pc = imm1)
  (func $h_jmp (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (i32.store $host_mem (local.get $ctx) (i32.load $host_mem (i32.add (local.get $e) (i32.const 4))))
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 21: OP_BR_IF (pop cond; if != 0, pc = imm1)
  (func $h_br_if (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (if (i32.ne (i32.wrap_i64 (call $pop64 (local.get $ctx))) (i32.const 0))
      (then
        (i32.store $host_mem (local.get $ctx) (i32.load $host_mem (i32.add (local.get $e) (i32.const 4))))
      )
    )
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 22: OP_BR_IF_NOT (pop cond; if == 0, pc = imm1)
  (func $h_br_if_not (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (if (i32.eq (i32.wrap_i64 (call $pop64 (local.get $ctx))) (i32.const 0))
      (then
        (i32.store $host_mem (local.get $ctx) (i32.load $host_mem (i32.add (local.get $e) (i32.const 4))))
      )
    )
    (return_call $dispatch_next (local.get $ctx))
  )

  ;; 23: OP_COMPLEX -> call Nim handler for call/return_call/call_indirect/return/globals/memory.grow/copy/fill
  (func $h_complex (type $vm_op_t) (param $ctx i32) (param $e i32) (result i32)
    (call $nim_exec_complex (local.get $ctx) (local.get $e))
    (return_call $dispatch_next (local.get $ctx))
  )

  (elem (table $op_tbl) (i32.const 0) funcref
    (ref.func $h_nop)        ;; 0
    (ref.func $h_i32_const)  ;; 1
    (ref.func $h_i64_const)  ;; 2
    (ref.func $h_local_get)  ;; 3
    (ref.func $h_local_set)  ;; 4
    (ref.func $h_local_tee)  ;; 5
    (ref.func $h_drop)       ;; 6
    (ref.func $h_i32_add)    ;; 7
    (ref.func $h_i32_sub)    ;; 8
    (ref.func $h_i32_mul)    ;; 9
    (ref.func $h_i32_and)    ;; 10
    (ref.func $h_i32_or)     ;; 11
    (ref.func $h_i32_xor)    ;; 12
    (ref.func $h_i32_shl)    ;; 13
    (ref.func $h_i32_cmp)    ;; 14
    (ref.func $h_i64_alu)    ;; 15
    (ref.func $h_load32)     ;; 16
    (ref.func $h_load8_u)    ;; 17
    (ref.func $h_store32)    ;; 18
    (ref.func $h_store8)     ;; 19
    (ref.func $h_jmp)        ;; 20
    (ref.func $h_br_if)      ;; 21
    (ref.func $h_br_if_not)  ;; 22
    (ref.func $h_complex)    ;; 23
  )

  (func (export "rt_run_ops") (param $ctx i32) (result i32)
    (return_call $dispatch_next (local.get $ctx))
  )
)
