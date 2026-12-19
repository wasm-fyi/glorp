#include "wasm_ir.h"
#include "glorp_shim.h"
#include <string.h>

static void emit_const_expr(ByteBuf *b, const ConstExpr *ce) {
    for (uint8_t i = 0; i < ce->count; i++) {
        const WasmInstr *ins = &ce->ops[i];
        buf_push(b, ins->opcode);
        if (ins->opcode == OP_I32_CONST || ins->opcode == OP_I64_CONST) {
            buf_sleb(b, ins->imm0);
        } else if (ins->opcode == OP_GLOBAL_GET) {
            buf_uleb(b, (uint32_t)ins->imm0);
        }
    }
    buf_push(b, OP_END);
}

static void emit_instruction(ByteBuf *b, const WasmInstr *ins) {
    uint8_t op = ins->opcode;
    buf_push(b, op);
    switch (op) {
        case OP_BLOCK:
        case OP_LOOP:
        case OP_IF:
            buf_push(b, (uint8_t)ins->imm0);
            break;
        case OP_BR:
        case OP_BR_IF:
        case OP_CALL:
        case OP_RETURN_CALL:
        case OP_LOCAL_GET:
        case OP_LOCAL_SET:
        case OP_LOCAL_TEE:
        case OP_GLOBAL_GET:
        case OP_GLOBAL_SET:
            buf_uleb(b, (uint32_t)ins->imm0);
            break;
        case OP_CALL_INDIRECT:
        case OP_RETURN_CALL_INDIRECT:
            buf_uleb(b, (uint32_t)ins->imm0);
            buf_uleb(b, ins->imm1);
            break;
        case OP_BR_TABLE:
            buf_uleb(b, ins->imm1);
            for (uint32_t k = 0; k <= ins->imm1; k++) {
                buf_uleb(b, ins->br_targets[k]);
            }
            break;
        case OP_I32_LOAD:
        case OP_I32_LOAD8_U:
        case OP_I32_STORE:
        case OP_I32_STORE8:
            buf_uleb(b, (uint32_t)ins->imm0);
            buf_uleb(b, ins->imm1);
            break;
        case OP_I32_CONST:
        case OP_I64_CONST:
            buf_sleb(b, ins->imm0);
            break;
        default:
            break;
    }
}

