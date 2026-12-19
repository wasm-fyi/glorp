(module
  ;; ==========================================================================
  ;; glorp v3: compiled-expr-jit-ir
  ;; Continuation-passing tail-call SQL expression VM in handwritten Wasm 3.0.
  ;;
  ;; Wasm 3.0 features exercised:
  ;;   - tail-call (return_call_indirect / return_call CPS threaded dispatch)
  ;;   - typed-function-references ((ref null $op_fn), call_ref $str_xform_fn)
  ;;   - multi-value (typed (val: i64, tag: i32) returns across VM ops)
  ;;   - branch-hinting (@metadata.code.branch_hint on NULL & loop fast paths)
  ;; ==========================================================================

  ;; Typed function signatures
  (type $op_fn (func (param $pc i32) (param $sp i32) (result i64 i32)))
  (type $str_xform_fn (func (param $src_off i32) (param $len i32) (param $dst_off i32) (result i64 i32)))

  ;; Linear memory: 2 pages (128 KiB)
  ;;   0x0000..0x0FFF : Embedded SQL string literals & promo/region dictionary
  ;;   0x1000..0x3FFF : Flat compiled SQL IR instruction pool (16 B / instr)
  ;;   0x4000..0x7FFF : Typed register stack (16 B / slot: i64 val, i32 tag)
  ;;   0x8000..0x80FF : Active row tuple buffer (8 columns x 16 B)
  ;;   0x9000..0xBFFF : Per-row string scratch arena (for UPPER / CONCAT)
  (memory $mem 2)

  ;; Embedded string literals (offset + exact length documented below)
  ;;   0..7   : "pro_vip"    (7)
  ;;   8..15  : "pro_std"    (7)
  ;;  16..23  : "save20!"    (7)
  ;;  24..31  : "disc10x"    (7)
  ;;  32..39  : "summer5"    (7)
  ;;  40..47  : "vip_gold"   (8)
  ;;  48..55  : "us-west"    (7)
  ;;  56..63  : "eu-cent"    (7)
  ;;  64..71  : "ap-east"    (7)
  ;;  72..79  : "vip-nth"    (7)
  ;;  80..83  : "PRO"        (3)
  ;;  84..87  : "VIP"        (3)
  ;;  88..91  : "EU-"        (3)
  ;;  92..95  : ":"          (1)
  ;;  96..103 : "NONE"       (4)
  (data (i32.const 0)
    "pro_vip\00"
    "pro_std\00"
    "save20!\00"
    "disc10x\00"
    "summer5\00"
    "vip_gold"
    "us-west\00"
    "eu-cent\00"
    "ap-east\00"
    "vip-nth\00"
    "PRO\00"
    "VIP\00"
    "EU-\00"
    ":\00\00\00"
    "NONE\00\00\00\00"
  )

  ;; Value type tags
  (global $TAG_NULL i32 (i32.const 0))
  (global $TAG_INT  i32 (i32.const 1))
  (global $TAG_BOOL i32 (i32.const 2))
  (global $TAG_STR  i32 (i32.const 3))

  ;; Memory region constants
  (global $IR_BASE      i32 (i32.const 0x1000))
  (global $STACK_BASE   i32 (i32.const 0x4000))
  (global $ROW_BASE     i32 (i32.const 0x8000))
  (global $SCRATCH_BASE i32 (i32.const 0x9000))

  ;; Opcode IDs (matching $op_table indices 0..23)
  (global $OP_HALT            i32 (i32.const 0))
  (global $OP_LOAD_COL        i32 (i32.const 1))
  (global $OP_PUSH_INT        i32 (i32.const 2))
  (global $OP_PUSH_STR        i32 (i32.const 3))
  (global $OP_PUSH_NULL       i32 (i32.const 4))
  (global $OP_ADD             i32 (i32.const 5))
  (global $OP_SUB             i32 (i32.const 6))
  (global $OP_MUL             i32 (i32.const 7))
  (global $OP_DIV             i32 (i32.const 8))
  (global $OP_MOD             i32 (i32.const 9))
  (global $OP_CMP_EQ          i32 (i32.const 10))
  (global $OP_CMP_LT          i32 (i32.const 11))
  (global $OP_CMP_GT          i32 (i32.const 12))
  (global $OP_AND             i32 (i32.const 13))
  (global $OP_OR              i32 (i32.const 14))
  (global $OP_NOT             i32 (i32.const 15))
  (global $OP_IS_NULL         i32 (i32.const 16))
  (global $OP_COALESCE        i32 (i32.const 17))
  (global $OP_JMP_IF_NOT_TRUE i32 (i32.const 18))
  (global $OP_JMP             i32 (i32.const 19))
  (global $OP_STR_LEN         i32 (i32.const 20))
  (global $OP_STR_UPPER       i32 (i32.const 21))
  (global $OP_STR_PREFIX      i32 (i32.const 22))
  (global $OP_STR_CONCAT      i32 (i32.const 23))

  ;; Mutable VM state (reset on every benchmark() invocation)
  (global $ir_cursor      (mut i32) (i32.const 0x1000))
  (global $scratch_cursor (mut i32) (i32.const 0x9000))
  (global $rng_state      (mut i64) (i64.const 0))

  ;; Compiled program entry PCs
  (global $prog_pricing   (mut i32) (i32.const 0))
  (global $prog_coalesce  (mut i32) (i32.const 0))
  (global $prog_where     (mut i32) (i32.const 0))
  (global $prog_strings   (mut i32) (i32.const 0))
  (global $prog_bucket    (mut i32) (i32.const 0))

  ;; Typed function reference dispatch table for zero-overhead tail-call VM
  (table $op_table 24 (ref null $op_fn))
  (elem (table $op_table) (i32.const 0) (ref null $op_fn)
    (ref.func $op_halt)
    (ref.func $op_load_col)
    (ref.func $op_push_int)
    (ref.func $op_push_str)
    (ref.func $op_push_null)
    (ref.func $op_add)
    (ref.func $op_sub)
    (ref.func $op_mul)
    (ref.func $op_div)
    (ref.func $op_mod)
    (ref.func $op_cmp_eq)
    (ref.func $op_cmp_lt)
    (ref.func $op_cmp_gt)
    (ref.func $op_and)
    (ref.func $op_or)
    (ref.func $op_not)
    (ref.func $op_is_null)
    (ref.func $op_coalesce)
    (ref.func $op_jmp_if_not_true)
    (ref.func $op_jmp)
    (ref.func $op_str_len)
    (ref.func $op_str_upper)
    (ref.func $op_str_prefix)
    (ref.func $op_str_concat)
  )

  ;; Typed function reference for ASCII case transform
  (elem declare func $ascii_to_upper)

  ;; ==========================================================================
  ;; Stack & String Helpers (Multi-value)
  ;; ==========================================================================

  (func $push (param $sp i32) (param $val i64) (param $tag i32) (result i32)
    (i64.store (local.get $sp) (local.get $val))
    (i32.store offset=8 (local.get $sp) (local.get $tag))
    (i32.add (local.get $sp) (i32.const 16))
  )

  ;; Pop top slot -> returns (val: i64, tag: i32, new_sp: i32)
  (func $pop (param $sp i32) (result i64 i32 i32)
    (local $nsp i32)
    (local.set $nsp (i32.sub (local.get $sp) (i32.const 16)))
    (i64.load (local.get $nsp))
    (i32.load offset=8 (local.get $nsp))
    (local.get $nsp)
  )

  ;; ASCII uppercase transform invoked via typed call_ref $str_xform_fn
  (func $ascii_to_upper (type $str_xform_fn)
    (param $src_off i32) (param $len i32) (param $dst_off i32) (result i64 i32)
    (local $i i32)
    (local $ch i32)
    (block $done
      (loop $loop
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $ch (i32.load8_u (i32.add (local.get $src_off) (local.get $i))))
        (if (i32.and
              (i32.ge_u (local.get $ch) (i32.const 97))
              (i32.le_u (local.get $ch) (i32.const 122)))
          (then
            (local.set $ch (i32.sub (local.get $ch) (i32.const 32)))
          )
        )
        (i32.store8 (i32.add (local.get $dst_off) (local.get $i)) (local.get $ch))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $loop)
      )
    )
    ;; Return packed (len << 32) | dst_off, TAG_STR
    (i64.or
      (i64.shl (i64.extend_i32_u (local.get $len)) (i64.const 32))
      (i64.extend_i32_u (local.get $dst_off)))
    (global.get $TAG_STR)
  )

  (func $str_eq_bytes (param $a_off i32) (param $b_off i32) (param $len i32) (result i32)
    (local $i i32)
    (block $done
      (loop $loop
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (if (i32.ne
              (i32.load8_u (i32.add (local.get $a_off) (local.get $i)))
              (i32.load8_u (i32.add (local.get $b_off) (local.get $i))))
          (then
            (return (i32.const 0))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $loop)
      )
    )
    (i32.const 1)
  )

  ;; ==========================================================================
  ;; Continuation-Passing Tail-Call Opcode Handlers ($op_table)
  ;; Every handler dispatches directly to the next PC via return_call_indirect!
  ;; ==========================================================================

  (func $op_halt (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $top i32)
    (local.set $top (i32.sub (local.get $sp) (i32.const 16)))
    (i64.load (local.get $top))
    (i32.load offset=8 (local.get $top))
  )

  (func $op_load_col (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $col_addr i32)
    (local $nsp i32)
    (local $npc i32)
    (local.set $col_addr
      (i32.add (global.get $ROW_BASE) (i32.shl (i32.load offset=4 (local.get $pc)) (i32.const 4))))
    (local.set $nsp
      (call $push (local.get $sp) (i64.load (local.get $col_addr)) (i32.load offset=8 (local.get $col_addr))))
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_push_int (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $nsp i32)
    (local $npc i32)
    (local.set $nsp
      (call $push (local.get $sp) (i64.load offset=8 (local.get $pc)) (global.get $TAG_INT)))
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_push_str (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $packed i64)
    (local $nsp i32)
    (local $npc i32)
    (local.set $packed
      (i64.or
        (i64.shl (i64.load offset=8 (local.get $pc)) (i64.const 32))
        (i64.extend_i32_u (i32.load offset=4 (local.get $pc)))))
    (local.set $nsp (call $push (local.get $sp) (local.get $packed) (global.get $TAG_STR)))
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_push_null (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $nsp i32)
    (local $npc i32)
    (local.set $nsp (call $push (local.get $sp) (i64.const 0) (global.get $TAG_NULL)))
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_add (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $rv i64) (local $rt i32)
    (local $lv i64) (local $lt i32)
    (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $rt) (local.set $rv)
    (call $pop (local.get $nsp))
    (local.set $nsp) (local.set $lt) (local.set $lv)
    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.eqz (local.get $lt)) (i32.eqz (local.get $rt)))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (local.set $nsp
          (call $push (local.get $nsp) (i64.add (local.get $lv) (local.get $rv)) (global.get $TAG_INT)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_sub (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $rv i64) (local $rt i32)
    (local $lv i64) (local $lt i32)
    (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $rt) (local.set $rv)
    (call $pop (local.get $nsp))
    (local.set $nsp) (local.set $lt) (local.set $lv)
    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.eqz (local.get $lt)) (i32.eqz (local.get $rt)))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (local.set $nsp
          (call $push (local.get $nsp) (i64.sub (local.get $lv) (local.get $rv)) (global.get $TAG_INT)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_mul (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $rv i64) (local $rt i32)
    (local $lv i64) (local $lt i32)
    (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $rt) (local.set $rv)
    (call $pop (local.get $nsp))
    (local.set $nsp) (local.set $lt) (local.set $lv)
    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.eqz (local.get $lt)) (i32.eqz (local.get $rt)))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (local.set $nsp
          (call $push (local.get $nsp) (i64.mul (local.get $lv) (local.get $rv)) (global.get $TAG_INT)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_div (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $rv i64) (local $rt i32)
    (local $lv i64) (local $lt i32)
    (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $rt) (local.set $rv)
    (call $pop (local.get $nsp))
    (local.set $nsp) (local.set $lt) (local.set $lv)
    (@metadata.code.branch_hint "\00")
    (if (i32.or
          (i32.or (i32.eqz (local.get $lt)) (i32.eqz (local.get $rt)))
          (i64.eqz (local.get $rv)))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (local.set $nsp
          (call $push (local.get $nsp) (i64.div_s (local.get $lv) (local.get $rv)) (global.get $TAG_INT)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_mod (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $rv i64) (local $rt i32)
    (local $lv i64) (local $lt i32)
    (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $rt) (local.set $rv)
    (call $pop (local.get $nsp))
    (local.set $nsp) (local.set $lt) (local.set $lv)
    (@metadata.code.branch_hint "\00")
    (if (i32.or
          (i32.or (i32.eqz (local.get $lt)) (i32.eqz (local.get $rt)))
          (i64.eqz (local.get $rv)))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (local.set $nsp
          (call $push (local.get $nsp) (i64.rem_s (local.get $lv) (local.get $rv)) (global.get $TAG_INT)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_cmp_eq (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $rv i64) (local $rt i32)
    (local $lv i64) (local $lt i32)
    (local $nsp i32) (local $npc i32)
    (local $eq i32)
    (local $llen i32) (local $rlen i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $rt) (local.set $rv)
    (call $pop (local.get $nsp))
    (local.set $nsp) (local.set $lt) (local.set $lv)
    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.eqz (local.get $lt)) (i32.eqz (local.get $rt)))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (if (i32.and (i32.eq (local.get $lt) (global.get $TAG_STR))
                     (i32.eq (local.get $rt) (global.get $TAG_STR)))
          (then
            (local.set $llen (i32.wrap_i64 (i64.shr_u (local.get $lv) (i64.const 32))))
            (local.set $rlen (i32.wrap_i64 (i64.shr_u (local.get $rv) (i64.const 32))))
            (if (i32.eq (local.get $llen) (local.get $rlen))
              (then
                (local.set $eq (call $str_eq_bytes
                  (i32.wrap_i64 (local.get $lv))
                  (i32.wrap_i64 (local.get $rv))
                  (local.get $llen)))
              )
              (else
                (local.set $eq (i32.const 0))
              )
            )
          )
          (else
            (local.set $eq (i64.eq (local.get $lv) (local.get $rv)))
          )
        )
        (local.set $nsp
          (call $push (local.get $nsp) (i64.extend_i32_u (local.get $eq)) (global.get $TAG_BOOL)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_cmp_lt (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $rv i64) (local $rt i32)
    (local $lv i64) (local $lt i32)
    (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $rt) (local.set $rv)
    (call $pop (local.get $nsp))
    (local.set $nsp) (local.set $lt) (local.set $lv)
    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.eqz (local.get $lt)) (i32.eqz (local.get $rt)))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (local.set $nsp
          (call $push (local.get $nsp)
            (i64.extend_i32_u (i64.lt_s (local.get $lv) (local.get $rv)))
            (global.get $TAG_BOOL)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_cmp_gt (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $rv i64) (local $rt i32)
    (local $lv i64) (local $lt i32)
    (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $rt) (local.set $rv)
    (call $pop (local.get $nsp))
    (local.set $nsp) (local.set $lt) (local.set $lv)
    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.eqz (local.get $lt)) (i32.eqz (local.get $rt)))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (local.set $nsp
          (call $push (local.get $nsp)
            (i64.extend_i32_u (i64.gt_s (local.get $lv) (local.get $rv)))
            (global.get $TAG_BOOL)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  ;; SQL 3-valued Kleene AND: FALSE dominates NULL
  (func $op_and (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $rv i64) (local $rt i32)
    (local $lv i64) (local $lt i32)
    (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $rt) (local.set $rv)
    (call $pop (local.get $nsp))
    (local.set $nsp) (local.set $lt) (local.set $lv)
    (if (i32.or
          (i32.and (i32.ne (local.get $lt) (i32.const 0)) (i64.eqz (local.get $lv)))
          (i32.and (i32.ne (local.get $rt) (i32.const 0)) (i64.eqz (local.get $rv))))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_BOOL)))
      )
      (else
        (@metadata.code.branch_hint "\00")
        (if (i32.or (i32.eqz (local.get $lt)) (i32.eqz (local.get $rt)))
          (then
            (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
          )
          (else
            (local.set $nsp (call $push (local.get $nsp) (i64.const 1) (global.get $TAG_BOOL)))
          )
        )
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  ;; SQL 3-valued Kleene OR: TRUE dominates NULL
  (func $op_or (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $rv i64) (local $rt i32)
    (local $lv i64) (local $lt i32)
    (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $rt) (local.set $rv)
    (call $pop (local.get $nsp))
    (local.set $nsp) (local.set $lt) (local.set $lv)
    (if (i32.or
          (i32.and (i32.ne (local.get $lt) (i32.const 0)) (i64.ne (local.get $lv) (i64.const 0)))
          (i32.and (i32.ne (local.get $rt) (i32.const 0)) (i64.ne (local.get $rv) (i64.const 0))))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 1) (global.get $TAG_BOOL)))
      )
      (else
        (@metadata.code.branch_hint "\00")
        (if (i32.or (i32.eqz (local.get $lt)) (i32.eqz (local.get $rt)))
          (then
            (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
          )
          (else
            (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_BOOL)))
          )
        )
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_not (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $v i64) (local $t i32) (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $t) (local.set $v)
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $t))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (local.set $nsp
          (call $push (local.get $nsp) (i64.extend_i32_u (i64.eqz (local.get $v))) (global.get $TAG_BOOL)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_is_null (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $v i64) (local $t i32) (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $t) (local.set $v)
    (local.set $nsp
      (call $push (local.get $nsp) (i64.extend_i32_u (i32.eqz (local.get $t))) (global.get $TAG_BOOL)))
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  ;; COALESCE short-circuit: if top != NULL, keep value and jump to imm_a; else pop NULL and fall through
  (func $op_coalesce (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $top i32)
    (local $npc i32)
    (local.set $top (i32.sub (local.get $sp) (i32.const 16)))
    (@metadata.code.branch_hint "\01")
    (if (i32.ne (i32.load offset=8 (local.get $top)) (global.get $TAG_NULL))
      (then
        (local.set $npc (i32.load offset=4 (local.get $pc)))
        (return_call_indirect $op_table (type $op_fn)
          (local.get $npc) (local.get $sp) (i32.load (local.get $npc)))
      )
    )
    ;; Top is NULL: discard it and continue to fallback expression
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $top) (i32.load (local.get $npc)))
  )

  ;; CASE WHEN conditional jump: pops predicate, falls through if TRUE else jumps to imm_a
  (func $op_jmp_if_not_true (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $v i64) (local $t i32) (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $t) (local.set $v)
    (if (i32.and (i32.eq (local.get $t) (global.get $TAG_BOOL)) (i64.ne (local.get $v) (i64.const 0)))
      (then
        (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
      )
      (else
        (local.set $npc (i32.load offset=4 (local.get $pc)))
      )
    )
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_jmp (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $npc i32)
    (local.set $npc (i32.load offset=4 (local.get $pc)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $sp) (i32.load (local.get $npc)))
  )

  (func $op_str_len (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $v i64) (local $t i32) (local $nsp i32) (local $npc i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $t) (local.set $v)
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (local.get $t) (global.get $TAG_STR))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (local.set $nsp
          (call $push (local.get $nsp) (i64.shr_u (local.get $v) (i64.const 32)) (global.get $TAG_INT)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_str_upper (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $v i64) (local $t i32) (local $nsp i32) (local $npc i32)
    (local $src_off i32) (local $len i32) (local $dst_off i32)
    (local $nv i64) (local $nt i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $t) (local.set $v)
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (local.get $t) (global.get $TAG_STR))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (local.set $src_off (i32.wrap_i64 (local.get $v)))
        (local.set $len (i32.wrap_i64 (i64.shr_u (local.get $v) (i64.const 32))))
        (local.set $dst_off (global.get $scratch_cursor))
        (global.set $scratch_cursor (i32.add (local.get $dst_off) (local.get $len)))
        ;; Invoke ASCII uppercase kernel through typed call_ref
        (call_ref $str_xform_fn
          (local.get $src_off) (local.get $len) (local.get $dst_off)
          (ref.func $ascii_to_upper))
        (local.set $nt) (local.set $nv)
        (local.set $nsp (call $push (local.get $nsp) (local.get $nv) (local.get $nt)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  ;; LIKE 'PREFIX%' predicate against literal prefix (imm_a=off, imm_b=len)
  (func $op_str_prefix (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $v i64) (local $t i32) (local $nsp i32) (local $npc i32)
    (local $slen i32) (local $plen i32) (local $match i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $t) (local.set $v)
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (local.get $t) (global.get $TAG_STR))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (local.set $slen (i32.wrap_i64 (i64.shr_u (local.get $v) (i64.const 32))))
        (local.set $plen (i32.wrap_i64 (i64.load offset=8 (local.get $pc))))
        (if (i32.ge_u (local.get $slen) (local.get $plen))
          (then
            (local.set $match (call $str_eq_bytes
              (i32.wrap_i64 (local.get $v))
              (i32.load offset=4 (local.get $pc))
              (local.get $plen)))
          )
          (else
            (local.set $match (i32.const 0))
          )
        )
        (local.set $nsp
          (call $push (local.get $nsp) (i64.extend_i32_u (local.get $match)) (global.get $TAG_BOOL)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  (func $op_str_concat (type $op_fn) (param $pc i32) (param $sp i32) (result i64 i32)
    (local $rv i64) (local $rt i32)
    (local $lv i64) (local $lt i32)
    (local $nsp i32) (local $npc i32)
    (local $loff i32) (local $llen i32)
    (local $roff i32) (local $rlen i32)
    (local $dst i32) (local $i i32) (local $tlen i32)
    (call $pop (local.get $sp))
    (local.set $nsp) (local.set $rt) (local.set $rv)
    (call $pop (local.get $nsp))
    (local.set $nsp) (local.set $lt) (local.set $lv)
    (@metadata.code.branch_hint "\00")
    (if (i32.or
          (i32.ne (local.get $lt) (global.get $TAG_STR))
          (i32.ne (local.get $rt) (global.get $TAG_STR)))
      (then
        (local.set $nsp (call $push (local.get $nsp) (i64.const 0) (global.get $TAG_NULL)))
      )
      (else
        (local.set $loff (i32.wrap_i64 (local.get $lv)))
        (local.set $llen (i32.wrap_i64 (i64.shr_u (local.get $lv) (i64.const 32))))
        (local.set $roff (i32.wrap_i64 (local.get $rv)))
        (local.set $rlen (i32.wrap_i64 (i64.shr_u (local.get $rv) (i64.const 32))))
        (local.set $tlen (i32.add (local.get $llen) (local.get $rlen)))
        (local.set $dst (global.get $scratch_cursor))
        (global.set $scratch_cursor (i32.add (local.get $dst) (local.get $tlen)))

        (local.set $i (i32.const 0))
        (block $d1
          (loop $l1
            (@metadata.code.branch_hint "\00")
            (br_if $d1 (i32.ge_u (local.get $i) (local.get $llen)))
            (i32.store8
              (i32.add (local.get $dst) (local.get $i))
              (i32.load8_u (i32.add (local.get $loff) (local.get $i))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br $l1)
          )
        )
        (local.set $i (i32.const 0))
        (block $d2
          (loop $l2
            (@metadata.code.branch_hint "\00")
            (br_if $d2 (i32.ge_u (local.get $i) (local.get $rlen)))
            (i32.store8
              (i32.add (i32.add (local.get $dst) (local.get $llen)) (local.get $i))
              (i32.load8_u (i32.add (local.get $roff) (local.get $i))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br $l2)
          )
        )
        (local.set $nsp
          (call $push (local.get $nsp)
            (i64.or
              (i64.shl (i64.extend_i32_u (local.get $tlen)) (i64.const 32))
              (i64.extend_i32_u (local.get $dst)))
            (global.get $TAG_STR)))
      )
    )
    (local.set $npc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $op_table (type $op_fn)
      (local.get $npc) (local.get $nsp) (i32.load (local.get $npc)))
  )

  ;; ==========================================================================
  ;; SQL IR Emitter & Expression Compiler (Flat AST Pool -> Bytecode)
  ;; ==========================================================================

  (func $emit (param $op i32) (param $imm_a i32) (param $imm_b i64) (result i32)
    (local $pc i32)
    (local.set $pc (global.get $ir_cursor))
    (i32.store (local.get $pc) (local.get $op))
    (i32.store offset=4 (local.get $pc) (local.get $imm_a))
    (i64.store offset=8 (local.get $pc) (local.get $imm_b))
    (global.set $ir_cursor (i32.add (local.get $pc) (i32.const 16)))
    (local.get $pc)
  )

  (func $patch_imm_a (param $pc i32) (param $target i32)
    (i32.store offset=4 (local.get $pc) (local.get $target))
  )

  (func $compile_all_programs
    (local $j1 i32) (local $j2 i32) (local $j3 i32)
    (local $e1 i32) (local $e2 i32) (local $e3 i32)
    (local $c1 i32) (local $c2 i32)

    (global.set $ir_cursor (global.get $IR_BASE))

    ;; ------------------------------------------------------------------------
    ;; Program 1: Pricing with COALESCE + Arithmetic
    ;;   (COALESCE(price_cents, 1500) * COALESCE(qty, 1) * (100 - COALESCE(discount_pct, override_discount, 5))) / 100
    ;; ------------------------------------------------------------------------
    (global.set $prog_pricing (global.get $ir_cursor))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 0) (i64.const 0)))
    (local.set $c1 (call $emit (global.get $OP_COALESCE) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 1500)))
    (call $patch_imm_a (local.get $c1) (global.get $ir_cursor))

    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 1) (i64.const 0)))
    (local.set $c1 (call $emit (global.get $OP_COALESCE) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 1)))
    (call $patch_imm_a (local.get $c1) (global.get $ir_cursor))

    (drop (call $emit (global.get $OP_MUL) (i32.const 0) (i64.const 0)))

    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 100)))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 2) (i64.const 0)))
    (local.set $c1 (call $emit (global.get $OP_COALESCE) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 3) (i64.const 0)))
    (local.set $c2 (call $emit (global.get $OP_COALESCE) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 5)))
    (call $patch_imm_a (local.get $c1) (global.get $ir_cursor))
    (call $patch_imm_a (local.get $c2) (global.get $ir_cursor))

    (drop (call $emit (global.get $OP_SUB) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_MUL) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 100)))
    (drop (call $emit (global.get $OP_DIV) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_HALT) (i32.const 0) (i64.const 0)))

    ;; ------------------------------------------------------------------------
    ;; Program 2: Safe division & modulo with COALESCE fallback chain
    ;;   COALESCE((price_cents / qty) + (price_cents % qty), price_cents, -1)
    ;; ------------------------------------------------------------------------
    (global.set $prog_coalesce (global.get $ir_cursor))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 1) (i64.const 0)))
    (drop (call $emit (global.get $OP_DIV) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 1) (i64.const 0)))
    (drop (call $emit (global.get $OP_MOD) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_ADD) (i32.const 0) (i64.const 0)))
    (local.set $c1 (call $emit (global.get $OP_COALESCE) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 0) (i64.const 0)))
    (local.set $c2 (call $emit (global.get $OP_COALESCE) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const -1)))
    (call $patch_imm_a (local.get $c1) (global.get $ir_cursor))
    (call $patch_imm_a (local.get $c2) (global.get $ir_cursor))
    (drop (call $emit (global.get $OP_HALT) (i32.const 0) (i64.const 0)))

    ;; ------------------------------------------------------------------------
    ;; Program 3: 3-Valued SQL WHERE Predicate
    ;;   (is_member AND (price_cents > 2000 OR UPPER(promo_str) LIKE 'PRO%'))
    ;;   OR (tier_code = 4 AND NOT (discount_pct IS NULL))
    ;; ------------------------------------------------------------------------
    (global.set $prog_where (global.get $ir_cursor))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 7) (i64.const 0)))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 2000)))
    (drop (call $emit (global.get $OP_CMP_GT) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 5) (i64.const 0)))
    (drop (call $emit (global.get $OP_STR_UPPER) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_STR_PREFIX) (i32.const 80) (i64.const 3))) ;; "PRO"
    (drop (call $emit (global.get $OP_OR) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_AND) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 4) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 4)))
    (drop (call $emit (global.get $OP_CMP_EQ) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 2) (i64.const 0)))
    (drop (call $emit (global.get $OP_IS_NULL) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_NOT) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_AND) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_OR) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_HALT) (i32.const 0) (i64.const 0)))

    ;; ------------------------------------------------------------------------
    ;; Program 4: String Pipeline Projection
    ;;   UPPER(region_str) || ':' || COALESCE(UPPER(promo_str), 'NONE')
    ;; ------------------------------------------------------------------------
    (global.set $prog_strings (global.get $ir_cursor))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 6) (i64.const 0)))
    (drop (call $emit (global.get $OP_STR_UPPER) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_STR) (i32.const 92) (i64.const 1))) ;; ":"
    (drop (call $emit (global.get $OP_STR_CONCAT) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 5) (i64.const 0)))
    (drop (call $emit (global.get $OP_STR_UPPER) (i32.const 0) (i64.const 0)))
    (local.set $c1 (call $emit (global.get $OP_COALESCE) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_STR) (i32.const 96) (i64.const 4))) ;; "NONE"
    (call $patch_imm_a (local.get $c1) (global.get $ir_cursor))
    (drop (call $emit (global.get $OP_STR_CONCAT) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_HALT) (i32.const 0) (i64.const 0)))

    ;; ------------------------------------------------------------------------
    ;; Program 5: Multi-branch SQL CASE WHEN ... THEN ... ELSE ... END
    ;;   CASE
    ;;     WHEN UPPER(region_str) LIKE 'VIP%' AND qty > 5 THEN price_cents * 3
    ;;     WHEN UPPER(region_str) LIKE 'EU-%' OR tier_code = 3 THEN price_cents * 2 + LENGTH(COALESCE(promo_str, 'NONE'))
    ;;     WHEN price_cents < 1000 THEN 999
    ;;     ELSE COALESCE(price_cents, 0) + tier_code * 100
    ;;   END
    ;; ------------------------------------------------------------------------
    (global.set $prog_bucket (global.get $ir_cursor))
    ;; Arm 1 condition
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 6) (i64.const 0)))
    (drop (call $emit (global.get $OP_STR_UPPER) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_STR_PREFIX) (i32.const 84) (i64.const 3))) ;; "VIP"
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 1) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 5)))
    (drop (call $emit (global.get $OP_CMP_GT) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_AND) (i32.const 0) (i64.const 0)))
    (local.set $j1 (call $emit (global.get $OP_JMP_IF_NOT_TRUE) (i32.const 0) (i64.const 0)))
    ;; Arm 1 THEN
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 3)))
    (drop (call $emit (global.get $OP_MUL) (i32.const 0) (i64.const 0)))
    (local.set $e1 (call $emit (global.get $OP_JMP) (i32.const 0) (i64.const 0)))

    ;; Arm 2 condition
    (call $patch_imm_a (local.get $j1) (global.get $ir_cursor))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 6) (i64.const 0)))
    (drop (call $emit (global.get $OP_STR_UPPER) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_STR_PREFIX) (i32.const 88) (i64.const 3))) ;; "EU-"
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 4) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 3)))
    (drop (call $emit (global.get $OP_CMP_EQ) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_OR) (i32.const 0) (i64.const 0)))
    (local.set $j2 (call $emit (global.get $OP_JMP_IF_NOT_TRUE) (i32.const 0) (i64.const 0)))
    ;; Arm 2 THEN
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 2)))
    (drop (call $emit (global.get $OP_MUL) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 5) (i64.const 0)))
    (local.set $c1 (call $emit (global.get $OP_COALESCE) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_STR) (i32.const 96) (i64.const 4)))
    (call $patch_imm_a (local.get $c1) (global.get $ir_cursor))
    (drop (call $emit (global.get $OP_STR_LEN) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_ADD) (i32.const 0) (i64.const 0)))
    (local.set $e2 (call $emit (global.get $OP_JMP) (i32.const 0) (i64.const 0)))

    ;; Arm 3 condition
    (call $patch_imm_a (local.get $j2) (global.get $ir_cursor))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 1000)))
    (drop (call $emit (global.get $OP_CMP_LT) (i32.const 0) (i64.const 0)))
    (local.set $j3 (call $emit (global.get $OP_JMP_IF_NOT_TRUE) (i32.const 0) (i64.const 0)))
    ;; Arm 3 THEN
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 999)))
    (local.set $e3 (call $emit (global.get $OP_JMP) (i32.const 0) (i64.const 0)))

    ;; ELSE arm
    (call $patch_imm_a (local.get $j3) (global.get $ir_cursor))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 0) (i64.const 0)))
    (local.set $c1 (call $emit (global.get $OP_COALESCE) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 0)))
    (call $patch_imm_a (local.get $c1) (global.get $ir_cursor))
    (drop (call $emit (global.get $OP_LOAD_COL) (i32.const 4) (i64.const 0)))
    (drop (call $emit (global.get $OP_PUSH_INT) (i32.const 0) (i64.const 100)))
    (drop (call $emit (global.get $OP_MUL) (i32.const 0) (i64.const 0)))
    (drop (call $emit (global.get $OP_ADD) (i32.const 0) (i64.const 0)))

    ;; END
    (call $patch_imm_a (local.get $e1) (global.get $ir_cursor))
    (call $patch_imm_a (local.get $e2) (global.get $ir_cursor))
    (call $patch_imm_a (local.get $e3) (global.get $ir_cursor))
    (drop (call $emit (global.get $OP_HALT) (i32.const 0) (i64.const 0)))
  )

  ;; ==========================================================================
  ;; Deterministic Row Generator & FNV-1a Hashing
  ;; ==========================================================================

  (func $next_rng (result i64)
    (local $z i64)
    (local.set $z (i64.add (global.get $rng_state) (i64.const 0x9e3779b97f4a7c15)))
    (global.set $rng_state (local.get $z))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $set_col (param $idx i32) (param $val i64) (param $tag i32)
    (local $addr i32)
    (local.set $addr (i32.add (global.get $ROW_BASE) (i32.shl (local.get $idx) (i32.const 4))))
    (i64.store (local.get $addr) (local.get $val))
    (i32.store offset=8 (local.get $addr) (local.get $tag))
  )

  (func $generate_row (param $row_id i32)
    (local $r i64)
    (local $idx i32)
    (local $slen i32)

    ;; Reset scratch arena per row
    (global.set $scratch_cursor (global.get $SCRATCH_BASE))

    ;; col 0: price_cents (12.5% NULL)
    (local.set $r (call $next_rng))
    (if (i64.eqz (i64.and (local.get $r) (i64.const 7)))
      (then (call $set_col (i32.const 0) (i64.const 0) (global.get $TAG_NULL)))
      (else (call $set_col (i32.const 0) (i64.add (i64.rem_u (local.get $r) (i64.const 9500)) (i64.const 200)) (global.get $TAG_INT)))
    )

    ;; col 1: qty (0..11, 10% NULL, ~8% zero to trigger safe div-by-zero)
    (local.set $r (call $next_rng))
    (if (i64.eqz (i64.rem_u (local.get $r) (i64.const 10)))
      (then (call $set_col (i32.const 1) (i64.const 0) (global.get $TAG_NULL)))
      (else (call $set_col (i32.const 1) (i64.rem_u (i64.shr_u (local.get $r) (i64.const 8)) (i64.const 12)) (global.get $TAG_INT)))
    )

    ;; col 2: discount_pct (50% NULL to heavily exercise COALESCE)
    (local.set $r (call $next_rng))
    (if (i64.eqz (i64.and (local.get $r) (i64.const 1)))
      (then (call $set_col (i32.const 2) (i64.const 0) (global.get $TAG_NULL)))
      (else (call $set_col (i32.const 2) (i64.rem_u (i64.shr_u (local.get $r) (i64.const 4)) (i64.const 35)) (global.get $TAG_INT)))
    )

    ;; col 3: override_discount (50% NULL)
    (local.set $r (call $next_rng))
    (if (i64.eqz (i64.and (local.get $r) (i64.const 1)))
      (then (call $set_col (i32.const 3) (i64.const 0) (global.get $TAG_NULL)))
      (else (call $set_col (i32.const 3) (i64.rem_u (i64.shr_u (local.get $r) (i64.const 4)) (i64.const 25)) (global.get $TAG_INT)))
    )

    ;; col 4: tier_code (0..4)
    (local.set $r (call $next_rng))
    (call $set_col (i32.const 4) (i64.rem_u (local.get $r) (i64.const 5)) (global.get $TAG_INT))

    ;; col 5: promo_str (6 embedded strings or NULL)
    (local.set $r (call $next_rng))
    (local.set $idx (i32.wrap_i64 (i64.rem_u (local.get $r) (i64.const 8))))
    (if (i32.ge_u (local.get $idx) (i32.const 6))
      (then (call $set_col (i32.const 5) (i64.const 0) (global.get $TAG_NULL)))
      (else
        (local.set $slen (select (i32.const 8) (i32.const 7) (i32.eq (local.get $idx) (i32.const 5))))
        (call $set_col (i32.const 5)
          (i64.or
            (i64.shl (i64.extend_i32_u (local.get $slen)) (i64.const 32))
            (i64.extend_i32_u (i32.shl (local.get $idx) (i32.const 3))))
          (global.get $TAG_STR))
      )
    )

    ;; col 6: region_str (4 regions at offsets 48, 56, 64, 72, each len 7)
    (local.set $r (call $next_rng))
    (local.set $idx (i32.wrap_i64 (i64.and (local.get $r) (i64.const 3))))
    (call $set_col (i32.const 6)
      (i64.or
        (i64.shl (i64.const 7) (i64.const 32))
        (i64.extend_i32_u (i32.add (i32.const 48) (i32.shl (local.get $idx) (i32.const 3)))))
      (global.get $TAG_STR))

    ;; col 7: is_member (BOOL 0/1 or NULL)
    (local.set $r (call $next_rng))
    (local.set $idx (i32.wrap_i64 (i64.rem_u (local.get $r) (i64.const 3))))
    (if (i32.eq (local.get $idx) (i32.const 2))
      (then (call $set_col (i32.const 7) (i64.const 0) (global.get $TAG_NULL)))
      (else (call $set_col (i32.const 7) (i64.extend_i32_u (local.get $idx)) (global.get $TAG_BOOL)))
    )
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 0x100000001b3))
  )

  (func $hash_result (param $h i64) (param $val i64) (param $tag i32) (result i64)
    (local $off i32) (local $len i32) (local $i i32)
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $tag))))
    (if (i32.eq (local.get $tag) (global.get $TAG_STR))
      (then
        (local.set $off (i32.wrap_i64 (local.get $val)))
        (local.set $len (i32.wrap_i64 (i64.shr_u (local.get $val) (i64.const 32))))
        (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $len))))
        (block $done
          (loop $loop
            (@metadata.code.branch_hint "\00")
            (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
            (local.set $h
              (call $fnv_mix (local.get $h)
                (i64.extend_i32_u (i32.load8_u (i32.add (local.get $off) (local.get $i))))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br $loop)
          )
        )
      )
      (else
        (local.set $h (call $fnv_mix (local.get $h) (local.get $val)))
      )
    )
    (local.get $h)
  )

  ;; Entry point to launch CPS tail-call execution of a compiled SQL IR program
  (func $exec_program (param $entry_pc i32) (result i64 i32)
    (return_call_indirect $op_table (type $op_fn)
      (local.get $entry_pc)
      (global.get $STACK_BASE)
      (i32.load (local.get $entry_pc)))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure & 100% Idempotent)
  ;; ==========================================================================

  (func (export "benchmark") (result i64)
    (local $row i32)
    (local $checksum i64)
    (local $val i64)
    (local $tag i32)
    (local $matched_rows i64)

    (global.set $rng_state (i64.const 0x51A1_E001_CAFE_BABE))
    (call $compile_all_programs)

    (local.set $checksum (i64.const 0xcbf29ce484222325))
    (local.set $matched_rows (i64.const 0))

    ;; Evaluate all 5 compiled SQL expressions across 4,000 relational rows
    (block $done
      (loop $row_loop
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $row) (i32.const 4000)))

        (call $generate_row (local.get $row))

        ;; 1. Pricing expression (COALESCE + arithmetic)
        (call $exec_program (global.get $prog_pricing))
        (local.set $tag) (local.set $val)
        (local.set $checksum (call $hash_result (local.get $checksum) (local.get $val) (local.get $tag)))

        ;; 2. Safe div/mod + COALESCE chain
        (call $exec_program (global.get $prog_coalesce))
        (local.set $tag) (local.set $val)
        (local.set $checksum (call $hash_result (local.get $checksum) (local.get $val) (local.get $tag)))

        ;; 3. 3-valued Kleene WHERE predicate
        (call $exec_program (global.get $prog_where))
        (local.set $tag) (local.set $val)
        (local.set $checksum (call $hash_result (local.get $checksum) (local.get $val) (local.get $tag)))
        (if (i32.and (i32.eq (local.get $tag) (global.get $TAG_BOOL)) (i64.ne (local.get $val) (i64.const 0)))
          (then
            (local.set $matched_rows (i64.add (local.get $matched_rows) (i64.const 1)))
          )
        )

        ;; 4. String UPPER + CONCAT + COALESCE projection
        (call $exec_program (global.get $prog_strings))
        (local.set $tag) (local.set $val)
        (local.set $checksum (call $hash_result (local.get $checksum) (local.get $val) (local.get $tag)))

        ;; 5. Multi-branch CASE WHEN ... THEN ... ELSE ... END
        (call $exec_program (global.get $prog_bucket))
        (local.set $tag) (local.set $val)
        (local.set $checksum (call $hash_result (local.get $checksum) (local.get $val) (local.get $tag)))

        (local.set $row (i32.add (local.get $row) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $row_loop)
      )
    )

    (call $fnv_mix (local.get $checksum) (local.get $matched_rows))
  )
)
