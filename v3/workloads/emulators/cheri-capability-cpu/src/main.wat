(module
  ;; ==========================================================================
  ;; CHERI-RISC-V Tagged 128-Bit Capability CPU Emulator (Wasm 3.0 WAT)
  ;;
  ;; Architectural model:
  ;;   - 32 tagged capability registers (c0..c31), PCC, and DDC on WasmGC
  ;;   - CHERI Concentrate compressed-bounds alignment exponent + monotonicity
  ;;   - Tagged RAM (4 KB words + 256 x 16-byte capability granules & tag bits)
  ;;   - Sealing / Unsealing / Sentry (otype=1) / CInvoke cross-compartment calls
  ;;   - Hardware tag clearing on raw integer overwrites & permission attenuation
  ;;
  ;; Wasm 3.0 features exercised:
  ;;   - GC structs, arrays, recursive type group, non-null refs
  ;;   - Typed function references (call_ref) for 16-op ISA dispatch table
  ;;   - Tail calls (return_call) for the fetch-decode-execute CPU loop
  ;;   - Exceptions (try_table / throw $cheri_trap) for architectural CHERI traps
  ;;   - Relaxed SIMD (i64x2.relaxed_laneselect, i32x4.relaxed_laneselect,
  ;;     i8x16.relaxed_swizzle) for branchless bounds checks & tagged-RAM audit
  ;;   - Branch hinting (@metadata.code.branch_hint) on fast-path vs trap paths
  ;;   - Extended constant expressions for permission masks & memory constants
  ;; ==========================================================================

  (rec
    ;; 128-bit CHERI capability representation (provenance tag + bounds + perms + otype)
    (type $cap (struct
      (field $base i64)
      (field $top i64)
      (field $addr i64)
      (field $perms i32)
      (field $otype i32)   ;; 0 = unsealed, 1 = sentry, 2..255 = sealed domain otype
      (field $tag i32)     ;; 1 = valid hardware provenance tag, 0 = untagged
      (field $exp i32)     ;; CHERI Concentrate bounds compression exponent E
    ))

    ;; Decoded CHERI-RISC-V instruction
    (type $instr (struct
      (field $op i32)
      (field $cd i32)
      (field $cs1 i32)
      (field $cs2 i32)
      (field $imm i64)
    ))

    (type $cap_arr (array (mut (ref $cap))))
    (type $cap_opt_arr (array (mut (ref null $cap))))
    (type $instr_arr (array (mut (ref null $instr))))
    (type $i64_arr (array (mut i64)))
    (type $i32_arr (array (mut i32)))

    ;; Complete CHERI-RISC-V hart state
    (type $cpu (struct
      (field $regs (ref $cap_arr))
      (field $pcc (mut (ref $cap)))
      (field $ddc (mut (ref $cap)))
      (field $prog (ref $instr_arr))
      (field $prog_len i32)
      (field $ram_w (ref $i64_arr))
      (field $ram_c (ref $cap_opt_arr))
      (field $ram_t (ref $i32_arr))
      (field $insns (mut i32))
      (field $traps (mut i32))
      (field $tag_clears (mut i32))
      (field $seal_ops (mut i32))
      (field $checksum (mut i64))
    ))

    ;; Typed instruction handler signature: returns 1 if PCC was modified (branch/jump), 0 to advance PC+1
    (type $op_fn (func (param (ref $cpu)) (param (ref $instr)) (result i32)))
  )

  ;; ==========================================================================
  ;; CHERI Hardware Security Exception Tag
  ;;   cause: 1=TAG, 2=SEAL, 3=PERM, 4=BOUNDS, 5=ALIGN, 6=OTYPE_MISMATCH
  ;; ==========================================================================
  (tag $cheri_trap (param i32 i32 i64))

  ;; Linear memory (64 KB) for Relaxed-SIMD register-file & tagged-RAM audit buffers
  (memory $audit_mem 1)

  ;; ==========================================================================
  ;; Extended Constant Expressions (Permission Bitmasks & Architectural Limits)
  ;; ==========================================================================
  (global $PERM_LOAD i32      (i32.const 1))
  (global $PERM_STORE i32     (i32.const 2))
  (global $PERM_EXEC i32      (i32.const 4))
  (global $PERM_LOAD_CAP i32  (i32.const 8))
  (global $PERM_STORE_CAP i32 (i32.const 16))
  (global $PERM_SEAL i32      (i32.const 32))
  (global $PERM_UNSEAL i32    (i32.const 64))
  (global $PERM_SYS i32       (i32.const 128))
  (global $PERM_ALL i32
    (i32.sub (i32.mul (i32.const 16) (i32.const 16)) (i32.const 1))) ;; 255
  (global $PERM_RW_DATA i32
    (i32.add (i32.const 1) (i32.const 2))) ;; LOAD | STORE = 3
  (global $PERM_RW_CAP i32
    (i32.add (i32.add (i32.const 1) (i32.const 2)) (i32.add (i32.const 8) (i32.const 16)))) ;; 27
  (global $PERM_RX_CODE i32
    (i32.add (i32.const 1) (i32.const 4))) ;; LOAD | EXEC = 5
  (global $RAM_BYTES i64
    (i64.mul (i64.const 512) (i64.const 8))) ;; 4096
  (global $FNV_OFFSET i64
    (i64.add (i64.mul (i64.const 7347990519673328018) (i64.const 2)) (i64.const 1)))
  (global $FNV_PRIME i64
    (i64.add (i64.mul (i64.const 1099511628000) (i64.const 1)) (i64.const 211)))

  ;; Typed Function Reference ISA Dispatch Table (16 CHERI-RISC-V instructions)
  (table $op_table 16 (ref null $op_fn))
  (elem (table $op_table) (i32.const 0) (ref null $op_fn)
    (ref.func $op_csetbounds)      ;; 0
    (ref.func $op_csetboundsexact) ;; 1
    (ref.func $op_candperm)        ;; 2
    (ref.func $op_cincoffset)      ;; 3
    (ref.func $op_cseal)           ;; 4
    (ref.func $op_cunseal)         ;; 5
    (ref.func $op_csealentry)      ;; 6
    (ref.func $op_cinvoke)         ;; 7
    (ref.func $op_cjalr)           ;; 8
    (ref.func $op_cld)             ;; 9
    (ref.func $op_csd)             ;; 10
    (ref.func $op_clc)             ;; 11
    (ref.func $op_csc)             ;; 12
    (ref.func $op_caddi)           ;; 13
    (ref.func $op_cbne)            ;; 14
    (ref.func $op_ctagaudit)       ;; 15
  )

  ;; ==========================================================================
  ;; Capability Helpers & Relaxed-SIMD Bounds / Audit Primitives
  ;; ==========================================================================
  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (global.get $FNV_PRIME))
  )

  (func $null_cap (result (ref $cap))
    (struct.new $cap (i64.const 0) (i64.const 0) (i64.const 0) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0))
  )

  (func $read_reg (param $cpu (ref $cpu)) (param $idx i32) (result (ref $cap))
    (array.get $cap_arr (struct.get $cpu $regs (local.get $cpu)) (i32.and (local.get $idx) (i32.const 31)))
  )

  ;; c0 is hardwired zero/untagged capability per RISC-V / CHERI spec
  (func $write_reg (param $cpu (ref $cpu)) (param $idx i32) (param $c (ref $cap))
    (local $r i32)
    (local.set $r (i32.and (local.get $idx) (i32.const 31)))
    (@metadata.code.branch_hint "\01")
    (if (i32.ne (local.get $r) (i32.const 0))
      (then
        (array.set $cap_arr (struct.get $cpu $regs (local.get $cpu)) (local.get $r) (local.get $c))
      )
    )
  )

  ;; Compute CHERI Concentrate bounds exponent E for requested length (10-bit mantissa precision)
  (func $calc_bounds_exp (param $len i64) (result i32)
    (local $e i32)
    (local $l i64)
    (local.set $e (i32.const 0))
    (local.set $l (local.get $len))
    (block $done
      (loop $lp
        (br_if $done (i64.le_u (local.get $l) (i64.const 256)))
        (local.set $l (i64.shr_u (local.get $l) (i64.const 1)))
        (local.set $e (i32.add (local.get $e) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $e)
  )

  ;; Branchless Relaxed-SIMD bounds check: verifies [addr, addr + width] subset of [base, top]
  ;; Uses i64x2.relaxed_laneselect with canonical all-0/all-1 masks from i64x2.ge_s / i64x2.le_s!
  ;; Returns 1 if strictly in bounds, 0 if out of bounds.
  (func $simd_check_bounds
    (param $base i64)
    (param $top i64)
    (param $addr i64)
    (param $width i64)
    (result i32)
    (local $v_lo v128)
    (local $v_hi v128)
    (local $v_ok v128)
    (local $v_cmp v128)
    (local $end_addr i64)
    (local.set $end_addr (i64.add (local.get $addr) (local.get $width)))
    ;; Lane 0 tests: addr >= base (i.e. base <= addr)
    ;; Lane 1 tests: end_addr <= top
    (local.set $v_lo
      (i64x2.replace_lane 1 (i64x2.splat (local.get $base)) (local.get $end_addr)))
    (local.set $v_hi
      (i64x2.replace_lane 1 (i64x2.splat (local.get $addr)) (local.get $top)))
    ;; Compare v_lo <= v_hi for both lanes simultaneously
    (local.set $v_cmp (i64x2.le_s (local.get $v_lo) (local.get $v_hi)))
    ;; Select 1 where valid, 0 where violated using Wasm 3.0 i64x2.relaxed_laneselect
    (local.set $v_ok
      (i64x2.relaxed_laneselect
        (v128.const i64x2 1 1)
        (v128.const i64x2 0 0)
        (local.get $v_cmp)
      )
    )
    ;; Also ensure no wrap-around (end_addr >= addr)
    (i32.and
      (i32.and
        (i32.wrap_i64 (i64x2.extract_lane 0 (local.get $v_ok)))
        (i32.wrap_i64 (i64x2.extract_lane 1 (local.get $v_ok)))
      )
      (i64.ge_s (local.get $end_addr) (local.get $addr))
    )
  )

  ;; Common capability authorization check for memory access
  (func $authorize_mem
    (param $c (ref $cap))
    (param $reg_idx i32)
    (param $ea i64)
    (param $width i64)
    (param $req_perm i32)
    (param $align_mask i64)
    ;; 1. Provenance tag must be valid
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (struct.get $cap $tag (local.get $c)))
      (then (throw $cheri_trap (i32.const 1) (local.get $reg_idx) (local.get $ea)))
    )
    ;; 2. Must be unsealed (otype == 0)
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (struct.get $cap $otype (local.get $c)) (i32.const 0))
      (then (throw $cheri_trap (i32.const 2) (local.get $reg_idx) (local.get $ea)))
    )
    ;; 3. Must hold all required permissions
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (i32.and (struct.get $cap $perms (local.get $c)) (local.get $req_perm)) (local.get $req_perm))
      (then (throw $cheri_trap (i32.const 3) (local.get $reg_idx) (local.get $ea)))
    )
    ;; 4. Alignment check
    (@metadata.code.branch_hint "\00")
    (if (i64.ne (i64.and (local.get $ea) (local.get $align_mask)) (i64.const 0))
      (then (throw $cheri_trap (i32.const 5) (local.get $reg_idx) (local.get $ea)))
    )
    ;; 5. Relaxed-SIMD bounds containment check + physical RAM limit
    (@metadata.code.branch_hint "\00")
    (if (i32.or
          (i32.eqz (call $simd_check_bounds
            (struct.get $cap $base (local.get $c))
            (struct.get $cap $top (local.get $c))
            (local.get $ea)
            (local.get $width)))
          (i64.gt_u (i64.add (local.get $ea) (local.get $width)) (global.get $RAM_BYTES)))
      (then (throw $cheri_trap (i32.const 4) (local.get $reg_idx) (local.get $ea)))
    )
  )

  ;; ==========================================================================
  ;; 16 CHERI-RISC-V Instruction Handlers
  ;; ==========================================================================

  ;; 0: CSetBounds cd, cs1, len (imm or cs2.addr if imm < 0)
  ;; Applies CHERI Concentrate compressed-bounds rounding & enforces monotonicity!
  (func $op_csetbounds (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $src (ref $cap))
    (local $len i64)
    (local $e i32)
    (local $mask i64)
    (local $nb i64)
    (local $nt i64)
    (local $tag i32)

    (local.set $src (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (local.set $len (struct.get $instr $imm (local.get $ins)))
    (if (i64.lt_s (local.get $len) (i64.const 0))
      (then (local.set $len (struct.get $cap $addr (call $read_reg (local.get $cpu) (struct.get $instr $cs2 (local.get $ins))))))
    )

    (local.set $e (call $calc_bounds_exp (local.get $len)))
    (local.set $mask (i64.sub (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $e))) (i64.const 1)))
    ;; Compressed base rounds down to 2^E, compressed top rounds up to 2^E
    (local.set $nb (i64.and (struct.get $cap $addr (local.get $src)) (i64.xor (local.get $mask) (i64.const -1))))
    (local.set $nt (i64.and (i64.add (i64.add (struct.get $cap $addr (local.get $src)) (local.get $len)) (local.get $mask)) (i64.xor (local.get $mask) (i64.const -1))))

    ;; Monotonicity + tag + unsealed check: tag survives ONLY if parent valid, unsealed, and [nb, nt] subset of [src.base, src.top]
    (local.set $tag (struct.get $cap $tag (local.get $src)))
    (@metadata.code.branch_hint "\00")
    (if (i32.or
          (i32.ne (struct.get $cap $otype (local.get $src)) (i32.const 0))
          (i32.or
            (i64.lt_s (local.get $nb) (struct.get $cap $base (local.get $src)))
            (i64.gt_s (local.get $nt) (struct.get $cap $top (local.get $src)))))
      (then
        (local.set $tag (i32.const 0))
        (struct.set $cpu $tag_clears (local.get $cpu) (i32.add (struct.get $cpu $tag_clears (local.get $cpu)) (i32.const 1)))
      )
    )

    (call $write_reg (local.get $cpu) (struct.get $instr $cd (local.get $ins))
      (struct.new $cap
        (local.get $nb)
        (local.get $nt)
        (struct.get $cap $addr (local.get $src))
        (struct.get $cap $perms (local.get $src))
        (i32.const 0)
        (local.get $tag)
        (local.get $e)
      )
    )
    (i32.const 0)
  )

  ;; 1: CSetBoundsExact cd, cs1, imm (tag cleared if rounding was required!)
  (func $op_csetboundsexact (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $src (ref $cap))
    (local $len i64)
    (local $e i32)
    (local $mask i64)
    (local $nb i64)
    (local $nt i64)
    (local $tag i32)

    (local.set $src (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (local.set $len (struct.get $instr $imm (local.get $ins)))
    (local.set $e (call $calc_bounds_exp (local.get $len)))
    (local.set $mask (i64.sub (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $e))) (i64.const 1)))
    (local.set $nb (struct.get $cap $addr (local.get $src)))
    (local.set $nt (i64.add (local.get $nb) (local.get $len)))

    (local.set $tag (struct.get $cap $tag (local.get $src)))
    ;; Must be exact (low E bits of nb and nt == 0) AND monotonic AND unsealed
    (@metadata.code.branch_hint "\00")
    (if (i32.or
          (i32.or
            (i32.ne (struct.get $cap $otype (local.get $src)) (i32.const 0))
            (i64.ne (i64.and (i64.or (local.get $nb) (local.get $nt)) (local.get $mask)) (i64.const 0)))
          (i32.or
            (i64.lt_s (local.get $nb) (struct.get $cap $base (local.get $src)))
            (i64.gt_s (local.get $nt) (struct.get $cap $top (local.get $src)))))
      (then
        (local.set $tag (i32.const 0))
        (struct.set $cpu $tag_clears (local.get $cpu) (i32.add (struct.get $cpu $tag_clears (local.get $cpu)) (i32.const 1)))
      )
    )

    (call $write_reg (local.get $cpu) (struct.get $instr $cd (local.get $ins))
      (struct.new $cap (local.get $nb) (local.get $nt) (local.get $nb) (struct.get $cap $perms (local.get $src)) (i32.const 0) (local.get $tag) (local.get $e))
    )
    (i32.const 0)
  )

  ;; 2: CAndPerm cd, cs1, mask (monotonic permission reduction)
  (func $op_candperm (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $src (ref $cap))
    (local $tag i32)
    (local.set $src (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (local.set $tag (struct.get $cap $tag (local.get $src)))
    (if (i32.ne (struct.get $cap $otype (local.get $src)) (i32.const 0))
      (then
        (local.set $tag (i32.const 0))
        (struct.set $cpu $tag_clears (local.get $cpu) (i32.add (struct.get $cpu $tag_clears (local.get $cpu)) (i32.const 1)))
      )
    )
    (call $write_reg (local.get $cpu) (struct.get $instr $cd (local.get $ins))
      (struct.new $cap
        (struct.get $cap $base (local.get $src))
        (struct.get $cap $top (local.get $src))
        (struct.get $cap $addr (local.get $src))
        (i32.and (struct.get $cap $perms (local.get $src)) (i32.wrap_i64 (struct.get $instr $imm (local.get $ins))))
        (struct.get $cap $otype (local.get $src))
        (local.get $tag)
        (struct.get $cap $exp (local.get $src))
      )
    )
    (i32.const 0)
  )

  ;; 3: CIncOffset cd, cs1, delta (imm + cs2.addr if cs2 != 0), checking representability
  (func $op_cincoffset (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $src (ref $cap))
    (local $delta i64)
    (local $na i64)
    (local $rep_pad i64)
    (local $tag i32)

    (local.set $src (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (local.set $delta (struct.get $instr $imm (local.get $ins)))
    (if (i32.ne (struct.get $instr $cs2 (local.get $ins)) (i32.const 0))
      (then
        (local.set $delta (i64.add (local.get $delta)
          (struct.get $cap $addr (call $read_reg (local.get $cpu) (struct.get $instr $cs2 (local.get $ins))))))
      )
    )
    (local.set $na (i64.add (struct.get $cap $addr (local.get $src)) (local.get $delta)))
    ;; Representable window around [base, top] scales with 2^(E+8)
    (local.set $rep_pad (i64.shl (i64.const 256) (i64.extend_i32_u (struct.get $cap $exp (local.get $src)))))
    (local.set $tag (struct.get $cap $tag (local.get $src)))
    (@metadata.code.branch_hint "\00")
    (if (i32.or
          (i32.ne (struct.get $cap $otype (local.get $src)) (i32.const 0))
          (i32.or
            (i64.lt_s (local.get $na) (i64.sub (struct.get $cap $base (local.get $src)) (local.get $rep_pad)))
            (i64.gt_s (local.get $na) (i64.add (struct.get $cap $top (local.get $src)) (local.get $rep_pad)))))
      (then
        (local.set $tag (i32.const 0))
        (struct.set $cpu $tag_clears (local.get $cpu) (i32.add (struct.get $cpu $tag_clears (local.get $cpu)) (i32.const 1)))
      )
    )
    (call $write_reg (local.get $cpu) (struct.get $instr $cd (local.get $ins))
      (struct.new $cap
        (struct.get $cap $base (local.get $src))
        (struct.get $cap $top (local.get $src))
        (local.get $na)
        (struct.get $cap $perms (local.get $src))
        (struct.get $cap $otype (local.get $src))
        (local.get $tag)
        (struct.get $cap $exp (local.get $src))
      )
    )
    (i32.const 0)
  )

  ;; 4: CSeal cd, cs1, cs2 (seal cs1 using authority cap cs2 with PERM_SEAL)
  (func $op_cseal (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $c1 (ref $cap))
    (local $c2 (ref $cap))
    (local $ot i64)
    (local.set $c1 (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (local.set $c2 (call $read_reg (local.get $cpu) (struct.get $instr $cs2 (local.get $ins))))
    (local.set $ot (struct.get $cap $addr (local.get $c2)))

    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.eqz (struct.get $cap $tag (local.get $c1))) (i32.eqz (struct.get $cap $tag (local.get $c2))))
      (then (throw $cheri_trap (i32.const 1) (struct.get $instr $cs2 (local.get $ins)) (local.get $ot)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.ne (struct.get $cap $otype (local.get $c1)) (i32.const 0))
                (i32.ne (struct.get $cap $otype (local.get $c2)) (i32.const 0)))
      (then (throw $cheri_trap (i32.const 2) (struct.get $instr $cs1 (local.get $ins)) (local.get $ot)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (i32.and (struct.get $cap $perms (local.get $c2)) (global.get $PERM_SEAL)))
      (then (throw $cheri_trap (i32.const 3) (struct.get $instr $cs2 (local.get $ins)) (local.get $ot)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.or
          (i32.eqz (call $simd_check_bounds (struct.get $cap $base (local.get $c2)) (struct.get $cap $top (local.get $c2)) (local.get $ot) (i64.const 1)))
          (i64.lt_s (local.get $ot) (i64.const 2)))
      (then (throw $cheri_trap (i32.const 4) (struct.get $instr $cs2 (local.get $ins)) (local.get $ot)))
    )

    (struct.set $cpu $seal_ops (local.get $cpu) (i32.add (struct.get $cpu $seal_ops (local.get $cpu)) (i32.const 1)))
    (call $write_reg (local.get $cpu) (struct.get $instr $cd (local.get $ins))
      (struct.new $cap
        (struct.get $cap $base (local.get $c1))
        (struct.get $cap $top (local.get $c1))
        (struct.get $cap $addr (local.get $c1))
        (struct.get $cap $perms (local.get $c1))
        (i32.wrap_i64 (local.get $ot))
        (i32.const 1)
        (struct.get $cap $exp (local.get $c1))
      )
    )
    (i32.const 0)
  )

  ;; 5: CUnseal cd, cs1, cs2 (unseal cs1 using authority cap cs2 with PERM_UNSEAL)
  (func $op_cunseal (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $c1 (ref $cap))
    (local $c2 (ref $cap))
    (local $ot i64)
    (local.set $c1 (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (local.set $c2 (call $read_reg (local.get $cpu) (struct.get $instr $cs2 (local.get $ins))))
    (local.set $ot (struct.get $cap $addr (local.get $c2)))

    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.eqz (struct.get $cap $tag (local.get $c1))) (i32.eqz (struct.get $cap $tag (local.get $c2))))
      (then (throw $cheri_trap (i32.const 1) (struct.get $instr $cs1 (local.get $ins)) (local.get $ot)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (i32.and (struct.get $cap $perms (local.get $c2)) (global.get $PERM_UNSEAL)))
      (then (throw $cheri_trap (i32.const 3) (struct.get $instr $cs2 (local.get $ins)) (local.get $ot)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (struct.get $cap $otype (local.get $c1)) (i32.wrap_i64 (local.get $ot)))
      (then (throw $cheri_trap (i32.const 6) (struct.get $instr $cs1 (local.get $ins)) (local.get $ot)))
    )

    (struct.set $cpu $seal_ops (local.get $cpu) (i32.add (struct.get $cpu $seal_ops (local.get $cpu)) (i32.const 1)))
    (call $write_reg (local.get $cpu) (struct.get $instr $cd (local.get $ins))
      (struct.new $cap
        (struct.get $cap $base (local.get $c1))
        (struct.get $cap $top (local.get $c1))
        (struct.get $cap $addr (local.get $c1))
        (struct.get $cap $perms (local.get $c1))
        (i32.const 0)
        (i32.const 1)
        (struct.get $cap $exp (local.get $c1))
      )
    )
    (i32.const 0)
  )

  ;; 6: CSealEntry cd, cs1 (creates sentry otype=1 capability from executable cs1)
  (func $op_csealentry (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $c1 (ref $cap))
    (local.set $c1 (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (struct.get $cap $tag (local.get $c1)))
      (then (throw $cheri_trap (i32.const 1) (struct.get $instr $cs1 (local.get $ins)) (struct.get $cap $addr (local.get $c1))))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (struct.get $cap $otype (local.get $c1)) (i32.const 0))
      (then (throw $cheri_trap (i32.const 2) (struct.get $instr $cs1 (local.get $ins)) (struct.get $cap $addr (local.get $c1))))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (i32.and (struct.get $cap $perms (local.get $c1)) (global.get $PERM_EXEC)))
      (then (throw $cheri_trap (i32.const 3) (struct.get $instr $cs1 (local.get $ins)) (struct.get $cap $addr (local.get $c1))))
    )
    (struct.set $cpu $seal_ops (local.get $cpu) (i32.add (struct.get $cpu $seal_ops (local.get $cpu)) (i32.const 1)))
    (call $write_reg (local.get $cpu) (struct.get $instr $cd (local.get $ins))
      (struct.new $cap
        (struct.get $cap $base (local.get $c1))
        (struct.get $cap $top (local.get $c1))
        (struct.get $cap $addr (local.get $c1))
        (struct.get $cap $perms (local.get $c1))
        (i32.const 1) ;; sentry otype
        (i32.const 1)
        (struct.get $cap $exp (local.get $c1))
      )
    )
    (i32.const 0)
  )

  ;; 7: CInvoke cs1(code), cs2(data) -> atomic compartment transition (PCC, c31)
  (func $op_cinvoke (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $code (ref $cap))
    (local $data (ref $cap))
    (local $ot i32)
    (local.set $code (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (local.set $data (call $read_reg (local.get $cpu) (struct.get $instr $cs2 (local.get $ins))))

    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.eqz (struct.get $cap $tag (local.get $code))) (i32.eqz (struct.get $cap $tag (local.get $data))))
      (then (throw $cheri_trap (i32.const 1) (struct.get $instr $cs1 (local.get $ins)) (struct.get $cap $addr (local.get $code))))
    )
    (local.set $ot (struct.get $cap $otype (local.get $code)))
    ;; Both must be sealed with matching non-sentry otype >= 2
    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.lt_s (local.get $ot) (i32.const 2))
                (i32.ne (local.get $ot) (struct.get $cap $otype (local.get $data))))
      (then (throw $cheri_trap (i32.const 6) (struct.get $instr $cs1 (local.get $ins)) (i64.extend_i32_u (local.get $ot))))
    )
    ;; code must have PERM_EXEC, data must NOT have PERM_EXEC
    (@metadata.code.branch_hint "\00")
    (if (i32.or
          (i32.eqz (i32.and (struct.get $cap $perms (local.get $code)) (global.get $PERM_EXEC)))
          (i32.ne (i32.and (struct.get $cap $perms (local.get $data)) (global.get $PERM_EXEC)) (i32.const 0)))
      (then (throw $cheri_trap (i32.const 3) (struct.get $instr $cs1 (local.get $ins)) (struct.get $cap $addr (local.get $code))))
    )
    ;; code.addr must be in [code.base, code.top)
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (call $simd_check_bounds (struct.get $cap $base (local.get $code)) (struct.get $cap $top (local.get $code)) (struct.get $cap $addr (local.get $code)) (i64.const 1)))
      (then (throw $cheri_trap (i32.const 4) (struct.get $instr $cs1 (local.get $ins)) (struct.get $cap $addr (local.get $code))))
    )

    ;; Atomically unseal code -> PCC and data -> c31 (IDC)
    (struct.set $cpu $seal_ops (local.get $cpu) (i32.add (struct.get $cpu $seal_ops (local.get $cpu)) (i32.const 1)))
    (struct.set $cpu $pcc (local.get $cpu)
      (struct.new $cap
        (struct.get $cap $base (local.get $code))
        (struct.get $cap $top (local.get $code))
        (struct.get $cap $addr (local.get $code))
        (struct.get $cap $perms (local.get $code))
        (i32.const 0)
        (i32.const 1)
        (struct.get $cap $exp (local.get $code))
      )
    )
    (call $write_reg (local.get $cpu) (i32.const 31)
      (struct.new $cap
        (struct.get $cap $base (local.get $data))
        (struct.get $cap $top (local.get $data))
        (struct.get $cap $addr (local.get $data))
        (struct.get $cap $perms (local.get $data))
        (i32.const 0)
        (i32.const 1)
        (struct.get $cap $exp (local.get $data))
      )
    )
    (i32.const 1) ;; PCC jumped!
  )

  ;; 8: CJALR cd, cs1 (unseals sentry otype=1 or jumps to unsealed exec cap, writes return sentry into cd)
  (func $op_cjalr (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $tgt (ref $cap))
    (local $pcc (ref $cap))
    (local $ot i32)
    (local.set $tgt (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (local.set $pcc (struct.get $cpu $pcc (local.get $cpu)))

    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (struct.get $cap $tag (local.get $tgt)))
      (then (throw $cheri_trap (i32.const 1) (struct.get $instr $cs1 (local.get $ins)) (struct.get $cap $addr (local.get $tgt))))
    )
    (local.set $ot (struct.get $cap $otype (local.get $tgt)))
    ;; Only unsealed (0) or sentry (1) allowed for CJALR
    (@metadata.code.branch_hint "\00")
    (if (i32.gt_u (local.get $ot) (i32.const 1))
      (then (throw $cheri_trap (i32.const 2) (struct.get $instr $cs1 (local.get $ins)) (struct.get $cap $addr (local.get $tgt))))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (i32.and (struct.get $cap $perms (local.get $tgt)) (global.get $PERM_EXEC)))
      (then (throw $cheri_trap (i32.const 3) (struct.get $instr $cs1 (local.get $ins)) (struct.get $cap $addr (local.get $tgt))))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (call $simd_check_bounds (struct.get $cap $base (local.get $tgt)) (struct.get $cap $top (local.get $tgt)) (struct.get $cap $addr (local.get $tgt)) (i64.const 1)))
      (then (throw $cheri_trap (i32.const 4) (struct.get $instr $cs1 (local.get $ins)) (struct.get $cap $addr (local.get $tgt))))
    )

    ;; Save return sentry (PCC.addr + 1, otype=1) in cd
    (call $write_reg (local.get $cpu) (struct.get $instr $cd (local.get $ins))
      (struct.new $cap
        (struct.get $cap $base (local.get $pcc))
        (struct.get $cap $top (local.get $pcc))
        (i64.add (struct.get $cap $addr (local.get $pcc)) (i64.const 1))
        (struct.get $cap $perms (local.get $pcc))
        (i32.const 1)
        (i32.const 1)
        (struct.get $cap $exp (local.get $pcc))
      )
    )
    ;; Set unsealed target as new PCC
    (struct.set $cpu $pcc (local.get $cpu)
      (struct.new $cap
        (struct.get $cap $base (local.get $tgt))
        (struct.get $cap $top (local.get $tgt))
        (struct.get $cap $addr (local.get $tgt))
        (struct.get $cap $perms (local.get $tgt))
        (i32.const 0)
        (i32.const 1)
        (struct.get $cap $exp (local.get $tgt))
      )
    )
    (i32.const 1)
  )

  ;; 9: CLD cd, imm(cs1) — capability-checked 64-bit word load
  (func $op_cld (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $auth (ref $cap))
    (local $ea i64)
    (local $val i64)
    (local.set $auth (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (local.set $ea (i64.add (struct.get $cap $addr (local.get $auth)) (struct.get $instr $imm (local.get $ins))))
    (call $authorize_mem (local.get $auth) (struct.get $instr $cs1 (local.get $ins)) (local.get $ea) (i64.const 8) (global.get $PERM_LOAD) (i64.const 7))

    (local.set $val (array.get $i64_arr (struct.get $cpu $ram_w (local.get $cpu)) (i32.wrap_i64 (i64.shr_u (local.get $ea) (i64.const 3)))))
    (call $write_reg (local.get $cpu) (struct.get $instr $cd (local.get $ins))
      (struct.new $cap (i64.const 0) (i64.const 0) (local.get $val) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0))
    )
    (struct.set $cpu $checksum (local.get $cpu) (call $fnv_mix (struct.get $cpu $checksum (local.get $cpu)) (local.get $val)))
    (i32.const 0)
  )

  ;; 10: CSD cs2, imm(cs1) — capability-checked 64-bit word store (CLEARS 16B capability tag!)
  (func $op_csd (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $auth (ref $cap))
    (local $src (ref $cap))
    (local $ea i64)
    (local $gidx i32)
    (local.set $auth (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (local.set $src (call $read_reg (local.get $cpu) (struct.get $instr $cs2 (local.get $ins))))
    (local.set $ea (i64.add (struct.get $cap $addr (local.get $auth)) (struct.get $instr $imm (local.get $ins))))
    (call $authorize_mem (local.get $auth) (struct.get $instr $cs1 (local.get $ins)) (local.get $ea) (i64.const 8) (global.get $PERM_STORE) (i64.const 7))

    (array.set $i64_arr (struct.get $cpu $ram_w (local.get $cpu))
      (i32.wrap_i64 (i64.shr_u (local.get $ea) (i64.const 3)))
      (struct.get $cap $addr (local.get $src))
    )
    ;; CRITICAL CHERI INVARIANT: raw integer store clears hardware capability tag for this 16B granule!
    (local.set $gidx (i32.wrap_i64 (i64.shr_u (local.get $ea) (i64.const 4))))
    (if (i32.ne (array.get $i32_arr (struct.get $cpu $ram_t (local.get $cpu)) (local.get $gidx)) (i32.const 0))
      (then
        (array.set $i32_arr (struct.get $cpu $ram_t (local.get $cpu)) (local.get $gidx) (i32.const 0))
        (struct.set $cpu $tag_clears (local.get $cpu) (i32.add (struct.get $cpu $tag_clears (local.get $cpu)) (i32.const 1)))
      )
    )
    (i32.const 0)
  )

  ;; 11: CLC cd, imm(cs1) — capability-checked 128-bit capability load with tag propagation
  (func $op_clc (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $auth (ref $cap))
    (local $ea i64)
    (local $gidx i32)
    (local $loaded (ref $cap))
    (local $hw_tag i32)
    (local $final_tag i32)
    (local.set $auth (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (local.set $ea (i64.add (struct.get $cap $addr (local.get $auth)) (struct.get $instr $imm (local.get $ins))))
    (call $authorize_mem (local.get $auth) (struct.get $instr $cs1 (local.get $ins)) (local.get $ea) (i64.const 16) (global.get $PERM_LOAD) (i64.const 15))

    (local.set $gidx (i32.wrap_i64 (i64.shr_u (local.get $ea) (i64.const 4))))
    (local.set $hw_tag (array.get $i32_arr (struct.get $cpu $ram_t (local.get $cpu)) (local.get $gidx)))
    ;; Tag propagates ONLY if hardware tag bit is 1 AND authorizing cap has PERM_LOAD_CAP!
    (local.set $final_tag
      (i32.and
        (local.get $hw_tag)
        (i32.ne (i32.and (struct.get $cap $perms (local.get $auth)) (global.get $PERM_LOAD_CAP)) (i32.const 0))
      )
    )
    (if (i32.and (i32.eq (local.get $hw_tag) (i32.const 1)) (i32.eqz (local.get $final_tag)))
      (then
        (struct.set $cpu $tag_clears (local.get $cpu) (i32.add (struct.get $cpu $tag_clears (local.get $cpu)) (i32.const 1)))
      )
    )

    (block $have_cap (result (ref $cap))
      (br_on_non_null $have_cap (array.get $cap_opt_arr (struct.get $cpu $ram_c (local.get $cpu)) (local.get $gidx)))
      (call $null_cap)
    )
    (local.set $loaded)
    (call $write_reg (local.get $cpu) (struct.get $instr $cd (local.get $ins))
      (struct.new $cap
        (struct.get $cap $base (local.get $loaded))
        (struct.get $cap $top (local.get $loaded))
        (struct.get $cap $addr (local.get $loaded))
        (struct.get $cap $perms (local.get $loaded))
        (struct.get $cap $otype (local.get $loaded))
        (i32.and (struct.get $cap $tag (local.get $loaded)) (local.get $final_tag))
        (struct.get $cap $exp (local.get $loaded))
      )
    )
    (i32.const 0)
  )

  ;; 12: CSC cs2, imm(cs1) — capability-checked 128-bit capability store
  (func $op_csc (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $auth (ref $cap))
    (local $val (ref $cap))
    (local $ea i64)
    (local $gidx i32)
    (local $req_perm i32)
    (local.set $auth (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins))))
    (local.set $val (call $read_reg (local.get $cpu) (struct.get $instr $cs2 (local.get $ins))))
    (local.set $ea (i64.add (struct.get $cap $addr (local.get $auth)) (struct.get $instr $imm (local.get $ins))))

    ;; Storing a tagged capability requires PERM_STORE | PERM_STORE_CAP
    (local.set $req_perm (global.get $PERM_STORE))
    (if (i32.ne (struct.get $cap $tag (local.get $val)) (i32.const 0))
      (then (local.set $req_perm (i32.or (local.get $req_perm) (global.get $PERM_STORE_CAP))))
    )
    (call $authorize_mem (local.get $auth) (struct.get $instr $cs1 (local.get $ins)) (local.get $ea) (i64.const 16) (local.get $req_perm) (i64.const 15))

    (local.set $gidx (i32.wrap_i64 (i64.shr_u (local.get $ea) (i64.const 4))))
    (array.set $cap_opt_arr (struct.get $cpu $ram_c (local.get $cpu)) (local.get $gidx) (local.get $val))
    (array.set $i32_arr (struct.get $cpu $ram_t (local.get $cpu)) (local.get $gidx) (struct.get $cap $tag (local.get $val)))
    (array.set $i64_arr (struct.get $cpu $ram_w (local.get $cpu)) (i32.shl (local.get $gidx) (i32.const 1)) (struct.get $cap $addr (local.get $val)))
    (i32.const 0)
  )

  ;; 13: CADDI cd, cs1, cs2, imm — scalar integer ALU on address fields (untagged result)
  (func $op_caddi (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $a i64)
    (local $b i64)
    (local $res i64)
    (local.set $a (struct.get $cap $addr (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins)))))
    (local.set $b (struct.get $cap $addr (call $read_reg (local.get $cpu) (struct.get $instr $cs2 (local.get $ins)))))
    (local.set $res (i64.add (i64.add (local.get $a) (local.get $b)) (struct.get $instr $imm (local.get $ins))))
    (call $write_reg (local.get $cpu) (struct.get $instr $cd (local.get $ins))
      (struct.new $cap (i64.const 0) (i64.const 0) (local.get $res) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0))
    )
    (i32.const 0)
  )

  ;; 14: CBNE cs1, cs2, target_pc — conditional branch within PCC bounds
  (func $op_cbne (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $a i64)
    (local $b i64)
    (local $pcc (ref $cap))
    (local $tgt i64)
    (local.set $a (struct.get $cap $addr (call $read_reg (local.get $cpu) (struct.get $instr $cs1 (local.get $ins)))))
    (local.set $b (struct.get $cap $addr (call $read_reg (local.get $cpu) (struct.get $instr $cs2 (local.get $ins)))))
    (if (i64.ne (local.get $a) (local.get $b))
      (then
        (local.set $pcc (struct.get $cpu $pcc (local.get $cpu)))
        (local.set $tgt (struct.get $instr $imm (local.get $ins)))
        (@metadata.code.branch_hint "\00")
        (if (i32.eqz (call $simd_check_bounds (struct.get $cap $base (local.get $pcc)) (struct.get $cap $top (local.get $pcc)) (local.get $tgt) (i64.const 1)))
          (then (throw $cheri_trap (i32.const 4) (i32.const 32) (local.get $tgt)))
        )
        (struct.set $cpu $pcc (local.get $cpu)
          (struct.new $cap
            (struct.get $cap $base (local.get $pcc))
            (struct.get $cap $top (local.get $pcc))
            (local.get $tgt)
            (struct.get $cap $perms (local.get $pcc))
            (i32.const 0)
            (i32.const 1)
            (struct.get $cap $exp (local.get $pcc))
          )
        )
        (return (i32.const 1))
      )
    )
    (i32.const 0)
  )

  ;; 15: CTagAudit — Relaxed-SIMD register-file & tagged-RAM integrity digest
  (func $op_ctagaudit (type $op_fn)
    (param $cpu (ref $cpu)) (param $ins (ref $instr)) (result i32)
    (local $i i32)
    (local $c (ref $cap))
    (local $acc v128)
    (local $v v128)
    (local $swiz v128)
    (local $perm v128)
    (local $mask v128)
    (local $digest i64)

    ;; Stage 32 capability register summaries into linear memory (32 x 16B = 512B)
    (local.set $i (i32.const 0))
    (block $stage_done
      (loop $stage_lp
        (br_if $stage_done (i32.ge_u (local.get $i) (i32.const 32)))
        (local.set $c (call $read_reg (local.get $cpu) (local.get $i)))
        (i64.store (i32.shl (local.get $i) (i32.const 4))
          (i64.xor (struct.get $cap $addr (local.get $c)) (i64.sub (struct.get $cap $top (local.get $c)) (struct.get $cap $base (local.get $c)))))
        (i32.store (i32.add (i32.shl (local.get $i) (i32.const 4)) (i32.const 8))
          (i32.or (i32.shl (struct.get $cap $perms (local.get $c)) (i32.const 16))
                  (i32.or (i32.shl (struct.get $cap $otype (local.get $c)) (i32.const 4)) (struct.get $cap $tag (local.get $c)))))
        (i32.store (i32.add (i32.shl (local.get $i) (i32.const 4)) (i32.const 12))
          (i32.add (struct.get $cap $exp (local.get $c))
                   (array.get $i32_arr (struct.get $cpu $ram_t (local.get $cpu)) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $stage_lp)
      )
    )

    ;; Fold staged capabilities with Wasm 3.0 Relaxed SIMD (swizzle + laneselect)
    (local.set $perm (v128.const i8x16 1 0 3 2 5 4 7 6 9 8 11 10 13 12 15 14))
    (local.set $acc (v128.const i64x2 0x9e3779b97f4a7c15 0xbf58476d1ce4e5b9))
    (local.set $i (i32.const 0))
    (block $vec_done
      (loop $vec_lp
        (br_if $vec_done (i32.ge_u (local.get $i) (i32.const 32)))
        (local.set $v (v128.load (i32.shl (local.get $i) (i32.const 4))))
        (local.set $swiz (i8x16.relaxed_swizzle (local.get $v) (local.get $perm)))
        (local.set $mask (i32x4.gt_u (local.get $swiz) (local.get $acc)))
        (local.set $acc
          (v128.xor
            (i32x4.relaxed_laneselect (local.get $swiz) (local.get $acc) (local.get $mask))
            (i64x2.add (local.get $v) (i64x2.splat (i64.extend_i32_u (local.get $i))))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $vec_lp)
      )
    )

    (local.set $digest (i64.xor (i64x2.extract_lane 0 (local.get $acc)) (i64x2.extract_lane 1 (local.get $acc))))
    (struct.set $cpu $checksum (local.get $cpu) (call $fnv_mix (struct.get $cpu $checksum (local.get $cpu)) (local.get $digest)))
    (i32.const 0)
  )

  ;; ==========================================================================
  ;; Tail-Recursive Fetch-Decode-Execute Loop with Architectural CHERI Traps
  ;; ==========================================================================
  (func $exec_loop (param $cpu (ref $cpu)) (param $budget i32)
    (local $pcc (ref $cap))
    (local $pc i32)
    (local $ins (ref $instr))
    (local $fn (ref $op_fn))
    (local $jumped i32)
    (local $cause i32)
    (local $reg i32)
    (local $faddr i64)

    (if (i32.le_s (local.get $budget) (i32.const 0))
      (then (return))
    )
    (local.set $pcc (struct.get $cpu $pcc (local.get $cpu)))
    (local.set $pc (i32.wrap_i64 (struct.get $cap $addr (local.get $pcc))))

    ;; Halt when PC reaches end of program
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $pc) (struct.get $cpu $prog_len (local.get $cpu)))
      (then (return))
    )

    ;; Fetch & Execute inside try_table catching $cheri_trap
    (block $after_step
      (block $on_trap (result i32 i32 i64)
        (try_table (catch $cheri_trap $on_trap)
          ;; Instruction fetch check on PCC (tag, unsealed, PERM_EXEC, bounds)
          (@metadata.code.branch_hint "\00")
          (if (i32.or
                (i32.eqz (struct.get $cap $tag (local.get $pcc)))
                (i32.or
                  (i32.ne (struct.get $cap $otype (local.get $pcc)) (i32.const 0))
                  (i32.eqz (i32.and (struct.get $cap $perms (local.get $pcc)) (global.get $PERM_EXEC)))))
            (then (throw $cheri_trap (i32.const 3) (i32.const 32) (struct.get $cap $addr (local.get $pcc))))
          )
          (@metadata.code.branch_hint "\00")
          (if (i32.eqz (call $simd_check_bounds (struct.get $cap $base (local.get $pcc)) (struct.get $cap $top (local.get $pcc)) (struct.get $cap $addr (local.get $pcc)) (i64.const 1)))
            (then (throw $cheri_trap (i32.const 4) (i32.const 32) (struct.get $cap $addr (local.get $pcc))))
          )

          (local.set $ins (ref.as_non_null (array.get $instr_arr (struct.get $cpu $prog (local.get $cpu)) (local.get $pc))))
          (local.set $fn (ref.as_non_null (table.get $op_table (struct.get $instr $op (local.get $ins)))))
          (local.set $jumped (call_ref $op_fn (local.get $cpu) (local.get $ins) (local.get $fn)))
          (struct.set $cpu $insns (local.get $cpu) (i32.add (struct.get $cpu $insns (local.get $cpu)) (i32.const 1)))

          ;; Advance PCC if instruction did not perform a jump/invoke
          (@metadata.code.branch_hint "\01")
          (if (i32.eqz (local.get $jumped))
            (then
              (local.set $pcc (struct.get $cpu $pcc (local.get $cpu)))
              (struct.set $cpu $pcc (local.get $cpu)
                (struct.new $cap
                  (struct.get $cap $base (local.get $pcc))
                  (struct.get $cap $top (local.get $pcc))
                  (i64.add (struct.get $cap $addr (local.get $pcc)) (i64.const 1))
                  (struct.get $cap $perms (local.get $pcc))
                  (i32.const 0)
                  (i32.const 1)
                  (struct.get $cap $exp (local.get $pcc))
                )
              )
            )
          )
          (br $after_step)
        )
        (unreachable)
      )
      ;; Architectural CHERI Trap Handler: log cause/reg/addr and skip faulting instruction
      (local.set $faddr)
      (local.set $reg)
      (local.set $cause)
      (struct.set $cpu $traps (local.get $cpu) (i32.add (struct.get $cpu $traps (local.get $cpu)) (i32.const 1)))
      (struct.set $cpu $checksum (local.get $cpu)
        (call $fnv_mix
          (struct.get $cpu $checksum (local.get $cpu))
          (i64.xor
            (i64.shl (i64.extend_i32_u (local.get $cause)) (i64.const 48))
            (i64.xor (i64.shl (i64.extend_i32_u (local.get $reg)) (i64.const 32)) (local.get $faddr)))))
      (local.set $pcc (struct.get $cpu $pcc (local.get $cpu)))
      (struct.set $cpu $pcc (local.get $cpu)
        (struct.new $cap
          (struct.get $cap $base (local.get $pcc))
          (struct.get $cap $top (local.get $pcc))
          (i64.add (struct.get $cap $addr (local.get $pcc)) (i64.const 1))
          (struct.get $cap $perms (local.get $pcc))
          (i32.const 0)
          (i32.const 1)
          (struct.get $cap $exp (local.get $pcc))
        )
      )
    )

    ;; Tail-recursive dispatch to next instruction!
    (return_call $exec_loop (local.get $cpu) (i32.sub (local.get $budget) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; Program Assembler: Builds Multi-Compartment CHERI-RISC-V Test Program
  ;; ==========================================================================
  (func $emit (param $p (ref $instr_arr)) (param $idx i32) (param $op i32) (param $cd i32) (param $cs1 i32) (param $cs2 i32) (param $imm i64)
    (array.set $instr_arr (local.get $p) (local.get $idx)
      (struct.new $instr (local.get $op) (local.get $cd) (local.get $cs1) (local.get $cs2) (local.get $imm)))
  )

  (func $build_program (param $round i32) (result (ref $instr_arr) i32)
    (local $p (ref $instr_arr))
    (local $seed i64)
    (local $buf_off i64)
    (local.set $p (array.new_default $instr_arr (i32.const 80)))
    (local.set $seed (i64.add (i64.const 100) (i64.mul (i64.extend_i32_u (local.get $round)) (i64.const 37))))
    (local.set $buf_off (i64.shl (i64.and (i64.extend_i32_u (local.get $round)) (i64.const 7)) (i64.const 5))) ;; 0..224 step 32

    ;; --- Phase 1: Capability Derivation, Bounds Compression & Bounded Loop ---
    ;; c1 = root RAM cap [0, 4096], c2 = root code cap [0, 80], c3 = sealing authority [2, 200]
    ;; 0: CIncOffset c4, c1, buf_off + 256
    (call $emit (local.get $p) (i32.const 0) (i32.const 3) (i32.const 4) (i32.const 1) (i32.const 0) (i64.add (local.get $buf_off) (i64.const 256)))
    ;; 1: CSetBoundsExact c4, c4, 128   (exact 128B buffer)
    (call $emit (local.get $p) (i32.const 1) (i32.const 1) (i32.const 4) (i32.const 4) (i32.const 0) (i64.const 128))
    ;; 2: CAndPerm c5, c4, PERM_RW_DATA (data-only cap, no cap load/store)
    (call $emit (local.get $p) (i32.const 2) (i32.const 2) (i32.const 5) (i32.const 4) (i32.const 0) (i64.extend_i32_u (global.get $PERM_RW_DATA)))
    ;; 3: CADDI c6, c0, c0, 0           (loop counter i = 0)
    (call $emit (local.get $p) (i32.const 3) (i32.const 13) (i32.const 6) (i32.const 0) (i32.const 0) (i64.const 0))
    ;; 4: CADDI c7, c0, c0, 128         (loop limit = 128 bytes, step 8)
    (call $emit (local.get $p) (i32.const 4) (i32.const 13) (i32.const 7) (i32.const 0) (i32.const 0) (i64.const 128))
    ;; 5: CADDI c8, c0, c0, seed        (accumulator value)
    (call $emit (local.get $p) (i32.const 5) (i32.const 13) (i32.const 8) (i32.const 0) (i32.const 0) (local.get $seed))
    ;; Loop [6..11]: write & read 16 x 8B words inside bounded c5!
    ;; 6: CIncOffset c9, c5, c6
    (call $emit (local.get $p) (i32.const 6) (i32.const 3) (i32.const 9) (i32.const 5) (i32.const 6) (i64.const 0))
    ;; 7: CSD c8, 0(c9)
    (call $emit (local.get $p) (i32.const 7) (i32.const 10) (i32.const 0) (i32.const 9) (i32.const 8) (i64.const 0))
    ;; 8: CLD c10, 0(c9)
    (call $emit (local.get $p) (i32.const 8) (i32.const 9) (i32.const 10) (i32.const 9) (i32.const 0) (i64.const 0))
    ;; 9: CADDI c8, c8, c10, 19
    (call $emit (local.get $p) (i32.const 9) (i32.const 13) (i32.const 8) (i32.const 8) (i32.const 10) (i64.const 19))
    ;; 10: CADDI c6, c6, c0, 8
    (call $emit (local.get $p) (i32.const 10) (i32.const 13) (i32.const 6) (i32.const 6) (i32.const 0) (i64.const 8))
    ;; 11: CBNE c6, c7, 6
    (call $emit (local.get $p) (i32.const 11) (i32.const 14) (i32.const 0) (i32.const 6) (i32.const 7) (i64.const 6))

    ;; --- Phase 2: CHERI Concentrate Compressed Bounds (length 300 -> E=1, 2B alignment) ---
    ;; 12: CIncOffset c11, c1, 1024
    (call $emit (local.get $p) (i32.const 12) (i32.const 3) (i32.const 11) (i32.const 1) (i32.const 0) (i64.const 1024))
    ;; 13: CSetBounds c11, c11, 300     (compressed bounds with E=1)
    (call $emit (local.get $p) (i32.const 13) (i32.const 0) (i32.const 11) (i32.const 11) (i32.const 0) (i64.const 300))
    ;; 14: CIncOffset c12, c11, 16
    (call $emit (local.get $p) (i32.const 14) (i32.const 3) (i32.const 12) (i32.const 11) (i32.const 0) (i64.const 16))
    ;; 15: CSC c4, 0(c12)               (store tagged capability c4 into RAM!)
    (call $emit (local.get $p) (i32.const 15) (i32.const 12) (i32.const 0) (i32.const 12) (i32.const 4) (i64.const 0))
    ;; 16: CLC c13, 0(c12)              (reload with PERM_LOAD_CAP -> tag preserved!)
    (call $emit (local.get $p) (i32.const 16) (i32.const 11) (i32.const 13) (i32.const 12) (i32.const 0) (i64.const 0))
    ;; 17: CLD c14, 0(c13)              (valid dereference through reloaded tagged cap!)
    (call $emit (local.get $p) (i32.const 17) (i32.const 9) (i32.const 14) (i32.const 13) (i32.const 0) (i64.const 0))

    ;; --- Phase 3: Hardware Tag Clearing on Permission Strip & Data Overwrite ---
    ;; 18: CAndPerm c15, c12, PERM_RW_DATA (strip PERM_LOAD_CAP!)
    (call $emit (local.get $p) (i32.const 18) (i32.const 2) (i32.const 15) (i32.const 12) (i32.const 0) (i64.extend_i32_u (global.get $PERM_RW_DATA)))
    ;; 19: CLC c16, 0(c15)              (load capability without LOAD_CAP -> tag stripped!)
    (call $emit (local.get $p) (i32.const 19) (i32.const 11) (i32.const 16) (i32.const 15) (i32.const 0) (i64.const 0))
    ;; 20: CLD c17, 0(c16)              (TRAP 1: TAG_VIOLATION on stripped cap!)
    (call $emit (local.get $p) (i32.const 20) (i32.const 9) (i32.const 17) (i32.const 16) (i32.const 0) (i64.const 0))
    ;; 21: CSD c8, 0(c12)               (raw integer overwrite of stored cap -> clears RAM tag!)
    (call $emit (local.get $p) (i32.const 21) (i32.const 10) (i32.const 0) (i32.const 12) (i32.const 8) (i64.const 0))
    ;; 22: CLC c18, 0(c12)              (reload overwritten granule -> untagged!)
    (call $emit (local.get $p) (i32.const 22) (i32.const 11) (i32.const 18) (i32.const 12) (i32.const 0) (i64.const 0))
    ;; 23: CLD c19, 0(c18)              (TRAP 1: TAG_VIOLATION on forged cap!)
    (call $emit (local.get $p) (i32.const 23) (i32.const 9) (i32.const 19) (i32.const 18) (i32.const 0) (i64.const 0))

    ;; --- Phase 4: Cross-Compartment Sealing, CInvoke & Sentry Return ---
    ;; Create sealing authority otype=42 in c20 (from c3)
    ;; 24: CIncOffset c20, c3, 40       (c3.addr=2 -> otype=42)
    (call $emit (local.get $p) (i32.const 24) (i32.const 3) (i32.const 20) (i32.const 3) (i32.const 0) (i64.const 40))
    ;; Prepare compartment code cap at PC=50..60 (c21) and data cap [2048..2176] (c22)
    ;; 25: CIncOffset c21, c2, 50
    (call $emit (local.get $p) (i32.const 25) (i32.const 3) (i32.const 21) (i32.const 2) (i32.const 0) (i64.const 50))
    ;; 26: CSetBounds c21, c21, 10      (compartment code window [50..60])
    (call $emit (local.get $p) (i32.const 26) (i32.const 0) (i32.const 21) (i32.const 21) (i32.const 0) (i64.const 10))
    ;; 27: CIncOffset c22, c1, 2048
    (call $emit (local.get $p) (i32.const 27) (i32.const 3) (i32.const 22) (i32.const 1) (i32.const 0) (i64.const 2048))
    ;; 28: CSetBoundsExact c22, c22, 128
    (call $emit (local.get $p) (i32.const 28) (i32.const 1) (i32.const 22) (i32.const 22) (i32.const 0) (i64.const 128))
    ;; 29: CAndPerm c22, c22, PERM_RW_CAP (non-executable data compartment)
    (call $emit (local.get $p) (i32.const 29) (i32.const 2) (i32.const 22) (i32.const 22) (i32.const 0) (i64.extend_i32_u (global.get $PERM_RW_CAP)))
    ;; Seal both with otype=42!
    ;; 30: CSeal c23, c21, c20          (sealed code cap)
    (call $emit (local.get $p) (i32.const 30) (i32.const 4) (i32.const 23) (i32.const 21) (i32.const 20) (i64.const 0))
    ;; 31: CSeal c24, c22, c20          (sealed data cap)
    (call $emit (local.get $p) (i32.const 31) (i32.const 4) (i32.const 24) (i32.const 22) (i32.const 20) (i64.const 0))
    ;; Prepare return sentry at PC=35 in c25!
    ;; 32: CIncOffset c25, c2, 35
    (call $emit (local.get $p) (i32.const 32) (i32.const 3) (i32.const 25) (i32.const 2) (i32.const 0) (i64.const 35))
    ;; 33: CSealEntry c25, c25          (sentry otype=1 return capability!)
    (call $emit (local.get $p) (i32.const 33) (i32.const 6) (i32.const 25) (i32.const 25) (i32.const 0) (i64.const 0))
    ;; 34: CInvoke c23, c24             (jumps into compartment at PC=50 with IDC c31=unsealed data!)
    (call $emit (local.get $p) (i32.const 34) (i32.const 7) (i32.const 0) (i32.const 23) (i32.const 24) (i64.const 0))

    ;; --- Phase 5 (PC=35..49): Adversarial Security Checks & Relaxed-SIMD Audit ---
    ;; 35: CUnseal c26, c24, c20        (verify authorized unseal works)
    (call $emit (local.get $p) (i32.const 35) (i32.const 5) (i32.const 26) (i32.const 24) (i32.const 20) (i64.const 0))
    ;; 36: CLD c27, 0(c26)              (read value written inside compartment!)
    (call $emit (local.get $p) (i32.const 36) (i32.const 9) (i32.const 27) (i32.const 26) (i32.const 0) (i64.const 0))
    ;; 37: CLD c28, 128(c5)             (TRAP 4: BOUNDS_VIOLATION buffer over-read!)
    (call $emit (local.get $p) (i32.const 37) (i32.const 9) (i32.const 28) (i32.const 5) (i32.const 0) (i64.const 128))
    ;; 38: CAndPerm c29, c5, PERM_LOAD  (read-only cap)
    (call $emit (local.get $p) (i32.const 38) (i32.const 2) (i32.const 29) (i32.const 5) (i32.const 0) (i64.extend_i32_u (global.get $PERM_LOAD)))
    ;; 39: CSD c8, 0(c29)               (TRAP 3: PERM_VIOLATION write through RO cap!)
    (call $emit (local.get $p) (i32.const 39) (i32.const 10) (i32.const 0) (i32.const 29) (i32.const 8) (i64.const 0))
    ;; 40: CLD c28, 0(c24)              (TRAP 2: SEAL_VIOLATION dereference sealed cap!)
    (call $emit (local.get $p) (i32.const 40) (i32.const 9) (i32.const 28) (i32.const 24) (i32.const 0) (i64.const 0))
    ;; 41: CSC c4, 8(c12)               (TRAP 5: ALIGN_VIOLATION unaligned 16B cap store!)
    (call $emit (local.get $p) (i32.const 41) (i32.const 12) (i32.const 0) (i32.const 12) (i32.const 4) (i64.const 8))
    ;; 42: CIncOffset c20, c20, 5       (otype=47)
    (call $emit (local.get $p) (i32.const 42) (i32.const 3) (i32.const 20) (i32.const 20) (i32.const 0) (i64.const 5))
    ;; 43: CSeal c30, c22, c20          (sealed with otype=47 != 42)
    (call $emit (local.get $p) (i32.const 43) (i32.const 4) (i32.const 30) (i32.const 22) (i32.const 20) (i64.const 0))
    ;; 44: CInvoke c23, c30             (TRAP 6: OTYPE_MISMATCH 42 vs 47!)
    (call $emit (local.get $p) (i32.const 44) (i32.const 7) (i32.const 0) (i32.const 23) (i32.const 30) (i64.const 0))
    ;; 45: CSetBounds c28, c5, 512      (attempt to widen 128B cap to 512B -> clears tag!)
    (call $emit (local.get $p) (i32.const 45) (i32.const 0) (i32.const 28) (i32.const 5) (i32.const 0) (i64.const 512))
    ;; 46: CLD c28, 0(c28)              (TRAP 1: TAG_VIOLATION after failed monotonic widen!)
    (call $emit (local.get $p) (i32.const 46) (i32.const 9) (i32.const 28) (i32.const 28) (i32.const 0) (i64.const 0))
    ;; 47: CTagAudit                    (Relaxed-SIMD full register file + tagged RAM digest)
    (call $emit (local.get $p) (i32.const 47) (i32.const 15) (i32.const 0) (i32.const 0) (i32.const 0) (i64.const 0))
    ;; 48: CBNE c8, c0, 60              (jump to halt at PC=60)
    (call $emit (local.get $p) (i32.const 48) (i32.const 14) (i32.const 0) (i32.const 8) (i32.const 0) (i64.const 60))
    ;; 49: CADDI c0, c0, c0, 0
    (call $emit (local.get $p) (i32.const 49) (i32.const 13) (i32.const 0) (i32.const 0) (i32.const 0) (i64.const 0))

    ;; --- Sandboxed Compartment Code (PC=50..56) ---
    ;; Uses unsealed IDC (c31) to store/compute confidential values, then returns via sentry c25!
    ;; 50: CADDI c10, c8, c0, 777
    (call $emit (local.get $p) (i32.const 50) (i32.const 13) (i32.const 10) (i32.const 8) (i32.const 0) (i64.const 777))
    ;; 51: CSD c10, 0(c31)
    (call $emit (local.get $p) (i32.const 51) (i32.const 10) (i32.const 0) (i32.const 31) (i32.const 10) (i64.const 0))
    ;; 52: CLD c14, 0(c31)
    (call $emit (local.get $p) (i32.const 52) (i32.const 9) (i32.const 14) (i32.const 31) (i32.const 0) (i64.const 0))
    ;; 53: CADDI c14, c14, c8, 313
    (call $emit (local.get $p) (i32.const 53) (i32.const 13) (i32.const 14) (i32.const 14) (i32.const 8) (i64.const 313))
    ;; 54: CSD c14, 0(c31)
    (call $emit (local.get $p) (i32.const 54) (i32.const 10) (i32.const 0) (i32.const 31) (i32.const 14) (i64.const 0))
    ;; 55: CTagAudit (in-compartment audit)
    (call $emit (local.get $p) (i32.const 55) (i32.const 15) (i32.const 0) (i32.const 0) (i32.const 0) (i64.const 0))
    ;; 56: CJALR c0, c25 (unseal return sentry c25 -> resume caller at PC=35!)
    (call $emit (local.get $p) (i32.const 56) (i32.const 8) (i32.const 0) (i32.const 25) (i32.const 0) (i64.const 0))

    (local.get $p)
    (i32.const 60)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entrypoint (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $round i32)
    (local $acc i64)
    (local $prog (ref $instr_arr))
    (local $plen i32)
    (local $regs (ref $cap_arr))
    (local $cpu (ref $cpu))
    (local $pcc (ref $cap))
    (local $ddc (ref $cap))

    (memory.fill (i32.const 0) (i32.const 0) (i32.const 1024))
    (local.set $acc (global.get $FNV_OFFSET))
    (local.set $round (i32.const 0))

    ;; Run 180 full multi-compartment CHERI-RISC-V execution rounds
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $round) (i32.const 180)))

        (call $build_program (local.get $round))
        (local.set $plen)
        (local.set $prog)

        (local.set $regs (array.new $cap_arr (call $null_cap) (i32.const 32)))
        ;; c1: root data/RAM capability [0, 4096], all RW+Cap perms
        (array.set $cap_arr (local.get $regs) (i32.const 1)
          (struct.new $cap (i64.const 0) (global.get $RAM_BYTES) (i64.const 0) (global.get $PERM_RW_CAP) (i32.const 0) (i32.const 1) (i32.const 4)))
        ;; c2: root executable code capability [0, 60], RX perms
        (array.set $cap_arr (local.get $regs) (i32.const 2)
          (struct.new $cap (i64.const 0) (i64.const 60) (i64.const 0) (global.get $PERM_RX_CODE) (i32.const 0) (i32.const 1) (i32.const 0)))
        ;; c3: sealing/unsealing authority capability [2, 200]
        (array.set $cap_arr (local.get $regs) (i32.const 3)
          (struct.new $cap (i64.const 2) (i64.const 200) (i64.const 2)
            (i32.or (global.get $PERM_SEAL) (global.get $PERM_UNSEAL)) (i32.const 0) (i32.const 1) (i32.const 0)))

        (local.set $pcc (struct.new $cap (i64.const 0) (i64.const 60) (i64.const 0) (global.get $PERM_RX_CODE) (i32.const 0) (i32.const 1) (i32.const 0)))
        (local.set $ddc (struct.new $cap (i64.const 0) (global.get $RAM_BYTES) (i64.const 0) (global.get $PERM_ALL) (i32.const 0) (i32.const 1) (i32.const 4)))

        (local.set $cpu
          (struct.new $cpu
            (local.get $regs)
            (local.get $pcc)
            (local.get $ddc)
            (local.get $prog)
            (local.get $plen)
            (array.new $i64_arr (i64.const 0) (i32.const 512))
            (array.new_default $cap_opt_arr (i32.const 256))
            (array.new $i32_arr (i32.const 0) (i32.const 256))
            (i32.const 0)
            (i32.const 0)
            (i32.const 0)
            (i32.const 0)
            (global.get $FNV_OFFSET)
          )
        )

        (call $exec_loop (local.get $cpu) (i32.const 400))

        ;; Fold architectural telemetry & checksum into benchmark result
        (local.set $acc (call $fnv_mix (local.get $acc) (struct.get $cpu $checksum (local.get $cpu))))
        (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (struct.get $cpu $insns (local.get $cpu)))))
        (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (struct.get $cpu $traps (local.get $cpu)))))
        (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (struct.get $cpu $tag_clears (local.get $cpu)))))
        (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (struct.get $cpu $seal_ops (local.get $cpu)))))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)
