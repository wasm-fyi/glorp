#include "wasm_asm.hpp"

namespace scm {

struct ByteBuf {
    Vec<uint8_t> data;

    void u8(uint8_t b) { data.push(b); }

    void bytes(const uint8_t *p, uint32_t n) { data.append(p, n); }

    void str(const char *s) {
        uint32_t n = static_cast<uint32_t>(strlen(s));
        uleb32(n);
        bytes(reinterpret_cast<const uint8_t *>(s), n);
    }

    void uleb32(uint32_t v) {
        do {
            uint8_t b = static_cast<uint8_t>(v & 0x7fu);
            v >>= 7;
            if (v != 0) b |= 0x80u;
            u8(b);
        } while (v != 0);
    }

    void sleb32(int32_t v) {
        bool more = true;
        while (more) {
            uint8_t b = static_cast<uint8_t>(v & 0x7f);
            v >>= 7;
            if ((v == 0 && (b & 0x40) == 0) || (v == -1 && (b & 0x40) != 0)) {
                more = false;
            } else {
                b |= 0x80u;
            }
            u8(b);
        }
    }

    void sleb33(int64_t v) {
        bool more = true;
        while (more) {
            uint8_t b = static_cast<uint8_t>(v & 0x7f);
            v >>= 7;
            if ((v == 0 && (b & 0x40) == 0) || (v == -1 && (b & 0x40) != 0)) {
                more = false;
            } else {
                b |= 0x80u;
            }
            u8(b);
        }
    }

    void section(uint8_t sec_id, const ByteBuf &payload) {
        u8(sec_id);
        uleb32(payload.data.len);
        bytes(payload.data.data, payload.data.len);
    }
};

// Wasm 3.0 type & opcode constants
static constexpr uint8_t VT_I32 = 0x7f;
static constexpr uint8_t VT_ANYREF = 0x6e;
static constexpr uint8_t VT_REF_NN = 0x64;
static constexpr uint8_t HT_I31 = 0x6c;
static constexpr uint8_t HT_EQ = 0x6d;

static constexpr uint8_t OP_IF = 0x04;
static constexpr uint8_t OP_ELSE = 0x05;
static constexpr uint8_t OP_END = 0x0b;
static constexpr uint8_t OP_RETURN_CALL = 0x12;
static constexpr uint8_t OP_RETURN_CALL_REF = 0x15;
static constexpr uint8_t OP_LOCAL_GET = 0x20;
static constexpr uint8_t OP_LOCAL_SET = 0x21;
static constexpr uint8_t OP_LOCAL_TEE = 0x22;
static constexpr uint8_t OP_I32_CONST = 0x41;
static constexpr uint8_t OP_I32_EQZ = 0x45;
static constexpr uint8_t OP_I32_EQ = 0x46;
static constexpr uint8_t OP_I32_LT_S = 0x48;
static constexpr uint8_t OP_I32_GT_S = 0x4a;
static constexpr uint8_t OP_I32_LE_S = 0x4c;
static constexpr uint8_t OP_I32_GE_S = 0x4e;
static constexpr uint8_t OP_I32_ADD = 0x6a;
static constexpr uint8_t OP_I32_SUB = 0x6b;
static constexpr uint8_t OP_I32_MUL = 0x6c;
static constexpr uint8_t OP_I32_DIV_S = 0x6d;
static constexpr uint8_t OP_I32_REM_S = 0x6f;
static constexpr uint8_t OP_REF_FUNC = 0xd2;
static constexpr uint8_t OP_REF_EQ = 0xd3;
static constexpr uint8_t OP_GC_PREFIX = 0xfb;

struct WasmLayout {
    // Type indices inside the single `(rec ...)` group:
    // 0: $clos_base = (sub (struct))   -- open base closure supertype
    // 1: $pair      = (struct (field (mut anyref)) (field (mut anyref)))
    // 2: $box       = (struct (field (mut anyref)))
    // 3: $nil       = (struct)
    // 4: $main_fn   = (func (result i32))
    // 5..5+K-1:   $apply_<arity_i> = (func (param (ref $clos_base)) (param anyref)... (result i32))
    // 5+K..5+2K-1: $clos_ar_<arity_i> = (sub $clos_base (struct (field (ref $apply_<arity_i>))))
    // next N:     $clos_fn_<j> = (sub final $clos_ar_<arity> (struct (field (ref $apply_ar)) (field anyref)...))
    uint32_t clos_base_ty = 0;
    uint32_t pair_ty = 1;
    uint32_t box_ty = 2;
    uint32_t nil_ty = 3;
    uint32_t main_fn_ty = 4;