bool wasm3_emit_module(const WasmModule *mod, ByteBuf *out, RecompileStats *st) {
    buf_init(out, 2048);
    static const uint8_t hdr[8] = {0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00};
    buf_append(out, hdr, 8);

    /* 1. Type Section */
    if (mod->num_types > 0) {
        ByteBuf ts;
        buf_init(&ts, 64);
        buf_uleb(&ts, mod->num_types);
        for (uint32_t i = 0; i < mod->num_types; i++) {
            const FuncType *ft = &mod->types[i];
            buf_push(&ts, 0x60);
            buf_uleb(&ts, ft->num_params);
            for (uint8_t j = 0; j < ft->num_params; j++) buf_push(&ts, ft->params[j]);
            buf_uleb(&ts, ft->num_results);
            for (uint8_t j = 0; j < ft->num_results; j++) buf_push(&ts, ft->results[j]);
        }
        buf_section(out, SEC_TYPE, &ts);
    }

    /* 3. Function Section */
    if (mod->num_funcs > 0) {
        ByteBuf fs;
        buf_init(&fs, 32);
        buf_uleb(&fs, mod->num_funcs);
        for (uint32_t i = 0; i < mod->num_funcs; i++) buf_uleb(&fs, mod->funcs[i].type_idx);
        buf_section(out, SEC_FUNCTION, &fs);
    }

    /* 4. Table Section */
    if (mod->has_table) {
        ByteBuf tb;
        buf_init(&tb, 16);
        buf_uleb(&tb, 1);
        buf_push(&tb, 0x70);
        buf_push(&tb, mod->table_max ? 0x01 : 0x00);
        buf_uleb(&tb, mod->table_min);
        if (mod->table_max) buf_uleb(&tb, mod->table_max);
        buf_section(out, SEC_TABLE, &tb);
    }

    /* 5. Memory Section */
    if (mod->has_memory) {
        ByteBuf mb;
        buf_init(&mb, 16);
        buf_uleb(&mb, 1);
        buf_push(&mb, mod->mem_max ? 0x01 : 0x00);
        buf_uleb(&mb, mod->mem_min);
        if (mod->mem_max) buf_uleb(&mb, mod->mem_max);
        buf_section(out, SEC_MEMORY, &mb);
    }

    /* 6. Global Section (contains Wasm 3.0 extended-const init expressions!) */
    if (mod->num_globals > 0) {
        ByteBuf gs;
        buf_init(&gs, 128);
        buf_uleb(&gs, mod->num_globals);
        for (uint32_t i = 0; i < mod->num_globals; i++) {
            buf_push(&gs, mod->globals[i].val_type);
            buf_push(&gs, mod->globals[i].is_mut);
            emit_const_expr(&gs, &mod->globals[i].init);
        }
        buf_section(out, SEC_GLOBAL, &gs);
    }

    /* 7. Export Section */
    if (mod->num_exports > 0) {
        ByteBuf es;
        buf_init(&es, 64);
        buf_uleb(&es, mod->num_exports);
        for (uint32_t i = 0; i < mod->num_exports; i++) {
            uint32_t slen = (uint32_t)strlen(mod->exports[i].name);
            buf_uleb(&es, slen);
            buf_append(&es, (const uint8_t *)mod->exports[i].name, slen);
            buf_push(&es, mod->exports[i].kind);
            buf_uleb(&es, mod->exports[i].index);
        }
        buf_section(out, SEC_EXPORT, &es);
    }

    /* 9. Element Section */
    if (mod->num_elem_funcs > 0) {
        ByteBuf el;
        buf_init(&el, 64);
        buf_uleb(&el, 1);
        buf_uleb(&el, 0);
        buf_push(&el, OP_I32_CONST);
        buf_sleb(&el, (int64_t)mod->elem_offset);
        buf_push(&el, OP_END);
        buf_uleb(&el, mod->num_elem_funcs);
        for (uint32_t i = 0; i < mod->num_elem_funcs; i++) {
            buf_uleb(&el, mod->elem_funcs[i]);
        }
        buf_section(out, SEC_ELEMENT, &el);
    }

    /* Stage A: Pre-encode all function bodies and collect exact branch-hint offsets */
    ByteBuf code_sec;
    buf_init(&code_sec, 1024);
    buf_uleb(&code_sec, mod->num_funcs);

    BranchHintRecord hints[128];
    uint32_t num_hints = 0;
    uint32_t hinted_funcs = 0;

    for (uint32_t fi = 0; fi < mod->num_funcs; fi++) {
        const WasmFunc *f = &mod->funcs[fi];
        ByteBuf body;
        buf_init(&body, f->num_ins * 3 + 16);

        /* Encode local declarations */
        if (f->num_extra_locals > 0) {
            buf_uleb(&body, 1);
            buf_uleb(&body, f->num_extra_locals);
            buf_push(&body, f->local_types[0]);
        } else {
            buf_uleb(&body, 0);
        }

        uint32_t func_hint_start = num_hints;
        for (uint32_t i = 0; i < f->num_ins; i++) {
            const WasmInstr *ins = &f->ins[i];
            if (ins->dead) continue;
            uint32_t off = body.len;
            if ((ins->opcode == OP_IF || ins->opcode == OP_BR_IF) &&
                ins->branch_hint != HINT_NONE && num_hints < 128) {
                hints[num_hints].func_idx = fi;
                hints[num_hints].byte_offset = off;
                hints[num_hints].hint = (uint8_t)ins->branch_hint;
                num_hints++;
            }
            emit_instruction(&body, ins);
        }
        if (num_hints > func_hint_start) hinted_funcs++;

        buf_uleb(&code_sec, body.len);
        buf_append(&code_sec, body.data, body.len);
    }

    /* Custom Section: "metadata.code.branch_hint" MUST appear immediately before Code Section */
    if (hinted_funcs > 0) {
        static const char sec_name[] = "metadata.code.branch_hint";
        uint32_t name_len = (uint32_t)(sizeof(sec_name) - 1);
        ByteBuf bh;
        buf_init(&bh, 128);
        buf_uleb(&bh, name_len);
        buf_append(&bh, (const uint8_t *)sec_name, name_len);
        buf_uleb(&bh, hinted_funcs);

        uint32_t idx = 0;
        while (idx < num_hints) {
            uint32_t fi = hints[idx].func_idx;
            uint32_t end = idx;
            while (end < num_hints && hints[end].func_idx == fi) end++;
            buf_uleb(&bh, fi);
            buf_uleb(&bh, end - idx);
            for (uint32_t k = idx; k < end; k++) {
                buf_uleb(&bh, hints[k].byte_offset);
                buf_uleb(&bh, 1); /* hint payload byte length = 1 */
                buf_push(&bh, hints[k].hint);
            }
            idx = end;
        }
        buf_section(out, SEC_CUSTOM, &bh);
    }

    /* 10. Code Section */
    buf_section(out, SEC_CODE, &code_sec);

    /* 11. Data Section (with Wasm 3.0 extended-const offsets!) */
    if (mod->num_data_segs > 0) {
        ByteBuf ds;
        buf_init(&ds, 256);
        buf_uleb(&ds, mod->num_data_segs);
        for (uint32_t i = 0; i < mod->num_data_segs; i++) {
            buf_uleb(&ds, mod->data_segs[i].mem_idx);
            emit_const_expr(&ds, &mod->data_segs[i].offset);
            buf_uleb(&ds, mod->data_segs[i].len);
            buf_append(&ds, mod->data_segs[i].bytes, mod->data_segs[i].len);
        }
        buf_section(out, SEC_DATA, &ds);
    }

    st->emitted_bytes += out->len;
    return true;
}

