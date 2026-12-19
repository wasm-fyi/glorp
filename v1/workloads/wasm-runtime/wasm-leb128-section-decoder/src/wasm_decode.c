#include "wasm_decode.h"
#include "leb128.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

#define WASM_MAGIC_U32 0x6d736100u
#define WASM_VERSION_1 0x00000001u

static int is_valid_valtype(uint8_t b) {
    return b == 0x7fu || b == 0x7eu || b == 0x7du || b == 0x7cu;
}

static int validate_utf8(const uint8_t *s, uint32_t len) {
    uint32_t i = 0;
    while (i < len) {
        uint8_t b0 = s[i];
        if (b0 <= 0x7fu) {
            i += 1;
        } else if ((b0 & 0xe0u) == 0xc0u) {
            if (b0 < 0xc2u || i + 1 >= len) return 0;
            uint8_t b1 = s[i + 1];
            if ((b1 & 0xc0u) != 0x80u) return 0;
            i += 2;
        } else if ((b0 & 0xf0u) == 0xe0u) {
            if (i + 2 >= len) return 0;
            uint8_t b1 = s[i + 1], b2 = s[i + 2];
            if ((b1 & 0xc0u) != 0x80u || (b2 & 0xc0u) != 0x80u) return 0;
            if (b0 == 0xe0u && b1 < 0xa0u) return 0;
            if (b0 == 0xedu && b1 >= 0xa0u) return 0; /* UTF-16 surrogates forbidden */
            i += 3;
        } else if ((b0 & 0xf8u) == 0xf0u) {
            if (b0 > 0xf4u || i + 3 >= len) return 0;
            uint8_t b1 = s[i + 1], b2 = s[i + 2], b3 = s[i + 3];
            if ((b1 & 0xc0u) != 0x80u || (b2 & 0xc0u) != 0x80u || (b3 & 0xc0u) != 0x80u) return 0;
            if (b0 == 0xf0u && b1 < 0x90u) return 0;
            if (b0 == 0xf4u && b1 > 0x8fu) return 0;
            i += 4;
        } else {
            return 0;
        }
    }
    return 1;
}

static WasmDecodeStatus read_name(ByteCursor *c, XXH64_state_t *xh) {
    uint32_t slen = 0;
    if (leb_read_u32(c, &slen) != LEB_OK) return WDEC_ERR_LEB128;
    if (c->end - c->pos < slen) return WDEC_ERR_TRUNCATED;
    if (!validate_utf8(c->data + c->pos, slen)) return WDEC_ERR_BAD_UTF8;
    XXH64_update(xh, &slen, sizeof(slen));
    if (slen > 0) XXH64_update(xh, c->data + c->pos, slen);
    c->pos += slen;
    return WDEC_OK;
}

static WasmDecodeStatus read_limits(ByteCursor *c, uint32_t max_bound, XXH64_state_t *xh) {
    uint8_t flag = 0;
    if (leb_read_u8(c, &flag) != LEB_OK) return WDEC_ERR_TRUNCATED;
    if (flag > 1) return WDEC_ERR_BAD_LIMITS;
    uint32_t minv = 0, maxv = 0;
    if (leb_read_u32(c, &minv) != LEB_OK) return WDEC_ERR_LEB128;
    if (minv > max_bound) return WDEC_ERR_BAD_LIMITS;
    if (flag == 1) {
        if (leb_read_u32(c, &maxv) != LEB_OK) return WDEC_ERR_LEB128;
        if (maxv > max_bound || maxv < minv) return WDEC_ERR_BAD_LIMITS;
    }
    uint32_t pair[3] = {flag, minv, maxv};
    XXH64_update(xh, pair, sizeof(pair));
    return WDEC_OK;
}