    Vec<uint32_t> arities;
    Vec<uint32_t> apply_fn_tys;
    Vec<uint32_t> clos_ar_tys;
    Vec<uint32_t> clos_fn_tys;
    uint32_t total_types = 0;

    uint32_t arity_index(uint32_t ar) const {
        for (uint32_t i = 0; i < arities.len; i++) {
            if (arities[i] == ar) return i;
        }
        __builtin_trap();
    }

    void build(const FlatModule &mod) {
        arities = mod.used_arities.clone();
        uint32_t next = 5;
        for (uint32_t i = 0; i < arities.len; i++) {
            apply_fn_tys.push(next++);
        }
        for (uint32_t i = 0; i < arities.len; i++) {
            clos_ar_tys.push(next++);
        }
        for (uint32_t i = 0; i < mod.fns.len; i++) {
            clos_fn_tys.push(next++);
        }
        total_types = next;
    }
};

struct CodeEmitter {
    const WasmLayout &lay;
    const FlatModule &mod;
    ByteBuf code;
    uint32_t tmp_local = 0;
    uint32_t return_call_ops = 0;
    uint32_t return_call_ref_ops = 0;
    uint32_t gc_struct_ops = 0;

    CodeEmitter(const WasmLayout &l, const FlatModule &m, uint32_t tmp)
        : lay(l), mod(m), tmp_local(tmp) {}

    void gc_struct_new(uint32_t ty) {
        code.u8(OP_GC_PREFIX);
        code.uleb32(0x00);
        code.uleb32(ty);
        gc_struct_ops++;
    }

    void gc_struct_get(uint32_t ty, uint32_t field) {
        code.u8(OP_GC_PREFIX);
        code.uleb32(0x02);
        code.uleb32(ty);
        code.uleb32(field);
        gc_struct_ops++;
    }

    void gc_struct_set(uint32_t ty, uint32_t field) {
        code.u8(OP_GC_PREFIX);
        code.uleb32(0x05);
        code.uleb32(ty);
        code.uleb32(field);
        gc_struct_ops++;
    }

    void gc_ref_test_nn(int64_t ht) {
        code.u8(OP_GC_PREFIX);
        code.uleb32(0x14);
        code.sleb33(ht);
    }

    void gc_ref_cast_nn(int64_t ht) {
        code.u8(OP_GC_PREFIX);
        code.uleb32(0x16);
        code.sleb33(ht);
    }

    void gc_ref_i31() {
        code.u8(OP_GC_PREFIX);
        code.uleb32(0x1c);
    }

    void gc_i31_get_s() {
        code.u8(OP_GC_PREFIX);
        code.uleb32(0x1d);
    }

    void emit_val(const FlatVal &v) {
        switch (v.kind) {
            case FlatValKind::Int:
                code.u8(OP_I32_CONST);
                code.sleb32(v.ival);
                gc_ref_i31();
                break;
            case FlatValKind::Bool:
                code.u8(OP_I32_CONST);
                code.sleb32(v.ival ? 1 : 0);
                gc_ref_i31();
                break;
            case FlatValKind::Nil:
                gc_struct_new(lay.nil_ty);
                break;
            case FlatValKind::Local:
                code.u8(OP_LOCAL_GET);
                code.uleb32(v.slot);
                break;
            case FlatValKind::EnvSlot: {
                uint32_t cty = lay.clos_fn_tys[v.fn_id];
                code.u8(OP_LOCAL_GET);
                code.uleb32(0); // param 0: `(ref $clos_base)`
                gc_ref_cast_nn(cty);
                gc_struct_get(cty, v.slot + 1);
                break;
            }
            case FlatValKind::MakeClosure: {
                uint32_t cty = lay.clos_fn_tys[v.fn_id];
                code.u8(OP_REF_FUNC);
                code.uleb32(v.fn_id);
                for (uint32_t i = 0; i < v.caps.len; i++) {
                    emit_val(v.caps[i]);
                }
                gc_struct_new(cty);
                break;
            }
        }
    }

