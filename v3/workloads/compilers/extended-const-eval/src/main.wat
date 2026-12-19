(module
  ;; ==========================================================================
  ;; extended-const-eval: Wasm 3.0 `extended-const` global & active-data-offset
  ;; constant-expression DAG folder, bytecode emitter, and tail-call verifier.
  ;;
  ;; Uses Wasm 3.0 features:
  ;;   - extended-const (global initializers & active data segment offsets)
  ;;   - tail-call (`return_call` in DAG folding, emission, and bytecode eval)
  ;; ==========================================================================

  (memory 6) ;; 384 KiB linear memory

  ;; Module-level globals initialized via Wasm 3.0 `extended-const`
  (global $RODATA_BASE i32 (i32.const 0x0100))
  (global $SYM_I32_OFF i32 (i32.add (global.get $RODATA_BASE) (i32.const 0)))
  (global $SYM_I64_OFF i32 (i32.add (global.get $RODATA_BASE) (i32.mul (i32.const 16) (i32.const 4))))
  (global $DAG_OFF i32 (i32.add (global.get $RODATA_BASE) (i32.mul (i32.const 16) (i32.const 16))))
  ;; 1024 DAG nodes * 24 bytes = 24576 bytes (0x6000)
  (global $FOLD_OFF i32 (i32.add (global.get $DAG_OFF) (i32.mul (i32.const 1024) (i32.const 24))))
  ;; 1024 folded affine records * 24 bytes = 24576 bytes (0x6000)
  (global $RAW_VAL_OFF i32 (i32.add (global.get $FOLD_OFF) (i32.mul (i32.const 1024) (i32.const 24))))
  ;; 1024 raw i64 evaluation results * 8 bytes = 8192 bytes (0x2000)
  (global $STACK_OFF i32 (i32.add (global.get $RAW_VAL_OFF) (i32.mul (i32.const 1024) (i32.const 8))))
  ;; Evaluation stack: 512 * 8 = 4096 bytes
  (global $BC_OFF i32 (i32.add (global.get $STACK_OFF) (i32.mul (i32.const 512) (i32.const 8))))

  ;; FNV-1a 64-bit constants constructed via `extended-const` i64.add/i64.mul
  (global $FNV_OFFSET i64
    (i64.add (i64.mul (i64.const 14695981039346656) (i64.const 1000)) (i64.const 37)))
  (global $FNV_PRIME i64
    (i64.add (i64.mul (i64.const 1099511628) (i64.const 1000)) (i64.const 211)))

  ;; Active data segments placed using `extended-const` offsets:
  ;; Concrete base addresses for 16 i32 relocation globals (e.g. __memory_base, __table_base, .rodata, .data...)
  (data (i32.add (global.get $RODATA_BASE) (i32.const 0))
    "\00\10\00\00" "\00\40\00\00" "\00\80\00\00" "\40\c0\00\00"
    "\00\00\01\00" "\80\24\01\00" "\00\60\01\00" "\20\a8\01\00"
    "\00\00\02\00" "\10\30\02\00" "\00\70\02\00" "\c0\b0\02\00"
    "\00\00\04\00" "\00\44\04\00" "\80\88\04\00" "\00\f0\04\00"
  )

  ;; Concrete 64-bit relocation base addresses for 16 i64 relocation globals
  (data (i32.add (global.get $RODATA_BASE) (i32.mul (i32.const 16) (i32.const 4)))
    "\00\00\10\00\01\00\00\00" "\00\40\20\00\01\00\00\00"
    "\00\80\30\00\01\00\00\00" "\00\c0\40\00\01\00\00\00"
    "\00\00\50\00\02\00\00\00" "\00\20\60\00\02\00\00\00"
    "\00\60\70\00\02\00\00\00" "\00\a0\80\00\02\00\00\00"
    "\00\00\90\00\04\00\00\00" "\00\10\a0\00\04\00\00\00"
    "\00\50\b0\00\04\00\00\00" "\00\90\c0\00\04\00\00\00"
    "\00\00\d0\00\08\00\00\00" "\00\40\e0\00\08\00\00\00"
    "\00\80\f0\00\08\00\00\00" "\00\f0\ff\00\08\00\00\00"
  )

  ;; Mutable PRNG & counters (reset on every benchmark call)
  (global $rng (mut i64) (i64.const 0))
  (global $folded_const_cnt (mut i32) (i32.const 0))
  (global $folded_affine_cnt (mut i32) (i32.const 0))
  (global $residual_cnt (mut i32) (i32.const 0))

  ;; --------------------------------------------------------------------------
  ;; Deterministic SplitMix64 PRNG
  ;; --------------------------------------------------------------------------
  (func $next_u64 (result i64)
    (local $z i64)
    (local.set $z (i64.add (global.get $rng) (i64.const 0x9e3779b97f4a7c15)))
    (global.set $rng (local.get $z))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $next_u32 (result i32)
    (i32.wrap_i64 (call $next_u64))
  )

  ;; --------------------------------------------------------------------------
  ;; Node access helpers
  ;; DAG node (24 bytes): [+0: op, +4: lhs, +8: rhs, +12: flags, +16: imm(i64)]
  ;; Fold rec (24 bytes): [+0: kind, +4: sym, +8: scale(i64), +16: offset(i64)]
  ;;   kind: 0 = CONST, 1 = AFFINE (scale * global[sym] + offset), 2 = RESIDUAL
  ;; --------------------------------------------------------------------------
  (func $dag_ptr (param $idx i32) (result i32)
    (i32.add (global.get $DAG_OFF) (i32.mul (local.get $idx) (i32.const 24)))
  )

  (func $fold_ptr (param $idx i32) (result i32)
    (i32.add (global.get $FOLD_OFF) (i32.mul (local.get $idx) (i32.const 24)))
  )

  (func $sym_i32_val (param $sym i32) (result i32)
    (i32.load (i32.add (global.get $SYM_I32_OFF) (i32.shl (i32.and (local.get $sym) (i32.const 15)) (i32.const 2))))
  )

  (func $sym_i64_val (param $sym i32) (result i64)
    (i64.load (i32.add (global.get $SYM_I64_OFF) (i32.shl (i32.and (local.get $sym) (i32.const 15)) (i32.const 3))))
  )

  ;; --------------------------------------------------------------------------
  ;; Binary LEB128 encoders / decoders for canonical Wasm `extended-const`
  ;; --------------------------------------------------------------------------
  (func $write_uleb32 (param $pos i32) (param $v i32) (result i32)
    (local $b i32)
    (loop $l
      (local.set $b (i32.and (local.get $v) (i32.const 0x7f)))
      (local.set $v (i32.shr_u (local.get $v) (i32.const 7)))
      (if (i32.ne (local.get $v) (i32.const 0))
        (then
          (i32.store8 (local.get $pos) (i32.or (local.get $b) (i32.const 0x80)))
          (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
          (br $l)
        )
        (else
          (i32.store8 (local.get $pos) (local.get $b))
          (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        )
      )
    )
    (local.get $pos)
  )

  (func $write_sleb32 (param $pos i32) (param $v i32) (result i32)
    (local $b i32)
    (local $done i32)
    (loop $l
      (local.set $b (i32.and (local.get $v) (i32.const 0x7f)))
      (local.set $v (i32.shr_s (local.get $v) (i32.const 7)))
      (local.set $done
        (i32.or
          (i32.and (i32.eq (local.get $v) (i32.const 0)) (i32.eq (i32.and (local.get $b) (i32.const 0x40)) (i32.const 0)))
          (i32.and (i32.eq (local.get $v) (i32.const -1)) (i32.ne (i32.and (local.get $b) (i32.const 0x40)) (i32.const 0)))
        ))
      (if (local.get $done)
        (then
          (i32.store8 (local.get $pos) (local.get $b))
          (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        )
        (else
          (i32.store8 (local.get $pos) (i32.or (local.get $b) (i32.const 0x80)))
          (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
          (br $l)
        )
      )
    )
    (local.get $pos)
  )

  (func $write_sleb64 (param $pos i32) (param $v i64) (result i32)
    (local $b i32)
    (local $done i32)
    (loop $l
      (local.set $b (i32.and (i32.wrap_i64 (local.get $v)) (i32.const 0x7f)))
      (local.set $v (i64.shr_s (local.get $v) (i64.const 7)))
      (local.set $done
        (i32.or
          (i32.and (i64.eq (local.get $v) (i64.const 0)) (i32.eq (i32.and (local.get $b) (i32.const 0x40)) (i32.const 0)))
          (i32.and (i64.eq (local.get $v) (i64.const -1)) (i32.ne (i32.and (local.get $b) (i32.const 0x40)) (i32.const 0)))
        ))
      (if (local.get $done)
        (then
          (i32.store8 (local.get $pos) (local.get $b))
          (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        )
        (else
          (i32.store8 (local.get $pos) (i32.or (local.get $b) (i32.const 0x80)))
          (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
          (br $l)
        )
      )
    )
    (local.get $pos)
  )

  (func $read_uleb32 (param $pos i32) (result i32 i32)
    (local $res i32)
    (local $shift i32)
    (local $b i32)
    (loop $l
      (local.set $b (i32.load8_u (local.get $pos)))
      (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
      (local.set $res (i32.or (local.get $res) (i32.shl (i32.and (local.get $b) (i32.const 0x7f)) (local.get $shift))))
      (local.set $shift (i32.add (local.get $shift) (i32.const 7)))
      (br_if $l (i32.and (local.get $b) (i32.const 0x80)))
    )
    (local.get $res)
    (local.get $pos)
  )

  (func $read_sleb32 (param $pos i32) (result i32 i32)
    (local $res i32)
    (local $shift i32)
    (local $b i32)
    (loop $l
      (local.set $b (i32.load8_u (local.get $pos)))
      (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
      (local.set $res (i32.or (local.get $res) (i32.shl (i32.and (local.get $b) (i32.const 0x7f)) (local.get $shift))))
      (local.set $shift (i32.add (local.get $shift) (i32.const 7)))
      (br_if $l (i32.and (local.get $b) (i32.const 0x80)))
    )
    (if (i32.and (i32.lt_u (local.get $shift) (i32.const 32)) (i32.ne (i32.and (local.get $b) (i32.const 0x40)) (i32.const 0)))
      (then
        (local.set $res (i32.or (local.get $res) (i32.shl (i32.const -1) (local.get $shift))))
      )
    )
    (local.get $res)
    (local.get $pos)
  )

  (func $read_sleb64 (param $pos i32) (result i64 i32)
    (local $res i64)
    (local $shift i64)
    (local $b i32)
    (loop $l
      (local.set $b (i32.load8_u (local.get $pos)))
      (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
      (local.set $res
        (i64.or (local.get $res)
          (i64.shl (i64.extend_i32_u (i32.and (local.get $b) (i32.const 0x7f))) (local.get $shift))))
      (local.set $shift (i64.add (local.get $shift) (i64.const 7)))
      (br_if $l (i32.and (local.get $b) (i32.const 0x80)))
    )
    (if (i32.and (i64.lt_u (local.get $shift) (i64.const 64)) (i32.ne (i32.and (local.get $b) (i32.const 0x40)) (i32.const 0)))
      (then
        (local.set $res (i64.or (local.get $res) (i64.shl (i64.const -1) (local.get $shift))))
      )
    )
    (local.get $res)
    (local.get $pos)
  )

  ;; --------------------------------------------------------------------------
  ;; Stage 1: Build a 512-node Constant-Expression DAG representing linker
  ;; relocation chains for i32 active data segments & i32/i64 global inits.
  ;;   Nodes 0..15:    GLOBAL_GET_I32 (relocation bases 0..15)
  ;;   Nodes 16..31:   GLOBAL_GET_I64 (64-bit relocation bases 0..15)
  ;;   Nodes 32..95:   I32_CONST literals (strides, paddings, offsets)
  ;;   Nodes 96..159:  I64_CONST literals
  ;;   Nodes 160..351: i32 relocation expression chains (add/sub/mul)
  ;;   Nodes 352..511: i64 relocation expression chains (add/sub/mul)
  ;; --------------------------------------------------------------------------
  (func $build_reloc_dag
    (local $i i32)
    (local $p i32)
    (local $r i32)
    (local $lhs i32)
    (local $rhs i32)
    (local $op i32)
    (local $flags i32)
    (local $imm i64)

    ;; 0..15: GLOBAL_GET_I32
    (local.set $i (i32.const 0))
    (loop $g32
      (local.set $p (call $dag_ptr (local.get $i)))
      (i32.store (local.get $p) (i32.const 2)) ;; GLOBAL_GET_I32
      (i32.store (i32.add (local.get $p) (i32.const 4)) (local.get $i))
      (i32.store (i32.add (local.get $p) (i32.const 8)) (i32.const 0))
      (i32.store (i32.add (local.get $p) (i32.const 12)) (i32.const 0))
      (i64.store (i32.add (local.get $p) (i32.const 16)) (i64.const 0))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $g32 (i32.lt_u (local.get $i) (i32.const 16)))
    )

    ;; 16..31: GLOBAL_GET_I64
    (local.set $i (i32.const 16))
    (loop $g64
      (local.set $p (call $dag_ptr (local.get $i)))
      (i32.store (local.get $p) (i32.const 3)) ;; GLOBAL_GET_I64
      (i32.store (i32.add (local.get $p) (i32.const 4)) (i32.sub (local.get $i) (i32.const 16)))
      (i32.store (i32.add (local.get $p) (i32.const 8)) (i32.const 0))
      (i32.store (i32.add (local.get $p) (i32.const 12)) (i32.const 4)) ;; is_i64
      (i64.store (i32.add (local.get $p) (i32.const 16)) (i64.const 0))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $g64 (i32.lt_u (local.get $i) (i32.const 32)))
    )

    ;; 32..95: I32_CONST
    (local.set $i (i32.const 32))
    (loop $c32
      (local.set $p (call $dag_ptr (local.get $i)))
      (local.set $r (call $next_u32))
      ;; Mix small aligned strides & signed offsets
      (local.set $imm (i64.extend_i32_s (i32.sub (i32.and (local.get $r) (i32.const 0x1fff)) (i32.const 1024))))
      (i32.store (local.get $p) (i32.const 0)) ;; I32_CONST
      (i32.store (i32.add (local.get $p) (i32.const 4)) (i32.const 0))
      (i32.store (i32.add (local.get $p) (i32.const 8)) (i32.const 0))
      (i32.store (i32.add (local.get $p) (i32.const 12)) (i32.const 0))
      (i64.store (i32.add (local.get $p) (i32.const 16)) (local.get $imm))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $c32 (i32.lt_u (local.get $i) (i32.const 96)))
    )

    ;; 96..159: I64_CONST
    (local.set $i (i32.const 96))
    (loop $c64
      (local.set $p (call $dag_ptr (local.get $i)))
      (local.set $imm (i64.sub (i64.and (call $next_u64) (i64.const 0x3ffff)) (i64.const 65536)))
      (i32.store (local.get $p) (i32.const 1)) ;; I64_CONST
      (i32.store (i32.add (local.get $p) (i32.const 4)) (i32.const 0))
      (i32.store (i32.add (local.get $p) (i32.const 8)) (i32.const 0))
      (i32.store (i32.add (local.get $p) (i32.const 12)) (i32.const 4)) ;; is_i64
      (i64.store (i32.add (local.get $p) (i32.const 16)) (local.get $imm))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $c64 (i32.lt_u (local.get $i) (i32.const 160)))
    )

    ;; 160..351: i32 relocation chains (data-segment & global offsets)
    ;; Structure chains so ~75% compress to pure CONST or single AFFINE (scale*sym+off)
    ;; and ~25% are multi-symbol residual trees (e.g. symA + symB + c).
    (local.set $i (i32.const 160))
    (loop $e32
      (local.set $r (call $next_u32))
      (local.set $op (i32.add (i32.const 4) (i32.rem_u (local.get $r) (i32.const 3)))) ;; 4=ADD,5=SUB,6=MUL
      (if (i32.lt_u (local.get $i) (i32.const 208))
        (then
          ;; Base layer: combine a global (0..15) or const (32..95) with a const (32..95)
          (if (i32.and (local.get $r) (i32.const 8))
            (then (local.set $lhs (i32.and (i32.shr_u (local.get $r) (i32.const 4)) (i32.const 15))))
            (else (local.set $lhs (i32.add (i32.const 32) (i32.and (i32.shr_u (local.get $r) (i32.const 4)) (i32.const 63)))))
          )
          (local.set $rhs (i32.add (i32.const 32) (i32.and (i32.shr_u (local.get $r) (i32.const 12)) (i32.const 63))))
        )
        (else
          ;; Chained relocation layer: extend earlier expression nodes
          (local.set $lhs (i32.add (i32.const 160) (i32.rem_u (i32.shr_u (local.get $r) (i32.const 4)) (i32.sub (local.get $i) (i32.const 160)))))
          (if (i32.eq (i32.and (i32.shr_u (local.get $r) (i32.const 16)) (i32.const 3)) (i32.const 0))
            (then
              ;; Combine two expression nodes (sometimes same global -> cancels/merges, sometimes residual!)
              (local.set $rhs (i32.add (i32.const 160) (i32.rem_u (i32.shr_u (local.get $r) (i32.const 18)) (i32.sub (local.get $i) (i32.const 160)))))
              ;; Avoid multiplying two residuals so depth stays well-behaved
              (if (i32.eq (local.get $op) (i32.const 6))
                (then (local.set $op (i32.const 4)))
              )
            )
            (else
              ;; Add/sub/mul a constant offset or stride
              (local.set $rhs (i32.add (i32.const 32) (i32.and (i32.shr_u (local.get $r) (i32.const 18)) (i32.const 63))))
            )
          )
        )
      )
      ;; Mark last 96 i32 nodes as roots (48 global inits + 48 active data-segment offsets)
      (local.set $flags (i32.const 0))
      (if (i32.ge_u (local.get $i) (i32.const 256))
        (then
          (if (i32.lt_u (local.get $i) (i32.const 304))
            (then (local.set $flags (i32.const 1))) ;; global init root
            (else (local.set $flags (i32.const 2))) ;; data-segment offset root
          )
        )
      )
      (local.set $p (call $dag_ptr (local.get $i)))
      (i32.store (local.get $p) (local.get $op))
      (i32.store (i32.add (local.get $p) (i32.const 4)) (local.get $lhs))
      (i32.store (i32.add (local.get $p) (i32.const 8)) (local.get $rhs))
      (i32.store (i32.add (local.get $p) (i32.const 12)) (local.get $flags))
      (i64.store (i32.add (local.get $p) (i32.const 16)) (i64.const 0))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $e32 (i32.lt_u (local.get $i) (i32.const 352)))
    )

    ;; 352..511: i64 relocation chains (64-bit global initializers)
    (local.set $i (i32.const 352))
    (loop $e64
      (local.set $r (call $next_u32))
      (local.set $op (i32.add (i32.const 7) (i32.rem_u (local.get $r) (i32.const 3)))) ;; 7=ADD,8=SUB,9=MUL
      (if (i32.lt_u (local.get $i) (i32.const 400))
        (then
          (if (i32.and (local.get $r) (i32.const 8))
            (then (local.set $lhs (i32.add (i32.const 16) (i32.and (i32.shr_u (local.get $r) (i32.const 4)) (i32.const 15)))))
            (else (local.set $lhs (i32.add (i32.const 96) (i32.and (i32.shr_u (local.get $r) (i32.const 4)) (i32.const 63)))))
          )
          (local.set $rhs (i32.add (i32.const 96) (i32.and (i32.shr_u (local.get $r) (i32.const 12)) (i32.const 63))))
        )
        (else
          (local.set $lhs (i32.add (i32.const 352) (i32.rem_u (i32.shr_u (local.get $r) (i32.const 4)) (i32.sub (local.get $i) (i32.const 352)))))
          (if (i32.eq (i32.and (i32.shr_u (local.get $r) (i32.const 16)) (i32.const 3)) (i32.const 0))
            (then
              (local.set $rhs (i32.add (i32.const 352) (i32.rem_u (i32.shr_u (local.get $r) (i32.const 18)) (i32.sub (local.get $i) (i32.const 352)))))
              (if (i32.eq (local.get $op) (i32.const 9))
                (then (local.set $op (i32.const 7)))
              )
            )
            (else
              (local.set $rhs (i32.add (i32.const 96) (i32.and (i32.shr_u (local.get $r) (i32.const 18)) (i32.const 63))))
            )
          )
        )
      )
      (local.set $flags (i32.const 4)) ;; is_i64
      (if (i32.ge_u (local.get $i) (i32.const 448))
        (then (local.set $flags (i32.const 5))) ;; is_i64 | global_init_root
      )
      (local.set $p (call $dag_ptr (local.get $i)))
      (i32.store (local.get $p) (local.get $op))
      (i32.store (i32.add (local.get $p) (i32.const 4)) (local.get $lhs))
      (i32.store (i32.add (local.get $p) (i32.const 8)) (local.get $rhs))
      (i32.store (i32.add (local.get $p) (i32.const 12)) (local.get $flags))
      (i64.store (i32.add (local.get $p) (i32.const 16)) (i64.const 0))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $e64 (i32.lt_u (local.get $i) (i32.const 512)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Stage 2: Tail-recursive (`return_call`) direct DAG evaluator (ground truth)
  ;; Computes raw concrete value of every node against relocation base tables.
  ;; --------------------------------------------------------------------------
  (func $eval_raw_tail (param $idx i32) (param $limit i32)
    (local $p i32)
    (local $op i32)
    (local $lhs i32)
    (local $rhs i32)
    (local $lv i64)
    (local $rv i64)
    (local $res i64)

    (if (i32.ge_u (local.get $idx) (local.get $limit))
      (then (return))
    )

    (local.set $p (call $dag_ptr (local.get $idx)))
    (local.set $op (i32.load (local.get $p)))
    (local.set $lhs (i32.load (i32.add (local.get $p) (i32.const 4))))
    (local.set $rhs (i32.load (i32.add (local.get $p) (i32.const 8))))

    (block $done
      ;; 0: I32_CONST
      (if (i32.eq (local.get $op) (i32.const 0))
        (then
          (local.set $res (i64.extend_i32_u (i32.wrap_i64 (i64.load (i32.add (local.get $p) (i32.const 16))))))
          (br $done)
        )
      )
      ;; 1: I64_CONST
      (if (i32.eq (local.get $op) (i32.const 1))
        (then
          (local.set $res (i64.load (i32.add (local.get $p) (i32.const 16))))
          (br $done)
        )
      )
      ;; 2: GLOBAL_GET_I32
      (if (i32.eq (local.get $op) (i32.const 2))
        (then
          (local.set $res (i64.extend_i32_u (call $sym_i32_val (local.get $lhs))))
          (br $done)
        )
      )
      ;; 3: GLOBAL_GET_I64
      (if (i32.eq (local.get $op) (i32.const 3))
        (then
          (local.set $res (call $sym_i64_val (local.get $lhs)))
          (br $done)
        )
      )

      (local.set $lv (i64.load (i32.add (global.get $RAW_VAL_OFF) (i32.shl (local.get $lhs) (i32.const 3)))))
      (local.set $rv (i64.load (i32.add (global.get $RAW_VAL_OFF) (i32.shl (local.get $rhs) (i32.const 3)))))

      ;; 4..6: I32 ADD/SUB/MUL
      (if (i32.eq (local.get $op) (i32.const 4))
        (then
          (local.set $res (i64.extend_i32_u (i32.add (i32.wrap_i64 (local.get $lv)) (i32.wrap_i64 (local.get $rv)))))
          (br $done)
        )
      )
      (if (i32.eq (local.get $op) (i32.const 5))
        (then
          (local.set $res (i64.extend_i32_u (i32.sub (i32.wrap_i64 (local.get $lv)) (i32.wrap_i64 (local.get $rv)))))
          (br $done)
        )
      )
      (if (i32.eq (local.get $op) (i32.const 6))
        (then
          (local.set $res (i64.extend_i32_u (i32.mul (i32.wrap_i64 (local.get $lv)) (i32.wrap_i64 (local.get $rv)))))
          (br $done)
        )
      )
      ;; 7..9: I64 ADD/SUB/MUL
      (if (i32.eq (local.get $op) (i32.const 7))
        (then (local.set $res (i64.add (local.get $lv) (local.get $rv))) (br $done))
      )
      (if (i32.eq (local.get $op) (i32.const 8))
        (then (local.set $res (i64.sub (local.get $lv) (local.get $rv))) (br $done))
      )
      (local.set $res (i64.mul (local.get $lv) (local.get $rv)))
    )

    (i64.store (i32.add (global.get $RAW_VAL_OFF) (i32.shl (local.get $idx) (i32.const 3))) (local.get $res))
    (return_call $eval_raw_tail (i32.add (local.get $idx) (i32.const 1)) (local.get $limit))
  )

  ;; Helper to mask i32/i64 arithmetic cleanly
  (func $mask_val (param $v i64) (param $is_i64 i32) (result i64)
    (if (result i64) (local.get $is_i64)
      (then (local.get $v))
      (else (i64.extend_i32_s (i32.wrap_i64 (local.get $v))))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Stage 3: Tail-recursive (`return_call`) Affine Constant Folder over DAG
  ;; Compresses arbitrary relocation chains into:
  ;;   kind 0: CONST (offset)
  ;;   kind 1: AFFINE (scale * global[sym] + offset)
  ;;   kind 2: RESIDUAL (two incompatible symbols -> emit simplified binary op)
  ;; --------------------------------------------------------------------------
  (func $fold_dag_tail (param $idx i32) (param $limit i32)
    (local $dp i32)
    (local $fp i32)
    (local $lp i32)
    (local $rp i32)
    (local $op i32)
    (local $lhs i32)
    (local $rhs i32)
    (local $is64 i32)
    (local $lk i32)
    (local $rk i32)
    (local $lsym i32)
    (local $rsym i32)
    (local $lsc i64)
    (local $rsc i64)
    (local $loff i64)
    (local $roff i64)
    (local $nsc i64)
    (local $noff i64)
    (local $binop i32) ;; 0=ADD, 1=SUB, 2=MUL

    (if (i32.ge_u (local.get $idx) (local.get $limit))
      (then (return))
    )

    (local.set $dp (call $dag_ptr (local.get $idx)))
    (local.set $fp (call $fold_ptr (local.get $idx)))
    (local.set $op (i32.load (local.get $dp)))
    (local.set $lhs (i32.load (i32.add (local.get $dp) (i32.const 4))))
    (local.set $rhs (i32.load (i32.add (local.get $dp) (i32.const 8))))
    (local.set $is64 (i32.and (i32.load (i32.add (local.get $dp) (i32.const 12))) (i32.const 4)))

    (block $stored
      ;; Leaf CONST
      (if (i32.le_u (local.get $op) (i32.const 1))
        (then
          (i32.store (local.get $fp) (i32.const 0))
          (i32.store (i32.add (local.get $fp) (i32.const 4)) (i32.const 0))
          (i64.store (i32.add (local.get $fp) (i32.const 8)) (i64.const 0))
          (i64.store (i32.add (local.get $fp) (i32.const 16))
            (call $mask_val (i64.load (i32.add (local.get $dp) (i32.const 16))) (local.get $is64)))
          (br $stored)
        )
      )
      ;; Leaf GLOBAL_GET -> AFFINE(1, sym, 0)
      (if (i32.le_u (local.get $op) (i32.const 3))
        (then
          (i32.store (local.get $fp) (i32.const 1))
          (i32.store (i32.add (local.get $fp) (i32.const 4)) (local.get $lhs))
          (i64.store (i32.add (local.get $fp) (i32.const 8)) (i64.const 1))
          (i64.store (i32.add (local.get $fp) (i32.const 16)) (i64.const 0))
          (br $stored)
        )
      )

      ;; Binary op: normalize op into 0=ADD, 1=SUB, 2=MUL
      (local.set $binop
        (if (result i32) (i32.le_u (local.get $op) (i32.const 6))
          (then (i32.sub (local.get $op) (i32.const 4)))
          (else (i32.sub (local.get $op) (i32.const 7)))
        ))

      (local.set $lp (call $fold_ptr (local.get $lhs)))
      (local.set $rp (call $fold_ptr (local.get $rhs)))
      (local.set $lk (i32.load (local.get $lp)))
      (local.set $rk (i32.load (local.get $rp)))
      (local.set $lsym (i32.load (i32.add (local.get $lp) (i32.const 4))))
      (local.set $rsym (i32.load (i32.add (local.get $rp) (i32.const 4))))
      (local.set $lsc (i64.load (i32.add (local.get $lp) (i32.const 8))))
      (local.set $rsc (i64.load (i32.add (local.get $rp) (i32.const 8))))
      (local.set $loff (i64.load (i32.add (local.get $lp) (i32.const 16))))
      (local.set $roff (i64.load (i32.add (local.get $rp) (i32.const 16))))

      ;; Case 1: CONST op CONST -> CONST
      (if (i32.and (i32.eq (local.get $lk) (i32.const 0)) (i32.eq (local.get $rk) (i32.const 0)))
        (then
          (local.set $noff
            (if (result i64) (i32.eq (local.get $binop) (i32.const 0))
              (then (i64.add (local.get $loff) (local.get $roff)))
              (else
                (if (result i64) (i32.eq (local.get $binop) (i32.const 1))
                  (then (i64.sub (local.get $loff) (local.get $roff)))
                  (else (i64.mul (local.get $loff) (local.get $roff)))
                )
              )
            ))
          (i32.store (local.get $fp) (i32.const 0))
          (i32.store (i32.add (local.get $fp) (i32.const 4)) (i32.const 0))
          (i64.store (i32.add (local.get $fp) (i32.const 8)) (i64.const 0))
          (i64.store (i32.add (local.get $fp) (i32.const 16)) (call $mask_val (local.get $noff) (local.get $is64)))
          (global.set $folded_const_cnt (i32.add (global.get $folded_const_cnt) (i32.const 1)))
          (br $stored)
        )
      )

      ;; Case 2: AFFINE op CONST
      (if (i32.and (i32.eq (local.get $lk) (i32.const 1)) (i32.eq (local.get $rk) (i32.const 0)))
        (then
          (if (i32.eq (local.get $binop) (i32.const 0))
            (then
              (local.set $nsc (local.get $lsc))
              (local.set $noff (call $mask_val (i64.add (local.get $loff) (local.get $roff)) (local.get $is64)))
            )
            (else
              (if (i32.eq (local.get $binop) (i32.const 1))
                (then
                  (local.set $nsc (local.get $lsc))
                  (local.set $noff (call $mask_val (i64.sub (local.get $loff) (local.get $roff)) (local.get $is64)))
                )
                (else
                  (local.set $nsc (call $mask_val (i64.mul (local.get $lsc) (local.get $roff)) (local.get $is64)))
                  (local.set $noff (call $mask_val (i64.mul (local.get $loff) (local.get $roff)) (local.get $is64)))
                )
              )
            )
          )
          (if (i64.eq (local.get $nsc) (i64.const 0))
            (then
              (i32.store (local.get $fp) (i32.const 0))
              (i32.store (i32.add (local.get $fp) (i32.const 4)) (i32.const 0))
              (i64.store (i32.add (local.get $fp) (i32.const 8)) (i64.const 0))
              (i64.store (i32.add (local.get $fp) (i32.const 16)) (local.get $noff))
              (global.set $folded_const_cnt (i32.add (global.get $folded_const_cnt) (i32.const 1)))
            )
            (else
              (i32.store (local.get $fp) (i32.const 1))
              (i32.store (i32.add (local.get $fp) (i32.const 4)) (local.get $lsym))
              (i64.store (i32.add (local.get $fp) (i32.const 8)) (local.get $nsc))
              (i64.store (i32.add (local.get $fp) (i32.const 16)) (local.get $noff))
              (global.set $folded_affine_cnt (i32.add (global.get $folded_affine_cnt) (i32.const 1)))
            )
          )
          (br $stored)
        )
      )

      ;; Case 3: CONST op AFFINE
      (if (i32.and (i32.eq (local.get $lk) (i32.const 0)) (i32.eq (local.get $rk) (i32.const 1)))
        (then
          (if (i32.eq (local.get $binop) (i32.const 0))
            (then
              (local.set $nsc (local.get $rsc))
              (local.set $noff (call $mask_val (i64.add (local.get $loff) (local.get $roff)) (local.get $is64)))
            )
            (else
              (if (i32.eq (local.get $binop) (i32.const 1))
                (then
                  (local.set $nsc (call $mask_val (i64.sub (i64.const 0) (local.get $rsc)) (local.get $is64)))
                  (local.set $noff (call $mask_val (i64.sub (local.get $loff) (local.get $roff)) (local.get $is64)))
                )
                (else
                  (local.set $nsc (call $mask_val (i64.mul (local.get $loff) (local.get $rsc)) (local.get $is64)))
                  (local.set $noff (call $mask_val (i64.mul (local.get $loff) (local.get $roff)) (local.get $is64)))
                )
              )
            )
          )
          (if (i64.eq (local.get $nsc) (i64.const 0))
            (then
              (i32.store (local.get $fp) (i32.const 0))
              (i32.store (i32.add (local.get $fp) (i32.const 4)) (i32.const 0))
              (i64.store (i32.add (local.get $fp) (i32.const 8)) (i64.const 0))
              (i64.store (i32.add (local.get $fp) (i32.const 16)) (local.get $noff))
              (global.set $folded_const_cnt (i32.add (global.get $folded_const_cnt) (i32.const 1)))
            )
            (else
              (i32.store (local.get $fp) (i32.const 1))
              (i32.store (i32.add (local.get $fp) (i32.const 4)) (local.get $rsym))
              (i64.store (i32.add (local.get $fp) (i32.const 8)) (local.get $nsc))
              (i64.store (i32.add (local.get $fp) (i32.const 16)) (local.get $noff))
              (global.set $folded_affine_cnt (i32.add (global.get $folded_affine_cnt) (i32.const 1)))
            )
          )
          (br $stored)
        )
      )

      ;; Case 4: AFFINE +/- AFFINE with same global symbol -> merge or cancel!
      (if (i32.and
            (i32.and (i32.eq (local.get $lk) (i32.const 1)) (i32.eq (local.get $rk) (i32.const 1)))
            (i32.and (i32.eq (local.get $lsym) (local.get $rsym)) (i32.ne (local.get $binop) (i32.const 2))))
        (then
          (if (i32.eq (local.get $binop) (i32.const 0))
            (then
              (local.set $nsc (call $mask_val (i64.add (local.get $lsc) (local.get $rsc)) (local.get $is64)))
              (local.set $noff (call $mask_val (i64.add (local.get $loff) (local.get $roff)) (local.get $is64)))
            )
            (else
              (local.set $nsc (call $mask_val (i64.sub (local.get $lsc) (local.get $rsc)) (local.get $is64)))
              (local.set $noff (call $mask_val (i64.sub (local.get $loff) (local.get $roff)) (local.get $is64)))
            )
          )
          (if (i64.eq (local.get $nsc) (i64.const 0))
            (then
              (i32.store (local.get $fp) (i32.const 0))
              (i32.store (i32.add (local.get $fp) (i32.const 4)) (i32.const 0))
              (i64.store (i32.add (local.get $fp) (i32.const 8)) (i64.const 0))
              (i64.store (i32.add (local.get $fp) (i32.const 16)) (local.get $noff))
              (global.set $folded_const_cnt (i32.add (global.get $folded_const_cnt) (i32.const 1)))
            )
            (else
              (i32.store (local.get $fp) (i32.const 1))
              (i32.store (i32.add (local.get $fp) (i32.const 4)) (local.get $lsym))
              (i64.store (i32.add (local.get $fp) (i32.const 8)) (local.get $nsc))
              (i64.store (i32.add (local.get $fp) (i32.const 16)) (local.get $noff))
              (global.set $folded_affine_cnt (i32.add (global.get $folded_affine_cnt) (i32.const 1)))
            )
          )
          (br $stored)
        )
      )

      ;; Case 5: Residual (multi-symbol combination) -> keep kind=2
      (i32.store (local.get $fp) (i32.const 2))
      (i32.store (i32.add (local.get $fp) (i32.const 4)) (i32.const 0))
      (i64.store (i32.add (local.get $fp) (i32.const 8)) (i64.const 0))
      (i64.store (i32.add (local.get $fp) (i32.const 16)) (i64.const 0))
      (global.set $residual_cnt (i32.add (global.get $residual_cnt) (i32.const 1)))
    )

    (return_call $fold_dag_tail (i32.add (local.get $idx) (i32.const 1)) (local.get $limit))
  )

  ;; --------------------------------------------------------------------------
  ;; Emit canonical Wasm `extended-const` bytecode for folded node $idx into $pos
  ;; Opcodes:
  ;;   0x23 = global.get (index encoded with high bit 0x10 for i64 globals)
  ;;   0x41 = i32.const, 0x42 = i64.const
  ;;   0x6a = i32.add, 0x6b = i32.sub, 0x6c = i32.mul
  ;;   0x7c = i64.add, 0x7d = i64.sub, 0x7e = i64.mul
  ;;   0x0b = end (emitted by caller)
  ;; --------------------------------------------------------------------------
  (func $emit_expr (param $idx i32) (param $pos i32) (result i32)
    (local $dp i32)
    (local $fp i32)
    (local $kind i32)
    (local $is64 i32)
    (local $sym i32)
    (local $scale i64)
    (local $off i64)
    (local $op i32)
    (local $wasm_op i32)

    (local.set $dp (call $dag_ptr (local.get $idx)))
    (local.set $fp (call $fold_ptr (local.get $idx)))
    (local.set $kind (i32.load (local.get $fp)))
    (local.set $is64 (i32.and (i32.load (i32.add (local.get $dp) (i32.const 12))) (i32.const 4)))

    ;; Pure constant
    (if (i32.eq (local.get $kind) (i32.const 0))
      (then
        (local.set $off (i64.load (i32.add (local.get $fp) (i32.const 16))))
        (if (local.get $is64)
          (then
            (i32.store8 (local.get $pos) (i32.const 0x42)) ;; i64.const
            (return (call $write_sleb64 (i32.add (local.get $pos) (i32.const 1)) (local.get $off)))
          )
          (else
            (i32.store8 (local.get $pos) (i32.const 0x41)) ;; i32.const
            (return (call $write_sleb32 (i32.add (local.get $pos) (i32.const 1)) (i32.wrap_i64 (local.get $off))))
          )
        )
      )
    )

    ;; Folded affine: scale * global[sym] + off
    (if (i32.eq (local.get $kind) (i32.const 1))
      (then
        (local.set $sym (i32.load (i32.add (local.get $fp) (i32.const 4))))
        (local.set $scale (i64.load (i32.add (local.get $fp) (i32.const 8))))
        (local.set $off (i64.load (i32.add (local.get $fp) (i32.const 16))))

        ;; Emit global.get (global index = sym for i32, sym+16 for i64)
        (i32.store8 (local.get $pos) (i32.const 0x23))
        (local.set $pos
          (call $write_uleb32 (i32.add (local.get $pos) (i32.const 1))
            (if (result i32) (local.get $is64)
              (then (i32.add (local.get $sym) (i32.const 16)))
              (else (local.get $sym))
            )))

        ;; Multiply by scale if scale != 1
        (if (i64.ne (local.get $scale) (i64.const 1))
          (then
            (if (local.get $is64)
              (then
                (i32.store8 (local.get $pos) (i32.const 0x42))
                (local.set $pos (call $write_sleb64 (i32.add (local.get $pos) (i32.const 1)) (local.get $scale)))
                (i32.store8 (local.get $pos) (i32.const 0x7e)) ;; i64.mul
                (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
              )
              (else
                (i32.store8 (local.get $pos) (i32.const 0x41))
                (local.set $pos (call $write_sleb32 (i32.add (local.get $pos) (i32.const 1)) (i32.wrap_i64 (local.get $scale))))
                (i32.store8 (local.get $pos) (i32.const 0x6c)) ;; i32.mul
                (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
              )
            )
          )
        )

        ;; Add offset if offset != 0
        (if (i64.ne (local.get $off) (i64.const 0))
          (then
            (if (local.get $is64)
              (then
                (i32.store8 (local.get $pos) (i32.const 0x42))
                (local.set $pos (call $write_sleb64 (i32.add (local.get $pos) (i32.const 1)) (local.get $off)))
                (i32.store8 (local.get $pos) (i32.const 0x7c)) ;; i64.add
                (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
              )
              (else
                (i32.store8 (local.get $pos) (i32.const 0x41))
                (local.set $pos (call $write_sleb32 (i32.add (local.get $pos) (i32.const 1)) (i32.wrap_i64 (local.get $off))))
                (i32.store8 (local.get $pos) (i32.const 0x6a)) ;; i32.add
                (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
              )
            )
          )
        )
        (return (local.get $pos))
      )
    )

    ;; Residual node: emit folded lhs, folded rhs, then operator opcode
    (local.set $pos (call $emit_expr (i32.load (i32.add (local.get $dp) (i32.const 4))) (local.get $pos)))
    (local.set $pos (call $emit_expr (i32.load (i32.add (local.get $dp) (i32.const 8))) (local.get $pos)))
    (local.set $op (i32.load (local.get $dp)))
    (local.set $wasm_op
      (if (result i32) (i32.eq (local.get $op) (i32.const 4)) (then (i32.const 0x6a))
        (else (if (result i32) (i32.eq (local.get $op) (i32.const 5)) (then (i32.const 0x6b))
          (else (if (result i32) (i32.eq (local.get $op) (i32.const 6)) (then (i32.const 0x6c))
            (else (if (result i32) (i32.eq (local.get $op) (i32.const 7)) (then (i32.const 0x7c))
              (else (if (result i32) (i32.eq (local.get $op) (i32.const 8)) (then (i32.const 0x7d))
                (else (i32.const 0x7e))
              ))
            ))
          ))
        ))
      ))
    (i32.store8 (local.get $pos) (local.get $wasm_op))
    (i32.add (local.get $pos) (i32.const 1))
  )

  ;; --------------------------------------------------------------------------
  ;; Stage 4: Tail-recursive (`return_call`) stack-machine verifier for emitted
  ;; Wasm `extended-const` bytecode. Evaluates bytecode starting at $pos until
  ;; opcode 0x0b (`end`), returning top of stack.
  ;; --------------------------------------------------------------------------
  (func $eval_bc_tail (param $pos i32) (param $sp i32) (result i64)
    (local $op i32)
    (local $gidx i32)
    (local $v32 i32)
    (local $v64 i64)
    (local $a i64)
    (local $b i64)

    (local.set $op (i32.load8_u (local.get $pos)))
    (local.set $pos (i32.add (local.get $pos) (i32.const 1)))

    ;; 0x0b: end -> return top of stack
    (if (i32.eq (local.get $op) (i32.const 0x0b))
      (then
        (return (i64.load (i32.add (global.get $STACK_OFF) (i32.shl (i32.sub (local.get $sp) (i32.const 1)) (i32.const 3)))))
      )
    )

    ;; 0x23: global.get
    (if (i32.eq (local.get $op) (i32.const 0x23))
      (then
        (call $read_uleb32 (local.get $pos))
        (local.set $pos)
        (local.set $gidx)
        (local.set $v64
          (if (result i64) (i32.lt_u (local.get $gidx) (i32.const 16))
            (then (i64.extend_i32_u (call $sym_i32_val (local.get $gidx))))
            (else (call $sym_i64_val (i32.sub (local.get $gidx) (i32.const 16))))
          ))
        (i64.store (i32.add (global.get $STACK_OFF) (i32.shl (local.get $sp) (i32.const 3))) (local.get $v64))
        (return_call $eval_bc_tail (local.get $pos) (i32.add (local.get $sp) (i32.const 1)))
      )
    )

    ;; 0x41: i32.const
    (if (i32.eq (local.get $op) (i32.const 0x41))
      (then
        (call $read_sleb32 (local.get $pos))
        (local.set $pos)
        (local.set $v32)
        (i64.store (i32.add (global.get $STACK_OFF) (i32.shl (local.get $sp) (i32.const 3))) (i64.extend_i32_u (local.get $v32)))
        (return_call $eval_bc_tail (local.get $pos) (i32.add (local.get $sp) (i32.const 1)))
      )
    )

    ;; 0x42: i64.const
    (if (i32.eq (local.get $op) (i32.const 0x42))
      (then
        (call $read_sleb64 (local.get $pos))
        (local.set $pos)
        (local.set $v64)
        (i64.store (i32.add (global.get $STACK_OFF) (i32.shl (local.get $sp) (i32.const 3))) (local.get $v64))
        (return_call $eval_bc_tail (local.get $pos) (i32.add (local.get $sp) (i32.const 1)))
      )
    )

    ;; Binary ops pop $b then $a
    (local.set $sp (i32.sub (local.get $sp) (i32.const 2)))
    (local.set $a (i64.load (i32.add (global.get $STACK_OFF) (i32.shl (local.get $sp) (i32.const 3)))))
    (local.set $b (i64.load (i32.add (global.get $STACK_OFF) (i32.shl (i32.add (local.get $sp) (i32.const 1)) (i32.const 3)))))

    (local.set $v64
      (if (result i64) (i32.eq (local.get $op) (i32.const 0x6a))
        (then (i64.extend_i32_u (i32.add (i32.wrap_i64 (local.get $a)) (i32.wrap_i64 (local.get $b)))))
        (else (if (result i64) (i32.eq (local.get $op) (i32.const 0x6b))
          (then (i64.extend_i32_u (i32.sub (i32.wrap_i64 (local.get $a)) (i32.wrap_i64 (local.get $b)))))
          (else (if (result i64) (i32.eq (local.get $op) (i32.const 0x6c))
            (then (i64.extend_i32_u (i32.mul (i32.wrap_i64 (local.get $a)) (i32.wrap_i64 (local.get $b)))))
            (else (if (result i64) (i32.eq (local.get $op) (i32.const 0x7c))
              (then (i64.add (local.get $a) (local.get $b)))
              (else (if (result i64) (i32.eq (local.get $op) (i32.const 0x7d))
                (then (i64.sub (local.get $a) (local.get $b)))
                (else (i64.mul (local.get $a) (local.get $b)))
              ))
            ))
          ))
        ))
      ))

    (i64.store (i32.add (global.get $STACK_OFF) (i32.shl (local.get $sp) (i32.const 3))) (local.get $v64))
    (return_call $eval_bc_tail (local.get $pos) (i32.add (local.get $sp) (i32.const 1)))
  )

  ;; --------------------------------------------------------------------------
  ;; Tail-recursive emission + verification over all root nodes (globals & data)
  ;; --------------------------------------------------------------------------
  (func $emit_and_verify_roots_tail (param $idx i32) (param $limit i32) (param $hash i64) (result i64)
    (local $dp i32)
    (local $flags i32)
    (local $end_pos i32)
    (local $eval_val i64)
    (local $raw_val i64)
    (local $p i32)

    (if (i32.ge_u (local.get $idx) (local.get $limit))
      (then (return (local.get $hash)))
    )

    (local.set $dp (call $dag_ptr (local.get $idx)))
    (local.set $flags (i32.load (i32.add (local.get $dp) (i32.const 12))))

    (if (i32.and (local.get $flags) (i32.const 3))
      (then
        ;; Emit folded `extended-const` bytecode into $BC_OFF and append 0x0b (`end`)
        (local.set $end_pos (call $emit_expr (local.get $idx) (global.get $BC_OFF)))
        (i32.store8 (local.get $end_pos) (i32.const 0x0b))
        (local.set $end_pos (i32.add (local.get $end_pos) (i32.const 1)))

        ;; Execute emitted bytecode and verify exact equality with un-folded DAG value
        (local.set $eval_val (call $eval_bc_tail (global.get $BC_OFF) (i32.const 0)))
        (local.set $raw_val (i64.load (i32.add (global.get $RAW_VAL_OFF) (i32.shl (local.get $idx) (i32.const 3)))))
        (if (i64.ne (local.get $eval_val) (local.get $raw_val))
          (then (unreachable))
        )

        ;; Hash emitted bytecode bytes + verified relocated value
        (local.set $p (global.get $BC_OFF))
        (loop $hb
          (local.set $hash
            (i64.mul
              (i64.xor (local.get $hash) (i64.extend_i32_u (i32.load8_u (local.get $p))))
              (global.get $FNV_PRIME)))
          (local.set $p (i32.add (local.get $p) (i32.const 1)))
          (br_if $hb (i32.lt_u (local.get $p) (local.get $end_pos)))
        )
        (local.set $hash (i64.mul (i64.xor (local.get $hash) (local.get $eval_val)) (global.get $FNV_PRIME)))
      )
    )

    (return_call $emit_and_verify_roots_tail
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $limit)
      (local.get $hash))
  )

  ;; --------------------------------------------------------------------------
  ;; Exported pure, idempotent benchmark entry point
  ;; Runs 24 rounds of 512-node relocation DAG construction, raw evaluation,
  ;; affine `extended-const` folding, bytecode emission, and equivalence check.
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $round i32)
    (local $hash i64)

    ;; Deterministic reset
    (global.set $rng (i64.const 0x243f6a8885a308d3))
    (global.set $folded_const_cnt (i32.const 0))
    (global.set $folded_affine_cnt (i32.const 0))
    (global.set $residual_cnt (i32.const 0))

    (local.set $hash (global.get $FNV_OFFSET))
    (local.set $round (i32.const 0))

    (loop $rounds
      (call $build_reloc_dag)
      (call $eval_raw_tail (i32.const 0) (i32.const 512))
      (call $fold_dag_tail (i32.const 0) (i32.const 512))
      (local.set $hash (call $emit_and_verify_roots_tail (i32.const 256) (i32.const 512) (local.get $hash)))

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $rounds (i32.lt_u (local.get $round) (i32.const 24)))
    )

    ;; Fold reduction statistics into final checksum
    (local.set $hash
      (i64.mul
        (i64.xor (local.get $hash)
          (i64.or
            (i64.shl (i64.extend_i32_u (global.get $folded_affine_cnt)) (i64.const 32))
            (i64.extend_i32_u (i32.xor (global.get $folded_const_cnt) (global.get $residual_cnt)))))
        (global.get $FNV_PRIME)))

    (local.get $hash)
  )
)