static WasmDecodeStatus skip_const_expr(ByteCursor *c, DecodedModuleSummary *sum, XXH64_state_t *xh) {
    for (;;) {
        uint8_t op = 0;
        if (leb_read_u8(c, &op) != LEB_OK) return WDEC_ERR_TRUNCATED;
        XXH64_update(xh, &op, 1);
        if (op == 0x0bu) { /* end */
            return WDEC_OK;
        } else if (op == 0x41u) { /* i32.const */
            int32_t v = 0;
            if (leb_read_s32(c, &v) != LEB_OK) return WDEC_ERR_LEB128;
            XXH64_update(xh, &v, sizeof(v));
        } else if (op == 0x42u) { /* i64.const */
            int64_t v = 0;
            if (leb_read_s64(c, &v) != LEB_OK) return WDEC_ERR_LEB128;
            XXH64_update(xh, &v, sizeof(v));
        } else if (op == 0x43u) { /* f32.const */
            if (c->end - c->pos < 4) return WDEC_ERR_TRUNCATED;
            XXH64_update(xh, c->data + c->pos, 4);
            c->pos += 4;
        } else if (op == 0x44u) { /* f64.const */
            if (c->end - c->pos < 8) return WDEC_ERR_TRUNCATED;
            XXH64_update(xh, c->data + c->pos, 8);
            c->pos += 8;
        } else if (op == 0x23u) { /* global.get */
            uint32_t gidx = 0;
            if (leb_read_u32(c, &gidx) != LEB_OK) return WDEC_ERR_LEB128;
            if (gidx >= sum->import_global_count) return WDEC_ERR_BAD_INDEX;
            XXH64_update(xh, &gidx, sizeof(gidx));
        } else {
            return WDEC_ERR_BAD_EXPR;
        }
    }
}

