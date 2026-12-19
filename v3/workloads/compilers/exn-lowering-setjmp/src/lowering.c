#include "exn_ir.h"
#include <string.h>

static void emit_insn(LoweredProgram *p, uint8_t op, uint8_t tag, int16_t flags, int32_t arg0, int32_t arg1) {
    if (p->num_insns < 512) {
        LoweredInsn *in = &p->insns[p->num_insns++];
        in->op = op;
        in->tag = tag;
        in->flags = flags;
        in->arg0 = arg0;
        in->arg1 = arg1;
    }
}

static void emit_wasm_byte(LoweredProgram *p, uint8_t b) {
    if (p->wasm_len < 1024) p->wasm_bytes[p->wasm_len++] = b;
}

static void emit_wasm_uleb(LoweredProgram *p, uint32_t v) {
    do {
        uint8_t byte = (uint8_t)(v & 0x7fu);
        v >>= 7;
        if (v) byte |= 0x80u;
        emit_wasm_byte(p, byte);
    } while (v);
}

static void emit_wasm_sleb(LoweredProgram *p, int32_t v) {
    int more = 1;
    while (more) {
        uint8_t byte = (uint8_t)(v & 0x7f);
        v >>= 7;
        if ((v == 0 && (byte & 0x40) == 0) || (v == -1 && (byte & 0x40) != 0)) more = 0;
        else byte |= 0x80u;
        emit_wasm_byte(p, byte);
    }
}

static uint8_t lookup_tag_slot(LoweredProgram *p, ExnTagKind tag) {
    for (int i = 0; i < p->num_tags; i++) {
        if (p->tags[i].kind == tag) return p->tags[i].reg_slot;
    }
    return 0;
}

static void lower_node(const HLNode *n, LoweredProgram *p, int in_catch) {
    if (!n) return;
    switch (n->kind) {
        case HL_NOP:
            emit_insn(p, WOP_NOP, 0, 0, 0, 0);
            emit_wasm_byte(p, 0x01); /* nop */
            break;
        case HL_CONST:
            emit_insn(p, WOP_ACC_ADD, 0, 0, n->imm0, 0);
            emit_wasm_byte(p, 0x41); /* i32.const */
            emit_wasm_sleb(p, n->imm0);
            emit_wasm_byte(p, 0x1a); /* drop */
            break;
        case HL_ADD_ACC:
            emit_insn(p, WOP_ACC_ADD, 0, 0, n->imm0, 0);
            emit_wasm_byte(p, 0x41);
            emit_wasm_sleb(p, n->imm0);
            emit_wasm_byte(p, 0x6a); /* i32.add */
            break;
        case HL_THROW: {
            uint8_t slot = lookup_tag_slot(p, (ExnTagKind)n->imm0);
            emit_insn(p, WOP_THROW, (uint8_t)n->imm0, 0, n->imm1, n->imm0);
            /* Lowered Wasm 3.0 throw <tag_idx> */
            emit_wasm_byte(p, 0x41);
            emit_wasm_sleb(p, n->imm1);
            if (n->imm0 == TAG_IO) {
                emit_wasm_byte(p, 0x41);
                emit_wasm_sleb(p, n->imm0);
            }
            emit_wasm_byte(p, 0x08); /* throw */
            emit_wasm_uleb(p, slot);
            break;
        }
        case HL_RETHROW:
            (void)in_catch;
            emit_insn(p, WOP_RETHROW_LOG, 0, 0, 0, 0);
            /* Lowered Wasm 3.0 throw_ref */
            emit_wasm_byte(p, 0x0a); /* throw_ref */
            break;
        case HL_SEQ:
            lower_node(n->a, p, in_catch);
            lower_node(n->b, p, in_catch);
            break;
        case HL_IF_NZ:
            if (n->imm0 != 0) lower_node(n->a, p, in_catch);
            else lower_node(n->b, p, in_catch);
            break;
        case HL_TRY: {
            int pad_id = p->num_pads < 64 ? p->num_pads++ : 63;
            /* Reserve entry instruction in parent stream */
            emit_insn(p, WOP_TRY_ENTER, 0, 0, pad_id, 0);

            /* Emit Wasm 3.0 block + try_table header in bytecode stream */
            emit_wasm_byte(p, 0x02); emit_wasm_byte(p, 0x40); /* block void */
            emit_wasm_byte(p, 0x1f); emit_wasm_byte(p, 0x40); /* try_table void */
            int clause_count = n->num_catches + (n->finally_blk ? 1 : 0);
            emit_wasm_uleb(p, (uint32_t)clause_count);
            for (int i = 0; i < n->num_catches; i++) {
                emit_wasm_byte(p, n->catches[i].rethrow_via_ref ? 0x01 : 0x00); /* catch_ref / catch */
                emit_wasm_uleb(p, lookup_tag_slot(p, n->catches[i].tag));
                emit_wasm_uleb(p, (uint32_t)i);
            }
            if (n->finally_blk) {
                emit_wasm_byte(p, 0x03); /* catch_all_ref */
                emit_wasm_uleb(p, (uint32_t)n->num_catches);
            }

            /* Lower body into out-of-line range for landing-pad interpreter */
            int body_start = p->num_insns;
            lower_node(n->a, p, 0);
            int body_len = p->num_insns - body_start;

            emit_wasm_byte(p, 0x0b); /* end try_table */
            emit_wasm_byte(p, 0x0b); /* end block */

            LandingPad *pad = &p->pads[pad_id];
            pad->id = pad_id;
            pad->body_pc = body_start;
            pad->body_len = body_len;
            pad->num_clauses = n->num_catches;

            for (int i = 0; i < n->num_catches && i < 4; i++) {
                int h_start = p->num_insns;
                lower_node(n->catches[i].handler, p, 1);
                int h_len = p->num_insns - h_start;
                pad->clauses[i].tag = n->catches[i].tag;
                pad->clauses[i].is_catch_ref = (uint8_t)n->catches[i].rethrow_via_ref;
                pad->clauses[i].is_catch_all = (uint8_t)(n->catches[i].tag == TAG_ALL ? 1 : 0);
                pad->clauses[i].handler_pc = h_start;
                pad->clauses[i].handler_len = h_len;
            }

            if (n->finally_blk) {
                int f_start = p->num_insns;
                lower_node(n->finally_blk, p, 0);
                pad->finally_pc = f_start;
                pad->finally_len = p->num_insns - f_start;
            } else {
                pad->finally_pc = 0;
                pad->finally_len = 0;
            }
            break;
        }
    }
}

void lower_hl_program(const HLNode *root, LoweredProgram *out) {
    memset(out, 0, sizeof(*out));
    out->tags[0] = (TagRegEntry){TAG_IO, "$tag_io", 2, 0};
    out->tags[1] = (TagRegEntry){TAG_BOUNDS, "$tag_bounds", 1, 1};
    out->tags[2] = (TagRegEntry){TAG_DIV0, "$tag_div0", 1, 2};
    out->tags[3] = (TagRegEntry){TAG_USER, "$tag_user", 1, 3};
    out->num_tags = 4;

    /* Lower root into top-level instruction range [0 .. top_len) */
    lower_node(root, out, 0);
}