    void emit_unbox_i31(const FlatVal &v) {
        emit_val(v);
        gc_ref_cast_nn(HT_I31);
        gc_i31_get_s();
    }

    void emit_prim(PrimOp op, const Vec<FlatVal> &args) {
        switch (op) {
            case PrimOp::Add:
            case PrimOp::Sub:
            case PrimOp::Mul:
            case PrimOp::Div:
            case PrimOp::Mod:
            case PrimOp::Eq:
            case PrimOp::Lt:
            case PrimOp::Le:
            case PrimOp::Gt:
            case PrimOp::Ge: {
                emit_unbox_i31(args[0]);
                emit_unbox_i31(args[1]);
                uint8_t opc = OP_I32_ADD;
                if (op == PrimOp::Sub) opc = OP_I32_SUB;
                else if (op == PrimOp::Mul) opc = OP_I32_MUL;
                else if (op == PrimOp::Div) opc = OP_I32_DIV_S;
                else if (op == PrimOp::Mod) opc = OP_I32_REM_S;
                else if (op == PrimOp::Eq) opc = OP_I32_EQ;
                else if (op == PrimOp::Lt) opc = OP_I32_LT_S;
                else if (op == PrimOp::Le) opc = OP_I32_LE_S;
                else if (op == PrimOp::Gt) opc = OP_I32_GT_S;
                else if (op == PrimOp::Ge) opc = OP_I32_GE_S;
                code.u8(opc);
                gc_ref_i31();
                break;
            }
            case PrimOp::ZeroP:
            case PrimOp::Not:
                emit_unbox_i31(args[0]);
                code.u8(OP_I32_EQZ);
                gc_ref_i31();
                break;
            case PrimOp::Cons:
                emit_val(args[0]);
                emit_val(args[1]);
                gc_struct_new(lay.pair_ty);
                break;
            case PrimOp::Car:
                emit_val(args[0]);
                gc_ref_cast_nn(lay.pair_ty);
                gc_struct_get(lay.pair_ty, 0);
                break;
            case PrimOp::Cdr:
                emit_val(args[0]);
                gc_ref_cast_nn(lay.pair_ty);
                gc_struct_get(lay.pair_ty, 1);
                break;
            case PrimOp::NullP:
                emit_val(args[0]);
                gc_ref_test_nn(lay.nil_ty);
                gc_ref_i31();
                break;
            case PrimOp::PairP:
                emit_val(args[0]);
                gc_ref_test_nn(lay.pair_ty);
                gc_ref_i31();
                break;
            case PrimOp::NumP:
                emit_val(args[0]);
                gc_ref_test_nn(HT_I31);
                gc_ref_i31();
                break;
            case PrimOp::EqP:
                emit_val(args[0]);
                gc_ref_cast_nn(HT_EQ);
                emit_val(args[1]);
                gc_ref_cast_nn(HT_EQ);
                code.u8(OP_REF_EQ);
                gc_ref_i31();
                break;
            case PrimOp::MakeBox:
                emit_val(args[0]);
                gc_struct_new(lay.box_ty);
                break;
            case PrimOp::Unbox:
                emit_val(args[0]);
                gc_ref_cast_nn(lay.box_ty);
                gc_struct_get(lay.box_ty, 0);
                break;
            case PrimOp::SetBox:
                emit_val(args[0]);
                gc_ref_cast_nn(lay.box_ty);
                emit_val(args[1]);
                gc_struct_set(lay.box_ty, 0);
                gc_struct_new(lay.nil_ty);
                break;
        }
    }