static WasmDecodeStatus scan_mvp_code_body(ByteCursor *c, DecodedModuleSummary *sum, XXH64_state_t *xh) {
    uint32_t local_groups = 0;
    if (leb_read_u32(c, &local_groups) != LEB_OK) return WDEC_ERR_LEB128;
    uint64_t body_locals = 0;
    for (uint32_t i = 0; i < local_groups; i++) {
        uint32_t cnt = 0;
        uint8_t vt = 0;
        if (leb_read_u32(c, &cnt) != LEB_OK) return WDEC_ERR_LEB128;
        if (leb_read_u8(c, &vt) != LEB_OK) return WDEC_ERR_TRUNCATED;
        if (!is_valid_valtype(vt)) return WDEC_ERR_BAD_VALTYPE;
        body_locals += cnt;
        if (body_locals > 50000u) return WDEC_ERR_BAD_LIMITS;
    }
    sum->total_locals += (uint32_t)body_locals;

    int32_t depth = 1;
    while (depth > 0) {
        uint8_t op = 0;
        if (leb_read_u8(c, &op) != LEB_OK) return WDEC_ERR_TRUNCATED;
        sum->total_instrs++;
        XXH64_update(xh, &op, 1);

        if (op == 0x02u || op == 0x03u || op == 0x04u) { /* block, loop, if */
            if (c->pos >= c->end) return WDEC_ERR_TRUNCATED;
            uint8_t bt = c->data[c->pos];
            if (bt == 0x40u || is_valid_valtype(bt)) {
                c->pos++;
            } else {
                int64_t s33 = 0;
                if (leb_read_s33(c, &s33) != LEB_OK) return WDEC_ERR_LEB128;
                if (s33 < 0 || (uint64_t)s33 >= sum->type_count) return WDEC_ERR_BAD_INDEX;
            }
            depth++;
        } else if (op == 0x05u) { /* else */
            if (depth <= 1) return WDEC_ERR_BAD_OPCODE;
        } else if (op == 0x0bu) { /* end */
            depth--;
        } else if (op == 0x0cu || op == 0x0du || op == 0x10u ||
                   (op >= 0x20u && op <= 0x24u)) {
            uint32_t idx = 0;
            if (leb_read_u32(c, &idx) != LEB_OK) return WDEC_ERR_LEB128;
            XXH64_update(xh, &idx, sizeof(idx));
        } else if (op == 0x0eu) { /* br_table */
            uint32_t n = 0;
            if (leb_read_u32(c, &n) != LEB_OK) return WDEC_ERR_LEB128;
            if (n > 65536u) return WDEC_ERR_BAD_LIMITS;
            for (uint32_t i = 0; i <= n; i++) {
                uint32_t lbl = 0;
                if (leb_read_u32(c, &lbl) != LEB_OK) return WDEC_ERR_LEB128;
            }
        } else if (op == 0x11u) { /* call_indirect */
            uint32_t tidx = 0;
            uint8_t tbl = 0;
            if (leb_read_u32(c, &tidx) != LEB_OK) return WDEC_ERR_LEB128;
            if (tidx >= sum->type_count) return WDEC_ERR_BAD_INDEX;
            if (leb_read_u8(c, &tbl) != LEB_OK) return WDEC_ERR_TRUNCATED;
            if (tbl != 0x00u) return WDEC_ERR_BAD_OPCODE;
        } else if (op >= 0x28u && op <= 0x3eu) { /* load/store memarg */
            uint32_t align = 0, offset = 0;
            if (leb_read_u32(c, &align) != LEB_OK) return WDEC_ERR_LEB128;
            if (leb_read_u32(c, &offset) != LEB_OK) return WDEC_ERR_LEB128;
        } else if (op == 0x3fu || op == 0x40u) { /* memory.size / memory.grow */
            uint8_t z = 0;
            if (leb_read_u8(c, &z) != LEB_OK) return WDEC_ERR_TRUNCATED;
            if (z != 0x00u) return WDEC_ERR_BAD_OPCODE;
        } else if (op == 0x41u) {
            int32_t v = 0;
            if (leb_read_s32(c, &v) != LEB_OK) return WDEC_ERR_LEB128;
        } else if (op == 0x42u) {
            int64_t v = 0;
            if (leb_read_s64(c, &v) != LEB_OK) return WDEC_ERR_LEB128;
        } else if (op == 0x43u) {
            if (leb_skip_bytes(c, 4) != LEB_OK) return WDEC_ERR_TRUNCATED;
        } else if (op == 0x44u) {
            if (leb_skip_bytes(c, 8) != LEB_OK) return WDEC_ERR_TRUNCATED;
        } else {
            /* Reject non-MVP prefixes (0xfc, 0xfd, 0xfe, 0xd0..0xd2) and unassigned opcodes */
            int valid_simple =
                (op == 0x00u || op == 0x01u || op == 0x0fu ||
                 op == 0x1au || op == 0x1bu ||
                 (op >= 0x45u && op <= 0xbfu));
            if (!valid_simple) return WDEC_ERR_BAD_OPCODE;
        }
    }
    return WDEC_OK;
}

