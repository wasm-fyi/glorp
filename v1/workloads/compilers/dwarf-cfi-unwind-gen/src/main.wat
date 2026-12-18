(module
  ;; DWARF .eh_frame Call Frame Information (CFI) CFA opcode generator & unwinder verifier
  ;; Pure WebAssembly 1.0 MVP (zero imports, deterministic, idempotent)
  ;;
  ;; Linear memory map (2 pages = 131072 bytes):
  ;;   0x0000..0x01FF : Active CFA machine state (cfa_reg, cfa_off, reg_rule[32], reg_val[32])
  ;;   0x0200..0x09FF : DW_CFA_remember_state / DW_CFA_restore_state stack (4 x 288 bytes)
  ;;   0x0A00..0x0BFF : CIE initial CFA state snapshot (288 bytes)
  ;;   0x0C00..0x0C7F : ABI callee-saved register tables (x86_64 + AArch64)
  ;;   0x1000..0x2FFF : Synthesized function frame descriptors (96 x 64 bytes)
  ;;   0x4000..0x1FFFF: Emitted .eh_frame binary section buffer
  (memory (export "memory") 2)

  ;; Mutable globals (internal only — MVP allows internal mutable globals)
  (global $out_pos (mut i32) (i32.const 0))
  (global $dec_pos (mut i32) (i32.const 0))
  (global $rng (mut i64) (i64.const 0))
  (global $hash (mut i64) (i64.const 0))
  (global $cfa_pc (mut i32) (i32.const 0))
  (global $cfa_reg (mut i32) (i32.const 0))
  (global $cfa_off (mut i32) (i32.const 0))
  (global $state_sp (mut i32) (i32.const 0))
  (global $code_align (mut i32) (i32.const 1))
  (global $data_align (mut i32) (i32.const -8))
  (global $ret_reg (mut i32) (i32.const 16))
  (global $total_rows (mut i32) (i32.const 0))
  (global $total_ops (mut i32) (i32.const 0))

  ;; ---------------------------------------------------------------------------
  ;; Deterministic PRNG (SplitMix64) & FNV-1a 64-bit checksum
  ;; ---------------------------------------------------------------------------
  (func $splitmix64 (result i64)
    (local $z i64)
    (global.set $rng (i64.add (global.get $rng) (i64.const -7046029254386353131))) ;; 0x9e3779b97f4a7c15
    (local.set $z (global.get $rng))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30)))
                           (i64.const -4658895280553007687))) ;; 0xbf58476d1ce4e5b9
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27)))
                           (i64.const -7723592293110705685))) ;; 0x94d049bb133111eb
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $rand_u32 (param $bound i32) (result i32)
    (i32.rem_u (i32.wrap_i64 (call $splitmix64)) (local.get $bound))
  )

  (func $hash_u64 (param $v i64)
    (global.set $hash
      (i64.mul
        (i64.xor (global.get $hash) (local.get $v))
        (i64.const 1099511628211)))
  )

  (func $hash_u32 (param $v i32)
    (call $hash_u64 (i64.extend_i32_u (local.get $v)))
  )

  (func $hash_bytes (param $ptr i32) (param $len i32)
    (local $i i32)
    (local $h i64)
    (local.set $h (global.get $hash))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load8_u (i32.add (local.get $ptr) (local.get $i))))
            (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (global.set $hash (local.get $h))
  )

  ;; ---------------------------------------------------------------------------
  ;; MVP byte-wise memory helpers (zero bulk-memory ops)
  ;; ---------------------------------------------------------------------------
  (func $mem_zero (param $dst i32) (param $len i32)
    (local $i i32)
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (i32.store8 (i32.add (local.get $dst) (local.get $i)) (i32.const 0))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  (func $mem_copy (param $dst i32) (param $src i32) (param $len i32)
    (local $i i32)
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (i32.store8
          (i32.add (local.get $dst) (local.get $i))
          (i32.load8_u (i32.add (local.get $src) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; ---------------------------------------------------------------------------
  ;; Low-level .eh_frame byte / integer / ULEB128 / SLEB128 emitters
  ;; ---------------------------------------------------------------------------
  (func $emit_u8 (param $b i32)
    (i32.store8 (global.get $out_pos) (local.get $b))
    (global.set $out_pos (i32.add (global.get $out_pos) (i32.const 1)))
  )

  (func $emit_u16 (param $v i32)
    (call $emit_u8 (i32.and (local.get $v) (i32.const 255)))
    (call $emit_u8 (i32.and (i32.shr_u (local.get $v) (i32.const 8)) (i32.const 255)))
  )

  (func $emit_u32 (param $v i32)
    (i32.store (global.get $out_pos) (local.get $v))
    (global.set $out_pos (i32.add (global.get $out_pos) (i32.const 4)))
  )

  (func $emit_uleb128 (param $v i32)
    (local $byte i32)
    (block $done
      (loop $lp
        (local.set $byte (i32.and (local.get $v) (i32.const 0x7f)))
        (local.set $v (i32.shr_u (local.get $v) (i32.const 7)))
        (if (i32.ne (local.get $v) (i32.const 0))
          (then (local.set $byte (i32.or (local.get $byte) (i32.const 0x80))))
        )
        (call $emit_u8 (local.get $byte))
        (br_if $done (i32.eqz (local.get $v)))
        (br $lp)
      )
    )
  )

  (func $emit_sleb128 (param $v i32)
    (local $byte i32)
    (local $more i32)
    (block $done
      (loop $lp
        (local.set $byte (i32.and (local.get $v) (i32.const 0x7f)))
        (local.set $v (i32.shr_s (local.get $v) (i32.const 7)))
        ;; Done if (v == 0 && (byte & 0x40) == 0) || (v == -1 && (byte & 0x40) != 0)
        (if (i32.or
              (i32.and (i32.eqz (local.get $v)) (i32.eqz (i32.and (local.get $byte) (i32.const 0x40))))
              (i32.and (i32.eq (local.get $v) (i32.const -1)) (i32.ne (i32.and (local.get $byte) (i32.const 0x40)) (i32.const 0))))
          (then
            (local.set $more (i32.const 0))
          )
          (else
            (local.set $more (i32.const 1))
            (local.set $byte (i32.or (local.get $byte) (i32.const 0x80)))
          )
        )
        (call $emit_u8 (local.get $byte))
        (br_if $done (i32.eqz (local.get $more)))
        (br $lp)
      )
    )
  )

  ;; Pad current record with DW_CFA_nop (0x00) to 8-byte boundary relative to base 0x4000
  (func $align8_nop
    (block $done
      (loop $lp
        (br_if $done (i32.eqz (i32.and (i32.sub (global.get $out_pos) (i32.const 0x4000)) (i32.const 7))))
        (call $emit_u8 (i32.const 0))
        (br $lp)
      )
    )
  )

  ;; ---------------------------------------------------------------------------
  ;; DWARF CFI opcode emitters
  ;; ---------------------------------------------------------------------------
  (func $cfa_advance_loc (param $delta i32) (param $code_align i32)
    (local $factored i32)
    (if (i32.le_s (local.get $delta) (i32.const 0))
      (then (return))
    )
    (local.set $factored (i32.div_u (local.get $delta) (local.get $code_align)))
    (if (i32.lt_u (local.get $factored) (i32.const 64))
      (then
        ;; DW_CFA_advance_loc (0x40 | factored)
        (call $emit_u8 (i32.or (i32.const 0x40) (local.get $factored)))
      )
      (else
        (if (i32.lt_u (local.get $factored) (i32.const 256))
          (then
            ;; DW_CFA_advance_loc1
            (call $emit_u8 (i32.const 0x02))
            (call $emit_u8 (local.get $factored))
          )
          (else
            (if (i32.lt_u (local.get $factored) (i32.const 65536))
              (then
                ;; DW_CFA_advance_loc2
                (call $emit_u8 (i32.const 0x03))
                (call $emit_u16 (local.get $factored))
              )
              (else
                ;; DW_CFA_advance_loc4
                (call $emit_u8 (i32.const 0x04))
                (call $emit_u32 (local.get $factored))
              )
            )
          )
        )
      )
    )
  )

  (func $cfa_def_cfa (param $reg i32) (param $off i32)
    (call $emit_u8 (i32.const 0x0c))
    (call $emit_uleb128 (local.get $reg))
    (call $emit_uleb128 (local.get $off))
  )

  (func $cfa_def_cfa_register (param $reg i32)
    (call $emit_u8 (i32.const 0x0d))
    (call $emit_uleb128 (local.get $reg))
  )

  (func $cfa_def_cfa_offset (param $off i32)
    (call $emit_u8 (i32.const 0x0e))
    (call $emit_uleb128 (local.get $off))
  )

  (func $cfa_offset (param $reg i32) (param $factored_off i32)
    (if (i32.lt_s (local.get $factored_off) (i32.const 0))
      (then
        ;; DW_CFA_offset_extended_sf (0x11) for signed factored offsets
        (call $emit_u8 (i32.const 0x11))
        (call $emit_uleb128 (local.get $reg))
        (call $emit_sleb128 (local.get $factored_off))
      )
      (else
        (if (i32.lt_u (local.get $reg) (i32.const 64))
          (then
            ;; Compact DW_CFA_offset (0x80 | reg)
            (call $emit_u8 (i32.or (i32.const 0x80) (local.get $reg)))
            (call $emit_uleb128 (local.get $factored_off))
          )
          (else
            ;; DW_CFA_offset_extended (0x05)
            (call $emit_u8 (i32.const 0x05))
            (call $emit_uleb128 (local.get $reg))
            (call $emit_uleb128 (local.get $factored_off))
          )
        )
      )
    )
  )

  (func $cfa_restore (param $reg i32)
    (if (i32.lt_u (local.get $reg) (i32.const 64))
      (then (call $emit_u8 (i32.or (i32.const 0xc0) (local.get $reg))))
      (else
        (call $emit_u8 (i32.const 0x06))
        (call $emit_uleb128 (local.get $reg))
      )
    )
  )

  (func $cfa_same_value (param $reg i32)
    (call $emit_u8 (i32.const 0x08))
    (call $emit_uleb128 (local.get $reg))
  )

  (func $cfa_remember_state
    (call $emit_u8 (i32.const 0x0a))
  )

  (func $cfa_restore_state
    (call $emit_u8 (i32.const 0x0b))
  )

  ;; ---------------------------------------------------------------------------
  ;; Emit CIE (.eh_frame format)
  ;; arch = 0: x86_64 (code_align=1, data_align=-8, ra=16, sp=7, init cfa=r7+8, r16@-8)
  ;; arch = 1: AArch64 (code_align=4, data_align=-8, ra=30, sp=31, init cfa=r31+0)
  ;; Returns start byte offset of emitted CIE in linear memory.
  ;; ---------------------------------------------------------------------------
  (func $emit_cie (param $arch i32) (result i32)
    (local $start i32)
    (local $len i32)
    (local.set $start (global.get $out_pos))
    ;; Reserve 4-byte length field
    (call $emit_u32 (i32.const 0))
    ;; CIE_id = 0 in .eh_frame
    (call $emit_u32 (i32.const 0))
    ;; Version = 1 (.eh_frame standard)
    (call $emit_u8 (i32.const 1))
    ;; Augmentation string: "zR\0"
    (call $emit_u8 (i32.const 122)) ;; 'z'
    (call $emit_u8 (i32.const 82))  ;; 'R'
    (call $emit_u8 (i32.const 0))   ;; '\0'

    (if (i32.eqz (local.get $arch))
      (then
        ;; x86_64 CIE
        (call $emit_uleb128 (i32.const 1))   ;; code_alignment_factor = 1
        (call $emit_sleb128 (i32.const -8))  ;; data_alignment_factor = -8
        (call $emit_uleb128 (i32.const 16))  ;; return_address_register = 16 (RIP)
        (call $emit_uleb128 (i32.const 1))   ;; augmentation data length = 1
        (call $emit_u8 (i32.const 0x1b))     ;; FDE encoding: DW_EH_PE_pcrel | DW_EH_PE_sdata4
        ;; Initial instructions: DW_CFA_def_cfa(r7, 8), DW_CFA_offset(r16, 1)
        (call $cfa_def_cfa (i32.const 7) (i32.const 8))
        (call $cfa_offset (i32.const 16) (i32.const 1))
      )
      (else
        ;; AArch64 CIE
        (call $emit_uleb128 (i32.const 4))   ;; code_alignment_factor = 4
        (call $emit_sleb128 (i32.const -8))  ;; data_alignment_factor = -8
        (call $emit_uleb128 (i32.const 30))  ;; return_address_register = 30 (LR)
        (call $emit_uleb128 (i32.const 1))   ;; augmentation data length = 1
        (call $emit_u8 (i32.const 0x1b))     ;; FDE encoding
        ;; Initial instructions: DW_CFA_def_cfa(r31, 0)
        (call $cfa_def_cfa (i32.const 31) (i32.const 0))
      )
    )
    (call $align8_nop)
    ;; Patch length = (out_pos - start - 4)
    (local.set $len (i32.sub (i32.sub (global.get $out_pos) (local.get $start)) (i32.const 4)))
    (i32.store (local.get $start) (local.get $len))
    (local.get $start)
  )

  ;; ---------------------------------------------------------------------------
  ;; Emit FDE for function descriptor at $desc_ptr referencing $cie_ptr
  ;; ---------------------------------------------------------------------------
  (func $emit_fde (param $desc_ptr i32) (param $cie_ptr i32)
    (local $start i32)
    (local $cie_id_field_pos i32)
    (local $arch i32)
    (local $func_pc i32)
    (local $func_len i32)
    (local $frame_kind i32)
    (local $stack_size i32)
    (local $num_saves i32)
    (local $prolog_step i32)
    (local $body_len i32)
    (local $epilog_step i32)
    (local $mid_delta i32)
    (local $extra_adj i32)
    (local $code_align i32)
    (local $sp_reg i32)
    (local $fp_reg i32)
    (local $ra_reg i32)
    (local $reg_tbl i32)
    (local $cur_cfa_off i32)
    (local $i i32)
    (local $reg i32)
    (local $len i32)

    (local.set $arch (i32.load (local.get $desc_ptr)))
    (local.set $func_pc (i32.load (i32.add (local.get $desc_ptr) (i32.const 4))))
    (local.set $func_len (i32.load (i32.add (local.get $desc_ptr) (i32.const 8))))
    (local.set $frame_kind (i32.load (i32.add (local.get $desc_ptr) (i32.const 12))))
    (local.set $stack_size (i32.load (i32.add (local.get $desc_ptr) (i32.const 16))))
    (local.set $num_saves (i32.load (i32.add (local.get $desc_ptr) (i32.const 20))))
    (local.set $prolog_step (i32.load (i32.add (local.get $desc_ptr) (i32.const 24))))
    (local.set $body_len (i32.load (i32.add (local.get $desc_ptr) (i32.const 28))))
    (local.set $epilog_step (i32.load (i32.add (local.get $desc_ptr) (i32.const 32))))
    (local.set $mid_delta (i32.load (i32.add (local.get $desc_ptr) (i32.const 36))))
    (local.set $extra_adj (i32.load (i32.add (local.get $desc_ptr) (i32.const 44))))

    (if (i32.eqz (local.get $arch))
      (then
        (local.set $code_align (i32.const 1))
        (local.set $sp_reg (i32.const 7))
        (local.set $fp_reg (i32.const 6))
        (local.set $ra_reg (i32.const 16))
        (local.set $reg_tbl (i32.const 0x0C00))
        (local.set $cur_cfa_off (i32.const 8))
      )
      (else
        (local.set $code_align (i32.const 4))
        (local.set $sp_reg (i32.const 31))
        (local.set $fp_reg (i32.const 29))
        (local.set $ra_reg (i32.const 30))
        (local.set $reg_tbl (i32.const 0x0C20))
        (local.set $cur_cfa_off (i32.const 0))
      )
    )

    (local.set $start (global.get $out_pos))
    ;; Length placeholder
    (call $emit_u32 (i32.const 0))
    ;; CIE pointer: relative offset backward from this field to CIE start
    (local.set $cie_id_field_pos (global.get $out_pos))
    (call $emit_u32 (i32.sub (local.get $cie_id_field_pos) (local.get $cie_ptr)))
    ;; PC begin (pcrel sdata4 relative to current field)
    (call $emit_u32 (i32.sub (local.get $func_pc) (global.get $out_pos)))
    ;; PC range
    (call $emit_u32 (local.get $func_len))
    ;; Augmentation data length = 0 (since CIE augmentation is "zR")
    (call $emit_uleb128 (i32.const 0))

    ;; ---- Frame Kind 0: Leaf function (red-zone / minimal stack bump) ----
    (if (i32.eqz (local.get $frame_kind))
      (then
        (if (i32.gt_u (local.get $stack_size) (i32.const 0))
          (then
            (call $cfa_advance_loc (local.get $prolog_step) (local.get $code_align))
            (local.set $cur_cfa_off (i32.add (local.get $cur_cfa_off) (local.get $stack_size)))
            (call $cfa_def_cfa_offset (local.get $cur_cfa_off))
            (call $cfa_advance_loc (local.get $body_len) (local.get $code_align))
            (local.set $cur_cfa_off (i32.sub (local.get $cur_cfa_off) (local.get $stack_size)))
            (call $cfa_def_cfa_offset (local.get $cur_cfa_off))
          )
        )
      )
      (else
        ;; ---- Frame Kind 1: Standard Frame Pointer (push rbp / stp x29, x30) ----
        (if (i32.eq (local.get $frame_kind) (i32.const 1))
          (then
            ;; Step 1: save FP (and RA on AArch64)
            (call $cfa_advance_loc (local.get $prolog_step) (local.get $code_align))
            (if (i32.eqz (local.get $arch))
              (then
                (local.set $cur_cfa_off (i32.add (local.get $cur_cfa_off) (i32.const 8)))
                (call $cfa_def_cfa_offset (local.get $cur_cfa_off))
                (call $cfa_offset (local.get $fp_reg) (i32.shr_u (local.get $cur_cfa_off) (i32.const 3)))
                ;; mov rbp, rsp -> CFA now defined by rbp
                (call $cfa_advance_loc (local.get $prolog_step) (local.get $code_align))
                (call $cfa_def_cfa_register (local.get $fp_reg))
              )
              (else
                (local.set $cur_cfa_off (i32.add (local.get $cur_cfa_off) (local.get $stack_size)))
                (call $cfa_def_cfa (local.get $fp_reg) (local.get $cur_cfa_off))
                (call $cfa_offset (local.get $fp_reg) (i32.shr_u (local.get $cur_cfa_off) (i32.const 3)))
                (call $cfa_offset (local.get $ra_reg) (i32.sub (i32.shr_u (local.get $cur_cfa_off) (i32.const 3)) (i32.const 1)))
              )
            )
            ;; Step 2: save callee-saved regs
            (local.set $i (i32.const 0))
            (block $s1_done
              (loop $s1_lp
                (br_if $s1_done (i32.ge_u (local.get $i) (local.get $num_saves)))
                (local.set $reg (i32.load8_u (i32.add (local.get $reg_tbl) (local.get $i))))
                (call $cfa_advance_loc (local.get $prolog_step) (local.get $code_align))
                (call $cfa_offset (local.get $reg) (i32.add (i32.const 3) (local.get $i)))
                (local.set $i (i32.add (local.get $i) (i32.const 1)))
                (br $s1_lp)
              )
            )
            ;; Body
            (call $cfa_advance_loc (local.get $body_len) (local.get $code_align))
            ;; Epilogue: restore callee-saved regs & FP
            (local.set $i (local.get $num_saves))
            (block $r1_done
              (loop $r1_lp
                (br_if $r1_done (i32.eqz (local.get $i)))
                (local.set $i (i32.sub (local.get $i) (i32.const 1)))
                (local.set $reg (i32.load8_u (i32.add (local.get $reg_tbl) (local.get $i))))
                (call $cfa_advance_loc (local.get $epilog_step) (local.get $code_align))
                (call $cfa_restore (local.get $reg))
                (br $r1_lp)
              )
            )
            (call $cfa_advance_loc (local.get $epilog_step) (local.get $code_align))
            (call $cfa_def_cfa (local.get $sp_reg) (select (i32.const 8) (i32.const 0) (i32.eqz (local.get $arch))))
            (call $cfa_restore (local.get $fp_reg))
          )
          (else
            ;; ---- Frame Kind 2: SP-relative large stack frame + mid-body call-arg adjustment ----
            (if (i32.eq (local.get $frame_kind) (i32.const 2))
              (then
                ;; Push callee-saved registers sequentially updating CFA offset each time
                (local.set $i (i32.const 0))
                (block $s2_done
                  (loop $s2_lp
                    (br_if $s2_done (i32.ge_u (local.get $i) (local.get $num_saves)))
                    (local.set $reg (i32.load8_u (i32.add (local.get $reg_tbl) (local.get $i))))
                    (call $cfa_advance_loc (local.get $prolog_step) (local.get $code_align))
                    (local.set $cur_cfa_off (i32.add (local.get $cur_cfa_off) (i32.const 8)))
                    (call $cfa_def_cfa_offset (local.get $cur_cfa_off))
                    (call $cfa_offset (local.get $reg) (i32.shr_u (local.get $cur_cfa_off) (i32.const 3)))
                    (local.set $i (i32.add (local.get $i) (i32.const 1)))
                    (br $s2_lp)
                  )
                )
                ;; Allocate local stack frame
                (call $cfa_advance_loc (local.get $prolog_step) (local.get $code_align))
                (local.set $cur_cfa_off (i32.add (local.get $cur_cfa_off) (local.get $stack_size)))
                (call $cfa_def_cfa_offset (local.get $cur_cfa_off))
                ;; Mid-function stack adjustment (e.g., outgoing stack args)
                (call $cfa_advance_loc (local.get $mid_delta) (local.get $code_align))
                (local.set $cur_cfa_off (i32.add (local.get $cur_cfa_off) (local.get $extra_adj)))
                (call $cfa_def_cfa_offset (local.get $cur_cfa_off))
                (call $cfa_advance_loc (local.get $body_len) (local.get $code_align))
                (local.set $cur_cfa_off (i32.sub (local.get $cur_cfa_off) (local.get $extra_adj)))
                (call $cfa_def_cfa_offset (local.get $cur_cfa_off))
                ;; Deallocate local stack frame + pop saves
                (call $cfa_advance_loc (local.get $epilog_step) (local.get $code_align))
                (local.set $cur_cfa_off (i32.sub (local.get $cur_cfa_off) (local.get $stack_size)))
                (call $cfa_def_cfa_offset (local.get $cur_cfa_off))
                (local.set $i (local.get $num_saves))
                (block $r2_done
                  (loop $r2_lp
                    (br_if $r2_done (i32.eqz (local.get $i)))
                    (local.set $i (i32.sub (local.get $i) (i32.const 1)))
                    (local.set $reg (i32.load8_u (i32.add (local.get $reg_tbl) (local.get $i))))
                    (call $cfa_advance_loc (local.get $epilog_step) (local.get $code_align))
                    (local.set $cur_cfa_off (i32.sub (local.get $cur_cfa_off) (i32.const 8)))
                    (call $cfa_def_cfa_offset (local.get $cur_cfa_off))
                    (call $cfa_restore (local.get $reg))
                    (br $r2_lp)
                  )
                )
              )
              (else
                ;; ---- Frame Kind 3 & 4: Shrink-wrapped / split epilogue with remember_state & restore_state ----
                ;; Prologue
                (call $cfa_advance_loc (local.get $prolog_step) (local.get $code_align))
                (local.set $cur_cfa_off (i32.add (local.get $cur_cfa_off) (local.get $stack_size)))
                (call $cfa_def_cfa_offset (local.get $cur_cfa_off))
                (local.set $i (i32.const 0))
                (block $s3_done
                  (loop $s3_lp
                    (br_if $s3_done (i32.ge_u (local.get $i) (local.get $num_saves)))
                    (local.set $reg (i32.load8_u (i32.add (local.get $reg_tbl) (local.get $i))))
                    (call $cfa_offset (local.get $reg) (i32.add (i32.const 2) (local.get $i)))
                    (local.set $i (i32.add (local.get $i) (i32.const 1)))
                    (br $s3_lp)
                  )
                )
                ;; If frame_kind == 4, also emit signed-factored extended offset and same_value
                (if (i32.eq (local.get $frame_kind) (i32.const 4))
                  (then
                    (call $cfa_offset (i32.const 14) (i32.const -3))
                    (call $cfa_same_value (i32.const 15))
                  )
                )
                ;; Early return path #1 (remember_state -> tear down -> restore_state)
                (call $cfa_advance_loc (local.get $mid_delta) (local.get $code_align))
                (call $cfa_remember_state)
                (call $cfa_def_cfa_offset (select (i32.const 8) (i32.const 0) (i32.eqz (local.get $arch))))
                (local.set $i (i32.const 0))
                (block $r3a_done
                  (loop $r3a_lp
                    (br_if $r3a_done (i32.ge_u (local.get $i) (local.get $num_saves)))
                    (local.set $reg (i32.load8_u (i32.add (local.get $reg_tbl) (local.get $i))))
                    (call $cfa_restore (local.get $reg))
                    (local.set $i (i32.add (local.get $i) (i32.const 1)))
                    (br $r3a_lp)
                  )
                )
                ;; Cold/continuation path restores saved CFA state
                (call $cfa_advance_loc (local.get $body_len) (local.get $code_align))
                (call $cfa_restore_state)
                ;; Nested remember/restore if frame_kind == 4
                (if (i32.eq (local.get $frame_kind) (i32.const 4))
                  (then
                    (call $cfa_advance_loc (local.get $epilog_step) (local.get $code_align))
                    (call $cfa_remember_state)
                    (call $cfa_def_cfa_offset (i32.add (local.get $cur_cfa_off) (local.get $extra_adj)))
                    (call $cfa_advance_loc (local.get $mid_delta) (local.get $code_align))
                    (call $cfa_restore_state)
                  )
                )
                ;; Final epilogue
                (call $cfa_advance_loc (local.get $epilog_step) (local.get $code_align))
                (call $cfa_def_cfa_offset (select (i32.const 8) (i32.const 0) (i32.eqz (local.get $arch))))
              )
            )
          )
        )
      )
    )

    (call $align8_nop)
    (local.set $len (i32.sub (i32.sub (global.get $out_pos) (local.get $start)) (i32.const 4)))
    (i32.store (local.get $start) (local.get $len))
  )

  ;; ---------------------------------------------------------------------------
  ;; Low-level decoders (advancing global $dec_pos)
  ;; ---------------------------------------------------------------------------
  (func $dec_u8 (result i32)
    (local $v i32)
    (local.set $v (i32.load8_u (global.get $dec_pos)))
    (global.set $dec_pos (i32.add (global.get $dec_pos) (i32.const 1)))
    (local.get $v)
  )

  (func $dec_u16 (result i32)
    (local $lo i32)
    (local $hi i32)
    (local.set $lo (call $dec_u8))
    (local.set $hi (call $dec_u8))
    (i32.or (local.get $lo) (i32.shl (local.get $hi) (i32.const 8)))
  )

  (func $dec_u32 (result i32)
    (local $v i32)
    (local.set $v (i32.load (global.get $dec_pos)))
    (global.set $dec_pos (i32.add (global.get $dec_pos) (i32.const 4)))
    (local.get $v)
  )

  (func $dec_uleb128 (result i32)
    (local $res i32)
    (local $shift i32)
    (local $b i32)
    (block $done
      (loop $lp
        (local.set $b (call $dec_u8))
        (local.set $res (i32.or (local.get $res)
          (i32.shl (i32.and (local.get $b) (i32.const 0x7f)) (local.get $shift))))
        (br_if $done (i32.eqz (i32.and (local.get $b) (i32.const 0x80))))
        (local.set $shift (i32.add (local.get $shift) (i32.const 7)))
        (br $lp)
      )
    )
    (local.get $res)
  )

  (func $dec_sleb128 (result i32)
    (local $res i32)
    (local $shift i32)
    (local $b i32)
    (block $done
      (loop $lp
        (local.set $b (call $dec_u8))
        (local.set $res (i32.or (local.get $res)
          (i32.shl (i32.and (local.get $b) (i32.const 0x7f)) (local.get $shift))))
        (local.set $shift (i32.add (local.get $shift) (i32.const 7)))
        (br_if $done (i32.eqz (i32.and (local.get $b) (i32.const 0x80))))
        (br $lp)
      )
    )
    (if (i32.and (i32.lt_u (local.get $shift) (i32.const 32))
                 (i32.ne (i32.and (local.get $b) (i32.const 0x40)) (i32.const 0)))
      (then
        (local.set $res (i32.or (local.get $res) (i32.shl (i32.const -1) (local.get $shift))))
      )
    )
    (local.get $res)
  )

  ;; ---------------------------------------------------------------------------
  ;; CFA state machine snapshot / restore / hash helpers
  ;; Active state in memory:
  ;;   0x0020..0x009F : reg_rule[32] (128 B)
  ;;   0x00A0..0x011F : reg_val[32]  (128 B)
  ;; Snapshot slot size = 288 B: [0]=cfa_reg, [4]=cfa_off, [32..287]=rules+vals
  ;; ---------------------------------------------------------------------------
  (func $save_state_to (param $dst i32)
    (i32.store (local.get $dst) (global.get $cfa_reg))
    (i32.store (i32.add (local.get $dst) (i32.const 4)) (global.get $cfa_off))
    (call $mem_copy (i32.add (local.get $dst) (i32.const 32)) (i32.const 0x0020) (i32.const 256))
  )

  (func $load_state_from (param $src i32)
    (global.set $cfa_reg (i32.load (local.get $src)))
    (global.set $cfa_off (i32.load (i32.add (local.get $src) (i32.const 4))))
    (call $mem_copy (i32.const 0x0020) (i32.add (local.get $src) (i32.const 32)) (i32.const 256))
  )

  (func $set_reg_rule (param $reg i32) (param $rule i32) (param $val i32)
    (local $idx i32)
    (if (i32.ge_u (local.get $reg) (i32.const 32))
      (then (return))
    )
    (local.set $idx (i32.shl (local.get $reg) (i32.const 2)))
    (i32.store (i32.add (i32.const 0x0020) (local.get $idx)) (local.get $rule))
    (i32.store (i32.add (i32.const 0x00A0) (local.get $idx)) (local.get $val))
  )

  (func $restore_reg_from_cie (param $reg i32)
    (local $idx i32)
    (if (i32.ge_u (local.get $reg) (i32.const 32))
      (then (return))
    )
    (local.set $idx (i32.shl (local.get $reg) (i32.const 2)))
    (i32.store
      (i32.add (i32.const 0x0020) (local.get $idx))
      (i32.load (i32.add (i32.const 0x0A20) (local.get $idx))))
    (i32.store
      (i32.add (i32.const 0x00A0) (local.get $idx))
      (i32.load (i32.add (i32.const 0x0AA0) (local.get $idx))))
  )

  ;; Hash current unwind table row (pc, cfa_reg, cfa_off, active register rules)
  (func $commit_unwind_row
    (local $i i32)
    (local $r i32)
    (global.set $total_rows (i32.add (global.get $total_rows) (i32.const 1)))
    (call $hash_u32 (global.get $cfa_pc))
    (call $hash_u32 (global.get $cfa_reg))
    (call $hash_u32 (global.get $cfa_off))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 32)))
        (local.set $r (i32.load (i32.add (i32.const 0x0020) (i32.shl (local.get $i) (i32.const 2)))))
        (if (i32.ne (local.get $r) (i32.const 0))
          (then
            (call $hash_u32 (i32.or (i32.shl (local.get $i) (i32.const 8)) (local.get $r)))
            (call $hash_u32 (i32.load (i32.add (i32.const 0x00A0) (i32.shl (local.get $i) (i32.const 2)))))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Execute CFI bytecode program from $dec_pos until $end_pos
  (func $exec_cfa_program (param $end_pos i32) (param $record_rows i32)
    (local $op i32)
    (local $hi i32)
    (local $lo i32)
    (local $reg i32)
    (local $off i32)
    (local $slot i32)

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (global.get $dec_pos) (local.get $end_pos)))
        (local.set $op (call $dec_u8))
        (global.set $total_ops (i32.add (global.get $total_ops) (i32.const 1)))
        (local.set $hi (i32.and (local.get $op) (i32.const 0xc0)))
        (local.set $lo (i32.and (local.get $op) (i32.const 0x3f)))

        ;; High 2-bit primary opcodes
        (if (i32.eq (local.get $hi) (i32.const 0x40))
          (then
            ;; DW_CFA_advance_loc
            (if (local.get $record_rows) (then (call $commit_unwind_row)))
            (global.set $cfa_pc (i32.add (global.get $cfa_pc) (i32.mul (local.get $lo) (global.get $code_align))))
            (br $lp)
          )
        )
        (if (i32.eq (local.get $hi) (i32.const 0x80))
          (then
            ;; DW_CFA_offset
            (local.set $off (i32.mul (call $dec_uleb128) (global.get $data_align)))
            (call $set_reg_rule (local.get $lo) (i32.const 2) (local.get $off))
            (br $lp)
          )
        )
        (if (i32.eq (local.get $hi) (i32.const 0xc0))
          (then
            ;; DW_CFA_restore
            (call $restore_reg_from_cie (local.get $lo))
            (br $lp)
          )
        )

        ;; Extended opcodes (hi == 0x00)
        (if (i32.eqz (local.get $op))
          (then (br $lp)) ;; DW_CFA_nop
        )
        (if (i32.eq (local.get $op) (i32.const 0x02))
          (then
            ;; DW_CFA_advance_loc1
            (if (local.get $record_rows) (then (call $commit_unwind_row)))
            (global.set $cfa_pc (i32.add (global.get $cfa_pc) (i32.mul (call $dec_u8) (global.get $code_align))))
            (br $lp)
          )
        )
        (if (i32.eq (local.get $op) (i32.const 0x03))
          (then
            ;; DW_CFA_advance_loc2
            (if (local.get $record_rows) (then (call $commit_unwind_row)))
            (global.set $cfa_pc (i32.add (global.get $cfa_pc) (i32.mul (call $dec_u16) (global.get $code_align))))
            (br $lp)
          )
        )
        (if (i32.eq (local.get $op) (i32.const 0x04))
          (then
            ;; DW_CFA_advance_loc4
            (if (local.get $record_rows) (then (call $commit_unwind_row)))
            (global.set $cfa_pc (i32.add (global.get $cfa_pc) (i32.mul (call $dec_u32) (global.get $code_align))))
            (br $lp)
          )
        )
        (if (i32.eq (local.get $op) (i32.const 0x05))
          (then
            ;; DW_CFA_offset_extended
            (local.set $reg (call $dec_uleb128))
            (local.set $off (i32.mul (call $dec_uleb128) (global.get $data_align)))
            (call $set_reg_rule (local.get $reg) (i32.const 2) (local.get $off))
            (br $lp)
          )
        )
        (if (i32.eq (local.get $op) (i32.const 0x06))
          (then
            ;; DW_CFA_restore_extended
            (call $restore_reg_from_cie (call $dec_uleb128))
            (br $lp)
          )
        )
        (if (i32.eq (local.get $op) (i32.const 0x08))
          (then
            ;; DW_CFA_same_value
            (call $set_reg_rule (call $dec_uleb128) (i32.const 1) (i32.const 0))
            (br $lp)
          )
        )
        (if (i32.eq (local.get $op) (i32.const 0x0a))
          (then
            ;; DW_CFA_remember_state
            (if (i32.lt_u (global.get $state_sp) (i32.const 4))
              (then
                (local.set $slot (i32.add (i32.const 0x0200) (i32.mul (global.get $state_sp) (i32.const 288))))
                (call $save_state_to (local.get $slot))
                (global.set $state_sp (i32.add (global.get $state_sp) (i32.const 1)))
              )
            )
            (br $lp)
          )
        )
        (if (i32.eq (local.get $op) (i32.const 0x0b))
          (then
            ;; DW_CFA_restore_state
            (if (i32.gt_u (global.get $state_sp) (i32.const 0))
              (then
                (global.set $state_sp (i32.sub (global.get $state_sp) (i32.const 1)))
                (local.set $slot (i32.add (i32.const 0x0200) (i32.mul (global.get $state_sp) (i32.const 288))))
                (call $load_state_from (local.get $slot))
              )
            )
            (br $lp)
          )
        )
        (if (i32.eq (local.get $op) (i32.const 0x0c))
          (then
            ;; DW_CFA_def_cfa
            (global.set $cfa_reg (call $dec_uleb128))
            (global.set $cfa_off (call $dec_uleb128))
            (br $lp)
          )
        )
        (if (i32.eq (local.get $op) (i32.const 0x0d))
          (then
            ;; DW_CFA_def_cfa_register
            (global.set $cfa_reg (call $dec_uleb128))
            (br $lp)
          )
        )
        (if (i32.eq (local.get $op) (i32.const 0x0e))
          (then
            ;; DW_CFA_def_cfa_offset
            (global.set $cfa_off (call $dec_uleb128))
            (br $lp)
          )
        )
        (if (i32.eq (local.get $op) (i32.const 0x11))
          (then
            ;; DW_CFA_offset_extended_sf
            (local.set $reg (call $dec_uleb128))
            (local.set $off (i32.mul (call $dec_sleb128) (global.get $data_align)))
            (call $set_reg_rule (local.get $reg) (i32.const 2) (local.get $off))
            (br $lp)
          )
        )
        ;; Unknown opcode should never happen
        (unreachable)
      )
    )
    (if (local.get $record_rows) (then (call $commit_unwind_row)))
  )

  ;; ---------------------------------------------------------------------------
  ;; Full .eh_frame section parser & unwinder verifier
  ;; Walks every CIE and FDE until zero-length terminator
  ;; ---------------------------------------------------------------------------
  (func $verify_eh_frame (param $base i32) (param $limit i32) (result i32)
    (local $rec_start i32)
    (local $rec_len i32)
    (local $rec_end i32)
    (local $cie_id i32)
    (local $aug_c i32)
    (local $aug_len i32)
    (local $fde_pc_rel i32)
    (local $fde_pc_base i32)
    (local $fde_range i32)
    (local $fde_count i32)

    (global.set $dec_pos (local.get $base))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (global.get $dec_pos) (local.get $limit)))
        (local.set $rec_start (global.get $dec_pos))
        (local.set $rec_len (call $dec_u32))
        (br_if $done (i32.eqz (local.get $rec_len))) ;; zero-length terminator
        (local.set $rec_end (i32.add (i32.add (local.get $rec_start) (i32.const 4)) (local.get $rec_len)))
        (local.set $cie_id (call $dec_u32))

        (if (i32.eqz (local.get $cie_id))
          (then
            ;; Parse CIE
            (drop (call $dec_u8)) ;; version = 1
            ;; Skip null-terminated augmentation string "zR\0"
            (block $aug_done
              (loop $aug_lp
                (local.set $aug_c (call $dec_u8))
                (br_if $aug_done (i32.eqz (local.get $aug_c)))
                (br $aug_lp)
              )
            )
            (global.set $code_align (call $dec_uleb128))
            (global.set $data_align (call $dec_sleb128))
            (global.set $ret_reg (call $dec_uleb128))
            ;; Augmentation data (length + encoding byte)
            (local.set $aug_len (call $dec_uleb128))
            (global.set $dec_pos (i32.add (global.get $dec_pos) (local.get $aug_len)))
            ;; Reset active CFA state and execute CIE initial instructions
            (call $mem_zero (i32.const 0x0020) (i32.const 256))
            (global.set $cfa_reg (i32.const 0))
            (global.set $cfa_off (i32.const 0))
            (global.set $state_sp (i32.const 0))
            (call $exec_cfa_program (local.get $rec_end) (i32.const 0))
            ;; Save CIE initial state snapshot at 0x0A00
            (call $save_state_to (i32.const 0x0A00))
            (call $hash_u32 (global.get $code_align))
            (call $hash_u32 (global.get $data_align))
            (call $hash_u32 (global.get $ret_reg))
          )
          (else
            ;; Parse FDE
            (local.set $fde_count (i32.add (local.get $fde_count) (i32.const 1)))
            (local.set $fde_pc_base (global.get $dec_pos))
            (local.set $fde_pc_rel (call $dec_u32))
            (global.set $cfa_pc (i32.add (local.get $fde_pc_base) (local.get $fde_pc_rel)))
            (local.set $fde_range (call $dec_u32))
            (local.set $aug_len (call $dec_uleb128))
            (global.set $dec_pos (i32.add (global.get $dec_pos) (local.get $aug_len)))
            ;; Initialize CFA state from CIE snapshot
            (call $load_state_from (i32.const 0x0A00))
            (global.set $state_sp (i32.const 0))
            (call $hash_u32 (local.get $fde_range))
            ;; Execute FDE instructions and record all unwind rows
            (call $exec_cfa_program (local.get $rec_end) (i32.const 1))
          )
        )
        (global.set $dec_pos (local.get $rec_end))
        (br $lp)
      )
    )
    (local.get $fde_count)
  )

  ;; ---------------------------------------------------------------------------
  ;; Initialize ABI tables and synthesize 96 deterministic function descriptors
  ;; ---------------------------------------------------------------------------
  (func $init_tables
    ;; x86_64 callee-saved DWARF regs: rbx(3), r12(12), r13(13), r14(14), r15(15), rbp(6)
    (i32.store8 (i32.const 0x0C00) (i32.const 3))
    (i32.store8 (i32.const 0x0C01) (i32.const 12))
    (i32.store8 (i32.const 0x0C02) (i32.const 13))
    (i32.store8 (i32.const 0x0C03) (i32.const 14))
    (i32.store8 (i32.const 0x0C04) (i32.const 15))
    (i32.store8 (i32.const 0x0C05) (i32.const 6))

    ;; AArch64 callee-saved DWARF regs: x19..x28
    (i32.store8 (i32.const 0x0C20) (i32.const 19))
    (i32.store8 (i32.const 0x0C21) (i32.const 20))
    (i32.store8 (i32.const 0x0C22) (i32.const 21))
    (i32.store8 (i32.const 0x0C23) (i32.const 22))
    (i32.store8 (i32.const 0x0C24) (i32.const 23))
    (i32.store8 (i32.const 0x0C25) (i32.const 24))
    (i32.store8 (i32.const 0x0C26) (i32.const 25))
    (i32.store8 (i32.const 0x0C27) (i32.const 26))
    (i32.store8 (i32.const 0x0C28) (i32.const 27))
    (i32.store8 (i32.const 0x0C29) (i32.const 28))
  )

  (func $synth_descriptors (param $count i32)
    (local $i i32)
    (local $p i32)
    (local $arch i32)
    (local $pc i32)
    (local $kind i32)
    (local $stack_sz i32)
    (local $saves i32)
    (local $pstep i32)
    (local $body i32)
    (local $estep i32)
    (local $mid i32)
    (local $extra i32)
    (local $flen i32)

    (local.set $pc (i32.const 0x100000))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $p (i32.add (i32.const 0x1000) (i32.mul (local.get $i) (i32.const 64))))
        ;; First half x86_64, second half AArch64
        (local.set $arch (i32.ge_u (local.get $i) (i32.shr_u (local.get $count) (i32.const 1))))
        (local.set $kind (i32.rem_u (local.get $i) (i32.const 5)))
        ;; Stack size: 16-byte aligned up to 4096 bytes (exercises multi-byte ULEB128)
        (local.set $stack_sz (i32.shl (i32.add (i32.const 1) (call $rand_u32 (i32.const 256))) (i32.const 4)))
        (if (i32.eqz (local.get $arch))
          (then
            (local.set $saves (i32.add (i32.const 1) (call $rand_u32 (i32.const 5))))
            (local.set $pstep (i32.add (i32.const 1) (call $rand_u32 (i32.const 8))))
            ;; Body spans 16..1024 bytes (exercises advance_loc, advance_loc1, advance_loc2)
            (local.set $body (i32.add (i32.const 16) (call $rand_u32 (i32.const 1024))))
            (local.set $estep (i32.add (i32.const 1) (call $rand_u32 (i32.const 6))))
            (local.set $mid (i32.add (i32.const 8) (call $rand_u32 (i32.const 280))))
          )
          (else
            ;; AArch64 instructions are 4-byte aligned
            (local.set $saves (i32.add (i32.const 2) (call $rand_u32 (i32.const 8))))
            (local.set $pstep (i32.shl (i32.add (i32.const 1) (call $rand_u32 (i32.const 4))) (i32.const 2)))
            (local.set $body (i32.shl (i32.add (i32.const 8) (call $rand_u32 (i32.const 512))) (i32.const 2)))
            (local.set $estep (i32.shl (i32.add (i32.const 1) (call $rand_u32 (i32.const 3))) (i32.const 2)))
            (local.set $mid (i32.shl (i32.add (i32.const 4) (call $rand_u32 (i32.const 140))) (i32.const 2)))
          )
        )
        (local.set $extra (i32.shl (i32.add (i32.const 1) (call $rand_u32 (i32.const 32))) (i32.const 4)))
        (local.set $flen (i32.add (i32.add (local.get $body) (local.get $mid)) (i32.const 128)))

        (i32.store (local.get $p) (local.get $arch))
        (i32.store (i32.add (local.get $p) (i32.const 4)) (local.get $pc))
        (i32.store (i32.add (local.get $p) (i32.const 8)) (local.get $flen))
        (i32.store (i32.add (local.get $p) (i32.const 12)) (local.get $kind))
        (i32.store (i32.add (local.get $p) (i32.const 16)) (local.get $stack_sz))
        (i32.store (i32.add (local.get $p) (i32.const 20)) (local.get $saves))
        (i32.store (i32.add (local.get $p) (i32.const 24)) (local.get $pstep))
        (i32.store (i32.add (local.get $p) (i32.const 28)) (local.get $body))
        (i32.store (i32.add (local.get $p) (i32.const 32)) (local.get $estep))
        (i32.store (i32.add (local.get $p) (i32.const 36)) (local.get $mid))
        (i32.store (i32.add (local.get $p) (i32.const 44)) (local.get $extra))

        ;; Advance PC to next 16-byte aligned function boundary
        (local.set $pc (i32.and (i32.add (i32.add (local.get $pc) (local.get $flen)) (i32.const 15)) (i32.const -16)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; ---------------------------------------------------------------------------
  ;; Exported benchmark entry point (pure, idempotent, returns u64 checksum)
  ;; Runs 4 distinct module generations (96 functions each = 384 FDEs + 8 CIEs),
  ;; verifies every emitted .eh_frame record via the CFI interpreter, and returns
  ;; a 64-bit FNV-1a checksum covering both raw .eh_frame bytes and unwind rows.
  ;; ---------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $round i32)
    (local $i i32)
    (local $cie_x64 i32)
    (local $cie_arm i32)
    (local $desc_ptr i32)
    (local $eh_len i32)
    (local $fdes_ok i32)

    ;; Reset all state for strict idempotency
    (global.set $rng (i64.const 2461094462511512026))
    (global.set $hash (i64.const -3750763034362895579)) ;; FNV-1a offset basis 14695981039346656037
    (global.set $total_rows (i32.const 0))
    (global.set $total_ops (i32.const 0))
    (call $init_tables)

    (block $rounds_done
      (loop $rounds_lp
        (br_if $rounds_done (i32.ge_u (local.get $round) (i32.const 4)))
        (call $synth_descriptors (i32.const 96))
        (global.set $out_pos (i32.const 0x4000))

        ;; Emit x86_64 CIE + 48 x86_64 FDEs
        (local.set $cie_x64 (call $emit_cie (i32.const 0)))
        (local.set $i (i32.const 0))
        (block $x64_done
          (loop $x64_lp
            (br_if $x64_done (i32.ge_u (local.get $i) (i32.const 48)))
            (local.set $desc_ptr (i32.add (i32.const 0x1000) (i32.mul (local.get $i) (i32.const 64))))
            (call $emit_fde (local.get $desc_ptr) (local.get $cie_x64))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $x64_lp)
          )
        )

        ;; Emit AArch64 CIE + 48 AArch64 FDEs
        (local.set $cie_arm (call $emit_cie (i32.const 1)))
        (local.set $i (i32.const 48))
        (block $arm_done
          (loop $arm_lp
            (br_if $arm_done (i32.ge_u (local.get $i) (i32.const 96)))
            (local.set $desc_ptr (i32.add (i32.const 0x1000) (i32.mul (local.get $i) (i32.const 64))))
            (call $emit_fde (local.get $desc_ptr) (local.get $cie_arm))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $arm_lp)
          )
        )

        ;; Emit .eh_frame zero-length terminator
        (call $emit_u32 (i32.const 0))
        (local.set $eh_len (i32.sub (global.get $out_pos) (i32.const 0x4000)))

        ;; Hash raw generated .eh_frame bytes
        (call $hash_u32 (local.get $eh_len))
        (call $hash_bytes (i32.const 0x4000) (local.get $eh_len))

        ;; Decode and execute the generated .eh_frame CIEs/FDEs to verify every row
        (local.set $fdes_ok (call $verify_eh_frame (i32.const 0x4000) (global.get $out_pos)))
        (if (i32.ne (local.get $fdes_ok) (i32.const 96))
          (then (unreachable))
        )
        (call $hash_u32 (local.get $fdes_ok))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $rounds_lp)
      )
    )

    (call $hash_u32 (global.get $total_rows))
    (call $hash_u32 (global.get $total_ops))
    (global.get $hash)
  )
)