    void emit_expr(const FlatExpr *e) {
        switch (e->kind) {
            case FlatExprKind::Halt:
                emit_unbox_i31(e->val);
                break;
            case FlatExprKind::LetPrim:
                emit_prim(e->prim, e->args);
                code.u8(OP_LOCAL_SET);
                code.uleb32(e->dst_local);
                emit_expr(e->next);
                break;
            case FlatExprKind::If:
                // In Scheme, only #f (i31(0)) is false; any non-zero i31 or heap ref is truthy
                emit_val(e->val);
                code.u8(OP_LOCAL_TEE);
                code.uleb32(tmp_local);
                gc_ref_test_nn(HT_I31);
                code.u8(OP_IF);
                code.u8(VT_I32);
                code.u8(OP_LOCAL_GET);
                code.uleb32(tmp_local);
                gc_ref_cast_nn(HT_I31);
                gc_i31_get_s();
                code.u8(OP_ELSE);
                code.u8(OP_I32_CONST);
                code.sleb32(1);
                code.u8(OP_END);
                code.u8(OP_IF);
                code.u8(VT_I32);
                emit_expr(e->next);
                code.u8(OP_ELSE);
                emit_expr(e->else_br);
                code.u8(OP_END);
                break;
            case FlatExprKind::DirectTailCall: {
                // Build closure struct for target_fn_id, push args, emit `return_call $fn_id`!
                uint32_t cty = lay.clos_fn_tys[e->target_fn_id];
                code.u8(OP_REF_FUNC);
                code.uleb32(e->target_fn_id);
                for (uint32_t i = 0; i < e->caps.len; i++) {
                    emit_val(e->caps[i]);
                }
                gc_struct_new(cty);
                for (uint32_t i = 0; i < e->args.len; i++) {
                    emit_val(e->args[i]);
                }
                code.u8(OP_RETURN_CALL);
                code.uleb32(e->target_fn_id);
                return_call_ops++;
                break;
            }
            case FlatExprKind::IndirectTailCall: {
                // Cast callee closure -> (ref $clos_ar_K), extract code ptr -> (ref $apply_K),
                // and emit guaranteed-tail-call `return_call_ref $apply_K`!
                uint32_t aidx = lay.arity_index(e->args.len);
                uint32_t clos_ar_ty = lay.clos_ar_tys[aidx];
                uint32_t apply_ty = lay.apply_fn_tys[aidx];

                emit_val(e->val);
                code.u8(OP_LOCAL_SET);
                code.uleb32(tmp_local);

                // Push arg 0: `(ref $clos_base)`
                code.u8(OP_LOCAL_GET);
                code.uleb32(tmp_local);
                gc_ref_cast_nn(lay.clos_base_ty);
                // Push CPS arguments
                for (uint32_t i = 0; i < e->args.len; i++) {
                    emit_val(e->args[i]);
                }
                // Extract typed funcref from closure struct field 0
                code.u8(OP_LOCAL_GET);
                code.uleb32(tmp_local);
                gc_ref_cast_nn(clos_ar_ty);
                gc_struct_get(clos_ar_ty, 0);
                // Guaranteed tail call via typed function reference!
                code.u8(OP_RETURN_CALL_REF);
                code.uleb32(apply_ty);
                return_call_ref_ops++;
                break;
            }
        }
    }
};

// Verify emitted binary section framing & magic header
static uint32_t verify_binary_framing(const Vec<uint8_t> &b) {
    if (b.len < 8) __builtin_trap();
    if (b[0] != 0x00 || b[1] != 0x61 || b[2] != 0x73 || b[3] != 0x6d) __builtin_trap();
    if (b[4] != 0x01 || b[5] != 0x00 || b[6] != 0x00 || b[7] != 0x00) __builtin_trap();
    uint32_t pos = 8;
    uint32_t sec_cnt = 0;
    while (pos < b.len) {
        uint8_t sid = b[pos++];
        if (sid > 13) __builtin_trap();
        uint32_t slen = 0;
        uint32_t shift = 0;
        while (pos < b.len) {
            uint8_t byte = b[pos++];
            slen |= static_cast<uint32_t>(byte & 0x7fu) << shift;
            if ((byte & 0x80u) == 0) break;
            shift += 7;
        }
        if (pos + slen > b.len) __builtin_trap();
        pos += slen;
        sec_cnt++;
    }
    if (pos != b.len) __builtin_trap();
    return sec_cnt;
}

static void encode_ref_nn(ByteBuf &buf, uint32_t ty_idx) {
    buf.u8(VT_REF_NN);
    buf.sleb33(static_cast<int64_t>(ty_idx));
}

WasmAsmArtifact assemble_wasmgc_tailcall(const FlatModule &mod) {
    WasmLayout lay;
    lay.build(mod);

    // 1. Type Section: single `(rec ...)` group containing all WasmGC structs & typed funcrefs
    ByteBuf type_sec;
    type_sec.uleb32(1); // 1 rec group entry
    type_sec.u8(0x4e);  // rec
    type_sec.uleb32(lay.total_types);

    // Type 0: $clos_base = (sub (struct))
    type_sec.u8(0x50);
    type_sec.uleb32(0); // 0 supertypes
    type_sec.u8(0x5f);  // struct
    type_sec.uleb32(0); // 0 fields

    // Type 1: $pair = (struct (field (mut anyref)) (field (mut anyref)))
    type_sec.u8(0x5f);
    type_sec.uleb32(2);
    type_sec.u8(VT_ANYREF);
    type_sec.u8(0x01); // mutable
    type_sec.u8(VT_ANYREF);
    type_sec.u8(0x01); // mutable

    // Type 2: $box = (struct (field (mut anyref)))
    type_sec.u8(0x5f);
    type_sec.uleb32(1);
    type_sec.u8(VT_ANYREF);
    type_sec.u8(0x01); // mutable

    // Type 3: $nil = (struct)
    type_sec.u8(0x5f);
    type_sec.uleb32(0);

    // Type 4: $main_fn = (func (result i32))
    type_sec.u8(0x60);
    type_sec.uleb32(0);
    type_sec.uleb32(1);
    type_sec.u8(VT_I32);

    // Arity apply function types: (func (param (ref $clos_base)) (param anyref)^ar (result i32))
    for (uint32_t i = 0; i < lay.arities.len; i++) {
        uint32_t ar = lay.arities[i];
        type_sec.u8(0x60);
        type_sec.uleb32(1 + ar);
        encode_ref_nn(type_sec, lay.clos_base_ty);
        for (uint32_t k = 0; k < ar; k++) type_sec.u8(VT_ANYREF);
        type_sec.uleb32(1);
        type_sec.u8(VT_I32);
    }

    // Open arity closure supertypes: (sub $clos_base (struct (field (ref $apply_ar))))
    for (uint32_t i = 0; i < lay.arities.len; i++) {
        type_sec.u8(0x50); // open sub
        type_sec.uleb32(1);
        type_sec.uleb32(lay.clos_base_ty);
        type_sec.u8(0x5f); // struct
        type_sec.uleb32(1);
        encode_ref_nn(type_sec, lay.apply_fn_tys[i]);
        type_sec.u8(0x00); // immutable
    }

    // Final concrete closure structs: (sub final $clos_ar (struct (field (ref $apply_ar)) (field anyref)^caps))
    for (uint32_t i = 0; i < mod.fns.len; i++) {
        const FlatFn &fn = mod.fns[i];
        uint32_t aidx = lay.arity_index(fn.arity);
        type_sec.u8(0x4f); // final sub
        type_sec.uleb32(1);
        type_sec.uleb32(lay.clos_ar_tys[aidx]);
        type_sec.u8(0x5f); // struct
        type_sec.uleb32(1 + fn.num_captures);
        encode_ref_nn(type_sec, lay.apply_fn_tys[aidx]);
        type_sec.u8(0x00);
        for (uint32_t c = 0; c < fn.num_captures; c++) {
            type_sec.u8(VT_ANYREF);
            type_sec.u8(0x00);
        }
    }

    // 2. Function Section
    ByteBuf func_sec;
    func_sec.uleb32(mod.fns.len + 1);
    for (uint32_t i = 0; i < mod.fns.len; i++) {
        uint32_t aidx = lay.arity_index(mod.fns[i].arity);
        func_sec.uleb32(lay.apply_fn_tys[aidx]);
    }
    func_sec.uleb32(lay.main_fn_ty);

    // 3. Export Section
    ByteBuf export_sec;
    export_sec.uleb32(1);
    export_sec.str("main");
    export_sec.u8(0x00); // func export
    export_sec.uleb32(mod.fns.len);

    // 4. Declarative Element Section (required for `ref.func` validation in Wasm 3.0)
    ByteBuf elem_sec;
    if (mod.fns.len > 0) {
        elem_sec.uleb32(1);
        elem_sec.u8(0x03); // declarative
        elem_sec.u8(0x00); // elemkind = funcref
        elem_sec.uleb32(mod.fns.len);
        for (uint32_t i = 0; i < mod.fns.len; i++) elem_sec.uleb32(i);
    }

    // 5. Code Section
    ByteBuf code_sec;
    code_sec.uleb32(mod.fns.len + 1);
    uint32_t tot_rc = 0;
    uint32_t tot_rcr = 0;
    uint32_t tot_gc = 0;

    for (uint32_t i = 0; i < mod.fns.len; i++) {
        const FlatFn &fn = mod.fns[i];
        uint32_t param_count = 1 + fn.arity;
        uint32_t extra_locals = (fn.num_locals > param_count ? fn.num_locals - param_count : 0) + 1;
        uint32_t tmp_idx = param_count + extra_locals - 1;

        CodeEmitter em(lay, mod, tmp_idx);
        em.emit_expr(fn.body);
        em.code.u8(OP_END);

        ByteBuf body;
        body.uleb32(1); // 1 local decl group
        body.uleb32(extra_locals);
        body.u8(VT_ANYREF);
        body.bytes(em.code.data.data, em.code.data.len);

        code_sec.uleb32(body.data.len);
        code_sec.bytes(body.data.data, body.data.len);
        tot_rc += em.return_call_ops;
        tot_rcr += em.return_call_ref_ops;
        tot_gc += em.gc_struct_ops;
    }

    // Main function body
    {
        uint32_t extra_locals = mod.main_num_locals + 1;
        uint32_t tmp_idx = extra_locals - 1;
        CodeEmitter em(lay, mod, tmp_idx);
        em.emit_expr(mod.main_body);
        em.code.u8(OP_END);

        ByteBuf body;
        body.uleb32(1);
        body.uleb32(extra_locals);
        body.u8(VT_ANYREF);
        body.bytes(em.code.data.data, em.code.data.len);

        code_sec.uleb32(body.data.len);
        code_sec.bytes(body.data.data, body.data.len);
        tot_rc += em.return_call_ops;
        tot_rcr += em.return_call_ref_ops;
        tot_gc += em.gc_struct_ops;
    }

    // Assemble final `.wasm` binary
    ByteBuf out;
    static const uint8_t HDR[8] = {0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00};
    out.bytes(HDR, 8);
    out.section(1, type_sec);
    out.section(3, func_sec);
    out.section(7, export_sec);
    if (mod.fns.len > 0) out.section(9, elem_sec);
    out.section(10, code_sec);

    WasmAsmArtifact art;
    art.bytes = out.data;
    art.rec_types = lay.total_types;
    art.func_count = mod.fns.len + 1;
    art.return_call_ops = tot_rc;
    art.return_call_ref_ops = tot_rcr;
    art.gc_struct_ops = tot_gc;
    art.sections_verified = verify_binary_framing(art.bytes);
    return art;
}

} // namespace scm