static WasmDecodeStatus decode_section_payload(
    uint8_t sec_id,
    ByteCursor *sc,
    DecodedModuleSummary *sum,
    XXH64_state_t *xh
) {
    WasmDecodeStatus st = WDEC_OK;
    switch (sec_id) {
    case SEC_CUSTOM: {
        st = read_name(sc, xh);
        if (st != WDEC_OK) return st;
        size_t rem = sc->end - sc->pos;
        if (rem > 0) XXH64_update(xh, sc->data + sc->pos, rem);
        sc->pos = sc->end;
        return WDEC_OK;
    }
    case SEC_TYPE: {
        uint32_t count = 0;
        if (leb_read_u32(sc, &count) != LEB_OK) return WDEC_ERR_LEB128;
        sum->type_count = count;
        for (uint32_t i = 0; i < count; i++) {
            uint8_t form = 0;
            if (leb_read_u8(sc, &form) != LEB_OK) return WDEC_ERR_TRUNCATED;
            if (form != 0x60u) return WDEC_ERR_BAD_FUNCTYPE;
            uint32_t np = 0, nr = 0;
            if (leb_read_u32(sc, &np) != LEB_OK) return WDEC_ERR_LEB128;
            if (np > 1000u) return WDEC_ERR_BAD_LIMITS;
            for (uint32_t j = 0; j < np; j++) {
                uint8_t vt = 0;
                if (leb_read_u8(sc, &vt) != LEB_OK) return WDEC_ERR_TRUNCATED;
                if (!is_valid_valtype(vt)) return WDEC_ERR_BAD_VALTYPE;
                XXH64_update(xh, &vt, 1);
            }
            if (leb_read_u32(sc, &nr) != LEB_OK) return WDEC_ERR_LEB128;
            if (nr > 1u) return WDEC_ERR_BAD_LIMITS; /* MVP max 1 result */
            for (uint32_t j = 0; j < nr; j++) {
                uint8_t vt = 0;
                if (leb_read_u8(sc, &vt) != LEB_OK) return WDEC_ERR_TRUNCATED;
                if (!is_valid_valtype(vt)) return WDEC_ERR_BAD_VALTYPE;
                XXH64_update(xh, &vt, 1);
            }
        }
        break;
    }
    case SEC_IMPORT: {
        uint32_t count = 0;
        if (leb_read_u32(sc, &count) != LEB_OK) return WDEC_ERR_LEB128;
        for (uint32_t i = 0; i < count; i++) {
            st = read_name(sc, xh);
            if (st != WDEC_OK) return st;
            st = read_name(sc, xh);
            if (st != WDEC_OK) return st;
            uint8_t kind = 0;
            if (leb_read_u8(sc, &kind) != LEB_OK) return WDEC_ERR_TRUNCATED;
            if (kind == 0x00u) {
                uint32_t tidx = 0;
                if (leb_read_u32(sc, &tidx) != LEB_OK) return WDEC_ERR_LEB128;
                if (tidx >= sum->type_count) return WDEC_ERR_BAD_INDEX;
                sum->import_func_count++;
            } else if (kind == 0x01u) {
                uint8_t elem_ty = 0;
                if (leb_read_u8(sc, &elem_ty) != LEB_OK) return WDEC_ERR_TRUNCATED;
                if (elem_ty != 0x70u) return WDEC_ERR_BAD_VALTYPE;
                st = read_limits(sc, 0xffffffffu, xh);
                if (st != WDEC_OK) return st;
                sum->import_table_count++;
            } else if (kind == 0x02u) {
                st = read_limits(sc, 65536u, xh);
                if (st != WDEC_OK) return st;
                sum->import_mem_count++;
            } else if (kind == 0x03u) {
                uint8_t vt = 0, mut = 0;
                if (leb_read_u8(sc, &vt) != LEB_OK) return WDEC_ERR_TRUNCATED;
                if (!is_valid_valtype(vt)) return WDEC_ERR_BAD_VALTYPE;
                if (leb_read_u8(sc, &mut) != LEB_OK) return WDEC_ERR_TRUNCATED;
                if (mut > 1u) return WDEC_ERR_BAD_MUTABILITY;
                sum->import_global_count++;
            } else {
                return WDEC_ERR_BAD_KIND;
            }
        }
        break;
    }
    case SEC_FUNCTION: {
        uint32_t count = 0;
        if (leb_read_u32(sc, &count) != LEB_OK) return WDEC_ERR_LEB128;
        sum->func_count = count;
        for (uint32_t i = 0; i < count; i++) {
            uint32_t tidx = 0;
            if (leb_read_u32(sc, &tidx) != LEB_OK) return WDEC_ERR_LEB128;
            if (tidx >= sum->type_count) return WDEC_ERR_BAD_INDEX;
            XXH64_update(xh, &tidx, sizeof(tidx));
        }
        break;
    }
    case SEC_TABLE: {
        uint32_t count = 0;
        if (leb_read_u32(sc, &count) != LEB_OK) return WDEC_ERR_LEB128;
        if (sum->import_table_count + count > 1u) return WDEC_ERR_BAD_LIMITS;
        sum->table_count = count;
        for (uint32_t i = 0; i < count; i++) {
            uint8_t elem_ty = 0;
            if (leb_read_u8(sc, &elem_ty) != LEB_OK) return WDEC_ERR_TRUNCATED;
            if (elem_ty != 0x70u) return WDEC_ERR_BAD_VALTYPE;
            st = read_limits(sc, 0xffffffffu, xh);
            if (st != WDEC_OK) return st;
        }
        break;
    }
    case SEC_MEMORY: {
        uint32_t count = 0;
        if (leb_read_u32(sc, &count) != LEB_OK) return WDEC_ERR_LEB128;
        if (sum->import_mem_count + count > 1u) return WDEC_ERR_BAD_LIMITS;
        sum->mem_count = count;
        for (uint32_t i = 0; i < count; i++) {
            st = read_limits(sc, 65536u, xh);
            if (st != WDEC_OK) return st;
        }
        break;
    }
    case SEC_GLOBAL: {
        uint32_t count = 0;
        if (leb_read_u32(sc, &count) != LEB_OK) return WDEC_ERR_LEB128;
        sum->global_count = count;
        for (uint32_t i = 0; i < count; i++) {
            uint8_t vt = 0, mut = 0;
            if (leb_read_u8(sc, &vt) != LEB_OK) return WDEC_ERR_TRUNCATED;
            if (!is_valid_valtype(vt)) return WDEC_ERR_BAD_VALTYPE;
            if (leb_read_u8(sc, &mut) != LEB_OK) return WDEC_ERR_TRUNCATED;
            if (mut > 1u) return WDEC_ERR_BAD_MUTABILITY;
            st = skip_const_expr(sc, sum, xh);
            if (st != WDEC_OK) return st;
        }
        break;
    }
    case SEC_EXPORT: {
        uint32_t count = 0;
        if (leb_read_u32(sc, &count) != LEB_OK) return WDEC_ERR_LEB128;
        sum->export_count = count;
        uint32_t total_funcs = sum->import_func_count + sum->func_count;
        uint32_t total_tables = sum->import_table_count + sum->table_count;
        uint32_t total_mems = sum->import_mem_count + sum->mem_count;
        uint32_t total_globals = sum->import_global_count + sum->global_count;
        for (uint32_t i = 0; i < count; i++) {
            st = read_name(sc, xh);
            if (st != WDEC_OK) return st;
            uint8_t kind = 0;
            uint32_t idx = 0;
            if (leb_read_u8(sc, &kind) != LEB_OK) return WDEC_ERR_TRUNCATED;
            if (leb_read_u32(sc, &idx) != LEB_OK) return WDEC_ERR_LEB128;
            if (kind == 0x00u) {
                if (idx >= total_funcs) return WDEC_ERR_BAD_INDEX;
            } else if (kind == 0x01u) {
                if (idx >= total_tables) return WDEC_ERR_BAD_INDEX;
            } else if (kind == 0x02u) {
                if (idx >= total_mems) return WDEC_ERR_BAD_INDEX;
            } else if (kind == 0x03u) {
                if (idx >= total_globals) return WDEC_ERR_BAD_INDEX;
            } else {
                return WDEC_ERR_BAD_KIND;
            }
            XXH64_update(xh, &kind, 1);
            XXH64_update(xh, &idx, sizeof(idx));
        }
        break;
    }
    case SEC_START: {
        uint32_t fidx = 0;
        if (leb_read_u32(sc, &fidx) != LEB_OK) return WDEC_ERR_LEB128;
        if (fidx >= sum->import_func_count + sum->func_count) return WDEC_ERR_BAD_INDEX;
        sum->has_start = 1;
        sum->start_func_idx = fidx;
        XXH64_update(xh, &fidx, sizeof(fidx));
        break;
    }
    case SEC_ELEMENT: {
        uint32_t count = 0;
        if (leb_read_u32(sc, &count) != LEB_OK) return WDEC_ERR_LEB128;
        sum->elem_count = count;
        uint32_t total_tables = sum->import_table_count + sum->table_count;
        uint32_t total_funcs = sum->import_func_count + sum->func_count;
        for (uint32_t i = 0; i < count; i++) {
            uint32_t tidx = 0;
            if (leb_read_u32(sc, &tidx) != LEB_OK) return WDEC_ERR_LEB128;
            if (tidx >= total_tables) return WDEC_ERR_BAD_INDEX;
            st = skip_const_expr(sc, sum, xh);
            if (st != WDEC_OK) return st;
            uint32_t nf = 0;
            if (leb_read_u32(sc, &nf) != LEB_OK) return WDEC_ERR_LEB128;
            for (uint32_t j = 0; j < nf; j++) {
                uint32_t fidx = 0;
                if (leb_read_u32(sc, &fidx) != LEB_OK) return WDEC_ERR_LEB128;
                if (fidx >= total_funcs) return WDEC_ERR_BAD_INDEX;
            }
        }
        break;
    }
    case SEC_CODE: {
        uint32_t count = 0;
        if (leb_read_u32(sc, &count) != LEB_OK) return WDEC_ERR_LEB128;
        sum->code_count = count;
        if (count != sum->func_count) return WDEC_ERR_CODE_FUNC_MISMATCH;
        for (uint32_t i = 0; i < count; i++) {
            uint32_t body_len = 0;
            if (leb_read_u32(sc, &body_len) != LEB_OK) return WDEC_ERR_LEB128;
            if (sc->end - sc->pos < body_len) return WDEC_ERR_SECTION_SIZE;
            ByteCursor bc;
            cursor_init(&bc, sc->data + sc->pos, body_len);
            st = scan_mvp_code_body(&bc, sum, xh);
            sum->padded_leb_count += bc.padded_count;
            if (st != WDEC_OK) return st;
            if (bc.pos != bc.end) return WDEC_ERR_SECTION_SIZE;
            sc->pos += body_len;
        }
        break;
    }
    case SEC_DATA: {
        uint32_t count = 0;
        if (leb_read_u32(sc, &count) != LEB_OK) return WDEC_ERR_LEB128;
        sum->data_count = count;
        uint32_t total_mems = sum->import_mem_count + sum->mem_count;
        for (uint32_t i = 0; i < count; i++) {
            uint32_t midx = 0;
            if (leb_read_u32(sc, &midx) != LEB_OK) return WDEC_ERR_LEB128;
            if (midx >= total_mems) return WDEC_ERR_BAD_INDEX;
            st = skip_const_expr(sc, sum, xh);
            if (st != WDEC_OK) return st;
            uint32_t dlen = 0;
            if (leb_read_u32(sc, &dlen) != LEB_OK) return WDEC_ERR_LEB128;
            if (sc->end - sc->pos < dlen) return WDEC_ERR_SECTION_SIZE;
            if (dlen > 0) XXH64_update(xh, sc->data + sc->pos, dlen);
            sc->pos += dlen;
        }
        break;
    }
    default:
        return WDEC_ERR_BAD_SECTION_ID;
    }

    if (sc->pos != sc->end) return WDEC_ERR_SECTION_SIZE;
    return WDEC_OK;
}

