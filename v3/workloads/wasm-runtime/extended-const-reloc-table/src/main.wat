(module
  ;; ==========================================================================
  ;; extended-const-reloc-table (Wasm 3.0)
  ;;
  ;; Handcrafted dynamic-linker relocation & GOT/PLT evaluator demonstrating
  ;; Wasm 3.0 extended-const arithmetic (i32/i64 add/sub/mul + global.get)
  ;; inside global initializers, active data-segment offset expressions, and
  ;; active element-segment offset expressions, paired with bulk-memory ops.
  ;; ==========================================================================

  (type $op_fn  (func (param i32 i32 i32) (result i32)))
  (type $red_fn (func (param i64 i64) (result i64)))

  ;; 2 pages = 131,072 bytes
  (memory $mem 2)

  ;; Funcref PLT table relocated via extended-const elem offsets
  (table $plt_table 64 funcref)

  ;; ==========================================================================
  ;; Base Layout Constants & Extended-Const Relocated Globals (i32 & i64)
  ;; ==========================================================================
  (global $MEM_BASE      i32 (i32.const 4096))
  (global $STRIDE_SYM    i32 (i32.const 16))
  (global $STRIDE_RELOC  i32 (i32.const 16))
  (global $SEED_SYMS     i32 (i32.const 8))
  (global $SEED_RELOCS   i32 (i32.const 8))
  (global $TABLE_BASE    i32 (i32.const 8))
  (global $TABLE_STRIDE  i32 (i32.const 4))

  ;; Relocated immutable section addresses via pure i32 add/sub/mul extended-const
  (global $SEC_RODATA_ADDR i32
    (i32.add (i32.const 4096) (i32.mul (i32.const 16) (i32.const 16)))) ;; 4352

  (global $SEC_SYMTAB_ADDR i32
    (i32.sub
      (i32.add (i32.const 4352) (i32.mul (i32.const 64) (i32.const 8)))
      (i32.const 128))) ;; 4736

  (global $SEC_RELOC_ADDR i32
    (i32.add
      (i32.add
        (i32.const 4736)
        (i32.mul (i32.const 8) (i32.const 16)))
      (i32.const 128))) ;; 4992

  ;; Relocated PLT table bases via extended-const
  (global $SEC_PLT_SLOT_BASE i32
    (i32.sub
      (i32.add (i32.const 8) (i32.mul (i32.const 4) (i32.const 2)))
      (i32.const 4))) ;; 12

  (global $PLT_RESOLVER_BASE i32
    (i32.add (i32.const 12) (i32.mul (i32.const 2) (i32.const 4)))) ;; 20

  (global $PLT_REDUCE_BASE i32
    (i32.sub
      (i32.add (i32.const 12) (i32.mul (i32.const 4) (i32.const 4)))
      (i32.const 2))) ;; 26

  ;; Mutable working arena addresses computed via extended-const
  (global $WORK_SYMTAB i32
    (i32.add (i32.const 4096) (i32.mul (i32.const 1024) (i32.const 4)))) ;; 8192

  (global $WORK_RELOCS i32
    (i32.add (i32.const 8192) (i32.mul (i32.const 256) (i32.const 16)))) ;; 12288

  (global $WORK_GOT i32
    (i32.add (i32.const 12288) (i32.mul (i32.const 512) (i32.const 16)))) ;; 20480

  (global $WORK_TEXT i32
    (i32.add (i32.const 20480) (i32.mul (i32.const 256) (i32.const 8)))) ;; 22528

  (global $WORK_MIRROR i32
    (i32.add (i32.const 22528) (i32.mul (i32.const 64) (i32.const 32)))) ;; 24576

  (global $WORK_TOTAL_BYTES i32
    (i32.sub
      (i32.add (i32.const 24576) (i32.mul (i32.const 64) (i32.const 64)))
      (i32.const 8192))) ;; 20480

  ;; Extended-const 64-bit virtual address bases & FNV-1a constants (i64 add/sub/mul)
  (global $VADDR_BASE_64 i64
    (i64.mul
      (i64.add (i64.const 0x100000) (i64.const 0x4000))
      (i64.const 16)))

  (global $VADDR_TEXT_64 i64
    (i64.add
      (i64.mul (i64.add (i64.const 0x100000) (i64.const 0x4000)) (i64.const 16))
      (i64.mul (i64.const 4096) (i64.const 3))))

  (global $VADDR_GOT_64 i64
    (i64.sub
      (i64.add
        (i64.mul (i64.const 0x104000) (i64.const 16))
        (i64.mul (i64.const 4096) (i64.const 8)))
      (i64.const 512)))

  (global $FNV_OFFSET_64 i64
    (i64.add
      (i64.mul (i64.const 0x65f94e7242111192) (i64.const 2))
      (i64.const 1))) ;; 0xcbf29ce484222325

  (global $FNV_PRIME_64 i64
    (i64.add
      (i64.mul (i64.const 0x10000000000) (i64.const 1))
      (i64.const 435))) ;; 0x100000001b3

  (global $REL_MAGIC_64 i64
    (i64.sub
      (i64.add
        (i64.mul (i64.const 0x100000001b3) (i64.const 17))
        (i64.const 0x1047e00))
      (i64.const 0x12345678)))

  ;; ==========================================================================
  ;; Active Data Segments Positioned via Extended-Const Offset Expressions
  ;; ==========================================================================

  ;; Section header / rodata descriptor table (64 bytes = 16 i32 words)
  (data (memory $mem)
    (i32.add (i32.const 4096) (i32.mul (i32.const 16) (i32.const 16)))
    "\11\22\33\44\55\66\77\88\99\aa\bb\cc\dd\ee\ff\01"
    "\00\10\00\00\00\20\00\00\00\30\00\00\00\40\00\00"
    "\37\13\c0\de\ef\be\ad\de\0d\f0\fe\ca\ce\fa\ed\fe"
    "\07\00\00\00\13\00\00\00\29\00\00\00\43\00\00\00"
  )

  ;; Seed symbol table: 8 entries * 16 bytes (name_hash, sec_id, offset, flags)
  (data (memory $mem)
    (i32.sub
      (i32.add (i32.const 4352) (i32.mul (i32.const 64) (i32.const 8)))
      (i32.const 128))
    "\a1\b2\c3\d4\00\00\00\00\10\00\00\00\01\00\00\00"
    "\e5\f6\07\18\01\00\00\00\24\00\00\00\02\00\00\00"
    "\29\3a\4b\5c\02\00\00\00\48\00\00\00\03\00\00\00"
    "\6d\7e\8f\90\03\00\00\00\80\00\00\00\01\00\00\00"
    "\13\57\9b\df\00\00\00\00\c0\00\00\00\02\00\00\00"
    "\24\68\ac\f0\01\00\00\00\00\01\00\00\03\00\00\00"
    "\fe\dc\ba\98\02\00\00\00\40\01\00\00\01\00\00\00"
    "\76\54\32\10\03\00\00\00\90\01\00\00\02\00\00\00"
  )

  ;; Seed relocation table: 8 entries * 16 bytes (target_off, sym_idx, r_type, addend)
  (data (memory $mem)
    (i32.add
      (i32.add
        (i32.const 4736)
        (i32.mul (i32.const 8) (i32.const 16)))
      (i32.const 128))
    "\00\00\00\00\00\00\00\00\00\00\00\00\10\00\00\00"
    "\08\00\00\00\01\00\00\00\01\00\00\00\fc\ff\ff\ff"
    "\10\00\00\00\02\00\00\00\02\00\00\00\20\00\00\00"
    "\18\00\00\00\03\00\00\00\03\00\00\00\05\00\00\00"
    "\20\00\00\00\04\00\00\00\04\00\00\00\40\00\00\00"
    "\28\00\00\00\05\00\00\00\00\00\00\00\80\00\00\00"
    "\30\00\00\00\06\00\00\00\01\00\00\00\18\00\00\00"
    "\38\00\00\00\07\00\00\00\03\00\00\00\02\00\00\00"
  )

  ;; Passive template segment initialized via bulk-memory `memory.init`
  (data $code_template
    "\41\00\28\02\00\41\04\6a\36\02\00\20\00\41\01\6a"
    "\22\00\41\40\49\0d\00\0b\20\01\42\05\7e\42\07\7c"
    "\10\02\1a\20\02\28\02\08\20\03\6c\73\36\02\04\0f"
    "\de\c0\ad\fb\99\88\77\66\55\44\33\22\11\00\ff\ee"
  )

  ;; ==========================================================================
  ;; Active Elem Segments Positioned via Extended-Const Offset Expressions
  ;; ==========================================================================

  ;; Core transform handlers at slot 12..19
  (elem (table $plt_table)
    (i32.sub
      (i32.add (i32.const 8) (i32.mul (i32.const 4) (i32.const 2)))
      (i32.const 4))
    func
    $op_add_rot $op_xor_mul $op_sub_mix $op_aval32
    $op_got_bias $op_slide_hash $op_seg_fold $op_crc_step
  )

  ;; Relocation resolver handlers at slot 20..23
  (elem (table $plt_table)
    (i32.add (i32.const 12) (i32.mul (i32.const 2) (i32.const 4)))
    func
    $rel_abs32 $rel_rel32 $rel_got_off $rel_plt_tramp
  )

  ;; 64-bit verification reduction kernels at slot 26..29
  (elem (table $plt_table)
    (i32.sub
      (i32.add (i32.const 12) (i32.mul (i32.const 4) (i32.const 4)))
      (i32.const 2))
    func
    $red_fnv64 $red_splitmix $red_xorshift $red_vaddr_mix
  )

  ;; ==========================================================================
  ;; Relocated PLT Handler Functions
  ;; ==========================================================================

  (func $op_add_rot (type $op_fn) (param $a i32) (param $b i32) (param $c i32) (result i32)
    (i32.rotl (i32.add (local.get $a) (i32.xor (local.get $b) (local.get $c))) (i32.const 7))
  )

  (func $op_xor_mul (type $op_fn) (param $a i32) (param $b i32) (param $c i32) (result i32)
    (i32.mul
      (i32.xor (local.get $a) (i32.add (local.get $b) (i32.const 0x9e3779b9)))
      (i32.or (local.get $c) (i32.const 1)))
  )

  (func $op_sub_mix (type $op_fn) (param $a i32) (param $b i32) (param $c i32) (result i32)
    (i32.xor
      (i32.sub (local.get $a) (i32.rotr (local.get $b) (i32.const 5)))
      (i32.mul (local.get $c) (i32.const 0x85ebca6b)))
  )

  (func $op_aval32 (type $op_fn) (param $a i32) (param $b i32) (param $c i32) (result i32)
    (local $x i32)
    (local.set $x (i32.xor (local.get $a) (i32.add (local.get $b) (local.get $c))))
    (local.set $x (i32.mul (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 16))) (i32.const 0x7feb352d)))
    (local.set $x (i32.mul (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 15))) (i32.const 0x846ca68b)))
    (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 16)))
  )

  (func $op_got_bias (type $op_fn) (param $a i32) (param $b i32) (param $c i32) (result i32)
    (i32.add
      (i32.sub (local.get $a) (global.get $WORK_GOT))
      (i32.xor (local.get $b) (i32.shl (local.get $c) (i32.const 3))))
  )

  (func $op_slide_hash (type $op_fn) (param $a i32) (param $b i32) (param $c i32) (result i32)
    (i32.xor
      (i32.mul (i32.add (local.get $a) (global.get $SEC_RODATA_ADDR)) (i32.const 16777619))
      (i32.add (local.get $b) (local.get $c)))
  )

  (func $op_seg_fold (type $op_fn) (param $a i32) (param $b i32) (param $c i32) (result i32)
    (i32.add
      (i32.rotl (local.get $a) (i32.const 13))
      (i32.sub (local.get $b) (i32.rotl (local.get $c) (i32.const 9))))
  )

  (func $op_crc_step (type $op_fn) (param $a i32) (param $b i32) (param $c i32) (result i32)
    (local $v i32)
    (local.set $v (i32.xor (local.get $a) (local.get $b)))
    (i32.xor
      (i32.shr_u (local.get $v) (i32.const 1))
      (i32.and (i32.sub (i32.const 0) (i32.and (local.get $v) (i32.const 1))) (i32.xor (i32.const 0xedb88320) (local.get $c))))
  )

  ;; Relocation resolver kernels (dispatched via PLT slot 20..23)
  (func $rel_abs32 (type $op_fn) (param $sym_addr i32) (param $target_addr i32) (param $addend i32) (result i32)
    (i32.add (local.get $sym_addr) (local.get $addend))
  )

  (func $rel_rel32 (type $op_fn) (param $sym_addr i32) (param $target_addr i32) (param $addend i32) (result i32)
    (i32.sub (i32.add (local.get $sym_addr) (local.get $addend)) (local.get $target_addr))
  )

  (func $rel_got_off (type $op_fn) (param $sym_addr i32) (param $target_addr i32) (param $addend i32) (result i32)
    (i32.add (i32.sub (local.get $sym_addr) (global.get $WORK_GOT)) (local.get $addend))
  )

  (func $rel_plt_tramp (type $op_fn) (param $sym_addr i32) (param $target_addr i32) (param $addend i32) (result i32)
    ;; Dispatch into relocated core PLT table [12..19]
    (local $slot i32)
    (local.set $slot
      (i32.add
        (global.get $SEC_PLT_SLOT_BASE)
        (i32.and (i32.add (local.get $sym_addr) (local.get $addend)) (i32.const 7))))
    (call_indirect $plt_table (type $op_fn)
      (local.get $sym_addr)
      (local.get $target_addr)
      (local.get $addend)
      (local.get $slot))
  )

  ;; 64-bit reduction kernels (dispatched via PLT slot 26..29)
  (func $red_fnv64 (type $red_fn) (param $acc i64) (param $val i64) (result i64)
    (i64.mul (i64.xor (local.get $acc) (local.get $val)) (global.get $FNV_PRIME_64))
  )

  (func $red_splitmix (type $red_fn) (param $acc i64) (param $val i64) (result i64)
    (local $z i64)
    (local.set $z (i64.add (local.get $acc) (i64.add (local.get $val) (i64.const 0x9e3779b97f4a7c15))))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $red_xorshift (type $red_fn) (param $acc i64) (param $val i64) (result i64)
    (local $x i64)
    (local.set $x (i64.xor (local.get $acc) (i64.rotl (local.get $val) (i64.const 19))))
    (local.set $x (i64.xor (local.get $x) (i64.shl (local.get $x) (i64.const 13))))
    (local.set $x (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 7))))
    (i64.xor (local.get $x) (i64.shl (local.get $x) (i64.const 17)))
  )

  (func $red_vaddr_mix (type $red_fn) (param $acc i64) (param $val i64) (result i64)
    (i64.xor
      (i64.rotl (i64.add (local.get $acc) (global.get $REL_MAGIC_64)) (i64.const 11))
      (i64.mul (i64.xor (local.get $val) (global.get $VADDR_TEXT_64)) (global.get $FNV_PRIME_64)))
  )

  ;; ==========================================================================
  ;; Dynamic Linker Pass: Synthesize Symbols & Relocations, Patch GOT/TEXT,
  ;; Compact & Verify Relocated Image
  ;; ==========================================================================

  (func $populate_tables (param $pass i32)
    (local $i i32)
    (local $rng i32)
    (local $ptr i32)
    (local $ro_word i32)

    ;; Copy seed symbols & seed relocations from extended-const active segments
    (memory.copy
      (global.get $WORK_SYMTAB)
      (global.get $SEC_SYMTAB_ADDR)
      (i32.mul (global.get $SEED_SYMS) (global.get $STRIDE_SYM)))

    (memory.copy
      (global.get $WORK_RELOCS)
      (global.get $SEC_RELOC_ADDR)
      (i32.mul (global.get $SEED_RELOCS) (global.get $STRIDE_RELOC)))

    ;; Stamp passive code template across the 2048-byte working .text section (32 * 64B)
    (local.set $i (i32.const 0))
    (loop $stamp_text
      (memory.init $code_template
        (i32.add (global.get $WORK_TEXT) (i32.shl (local.get $i) (i32.const 6)))
        (i32.const 0)
        (i32.const 64))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $stamp_text (i32.lt_u (local.get $i) (i32.const 32)))
    )

    ;; Synthesize remaining 248 symbols (8..255) deterministically from rodata + pass
    (local.set $rng (i32.xor (i32.mul (local.get $pass) (i32.const 0x9e3779b9)) (i32.const 0x243f6a88)))
    (local.set $i (global.get $SEED_SYMS))
    (loop $gen_syms
      (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
      (local.set $ro_word
        (i32.load (i32.add (global.get $SEC_RODATA_ADDR) (i32.shl (i32.and (local.get $i) (i32.const 15)) (i32.const 2)))))
      (local.set $ptr (i32.add (global.get $WORK_SYMTAB) (i32.mul (local.get $i) (global.get $STRIDE_SYM))))
      ;; name_hash
      (i32.store offset=0 (local.get $ptr) (i32.xor (local.get $rng) (local.get $ro_word)))
      ;; sec_id (0..3)
      (i32.store offset=4 (local.get $ptr) (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 3)))
      ;; section offset (aligned to 4, in 0..2044)
      (i32.store offset=8 (local.get $ptr) (i32.and (i32.shr_u (local.get $rng) (i32.const 12)) (i32.const 0x7fc)))
      ;; flags (1..3)
      (i32.store offset=12 (local.get $ptr) (i32.add (i32.and (local.get $rng) (i32.const 3)) (i32.const 1)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $gen_syms (i32.lt_u (local.get $i) (i32.const 256)))
    )

    ;; Synthesize remaining 504 relocations (8..511)
    (local.set $i (global.get $SEED_RELOCS))
    (loop $gen_relocs
      (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
      (local.set $ptr (i32.add (global.get $WORK_RELOCS) (i32.mul (local.get $i) (global.get $STRIDE_RELOC))))
      ;; target_off in .text (aligned to 8, 0..2040)
      (i32.store offset=0 (local.get $ptr) (i32.and (i32.shl (local.get $i) (i32.const 3)) (i32.const 0x7f8)))
      ;; sym_idx (0..255)
      (i32.store offset=4 (local.get $ptr) (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 255)))
      ;; r_type (0..4)
      (i32.store offset=8 (local.get $ptr) (i32.rem_u (i32.shr_u (local.get $rng) (i32.const 24)) (i32.const 5)))
      ;; addend (signed small offset)
      (i32.store offset=12 (local.get $ptr) (i32.sub (i32.and (local.get $rng) (i32.const 255)) (i32.const 128)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $gen_relocs (i32.lt_u (local.get $i) (i32.const 512)))
    )
  )

  (func $apply_relocations (param $pass i32) (param $acc i64) (result i64)
    (local $i i32)
    (local $rptr i32)
    (local $sptr i32)
    (local $target_off i32)
    (local $target_addr i32)
    (local $sym_idx i32)
    (local $r_type i32)
    (local $addend i32)
    (local $sec_id i32)
    (local $sym_off i32)
    (local $sym_addr i32)
    (local $slide i32)
    (local $patched32 i32)
    (local $patched64 i64)
    (local $got_slot i32)
    (local $red_slot i32)

    ;; ASLR-style deterministic slide per pass
    (local.set $slide (i32.shl (i32.and (i32.mul (local.get $pass) (i32.const 37)) (i32.const 255)) (i32.const 4)))

    (local.set $i (i32.const 0))
    (loop $rel_loop
      (local.set $rptr (i32.add (global.get $WORK_RELOCS) (i32.mul (local.get $i) (global.get $STRIDE_RELOC))))
      (local.set $target_off (i32.load offset=0 (local.get $rptr)))
      (local.set $sym_idx    (i32.load offset=4 (local.get $rptr)))
      (local.set $r_type     (i32.load offset=8 (local.get $rptr)))
      (local.set $addend     (i32.load offset=12 (local.get $rptr)))

      (local.set $sptr (i32.add (global.get $WORK_SYMTAB) (i32.mul (local.get $sym_idx) (global.get $STRIDE_SYM))))
      (local.set $sec_id  (i32.load offset=4 (local.get $sptr)))
      (local.set $sym_off (i32.load offset=8 (local.get $sptr)))

      ;; Resolve section base using relocated globals + slide
      (local.set $sym_addr
        (i32.add
          (i32.add (local.get $sym_off) (local.get $slide))
          (if (result i32) (i32.eq (local.get $sec_id) (i32.const 0))
            (then (global.get $SEC_RODATA_ADDR))
            (else
              (if (result i32) (i32.eq (local.get $sec_id) (i32.const 1))
                (then (global.get $WORK_TEXT))
                (else
                  (if (result i32) (i32.eq (local.get $sec_id) (i32.const 2))
                    (then (global.get $WORK_GOT))
                    (else (global.get $WORK_SYMTAB)))))))))

      (local.set $target_addr (i32.add (global.get $WORK_TEXT) (local.get $target_off)))
      (local.set $got_slot (i32.add (global.get $WORK_GOT) (i32.shl (local.get $sym_idx) (i32.const 3))))

      (if (i32.lt_u (local.get $r_type) (i32.const 4))
        (then
          ;; Dispatch through extended-const relocated resolver PLT slots [20..23]
          (local.set $patched32
            (call_indirect $plt_table (type $op_fn)
              (local.get $sym_addr)
              (local.get $target_addr)
              (local.get $addend)
              (i32.add (global.get $PLT_RESOLVER_BASE) (local.get $r_type))))

          ;; Patch .text word & update GOT entry (64-bit extended-const virtual address)
          (i32.store (local.get $target_addr)
            (i32.xor (i32.load (local.get $target_addr)) (local.get $patched32)))

          (local.set $patched64
            (i64.add
              (global.get $VADDR_TEXT_64)
              (i64.extend_i32_u (local.get $patched32))))
          (i64.store (local.get $got_slot)
            (i64.xor (i64.load (local.get $got_slot)) (local.get $patched64)))
        )
        (else
          ;; Type 4: 64-bit virtual address relocation with extended-const bases
          (local.set $patched64
            (i64.add
              (i64.sub (global.get $VADDR_GOT_64) (global.get $VADDR_BASE_64))
              (i64.add
                (i64.extend_i32_u (local.get $sym_addr))
                (i64.extend_i32_s (local.get $addend)))))
          (i64.store (local.get $target_addr)
            (i64.xor (i64.load (local.get $target_addr)) (local.get $patched64)))
          (i64.store (local.get $got_slot)
            (i64.add (i64.load (local.get $got_slot)) (local.get $patched64)))
        )
      )

      ;; Fold into running 64-bit accumulator via relocated reduction PLT slots [26..29]
      (local.set $red_slot
        (i32.add (global.get $PLT_REDUCE_BASE) (i32.and (i32.add (local.get $i) (local.get $pass)) (i32.const 3))))
      (local.set $acc
        (call_indirect $plt_table (type $red_fn)
          (local.get $acc)
          (i64.load (local.get $got_slot))
          (local.get $red_slot)))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $rel_loop (i32.lt_u (local.get $i) (i32.const 512)))
    )

    ;; Bulk-memory mirror snapshot: copy GOT (2048B) + patched .text (2048B) into WORK_MIRROR
    (memory.copy (global.get $WORK_MIRROR) (global.get $WORK_GOT) (i32.const 2048))
    (memory.copy (i32.add (global.get $WORK_MIRROR) (i32.const 2048)) (global.get $WORK_TEXT) (i32.const 2048))

    ;; Fold mirrored image into 64-bit checksum
    (local.set $i (i32.const 0))
    (loop $hash_mirror
      (local.set $acc
        (call $red_fnv64
          (local.get $acc)
          (i64.load (i32.add (global.get $WORK_MIRROR) (i32.shl (local.get $i) (i32.const 3))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $hash_mirror (i32.lt_u (local.get $i) (i32.const 512)))
    )

    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Exported Pure & Idempotent Entrypoint
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $pass i32)
    (local $acc i64)

    ;; Reset all mutable working memory to guarantee 100% idempotency
    (memory.fill (global.get $WORK_SYMTAB) (i32.const 0) (global.get $WORK_TOTAL_BYTES))

    ;; Seed accumulator from extended-const 64-bit FNV offset + magic
    (local.set $acc (i64.xor (global.get $FNV_OFFSET_64) (global.get $REL_MAGIC_64)))

    ;; Execute 48 dynamic-link passes across relocated sections & PLT tables
    (local.set $pass (i32.const 0))
    (loop $passes
      (call $populate_tables (local.get $pass))
      (local.set $acc (call $apply_relocations (local.get $pass) (local.get $acc)))
      (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
      (br_if $passes (i32.lt_u (local.get $pass) (i32.const 48)))
    )

    (local.get $acc)
  )
)
