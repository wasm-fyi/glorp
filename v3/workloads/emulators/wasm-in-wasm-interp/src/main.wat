(module
  ;; ==========================================================================
  ;; Wasm-in-Wasm 1.0 Direct-Threaded Tail-Call Interpreter (Wasm 3.0)
  ;; Features: tail-call, typed-function-references, multi-value, branch-hinting
  ;; ==========================================================================

  ;; Typed function reference signatures
  (type $handler_t (func (param i32 i32 i32 i32) (result i32)))
  (type $sec_parser_t (func (param i32 i32)))

  ;; 2 pages (128 KiB):
  ;;   0x0000..0x0FFF : Embedded Wasm 1.0 guest module binaries (read-only)
  ;;   0x1000..0x13FF : Parsed module metadata (types, funcs, globals, entry)
  ;;   0x2000..0x4FFF : Pre-linked CFG jump target table (4 bytes per pc byte)
  ;;   0x5000..0x5FFF : Operand value stack ($sp)
  ;;   0x6000..0x6FFF : Call frame stack ($cp, 24 bytes/frame)
  ;;   0x7000..0x7FFF : Control label stack ($lp, 16 bytes/label)
  ;;   0x8000..0x8FFF : Local variables frame stack ($fp, $fp_top)
  ;;   0x9000..0x9FFF : Pre-scanner control stack scratch
  ;;   0x10000..0x1FFFF : Guest 64 KiB linear memory
  (memory 2)

  ;; Non-nullable typed function reference dispatch table (256 Wasm 1.0 opcodes)
  (table $dispatch 256 (ref $handler_t) (ref.func $op_trap))

  ;; Typed section parser table (Wasm binary section IDs 0..15)
  (table $sec_parsers 16 (ref $sec_parser_t) (ref.func $sec_skip))

  ;; Interpreter globals
  (global $lp (mut i32) (i32.const 0x7000))
  (global $fp_top (mut i32) (i32.const 0x8000))
  (global $entry_func (mut i32) (i32.const 0))
  (global $num_funcs (mut i32) (i32.const 0))
  (global $instr_count (mut i32) (i32.const 0))

  ;; ==========================================================================
  ;; Embedded Authentic Wasm 1.0 MVP Guest Modules (validated --features=wasm1)
  ;; ==========================================================================

  ;; Guest 0 (offset 0x0000, len 417): guest_arith.wasm (fib, gcd, modpow)
  (data (i32.const 0x0000)
    "\00\61\73\6d\01\00\00\00\01\17\04\60\01\7f\01\7f\60\02\7f\7f\01\7f\60\03\7f\7f\7f\01\7f\60\00\01"
    "\7f\03\05\04\00\01\02\03\07\07\01\03\72\75\6e\00\03\0a\ec\01\04\1c\00\20\00\41\01\4c\04\40\20\00"
    "\0f\0b\20\00\41\01\6b\10\00\20\00\41\02\6b\10\00\6a\0b\22\01\01\7f\02\40\03\40\20\01\45\0d\01\20"
    "\00\20\01\70\21\02\20\01\21\00\20\02\21\01\0c\00\0b\0b\20\00\0b\41\01\01\7f\41\01\21\03\20\00\20"
    "\02\70\21\00\02\40\03\40\20\01\45\0d\01\20\01\41\01\71\04\40\20\03\20\00\6c\20\02\70\21\03\0b\20"
    "\00\20\00\6c\20\02\70\21\00\20\01\41\01\76\21\01\0c\00\0b\0b\20\03\0b\68\01\04\7f\41\11\10\00\21"
    "\00\41\01\21\01\02\40\03\40\20\01\41\18\4a\0d\01\20\01\41\91\02\6c\41\2a\6a\20\01\41\db\00\6c\41"
    "\12\6a\10\01\21\02\20\01\41\05\6a\20\01\41\07\6c\41\03\6a\41\e5\07\10\02\21\03\20\00\41\05\77\20"
    "\03\41\1f\6c\20\02\20\03\69\20\02\67\6a\6a\6a\73\21\00\20\01\41\01\6a\21\01\0c\00\0b\0b\20\00\0b"
    "\00\7f\04\6e\61\6d\65\01\13\03\00\03\66\69\62\01\03\67\63\64\02\06\6d\6f\64\70\6f\77\02\38\04\00"
    "\01\00\01\6e\01\03\00\01\61\01\01\62\02\01\74\02\04\00\04\62\61\73\65\01\03\65\78\70\02\03\6d\6f"
    "\64\03\03\72\65\73\03\04\00\03\61\63\63\01\01\69\02\01\67\03\01\70\03\29\03\01\02\00\04\64\6f\6e"
    "\65\01\05\61\67\61\69\6e\02\02\00\04\64\6f\6e\65\01\04\6c\6f\6f\70\03\02\00\03\65\6e\64\01\02\6c"
    "\70"
  )

  ;; Guest 1 (offset 0x0400, len 464): guest_sieve.wasm (Sieve of Eratosthenes)
  (data (i32.const 0x0400)
    "\00\61\73\6d\01\00\00\00\01\05\01\60\00\01\7f\03\02\01\00\05\03\01\00\01\06\06\01\7f\01\41\00\0b"
    "\07\07\01\03\72\75\6e\00\00\0a\8f\02\01\8c\02\01\05\7f\41\d8\04\21\00\41\c5\bb\f2\88\78\24\00\41"
    "\02\21\01\02\40\03\40\20\01\20\00\4e\0d\01\20\01\41\01\3a\00\00\20\01\41\01\6a\21\01\0c\00\0b\0b"
    "\41\02\21\01\02\40\03\40\20\01\20\01\6c\20\00\4a\0d\01\20\01\2d\00\00\04\40\20\01\20\01\6c\21\02"
    "\02\40\03\40\20\02\20\00\4e\0d\01\20\02\41\00\3a\00\00\20\02\20\01\6a\21\02\0c\00\0b\0b\0b\20\01"
    "\41\01\6a\21\01\0c\00\0b\0b\41\00\21\03\41\02\21\01\02\40\03\40\20\01\20\00\4e\0d\01\20\01\2d\00"
    "\00\04\40\41\80\08\20\03\41\02\74\6a\20\01\36\02\00\23\00\20\01\73\41\93\83\80\08\6c\24\00\20\03"
    "\41\01\6a\21\03\0b\20\01\41\01\6a\21\01\0c\00\0b\0b\41\00\21\04\41\00\21\01\02\40\03\40\20\01\20"
    "\03\4e\0d\01\41\80\08\20\01\41\02\74\6a\28\02\00\21\02\20\04\20\02\41\00\20\02\6b\20\01\41\01\71"
    "\1b\6a\21\04\20\01\41\01\6a\21\01\0c\00\0b\0b\23\00\20\04\20\03\41\10\74\6a\73\0b\00\92\01\04\6e"
    "\61\6d\65\02\16\01\00\05\00\01\6e\01\01\69\02\01\6a\03\03\63\6e\74\04\03\73\75\6d\03\65\01\00\0a"
    "\00\09\69\6e\69\74\5f\64\6f\6e\65\01\07\69\6e\69\74\5f\6c\70\02\0a\6f\75\74\65\72\5f\64\6f\6e\65"
    "\03\08\6f\75\74\65\72\5f\6c\70\05\0a\69\6e\6e\65\72\5f\64\6f\6e\65\06\08\69\6e\6e\65\72\5f\6c\70"
    "\07\08\63\6f\6c\5f\64\6f\6e\65\08\06\63\6f\6c\5f\6c\70\0a\07\72\64\5f\64\6f\6e\65\0b\05\72\64\5f"
    "\6c\70\07\0c\01\00\09\70\72\69\6d\65\5f\61\63\63"
  )

  ;; Guest 2 (offset 0x0800, len 675): guest_vm.wasm (br_table + Gnome Sort + CRC32)
  (data (i32.const 0x0800)
    "\00\61\73\6d\01\00\00\00\01\0c\02\60\03\7f\7f\7f\01\7f\60\00\01\7f\03\03\02\00\01\05\03\01\00\01"
    "\07\07\01\03\72\75\6e\00\01\0a\9a\03\02\57\00\02\40\02\40\02\40\02\40\02\40\02\40\02\40\20\00\0e"
    "\06\00\01\02\03\04\05\06\0b\20\01\20\02\6a\0f\0b\20\01\20\02\6b\0f\0b\20\01\20\02\41\11\6c\73\0f"
    "\0b\20\01\41\03\77\20\02\6a\0f\0b\20\01\41\05\78\20\02\73\0f\0b\20\01\41\03\6c\20\02\6b\0f\0b\20"
    "\01\20\02\73\0b\bf\02\01\07\7f\41\00\28\02\00\41\04\28\02\00\73\21\02\41\30\21\01\41\00\21\00\02"
    "\40\03\40\20\00\20\01\4e\0d\01\20\02\41\8d\cc\e5\00\6c\41\df\e6\bb\e3\03\6a\21\02\41\80\02\20\00"
    "\41\02\74\6a\20\02\41\10\75\36\02\00\20\00\41\01\6a\21\00\0c\00\0b\0b\41\01\21\00\02\40\03\40\20"
    "\00\20\01\4e\0d\01\41\80\02\20\00\41\01\6b\41\02\74\6a\28\02\00\21\03\41\80\02\20\00\41\02\74\6a"
    "\28\02\00\21\04\20\03\20\04\4c\04\40\20\00\41\01\6a\21\00\05\41\80\02\20\00\41\01\6b\41\02\74\6a"
    "\20\04\36\02\00\41\80\02\20\00\41\02\74\6a\20\03\36\02\00\20\00\41\01\6b\21\00\20\00\45\04\40\41"
    "\01\21\00\0b\0b\0c\00\0b\0b\41\08\28\02\00\21\05\41\00\21\00\02\40\03\40\20\00\20\01\4e\0d\01\41"
    "\80\02\20\00\41\02\74\6a\28\02\00\21\03\20\00\41\06\70\20\05\20\03\10\00\21\05\20\05\20\03\41\ff"
    "\01\71\73\21\05\41\00\21\06\02\40\03\40\20\06\41\08\4e\0d\01\20\05\41\01\76\41\a0\86\e2\ed\7e\73"
    "\20\05\41\01\76\20\05\41\01\71\1b\21\05\20\06\41\01\6a\21\06\0c\00\0b\0b\20\00\41\01\6a\21\00\0c"
    "\00\0b\0b\20\05\0b\0b\16\01\00\41\00\0b\10\13\37\c0\de\fe\ed\fa\ce\de\ad\be\ef\ca\fe\ba\be\00\c2"
    "\01\04\6e\61\6d\65\01\0a\01\00\07\73\74\65\70\5f\6f\70\02\2c\02\00\03\00\02\6f\70\01\03\61\63\63"
    "\02\01\78\01\07\00\01\69\01\01\6e\02\03\72\6e\67\03\01\61\04\01\62\05\03\61\63\63\06\03\62\69\74"
    "\03\80\01\02\00\07\00\07\64\65\66\61\75\6c\74\01\05\63\61\73\65\35\02\05\63\61\73\65\34\03\05\63"
    "\61\73\65\33\04\05\63\61\73\65\32\05\05\63\61\73\65\31\06\05\63\61\73\65\30\01\08\00\08\67\65\6e"
    "\5f\64\6f\6e\65\01\06\67\65\6e\5f\6c\70\02\09\73\6f\72\74\5f\64\6f\6e\65\03\07\73\6f\72\74\5f\6c"
    "\70\06\07\76\6d\5f\64\6f\6e\65\07\05\76\6d\5f\6c\70\08\08\63\72\63\5f\64\6f\6e\65\09\06\63\72\63"
    "\5f\6c\70"
  )

  ;; ==========================================================================
  ;; Populate Typed Function Reference Tables (elem segments)
  ;; ==========================================================================
  (elem (table $sec_parsers) (i32.const 1) (ref $sec_parser_t)
    (ref.func $parse_type_sec)   ;; 1: Type
    (ref.func $sec_skip)         ;; 2: Import
    (ref.func $parse_func_sec)   ;; 3: Function
    (ref.func $sec_skip)         ;; 4: Table
    (ref.func $sec_skip)         ;; 5: Memory
    (ref.func $parse_global_sec) ;; 6: Global
    (ref.func $parse_export_sec) ;; 7: Export
    (ref.func $sec_skip)         ;; 8: Start
    (ref.func $sec_skip)         ;; 9: Element
    (ref.func $parse_code_sec)   ;; 10: Code
    (ref.func $parse_data_sec)   ;; 11: Data
  )

  (elem (table $dispatch) (i32.const 0x01) (ref $handler_t)
    (ref.func $op_nop)   ;; 0x01
    (ref.func $op_block) ;; 0x02
    (ref.func $op_loop)  ;; 0x03
    (ref.func $op_if)    ;; 0x04
    (ref.func $op_else)  ;; 0x05
  )
  (elem (table $dispatch) (i32.const 0x0b) (ref $handler_t)
    (ref.func $op_end)      ;; 0x0b
    (ref.func $op_br)       ;; 0x0c
    (ref.func $op_br_if)    ;; 0x0d
    (ref.func $op_br_table) ;; 0x0e
    (ref.func $op_return)   ;; 0x0f
    (ref.func $op_call)     ;; 0x10
  )
  (elem (table $dispatch) (i32.const 0x1a) (ref $handler_t)
    (ref.func $op_drop)   ;; 0x1a
    (ref.func $op_select) ;; 0x1b
  )
  (elem (table $dispatch) (i32.const 0x20) (ref $handler_t)
    (ref.func $op_local_get)  ;; 0x20
    (ref.func $op_local_set)  ;; 0x21
    (ref.func $op_local_tee)  ;; 0x22
    (ref.func $op_global_get) ;; 0x23
    (ref.func $op_global_set) ;; 0x24
  )
  (elem (table $dispatch) (i32.const 0x28) (ref $handler_t)
    (ref.func $op_i32_load) ;; 0x28
  )
  (elem (table $dispatch) (i32.const 0x2c) (ref $handler_t)
    (ref.func $op_i32_load8_s) ;; 0x2c
    (ref.func $op_i32_load8_u) ;; 0x2d
  )
  (elem (table $dispatch) (i32.const 0x36) (ref $handler_t)
    (ref.func $op_i32_store) ;; 0x36
  )
  (elem (table $dispatch) (i32.const 0x3a) (ref $handler_t)
    (ref.func $op_i32_store8) ;; 0x3a
  )
  (elem (table $dispatch) (i32.const 0x41) (ref $handler_t)
    (ref.func $op_i32_const) ;; 0x41
  )
  (elem (table $dispatch) (i32.const 0x45) (ref $handler_t)
    (ref.func $op_i32_eqz)  ;; 0x45
    (ref.func $op_i32_eq)   ;; 0x46
    (ref.func $op_i32_ne)   ;; 0x47
    (ref.func $op_i32_lt_s) ;; 0x48
    (ref.func $op_i32_lt_u) ;; 0x49
    (ref.func $op_i32_gt_s) ;; 0x4a
    (ref.func $op_i32_gt_u) ;; 0x4b
    (ref.func $op_i32_le_s) ;; 0x4c
    (ref.func $op_i32_le_u) ;; 0x4d
    (ref.func $op_i32_ge_s) ;; 0x4e
    (ref.func $op_i32_ge_u) ;; 0x4f
  )
  (elem (table $dispatch) (i32.const 0x67) (ref $handler_t)
    (ref.func $op_i32_clz)    ;; 0x67
    (ref.func $op_i32_ctz)    ;; 0x68
    (ref.func $op_i32_popcnt) ;; 0x69
    (ref.func $op_i32_add)    ;; 0x6a
    (ref.func $op_i32_sub)    ;; 0x6b
    (ref.func $op_i32_mul)    ;; 0x6c
    (ref.func $op_i32_div_s)  ;; 0x6d
    (ref.func $op_i32_div_u)  ;; 0x6e
    (ref.func $op_i32_rem_s)  ;; 0x6f
    (ref.func $op_i32_rem_u)  ;; 0x70
    (ref.func $op_i32_and)    ;; 0x71
    (ref.func $op_i32_or)     ;; 0x72
    (ref.func $op_i32_xor)    ;; 0x73
    (ref.func $op_i32_shl)    ;; 0x74
    (ref.func $op_i32_shr_s)  ;; 0x75
    (ref.func $op_i32_shr_u)  ;; 0x76
    (ref.func $op_i32_rotl)   ;; 0x77
    (ref.func $op_i32_rotr)   ;; 0x78
  )

  ;; ==========================================================================
  ;; Multi-Value LEB128 Decoders with Branch Hinting
  ;; ==========================================================================

  ;; Returns (value, next_pc)
  (func $read_uleb (param $pc i32) (result i32 i32)
    (local $b i32)
    (local $res i32)
    (local $shift i32)

    (local.set $b (i32.load8_u (local.get $pc)))
    ;; Fast path: 1-byte ULEB128 (overwhelmingly likely)
    (@metadata.code.branch_hint "\01")
    (if (i32.lt_u (local.get $b) (i32.const 128))
      (then
        (return (local.get $b) (i32.add (local.get $pc) (i32.const 1)))
      )
    )

    ;; Multi-byte ULEB128 loop
    (local.set $res (i32.and (local.get $b) (i32.const 0x7f)))
    (local.set $shift (i32.const 7))
    (local.set $pc (i32.add (local.get $pc) (i32.const 1)))
    (loop $lp
      (local.set $b (i32.load8_u (local.get $pc)))
      (local.set $pc (i32.add (local.get $pc) (i32.const 1)))
      (local.set $res
        (i32.or (local.get $res)
          (i32.shl (i32.and (local.get $b) (i32.const 0x7f)) (local.get $shift))))
      (local.set $shift (i32.add (local.get $shift) (i32.const 7)))
      (@metadata.code.branch_hint "\00")
      (br_if $lp (i32.ge_u (local.get $b) (i32.const 128)))
    )
    (local.get $res)
    (local.get $pc)
  )

  ;; Returns (signed_i32_value, next_pc)
  (func $read_sleb (param $pc i32) (result i32 i32)
    (local $b i32)
    (local $res i32)
    (local $shift i32)

    (local.set $b (i32.load8_u (local.get $pc)))
    ;; Fast path: 1-byte SLEB128
    (@metadata.code.branch_hint "\01")
    (if (i32.lt_u (local.get $b) (i32.const 128))
      (then
        ;; Sign-extend 7-bit signed value
        (return
          (i32.shr_s (i32.shl (local.get $b) (i32.const 25)) (i32.const 25))
          (i32.add (local.get $pc) (i32.const 1))
        )
      )
    )

    (local.set $res (i32.const 0))
    (local.set $shift (i32.const 0))
    (loop $lp
      (local.set $b (i32.load8_u (local.get $pc)))
      (local.set $pc (i32.add (local.get $pc) (i32.const 1)))
      (local.set $res
        (i32.or (local.get $res)
          (i32.shl (i32.and (local.get $b) (i32.const 0x7f)) (local.get $shift))))
      (local.set $shift (i32.add (local.get $shift) (i32.const 7)))
      (@metadata.code.branch_hint "\00")
      (br_if $lp (i32.ge_u (local.get $b) (i32.const 128)))
    )
    (if (i32.and (i32.lt_u (local.get $shift) (i32.const 32))
                 (i32.and (local.get $b) (i32.const 0x40)))
      (then
        (local.set $res (i32.or (local.get $res) (i32.shl (i32.const -1) (local.get $shift))))
      )
    )
    (local.get $res)
    (local.get $pc)
  )

  ;; ==========================================================================
  ;; Wasm 1.0 Binary Section Parsers (invoked via typed call_ref $sec_parser_t)
  ;; ==========================================================================

  (func $sec_skip (param $pos i32) (param $end i32))

  ;; Section 1: Type section -> 0x1000 + idx*8 = [n_params, n_results]
  (func $parse_type_sec (param $pos i32) (param $end i32)
    (local $cnt i32)
    (local $i i32)
    (local $np i32)
    (local $nr i32)
    (local $base i32)
    (call $read_uleb (local.get $pos))
    (local.set $pos)
    (local.set $cnt)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $cnt)))
        ;; skip 0x60 func type tag
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (call $read_uleb (local.get $pos))
        (local.set $pos)
        (local.set $np)
        (local.set $pos (i32.add (local.get $pos) (local.get $np)))
        (call $read_uleb (local.get $pos))
        (local.set $pos)
        (local.set $nr)
        (local.set $pos (i32.add (local.get $pos) (local.get $nr)))
        (local.set $base (i32.add (i32.const 0x1000) (i32.shl (local.get $i) (i32.const 3))))
        (i32.store (local.get $base) (local.get $np))
        (i32.store (i32.add (local.get $base) (i32.const 4)) (local.get $nr))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Section 3: Function section -> 0x1100 + idx*16 = [type_idx, code_pc, code_end, n_locals]
  (func $parse_func_sec (param $pos i32) (param $end i32)
    (local $cnt i32)
    (local $i i32)
    (local $tidx i32)
    (call $read_uleb (local.get $pos))
    (local.set $pos)
    (local.set $cnt)
    (global.set $num_funcs (local.get $cnt))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $cnt)))
        (call $read_uleb (local.get $pos))
        (local.set $pos)
        (local.set $tidx)
        (i32.store (i32.add (i32.const 0x1100) (i32.shl (local.get $i) (i32.const 4))) (local.get $tidx))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Section 6: Global section -> 0x1300 + idx*4
  (func $parse_global_sec (param $pos i32) (param $end i32)
    (local $cnt i32)
    (local $i i32)
    (local $val i32)
    (call $read_uleb (local.get $pos))
    (local.set $pos)
    (local.set $cnt)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $cnt)))
        ;; skip valtype + mutability (2 bytes) + 0x41 (i32.const)
        (local.set $pos (i32.add (local.get $pos) (i32.const 3)))
        (call $read_sleb (local.get $pos))
        (local.set $pos)
        (local.set $val)
        ;; skip 0x0b end
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (i32.store (i32.add (i32.const 0x1300) (i32.shl (local.get $i) (i32.const 2))) (local.get $val))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Section 7: Export section -> finds exported function "run"
  (func $parse_export_sec (param $pos i32) (param $end i32)
    (local $cnt i32)
    (local $i i32)
    (local $nlen i32)
    (local $kind i32)
    (local $idx i32)
    (call $read_uleb (local.get $pos))
    (local.set $pos)
    (local.set $cnt)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $cnt)))
        (call $read_uleb (local.get $pos))
        (local.set $pos)
        (local.set $nlen)
        (local.set $pos (i32.add (local.get $pos) (local.get $nlen)))
        (local.set $kind (i32.load8_u (local.get $pos)))
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (call $read_uleb (local.get $pos))
        (local.set $pos)
        (local.set $idx)
        (if (i32.eqz (local.get $kind))
          (then (global.set $entry_func (local.get $idx)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Control-flow pre-linker: scans a function body to populate 0x2000 + (pc << 2)
  ;;   block/loop : [end_pc]
  ;;   if         : [(end_pc << 16) | else_pc]
  ;;   else       : [end_pc]
  (func $link_func_cfg (param $pc i32) (param $end_pc i32)
    (local $sp i32)
    (local $op i32)
    (local $cnt i32)
    (local $k i32)
    (local $open_pc i32)
    (local $else_pc i32)
    (local $dummy i32)

    ;; Scanner stack at 0x9000, 8 bytes/entry: [open_pc, else_pc]
    (local.set $sp (i32.const 0x9000))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $pc) (local.get $end_pc)))
        (local.set $op (i32.load8_u (local.get $pc)))

        ;; block (0x02), loop (0x03), if (0x04)
        (if (i32.and (i32.ge_u (local.get $op) (i32.const 0x02))
                     (i32.le_u (local.get $op) (i32.const 0x04)))
          (then
            (i32.store (local.get $sp) (local.get $pc))
            (i32.store (i32.add (local.get $sp) (i32.const 4)) (i32.const 0))
            (local.set $sp (i32.add (local.get $sp) (i32.const 8)))
            (local.set $pc (i32.add (local.get $pc) (i32.const 2))) ;; opcode + blocktype
            (br $lp)
          )
        )

        ;; else (0x05)
        (if (i32.eq (local.get $op) (i32.const 0x05))
          (then
            (i32.store (i32.sub (local.get $sp) (i32.const 4)) (local.get $pc))
            (local.set $pc (i32.add (local.get $pc) (i32.const 1)))
            (br $lp)
          )
        )

        ;; end (0x0b)
        (if (i32.eq (local.get $op) (i32.const 0x0b))
          (then
            (br_if $done (i32.le_u (local.get $sp) (i32.const 0x9000)))
            (local.set $sp (i32.sub (local.get $sp) (i32.const 8)))
            (local.set $open_pc (i32.load (local.get $sp)))
            (local.set $else_pc (i32.load (i32.add (local.get $sp) (i32.const 4))))
            (if (i32.eq (i32.load8_u (local.get $open_pc)) (i32.const 0x04))
              (then
                ;; if: pack (end_pc << 16) | else_pc
                (i32.store
                  (i32.add (i32.const 0x2000) (i32.shl (local.get $open_pc) (i32.const 2)))
                  (i32.or (i32.shl (local.get $pc) (i32.const 16)) (local.get $else_pc))
                )
                (if (local.get $else_pc)
                  (then
                    (i32.store
                      (i32.add (i32.const 0x2000) (i32.shl (local.get $else_pc) (i32.const 2)))
                      (local.get $pc)
                    )
                  )
                )
              )
              (else
                ;; block/loop: store end_pc
                (i32.store
                  (i32.add (i32.const 0x2000) (i32.shl (local.get $open_pc) (i32.const 2)))
                  (local.get $pc)
                )
              )
            )
            (local.set $pc (i32.add (local.get $pc) (i32.const 1)))
            (br $lp)
          )
        )

        ;; br (0x0c), br_if (0x0d), call (0x10), local.*/global.* (0x20..0x24): 1 ULEB
        (if (i32.or
              (i32.or (i32.eq (local.get $op) (i32.const 0x0c))
                      (i32.eq (local.get $op) (i32.const 0x0d)))
              (i32.or (i32.eq (local.get $op) (i32.const 0x10))
                      (i32.and (i32.ge_u (local.get $op) (i32.const 0x20))
                               (i32.le_u (local.get $op) (i32.const 0x24)))))
          (then
            (call $read_uleb (i32.add (local.get $pc) (i32.const 1)))
            (local.set $pc)
            (local.set $dummy)
            (br $lp)
          )
        )

        ;; br_table (0x0e): count + (count+1) ULEBs
        (if (i32.eq (local.get $op) (i32.const 0x0e))
          (then
            (call $read_uleb (i32.add (local.get $pc) (i32.const 1)))
            (local.set $pc)
            (local.set $cnt)
            (local.set $k (i32.const 0))
            (loop $bt_lp
              (call $read_uleb (local.get $pc))
              (local.set $pc)
              (local.set $dummy)
              (local.set $k (i32.add (local.get $k) (i32.const 1)))
              (br_if $bt_lp (i32.le_u (local.get $k) (local.get $cnt)))
            )
            (br $lp)
          )
        )

        ;; load/store (0x28..0x3e): align ULEB + offset ULEB
        (if (i32.and (i32.ge_u (local.get $op) (i32.const 0x28))
                     (i32.le_u (local.get $op) (i32.const 0x3e)))
          (then
            (call $read_uleb (i32.add (local.get $pc) (i32.const 1)))
            (local.set $pc)
            (local.set $dummy)
            (call $read_uleb (local.get $pc))
            (local.set $pc)
            (local.set $dummy)
            (br $lp)
          )
        )

        ;; i32.const (0x41): 1 SLEB
        (if (i32.eq (local.get $op) (i32.const 0x41))
          (then
            (call $read_sleb (i32.add (local.get $pc) (i32.const 1)))
            (local.set $pc)
            (local.set $dummy)
            (br $lp)
          )
        )

        ;; All other 1-byte opcodes
        (local.set $pc (i32.add (local.get $pc) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Section 10: Code section
  (func $parse_code_sec (param $pos i32) (param $end i32)
    (local $cnt i32)
    (local $i i32)
    (local $body_sz i32)
    (local $body_end i32)
    (local $ld_cnt i32)
    (local $j i32)
    (local $nloc i32)
    (local $tot_loc i32)
    (local $fbase i32)

    (call $read_uleb (local.get $pos))
    (local.set $pos)
    (local.set $cnt)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $cnt)))
        (call $read_uleb (local.get $pos))
        (local.set $pos)
        (local.set $body_sz)
        (local.set $body_end (i32.add (local.get $pos) (local.get $body_sz)))

        ;; Parse local declarations
        (call $read_uleb (local.get $pos))
        (local.set $pos)
        (local.set $ld_cnt)
        (local.set $tot_loc (i32.const 0))
        (local.set $j (i32.const 0))
        (block $ld_done
          (loop $ld_lp
            (br_if $ld_done (i32.ge_u (local.get $j) (local.get $ld_cnt)))
            (call $read_uleb (local.get $pos))
            (local.set $pos)
            (local.set $nloc)
            (local.set $tot_loc (i32.add (local.get $tot_loc) (local.get $nloc)))
            ;; skip valtype byte
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $ld_lp)
          )
        )

        ;; Store [code_pc, code_end, tot_loc] in function table
        (local.set $fbase (i32.add (i32.const 0x1100) (i32.shl (local.get $i) (i32.const 4))))
        (i32.store (i32.add (local.get $fbase) (i32.const 4)) (local.get $pos))
        (i32.store (i32.add (local.get $fbase) (i32.const 8)) (local.get $body_end))
        (i32.store (i32.add (local.get $fbase) (i32.const 12)) (local.get $tot_loc))

        ;; Pre-link structured control flow targets
        (call $link_func_cfg (local.get $pos) (local.get $body_end))

        (local.set $pos (local.get $body_end))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Section 11: Data section -> copies active segments into guest memory (0x10000+)
  (func $parse_data_sec (param $pos i32) (param $end i32)
    (local $cnt i32)
    (local $i i32)
    (local $off i32)
    (local $dlen i32)
    (local $k i32)
    (local $dummy i32)

    (call $read_uleb (local.get $pos))
    (local.set $pos)
    (local.set $cnt)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $cnt)))
        ;; memidx (0x00) + i32.const (0x41)
        (call $read_uleb (local.get $pos))
        (local.set $pos)
        (local.set $dummy)
        (local.set $pos (i32.add (local.get $pos) (i32.const 1))) ;; skip 0x41
        (call $read_sleb (local.get $pos))
        (local.set $pos)
        (local.set $off)
        (local.set $pos (i32.add (local.get $pos) (i32.const 1))) ;; skip 0x0b
        (call $read_uleb (local.get $pos))
        (local.set $pos)
        (local.set $dlen)
        (local.set $k (i32.const 0))
        (block $cp_done
          (loop $cp_lp
            (br_if $cp_done (i32.ge_u (local.get $k) (local.get $dlen)))
            (i32.store8
              (i32.add (i32.const 0x10000) (i32.add (local.get $off) (local.get $k)))
              (i32.load8_u (i32.add (local.get $pos) (local.get $k)))
            )
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $cp_lp)
          )
        )
        (local.set $pos (i32.add (local.get $pos) (local.get $dlen)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Multi-value Module Loader: validates \00asm\01\00\00\00 and dispatches
  ;; section parsers via typed function reference call_ref!
  ;; Returns (entry_func_idx, num_funcs)
  (func $load_module (param $base i32) (param $len i32) (result i32 i32)
    (local $pos i32)
    (local $end i32)
    (local $sec_id i32)
    (local $sec_sz i32)
    (local $sec_end i32)
    (local $z i32)

    ;; Verify magic "\00asm" (0x6d736100) and version 1
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (i32.load (local.get $base)) (i32.const 0x6d736100))
      (then (unreachable))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (i32.load (i32.add (local.get $base) (i32.const 4))) (i32.const 1))
      (then (unreachable))
    )

    ;; Zero guest 64 KiB linear memory (16384 words)
    (local.set $z (i32.const 0x10000))
    (loop $zero_mem
      (i64.store (local.get $z) (i64.const 0))
      (local.set $z (i32.add (local.get $z) (i32.const 8)))
      (@metadata.code.branch_hint "\01")
      (br_if $zero_mem (i32.lt_u (local.get $z) (i32.const 0x20000)))
    )

    (global.set $entry_func (i32.const 0))
    (global.set $num_funcs (i32.const 0))

    (local.set $pos (i32.add (local.get $base) (i32.const 8)))
    (local.set $end (i32.add (local.get $base) (local.get $len)))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $pos) (local.get $end)))
        (local.set $sec_id (i32.load8_u (local.get $pos)))
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (call $read_uleb (local.get $pos))
        (local.set $pos)
        (local.set $sec_sz)
        (local.set $sec_end (i32.add (local.get $pos) (local.get $sec_sz)))

        (if (i32.lt_u (local.get $sec_id) (i32.const 16))
          (then
            ;; Typed function reference call_ref dispatch to section parser
            (call_ref $sec_parser_t
              (local.get $pos)
              (local.get $sec_end)
              (table.get $sec_parsers (local.get $sec_id))
            )
          )
        )
        (local.set $pos (local.get $sec_end))
        (br $lp)
      )
    )

    (global.get $entry_func)
    (global.get $num_funcs)
  )

  ;; ==========================================================================
  ;; Direct-Threaded Tail-Call Opcode Handlers
  ;; Signature: (pc, sp, fp, cp) -> i32
  ;; ==========================================================================

  (func $op_trap (type $handler_t)
    (unreachable)
  )

  ;; Helper: tail-call function return
  (func $do_return (param $sp i32) (param $fp i32) (param $cp i32) (result i32)
    (local $frame i32)
    (local $ret_pc i32)
    (local $caller_fp i32)
    (local $caller_lp i32)
    (local $arity i32)
    (local $caller_sp i32)
    (local $ret_val i32)

    (local.set $frame (i32.sub (local.get $cp) (i32.const 24)))
    (local.set $ret_pc (i32.load (local.get $frame)))
    (local.set $caller_fp (i32.load (i32.add (local.get $frame) (i32.const 4))))
    (local.set $caller_lp (i32.load (i32.add (local.get $frame) (i32.const 8))))
    (local.set $arity (i32.load (i32.add (local.get $frame) (i32.const 12))))
    (local.set $caller_sp (i32.load (i32.add (local.get $frame) (i32.const 16))))
    (global.set $fp_top (i32.load (i32.add (local.get $frame) (i32.const 20))))
    (global.set $lp (local.get $caller_lp))

    (if (local.get $arity)
      (then
        (local.set $ret_val (i32.load (i32.sub (local.get $sp) (i32.const 4))))
        (i32.store (local.get $caller_sp) (local.get $ret_val))
        (local.set $caller_sp (i32.add (local.get $caller_sp) (i32.const 4)))
      )
    )

    ;; Top-level frame returned: hand result back to host benchmark()
    (@metadata.code.branch_hint "\00")
    (if (i32.le_u (local.get $frame) (i32.const 0x6000))
      (then
        (return (i32.load (i32.sub (local.get $caller_sp) (i32.const 4))))
      )
    )

    (return_call_indirect $dispatch (type $handler_t)
      (local.get $ret_pc)
      (local.get $caller_sp)
      (local.get $caller_fp)
      (local.get $frame)
      (i32.load8_u (local.get $ret_pc))
    )
  )

  ;; Helper: tail-call branch to relative label depth
  (func $do_branch (param $depth i32) (param $sp i32) (param $fp i32) (param $cp i32) (result i32)
    (local $lbl_addr i32)
    (local $kind i32)
    (local $target_pc i32)
    (local $saved_sp i32)
    (local $arity i32)
    (local $val i32)
    (local $frame_lp i32)

    ;; Label entry at lp - (depth + 1) * 16
    (local.set $lbl_addr
      (i32.sub (global.get $lp) (i32.shl (i32.add (local.get $depth) (i32.const 1)) (i32.const 4))))
    (local.set $kind (i32.load (local.get $lbl_addr)))
    (local.set $target_pc (i32.load (i32.add (local.get $lbl_addr) (i32.const 4))))
    (local.set $saved_sp (i32.load (i32.add (local.get $lbl_addr) (i32.const 8))))
    (local.set $arity (i32.load (i32.add (local.get $lbl_addr) (i32.const 12))))

    (if (local.get $arity)
      (then
        (local.set $val (i32.load (i32.sub (local.get $sp) (i32.const 4))))
        (i32.store (local.get $saved_sp) (local.get $val))
        (local.set $sp (i32.add (local.get $saved_sp) (i32.const 4)))
      )
      (else
        (local.set $sp (local.get $saved_sp))
      )
    )

    ;; If kind == 1 (loop): keep loop label on stack, jump to loop header
    (@metadata.code.branch_hint "\01")
    (if (local.get $kind)
      (then
        (global.set $lp (i32.add (local.get $lbl_addr) (i32.const 16)))
        (return_call_indirect $dispatch (type $handler_t)
          (local.get $target_pc)
          (local.get $sp)
          (local.get $fp)
          (local.get $cp)
          (i32.load8_u (local.get $target_pc))
        )
      )
    )

    ;; Block / If / Function label: pop label
    (global.set $lp (local.get $lbl_addr))
    (local.set $frame_lp (i32.load (i32.sub (local.get $cp) (i32.const 16))))
    (@metadata.code.branch_hint "\00")
    (if (i32.eq (local.get $lbl_addr) (local.get $frame_lp))
      (then
        (return_call $do_return (local.get $sp) (local.get $fp) (local.get $cp))
      )
    )

    (return_call_indirect $dispatch (type $handler_t)
      (local.get $target_pc)
      (local.get $sp)
      (local.get $fp)
      (local.get $cp)
      (i32.load8_u (local.get $target_pc))
    )
  )

  ;; 0x01 nop
  (func $op_nop (type $handler_t)
    (local $npc i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get 1) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x02 block
  (func $op_block (type $handler_t)
    (local $pc i32)
    (local $end_pc i32)
    (local $arity i32)
    (local $lp i32)
    (local $npc i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $pc (local.get 0))
    (local.set $arity (i32.ne (i32.load8_u (i32.add (local.get $pc) (i32.const 1))) (i32.const 0x40)))
    (local.set $end_pc (i32.load (i32.add (i32.const 0x2000) (i32.shl (local.get $pc) (i32.const 2)))))
    (local.set $lp (global.get $lp))
    (i32.store (local.get $lp) (i32.const 0)) ;; kind=block
    (i32.store (i32.add (local.get $lp) (i32.const 4)) (i32.add (local.get $end_pc) (i32.const 1)))
    (i32.store (i32.add (local.get $lp) (i32.const 8)) (local.get 1))
    (i32.store (i32.add (local.get $lp) (i32.const 12)) (local.get $arity))
    (global.set $lp (i32.add (local.get $lp) (i32.const 16)))
    (local.set $npc (i32.add (local.get $pc) (i32.const 2)))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get 1) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x03 loop
  (func $op_loop (type $handler_t)
    (local $pc i32)
    (local $lp i32)
    (local $npc i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $pc (local.get 0))
    (local.set $npc (i32.add (local.get $pc) (i32.const 2)))
    (local.set $lp (global.get $lp))
    (i32.store (local.get $lp) (i32.const 1)) ;; kind=loop
    (i32.store (i32.add (local.get $lp) (i32.const 4)) (local.get $npc))
    (i32.store (i32.add (local.get $lp) (i32.const 8)) (local.get 1))
    (i32.store (i32.add (local.get $lp) (i32.const 12)) (i32.const 0))
    (global.set $lp (i32.add (local.get $lp) (i32.const 16)))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get 1) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x04 if
  (func $op_if (type $handler_t)
    (local $pc i32)
    (local $sp i32)
    (local $cond i32)
    (local $packed i32)
    (local $else_pc i32)
    (local $end_pc i32)
    (local $arity i32)
    (local $lp i32)
    (local $npc i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $pc (local.get 0))
    (local.set $sp (i32.sub (local.get 1) (i32.const 4)))
    (local.set $cond (i32.load (local.get $sp)))
    (local.set $arity (i32.ne (i32.load8_u (i32.add (local.get $pc) (i32.const 1))) (i32.const 0x40)))
    (local.set $packed (i32.load (i32.add (i32.const 0x2000) (i32.shl (local.get $pc) (i32.const 2)))))
    (local.set $else_pc (i32.and (local.get $packed) (i32.const 0xffff)))
    (local.set $end_pc (i32.shr_u (local.get $packed) (i32.const 16)))

    (if (local.get $cond)
      (then
        ;; Enter then-branch
        (local.set $lp (global.get $lp))
        (i32.store (local.get $lp) (i32.const 0))
        (i32.store (i32.add (local.get $lp) (i32.const 4)) (i32.add (local.get $end_pc) (i32.const 1)))
        (i32.store (i32.add (local.get $lp) (i32.const 8)) (local.get $sp))
        (i32.store (i32.add (local.get $lp) (i32.const 12)) (local.get $arity))
        (global.set $lp (i32.add (local.get $lp) (i32.const 16)))
        (local.set $npc (i32.add (local.get $pc) (i32.const 2)))
      )
      (else
        (if (local.get $else_pc)
          (then
            ;; Enter else-branch
            (local.set $lp (global.get $lp))
            (i32.store (local.get $lp) (i32.const 0))
            (i32.store (i32.add (local.get $lp) (i32.const 4)) (i32.add (local.get $end_pc) (i32.const 1)))
            (i32.store (i32.add (local.get $lp) (i32.const 8)) (local.get $sp))
            (i32.store (i32.add (local.get $lp) (i32.const 12)) (local.get $arity))
            (global.set $lp (i32.add (local.get $lp) (i32.const 16)))
            (local.set $npc (i32.add (local.get $else_pc) (i32.const 1)))
          )
          (else
            ;; Skip entire if without pushing label
            (local.set $npc (i32.add (local.get $end_pc) (i32.const 1)))
          )
        )
      )
    )
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get $sp) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x05 else (reached at end of then-branch -> jump past end and pop if label)
  (func $op_else (type $handler_t)
    (local $end_pc i32)
    (local $npc i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $end_pc (i32.load (i32.add (i32.const 0x2000) (i32.shl (local.get 0) (i32.const 2)))))
    (global.set $lp (i32.sub (global.get $lp) (i32.const 16)))
    (local.set $npc (i32.add (local.get $end_pc) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get 1) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x0b end
  (func $op_end (type $handler_t)
    (local $new_lp i32)
    (local $frame_lp i32)
    (local $npc i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $new_lp (i32.sub (global.get $lp) (i32.const 16)))
    (global.set $lp (local.get $new_lp))
    (local.set $frame_lp (i32.load (i32.sub (local.get 3) (i32.const 16))))
    (@metadata.code.branch_hint "\00")
    (if (i32.eq (local.get $new_lp) (local.get $frame_lp))
      (then
        (return_call $do_return (local.get 1) (local.get 2) (local.get 3))
      )
    )
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get 1) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x0c br
  (func $op_br (type $handler_t)
    (local $depth i32)
    (local $dummy i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $dummy)
    (local.set $depth)
    (return_call $do_branch (local.get $depth) (local.get 1) (local.get 2) (local.get 3))
  )

  ;; 0x0d br_if
  (func $op_br_if (type $handler_t)
    (local $depth i32)
    (local $npc i32)
    (local $sp i32)
    (local $cond i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $npc)
    (local.set $depth)
    (local.set $sp (i32.sub (local.get 1) (i32.const 4)))
    (local.set $cond (i32.load (local.get $sp)))
    (@metadata.code.branch_hint "\00")
    (if (local.get $cond)
      (then
        (return_call $do_branch (local.get $depth) (local.get $sp) (local.get 2) (local.get 3))
      )
    )
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get $sp) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x0e br_table
  (func $op_br_table (type $handler_t)
    (local $pc i32)
    (local $sp i32)
    (local $idx i32)
    (local $cnt i32)
    (local $k i32)
    (local $depth i32)
    (local $chosen i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $sp (i32.sub (local.get 1) (i32.const 4)))
    (local.set $idx (i32.load (local.get $sp)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $pc)
    (local.set $cnt)
    (if (i32.gt_u (local.get $idx) (local.get $cnt))
      (then (local.set $idx (local.get $cnt)))
    )
    (local.set $k (i32.const 0))
    (local.set $chosen (i32.const 0))
    (loop $lp
      (call $read_uleb (local.get $pc))
      (local.set $pc)
      (local.set $depth)
      (if (i32.eq (local.get $k) (local.get $idx))
        (then (local.set $chosen (local.get $depth)))
      )
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br_if $lp (i32.le_u (local.get $k) (local.get $cnt)))
    )
    (return_call $do_branch (local.get $chosen) (local.get $sp) (local.get 2) (local.get 3))
  )

  ;; 0x0f return
  (func $op_return (type $handler_t)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (return_call $do_return (local.get 1) (local.get 2) (local.get 3))
  )

  ;; 0x10 call
  (func $op_call (type $handler_t)
    (local $fidx i32)
    (local $ret_pc i32)
    (local $fbase i32)
    (local $tidx i32)
    (local $code_pc i32)
    (local $code_end i32)
    (local $n_extra i32)
    (local $tbase i32)
    (local $n_params i32)
    (local $n_results i32)
    (local $caller_sp i32)
    (local $callee_fp i32)
    (local $old_fp_top i32)
    (local $i i32)
    (local $lp i32)
    (local $cp i32)

    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $ret_pc)
    (local.set $fidx)

    (local.set $fbase (i32.add (i32.const 0x1100) (i32.shl (local.get $fidx) (i32.const 4))))
    (local.set $tidx (i32.load (local.get $fbase)))
    (local.set $code_pc (i32.load (i32.add (local.get $fbase) (i32.const 4))))
    (local.set $code_end (i32.load (i32.add (local.get $fbase) (i32.const 8))))
    (local.set $n_extra (i32.load (i32.add (local.get $fbase) (i32.const 12))))

    (local.set $tbase (i32.add (i32.const 0x1000) (i32.shl (local.get $tidx) (i32.const 3))))
    (local.set $n_params (i32.load (local.get $tbase)))
    (local.set $n_results (i32.load (i32.add (local.get $tbase) (i32.const 4))))

    ;; Pop parameters into fresh callee locals frame
    (local.set $caller_sp (i32.sub (local.get 1) (i32.shl (local.get $n_params) (i32.const 2))))
    (local.set $old_fp_top (global.get $fp_top))
    (local.set $callee_fp (local.get $old_fp_top))

    (local.set $i (i32.const 0))
    (block $p_done
      (loop $p_lp
        (br_if $p_done (i32.ge_u (local.get $i) (local.get $n_params)))
        (i32.store
          (i32.add (local.get $callee_fp) (i32.shl (local.get $i) (i32.const 2)))
          (i32.load (i32.add (local.get $caller_sp) (i32.shl (local.get $i) (i32.const 2))))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $p_lp)
      )
    )
    ;; Zero-initialize extra locals
    (local.set $i (i32.const 0))
    (block $l_done
      (loop $l_lp
        (br_if $l_done (i32.ge_u (local.get $i) (local.get $n_extra)))
        (i32.store
          (i32.add (local.get $callee_fp) (i32.shl (i32.add (local.get $n_params) (local.get $i)) (i32.const 2)))
          (i32.const 0)
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l_lp)
      )
    )
    (global.set $fp_top
      (i32.add (local.get $callee_fp) (i32.shl (i32.add (local.get $n_params) (local.get $n_extra)) (i32.const 2))))

    ;; Push call frame (24 bytes)
    (local.set $cp (local.get 3))
    (local.set $lp (global.get $lp))
    (i32.store (local.get $cp) (local.get $ret_pc))
    (i32.store (i32.add (local.get $cp) (i32.const 4)) (local.get 2))
    (i32.store (i32.add (local.get $cp) (i32.const 8)) (local.get $lp))
    (i32.store (i32.add (local.get $cp) (i32.const 12)) (local.get $n_results))
    (i32.store (i32.add (local.get $cp) (i32.const 16)) (local.get $caller_sp))
    (i32.store (i32.add (local.get $cp) (i32.const 20)) (local.get $old_fp_top))

    ;; Push function-body label
    (i32.store (local.get $lp) (i32.const 0))
    (i32.store (i32.add (local.get $lp) (i32.const 4)) (local.get $code_end))
    (i32.store (i32.add (local.get $lp) (i32.const 8)) (local.get $caller_sp))
    (i32.store (i32.add (local.get $lp) (i32.const 12)) (local.get $n_results))
    (global.set $lp (i32.add (local.get $lp) (i32.const 16)))

    (return_call_indirect $dispatch (type $handler_t)
      (local.get $code_pc)
      (local.get $caller_sp)
      (local.get $callee_fp)
      (i32.add (local.get $cp) (i32.const 24))
      (i32.load8_u (local.get $code_pc))
    )
  )

  ;; 0x1a drop
  (func $op_drop (type $handler_t)
    (local $npc i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (i32.sub (local.get 1) (i32.const 4)) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x1b select
  (func $op_select (type $handler_t)
    (local $npc i32)
    (local $sp i32)
    (local $c i32)
    (local $v2 i32)
    (local $v1 i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $sp (i32.sub (local.get 1) (i32.const 12)))
    (local.set $v1 (i32.load (local.get $sp)))
    (local.set $v2 (i32.load (i32.add (local.get $sp) (i32.const 4))))
    (local.set $c (i32.load (i32.add (local.get $sp) (i32.const 8))))
    (i32.store (local.get $sp) (select (local.get $v1) (local.get $v2) (local.get $c)))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (i32.add (local.get $sp) (i32.const 4)) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x20 local.get
  (func $op_local_get (type $handler_t)
    (local $idx i32)
    (local $npc i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $npc)
    (local.set $idx)
    (i32.store (local.get 1) (i32.load (i32.add (local.get 2) (i32.shl (local.get $idx) (i32.const 2)))))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (i32.add (local.get 1) (i32.const 4)) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x21 local.set
  (func $op_local_set (type $handler_t)
    (local $idx i32)
    (local $npc i32)
    (local $sp i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $npc)
    (local.set $idx)
    (local.set $sp (i32.sub (local.get 1) (i32.const 4)))
    (i32.store (i32.add (local.get 2) (i32.shl (local.get $idx) (i32.const 2))) (i32.load (local.get $sp)))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get $sp) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x22 local.tee
  (func $op_local_tee (type $handler_t)
    (local $idx i32)
    (local $npc i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $npc)
    (local.set $idx)
    (i32.store
      (i32.add (local.get 2) (i32.shl (local.get $idx) (i32.const 2)))
      (i32.load (i32.sub (local.get 1) (i32.const 4))))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get 1) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x23 global.get
  (func $op_global_get (type $handler_t)
    (local $idx i32)
    (local $npc i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $npc)
    (local.set $idx)
    (i32.store (local.get 1) (i32.load (i32.add (i32.const 0x1300) (i32.shl (local.get $idx) (i32.const 2)))))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (i32.add (local.get 1) (i32.const 4)) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x24 global.set
  (func $op_global_set (type $handler_t)
    (local $idx i32)
    (local $npc i32)
    (local $sp i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $npc)
    (local.set $idx)
    (local.set $sp (i32.sub (local.get 1) (i32.const 4)))
    (i32.store (i32.add (i32.const 0x1300) (i32.shl (local.get $idx) (i32.const 2))) (i32.load (local.get $sp)))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get $sp) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x28 i32.load
  (func $op_i32_load (type $handler_t)
    (local $dummy i32)
    (local $off i32)
    (local $npc i32)
    (local $ea i32)
    (local $top i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $npc)
    (local.set $dummy)
    (call $read_uleb (local.get $npc))
    (local.set $npc)
    (local.set $off)
    (local.set $top (i32.sub (local.get 1) (i32.const 4)))
    (local.set $ea (i32.add (i32.const 0x10000) (i32.and (i32.add (i32.load (local.get $top)) (local.get $off)) (i32.const 0xfffc))))
    (i32.store (local.get $top) (i32.load (local.get $ea)))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get 1) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x2c i32.load8_s
  (func $op_i32_load8_s (type $handler_t)
    (local $dummy i32)
    (local $off i32)
    (local $npc i32)
    (local $ea i32)
    (local $top i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $npc)
    (local.set $dummy)
    (call $read_uleb (local.get $npc))
    (local.set $npc)
    (local.set $off)
    (local.set $top (i32.sub (local.get 1) (i32.const 4)))
    (local.set $ea (i32.add (i32.const 0x10000) (i32.and (i32.add (i32.load (local.get $top)) (local.get $off)) (i32.const 0xffff))))
    (i32.store (local.get $top) (i32.load8_s (local.get $ea)))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get 1) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x2d i32.load8_u
  (func $op_i32_load8_u (type $handler_t)
    (local $dummy i32)
    (local $off i32)
    (local $npc i32)
    (local $ea i32)
    (local $top i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $npc)
    (local.set $dummy)
    (call $read_uleb (local.get $npc))
    (local.set $npc)
    (local.set $off)
    (local.set $top (i32.sub (local.get 1) (i32.const 4)))
    (local.set $ea (i32.add (i32.const 0x10000) (i32.and (i32.add (i32.load (local.get $top)) (local.get $off)) (i32.const 0xffff))))
    (i32.store (local.get $top) (i32.load8_u (local.get $ea)))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get 1) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x36 i32.store
  (func $op_i32_store (type $handler_t)
    (local $dummy i32)
    (local $off i32)
    (local $npc i32)
    (local $sp i32)
    (local $ea i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $npc)
    (local.set $dummy)
    (call $read_uleb (local.get $npc))
    (local.set $npc)
    (local.set $off)
    (local.set $sp (i32.sub (local.get 1) (i32.const 8)))
    (local.set $ea (i32.add (i32.const 0x10000) (i32.and (i32.add (i32.load (local.get $sp)) (local.get $off)) (i32.const 0xfffc))))
    (i32.store (local.get $ea) (i32.load (i32.add (local.get $sp) (i32.const 4))))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get $sp) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x3a i32.store8
  (func $op_i32_store8 (type $handler_t)
    (local $dummy i32)
    (local $off i32)
    (local $npc i32)
    (local $sp i32)
    (local $ea i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_uleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $npc)
    (local.set $dummy)
    (call $read_uleb (local.get $npc))
    (local.set $npc)
    (local.set $off)
    (local.set $sp (i32.sub (local.get 1) (i32.const 8)))
    (local.set $ea (i32.add (i32.const 0x10000) (i32.and (i32.add (i32.load (local.get $sp)) (local.get $off)) (i32.const 0xffff))))
    (i32.store8 (local.get $ea) (i32.load (i32.add (local.get $sp) (i32.const 4))))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (local.get $sp) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; 0x41 i32.const
  (func $op_i32_const (type $handler_t)
    (local $val i32)
    (local $npc i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (call $read_sleb (i32.add (local.get 0) (i32.const 1)))
    (local.set $npc)
    (local.set $val)
    (i32.store (local.get 1) (local.get $val))
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $npc) (i32.add (local.get 1) (i32.const 4)) (local.get 2) (local.get 3)
      (i32.load8_u (local.get $npc)))
  )

  ;; ==========================================================================
  ;; i32 Comparison & Arithmetic Handlers (direct-threaded tail calls)
  ;; ==========================================================================

  (func $op_i32_eqz (type $handler_t)
    (local $npc i32) (local $t i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $t (i32.sub (local.get 1) (i32.const 4)))
    (i32.store (local.get $t) (i32.eqz (i32.load (local.get $t))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (local.get 1) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_eq (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.eq (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_ne (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.ne (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_lt_s (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.lt_s (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_lt_u (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.lt_u (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_gt_s (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.gt_s (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_gt_u (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.gt_u (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_le_s (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.le_s (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_le_u (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.le_u (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_ge_s (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.ge_s (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_ge_u (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.ge_u (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_clz (type $handler_t)
    (local $npc i32) (local $t i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $t (i32.sub (local.get 1) (i32.const 4)))
    (i32.store (local.get $t) (i32.clz (i32.load (local.get $t))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (local.get 1) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_ctz (type $handler_t)
    (local $npc i32) (local $t i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $t (i32.sub (local.get 1) (i32.const 4)))
    (i32.store (local.get $t) (i32.ctz (i32.load (local.get $t))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (local.get 1) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_popcnt (type $handler_t)
    (local $npc i32) (local $t i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $t (i32.sub (local.get 1) (i32.const 4)))
    (i32.store (local.get $t) (i32.popcnt (i32.load (local.get $t))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (local.get 1) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_add (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.add (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_sub (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.sub (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_mul (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.mul (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_div_s (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.div_s (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_div_u (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.div_u (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_rem_s (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.rem_s (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_rem_u (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.rem_u (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_and (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.and (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_or (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.or (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_xor (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.xor (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_shl (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.shl (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_shr_s (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.shr_s (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_shr_u (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.shr_u (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_rotl (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.rotl (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  (func $op_i32_rotr (type $handler_t)
    (local $npc i32) (local $s i32)
    (global.set $instr_count (i32.add (global.get $instr_count) (i32.const 1)))
    (local.set $s (i32.sub (local.get 1) (i32.const 8)))
    (i32.store (local.get $s) (i32.rotr (i32.load (local.get $s)) (i32.load (i32.add (local.get $s) (i32.const 4)))))
    (local.set $npc (i32.add (local.get 0) (i32.const 1)))
    (return_call_indirect $dispatch (type $handler_t) (local.get $npc) (i32.add (local.get $s) (i32.const 4)) (local.get 2) (local.get 3) (i32.load8_u (local.get $npc)))
  )

  ;; ==========================================================================
  ;; Interpreter Entry Point: Load & Execute Guest Wasm 1.0 Module
  ;; ==========================================================================

  (func $exec_guest (param $base i32) (param $len i32) (result i32)
    (local $entry i32)
    (local $nfuncs i32)
    (local $fbase i32)
    (local $code_pc i32)
    (local $code_end i32)
    (local $n_extra i32)
    (local $i i32)

    (call $load_module (local.get $base) (local.get $len))
    (local.set $nfuncs)
    (local.set $entry)

    (local.set $fbase (i32.add (i32.const 0x1100) (i32.shl (local.get $entry) (i32.const 4))))
    (local.set $code_pc (i32.load (i32.add (local.get $fbase) (i32.const 4))))
    (local.set $code_end (i32.load (i32.add (local.get $fbase) (i32.const 8))))
    (local.set $n_extra (i32.load (i32.add (local.get $fbase) (i32.const 12))))

    ;; Zero entry function locals at 0x8000
    (local.set $i (i32.const 0))
    (block $z_done
      (loop $z_lp
        (br_if $z_done (i32.ge_u (local.get $i) (local.get $n_extra)))
        (i32.store (i32.add (i32.const 0x8000) (i32.shl (local.get $i) (i32.const 2))) (i32.const 0))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $z_lp)
      )
    )
    (global.set $fp_top (i32.add (i32.const 0x8000) (i32.shl (local.get $n_extra) (i32.const 2))))

    ;; Initialize top-level call frame at 0x6000
    (i32.store (i32.const 0x6000) (i32.const 0))      ;; ret_pc
    (i32.store (i32.const 0x6004) (i32.const 0x8000)) ;; caller_fp
    (i32.store (i32.const 0x6008) (i32.const 0x7000)) ;; caller_lp
    (i32.store (i32.const 0x600c) (i32.const 1))      ;; arity = 1 (i32 result)
    (i32.store (i32.const 0x6010) (i32.const 0x5000)) ;; caller_sp
    (i32.store (i32.const 0x6014) (i32.const 0x8000)) ;; caller_fp_top

    ;; Push top-level function body label at 0x7000
    (i32.store (i32.const 0x7000) (i32.const 0))
    (i32.store (i32.const 0x7004) (local.get $code_end))
    (i32.store (i32.const 0x7008) (i32.const 0x5000))
    (i32.store (i32.const 0x700c) (i32.const 1))
    (global.set $lp (i32.const 0x7010))

    ;; Enter direct-threaded tail-call loop!
    (return_call_indirect $dispatch (type $handler_t)
      (local.get $code_pc)
      (i32.const 0x5000)
      (i32.const 0x8000)
      (i32.const 0x6018)
      (i32.load8_u (local.get $code_pc))
    )
  )

  ;; ==========================================================================
  ;; Exported Benchmark: Parse & Interpret all 3 Embedded Wasm 1.0 Modules
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $r0 i32)
    (local $r1 i32)
    (local $r2 i32)
    (local $h i32)
    (local $round i32)

    (global.set $instr_count (i32.const 0))
    (local.set $h (i32.const 0x811c9dc5))
    (local.set $round (i32.const 0))

    ;; Run 3 full parse + CFG-link + direct-threaded execution rounds
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $round) (i32.const 3)))

        ;; Module 0: guest_arith.wasm (native V8 reference: 145096035)
        (local.set $r0 (call $exec_guest (i32.const 0x0000) (i32.const 417)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $r0) (i32.const 145096035)) (then (unreachable)))

        ;; Module 1: guest_sieve.wasm (native V8 reference: 3662975403 / -631991893)
        (local.set $r1 (call $exec_guest (i32.const 0x0400) (i32.const 464)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $r1) (i32.const -631991893)) (then (unreachable)))

        ;; Module 2: guest_vm.wasm (native V8 reference: 4257600150 / -37367146)
        (local.set $r2 (call $exec_guest (i32.const 0x0800) (i32.const 675)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $r2) (i32.const -37367146)) (then (unreachable)))

        ;; Fold all 3 verified guest results + cumulative interpreted instruction count
        (local.set $h (i32.mul (i32.xor (local.get $h) (local.get $r0)) (i32.const 16777619)))
        (local.set $h (i32.mul (i32.xor (local.get $h) (local.get $r1)) (i32.const 16777619)))
        (local.set $h (i32.mul (i32.xor (local.get $h) (local.get $r2)) (i32.const 16777619)))
        (local.set $h (i32.mul (i32.xor (local.get $h) (global.get $instr_count)) (i32.const 16777619)))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $lp)
      )
    )

    (local.get $h)
  )
)