WasmDecodeStatus wasm_decode_module(
    const uint8_t *bytes,
    size_t len,
    DecodedModuleSummary *out_summary
) {
    memset(out_summary, 0, sizeof(*out_summary));
    if (!bytes || len < 8) {
        out_summary->status = WDEC_ERR_TRUNCATED;
        return WDEC_ERR_TRUNCATED;
    }

    ByteCursor cur;
    cursor_init(&cur, bytes, len);

    uint32_t magic = 0, version = 0;
    if (leb_read_u32_le(&cur, &magic) != LEB_OK) {
        out_summary->status = WDEC_ERR_TRUNCATED;
        return WDEC_ERR_TRUNCATED;
    }
    if (magic != WASM_MAGIC_U32) {
        out_summary->status = WDEC_ERR_BAD_MAGIC;
        return WDEC_ERR_BAD_MAGIC;
    }
    if (leb_read_u32_le(&cur, &version) != LEB_OK) {
        out_summary->status = WDEC_ERR_TRUNCATED;
        return WDEC_ERR_TRUNCATED;
    }
    if (version != WASM_VERSION_1) {
        out_summary->status = WDEC_ERR_BAD_VERSION;
        out_summary->error_offset = 4;
        return WDEC_ERR_BAD_VERSION;
    }

    XXH64_state_t *xh = XXH64_createState();
    if (!xh) {
        out_summary->status = WDEC_ERR_OOM;
        return WDEC_ERR_OOM;
    }
    XXH64_reset(xh, 0x5741534d31303031ULL);

    while (cur.pos < cur.end) {
        uint8_t sec_id = 0;
        if (leb_read_u8(&cur, &sec_id) != LEB_OK) {
            out_summary->status = WDEC_ERR_TRUNCATED;
            out_summary->error_offset = (uint32_t)cur.pos;
            XXH64_freeState(xh);
            return WDEC_ERR_TRUNCATED;
        }
        if (sec_id > SEC_DATA) {
            out_summary->status = WDEC_ERR_BAD_SECTION_ID;
            out_summary->error_offset = (uint32_t)(cur.pos - 1);
            XXH64_freeState(xh);
            return WDEC_ERR_BAD_SECTION_ID;
        }

        if (sec_id != SEC_CUSTOM) {
            if (out_summary->seen_mask & (1u << sec_id)) {
                out_summary->status = WDEC_ERR_SECTION_DUPLICATE;
                out_summary->error_offset = (uint32_t)(cur.pos - 1);
                XXH64_freeState(xh);
                return WDEC_ERR_SECTION_DUPLICATE;
            }
            if (sec_id < out_summary->last_known_id) {
                out_summary->status = WDEC_ERR_SECTION_ORDER;
                out_summary->error_offset = (uint32_t)(cur.pos - 1);
                XXH64_freeState(xh);
                return WDEC_ERR_SECTION_ORDER;
            }
            out_summary->last_known_id = sec_id;
            out_summary->seen_mask |= (1u << sec_id);
        } else {
            out_summary->custom_section_count++;
        }

        uint32_t sec_size = 0;
        if (leb_read_u32(&cur, &sec_size) != LEB_OK) {
            out_summary->status = WDEC_ERR_LEB128;
            out_summary->error_offset = (uint32_t)cur.pos;
            XXH64_freeState(xh);
            return WDEC_ERR_LEB128;
        }
        if (cur.end - cur.pos < sec_size) {
            out_summary->status = WDEC_ERR_SECTION_SIZE;
            out_summary->error_offset = (uint32_t)cur.pos;
            XXH64_freeState(xh);
            return WDEC_ERR_SECTION_SIZE;
        }

        if (sec_id < 12) {
            out_summary->sections[sec_id].id = sec_id;
            out_summary->sections[sec_id].offset = (uint32_t)cur.pos;
            out_summary->sections[sec_id].size = sec_size;
            out_summary->sections[sec_id].seen = 1;
        }
        out_summary->section_count++;
        XXH64_update(xh, &sec_id, 1);
        XXH64_update(xh, &sec_size, sizeof(sec_size));

        ByteCursor sc;
        cursor_init(&sc, cur.data + cur.pos, sec_size);
        WasmDecodeStatus st = decode_section_payload(sec_id, &sc, out_summary, xh);
        out_summary->padded_leb_count += sc.padded_count;
        if (st != WDEC_OK) {
            out_summary->status = st;
            out_summary->error_offset = (uint32_t)(cur.pos + sc.pos);
            XXH64_freeState(xh);
            return st;
        }
        cur.pos += sec_size;
    }

    if (out_summary->func_count != out_summary->code_count) {
        out_summary->status = WDEC_ERR_CODE_FUNC_MISMATCH;
        XXH64_freeState(xh);
        return WDEC_ERR_CODE_FUNC_MISMATCH;
    }

    out_summary->padded_leb_count += cur.padded_count;
    out_summary->structural_hash = XXH64_digest(xh);
    XXH64_freeState(xh);
    out_summary->status = WDEC_OK;
    return WDEC_OK;
}