/* =========================================================================
 * Structural Validator for Re-Emitted Wasm 3.0 Binaries
 * Verifies section framing, metadata.code.branch_hint byte offsets against
 * emitted Code section function bodies, and counts return_call opcodes.
 * ========================================================================= */
static bool v_uleb(const uint8_t *b, uint32_t *pos, uint32_t end, uint32_t *out) {
    uint32_t res = 0, shift = 0;
    for (int i = 0; i < 5; i++) {
        if (*pos >= end) return false;
        uint8_t byte = b[(*pos)++];
        res |= (uint32_t)(byte & 0x7Fu) << shift;
        if ((byte & 0x80u) == 0) { *out = res; return true; }
        shift += 7;
    }
    return false;
}

bool wasm3_verify_emitted(const uint8_t *bytes, uint32_t len, RecompileStats *st) {
    if (len < 8 || bytes[0] != 0x00 || bytes[1] != 0x61 || bytes[2] != 0x73 || bytes[3] != 0x6D) {
        return false;
    }

    BranchHintRecord parsed_hints[128];
    uint32_t num_parsed_hints = 0;

    uint32_t func_body_start[32];
    uint32_t func_body_len[32];
    uint32_t num_bodies = 0;

    uint32_t pos = 8;
    while (pos < len) {
        uint8_t sec_id = bytes[pos++];
        uint32_t sec_len;
        if (!v_uleb(bytes, &pos, len, &sec_len) || pos + sec_len > len) return false;
        uint32_t s_end = pos + sec_len;

        if (sec_id == SEC_CUSTOM) {
            uint32_t sp = pos;
            uint32_t nlen;
            if (!v_uleb(bytes, &sp, s_end, &nlen) || sp + nlen > s_end) return false;
            if (nlen == 25 && memcmp(bytes + sp, "metadata.code.branch_hint", 25) == 0) {
                sp += nlen;
                uint32_t nfuncs;
                if (!v_uleb(bytes, &sp, s_end, &nfuncs)) return false;
                for (uint32_t f = 0; f < nfuncs; f++) {
                    uint32_t fidx, nh;
                    if (!v_uleb(bytes, &sp, s_end, &fidx) || !v_uleb(bytes, &sp, s_end, &nh)) return false;
                    for (uint32_t h = 0; h < nh; h++) {
                        uint32_t off, hlen;
                        if (!v_uleb(bytes, &sp, s_end, &off) || !v_uleb(bytes, &sp, s_end, &hlen)) return false;
                        if (hlen != 1 || sp >= s_end) return false;
                        uint8_t hv = bytes[sp++];
                        if (hv > 1) return false;
                        if (num_parsed_hints < 128) {
                            parsed_hints[num_parsed_hints++] = (BranchHintRecord){fidx, off, hv};
                        }
                    }
                }
            }
        } else if (sec_id == SEC_CODE) {
            uint32_t sp = pos;
            uint32_t nf;
            if (!v_uleb(bytes, &sp, s_end, &nf)) return false;
            for (uint32_t f = 0; f < nf; f++) {
                uint32_t blen;
                if (!v_uleb(bytes, &sp, s_end, &blen) || sp + blen > s_end) return false;
                if (num_bodies < 32) {
                    func_body_start[num_bodies] = sp;
                    func_body_len[num_bodies] = blen;
                    num_bodies++;
                }
                /* Scan body bytes for return_call / return_call_indirect presence */
                uint32_t bp = sp;
                uint32_t bend = sp + blen;
                uint32_t ng;
                if (!v_uleb(bytes, &bp, bend, &ng)) return false;
                for (uint32_t g = 0; g < ng; g++) {
                    uint32_t cnt;
                    if (!v_uleb(bytes, &bp, bend, &cnt) || bp >= bend) return false;
                    bp++; /* valtype */
                }
                /* Re-decode opcodes accurately to count tail calls */
                while (bp < bend) {
                    uint8_t op = bytes[bp++];
                    if (op == OP_RETURN_CALL || op == OP_RETURN_CALL_INDIRECT) {
                        st->validated_tail_calls++;
                    }
                    uint32_t dummy = 0;
                    switch (op) {
                        case OP_BLOCK: case OP_LOOP: case OP_IF:
                            if (bp < bend) bp++;
                            break;
                        case OP_BR: case OP_BR_IF: case OP_CALL: case OP_RETURN_CALL:
                        case OP_LOCAL_GET: case OP_LOCAL_SET: case OP_LOCAL_TEE:
                        case OP_GLOBAL_GET: case OP_GLOBAL_SET:
                            if (!v_uleb(bytes, &bp, bend, &dummy)) return false;
                            break;
                        case OP_CALL_INDIRECT: case OP_RETURN_CALL_INDIRECT:
                        case OP_I32_LOAD: case OP_I32_LOAD8_U: case OP_I32_STORE: case OP_I32_STORE8:
                            if (!v_uleb(bytes, &bp, bend, &dummy) || !v_uleb(bytes, &bp, bend, &dummy)) return false;
                            break;
                        case OP_BR_TABLE: {
                            uint32_t cnt;
                            if (!v_uleb(bytes, &bp, bend, &cnt)) return false;
                            for (uint32_t k = 0; k <= cnt; k++) {
                                if (!v_uleb(bytes, &bp, bend, &dummy)) return false;
                            }
                            break;
                        }
                        case OP_I32_CONST: case OP_I64_CONST:
                            while (bp < bend) {
                                uint8_t lb = bytes[bp++];
                                if ((lb & 0x80u) == 0) break;
                            }
                            break;
                        default:
                            break;
                    }
                }
                sp += blen;
            }
        }
        pos = s_end;
    }

    /* Verify every single branch hint byte offset lands directly on OP_IF or OP_BR_IF! */
    for (uint32_t i = 0; i < num_parsed_hints; i++) {
        uint32_t fi = parsed_hints[i].func_idx;
        uint32_t off = parsed_hints[i].byte_offset;
        if (fi >= num_bodies || off >= func_body_len[fi]) return false;
        uint8_t op = bytes[func_body_start[fi] + off];
        if (op != OP_IF && op != OP_BR_IF) return false;
        st->validated_hints++;
    }

    return true;
}
