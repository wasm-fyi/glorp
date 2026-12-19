#include "disasm.hpp"
#include <stdio.h>
#include "glorp_shim.h"

namespace {

struct ByteReader {
    const uint8_t* data;
    size_t len;
    size_t pos;

    bool has(size_t n) const { return pos + n <= len; }
    uint8_t read_u8(bool& ok) {
        if (!has(1)) { ok = false; return 0; }
        return data[pos++];
    }
    uint32_t read_uleb(bool& ok) {
        uint32_t res = 0;
        uint32_t shift = 0;
        while (pos < len) {
            uint8_t b = data[pos++];
            res |= static_cast<uint32_t>(b & 0x7Fu) << shift;
            if ((b & 0x80u) == 0) return res;
            shift += 7;
            if (shift >= 35) { ok = false; return 0; }
        }
        ok = false;
        return 0;
    }
    int64_t read_sleb64(bool& ok) {
        int64_t res = 0;
        uint32_t shift = 0;
        uint8_t b = 0;
        while (pos < len) {
            b = data[pos++];
            res |= static_cast<int64_t>(b & 0x7Fu) << shift;
            shift += 7;
            if ((b & 0x80u) == 0) {
                if (shift < 64 && (b & 0x40u) != 0) {
                    res |= static_cast<int64_t>(-1) << shift;
                }
                return res;
            }
            if (shift >= 70) { ok = false; return 0; }
        }
        ok = false;
        return 0;
    }
};

struct TextWriter {
    char* buf;
    size_t cap;
    size_t pos;

    void append_str(const char* s) {
        while (*s && pos + 1 < cap) {
            buf[pos++] = *s++;
        }
    }
    void append_char(char c) {
        if (pos + 1 < cap) buf[pos++] = c;
    }
    void append_u32(uint32_t v) {
        char tmp[16];
        int n = snprintf(tmp, sizeof(tmp), "%u", v);
        if (n > 0) append_str(tmp);
    }
    void append_i64(int64_t v) {
        char tmp[24];
        int n = snprintf(tmp, sizeof(tmp), "%lld", static_cast<long long>(v));
        if (n > 0) append_str(tmp);
    }
    void append_hex_byte(uint8_t b) {
        static const char HEX[] = "0123456789abcdef";
        append_char(HEX[(b >> 4) & 0xF]);
        append_char(HEX[b & 0xF]);
    }
};

} // namespace

DisasmResult disassemble_wasm2_module(
    const uint8_t* bytes,
    size_t len,
    char* text_out,
    size_t text_cap
) {
    DisasmResult res{};
    if (len < 8 || bytes[0] != 0x00 || bytes[1] != 'a' || bytes[2] != 's' || bytes[3] != 'm') {
        res.ok = false;
        return res;
    }

    ByteReader r{bytes, len, 8};
    TextWriter tw{text_out, text_cap, 0};
    bool ok = true;

    while (r.pos < r.len && ok) {
        uint8_t sec_id = r.read_u8(ok);
        uint32_t sec_len = r.read_uleb(ok);
        if (!ok || !r.has(sec_len)) { ok = false; break; }
        size_t sec_end = r.pos + sec_len;

        if (sec_id == 10) { // Code section
            uint32_t fn_cnt = r.read_uleb(ok);
            res.func_count = fn_cnt;
            for (uint32_t fi = 0; fi < fn_cnt && ok; fi++) {
                uint32_t body_sz = r.read_uleb(ok);
                if (!ok || !r.has(body_sz)) { ok = false; break; }
                size_t body_end = r.pos + body_sz;

                tw.append_str("func ");
                tw.append_u32(fi);
                tw.append_str(":\n");

                uint32_t local_decl_cnt = r.read_uleb(ok);
                for (uint32_t li = 0; li < local_decl_cnt && ok; li++) {
                    (void)r.read_uleb(ok);
                    (void)r.read_u8(ok);
                }

                int depth = 1;
                while (r.pos < body_end && depth > 0 && ok) {
                    uint8_t op = r.read_u8(ok);
                    const OpcodeDesc* desc = &PRIMARY_LUT[op];

                    if (desc->imm == ImmKind::PrefixFC) {
                        uint32_t sub = r.read_uleb(ok);
                        if (sub >= 18) { ok = false; break; }
                        desc = &FC_LUT[sub];
                    } else if (desc->imm == ImmKind::PrefixFD) {
                        uint32_t sub = r.read_uleb(ok);
                        desc = &lookup_fd_opcode(sub);
                    }

                    if (!desc->name || desc->cat == InsnCat::Invalid) {
                        ok = false;
                        break;
                    }

                    res.total_insns++;
                    res.cat_counts[static_cast<size_t>(desc->cat)]++;

                    if (op == 0x02 || op == 0x03 || op == 0x04) depth++;
                    else if (op == 0x0B) depth--;

                    tw.append_str("  ");
                    tw.append_str(desc->name);

                    switch (desc->imm) {
                        case ImmKind::None:
                            break;
                        case ImmKind::U32: {
                            uint32_t v = r.read_uleb(ok);
                            tw.append_char(' ');
                            tw.append_u32(v);
                            break;
                        }
                        case ImmKind::S32:
                        case ImmKind::S64: {
                            int64_t v = r.read_sleb64(ok);
                            tw.append_char(' ');
                            tw.append_i64(v);
                            break;
                        }
                        case ImmKind::F32: {
                            if (!r.has(4)) { ok = false; break; }
                            r.pos += 4;
                            tw.append_str(" f32");
                            break;
                        }
                        case ImmKind::F64: {
                            if (!r.has(8)) { ok = false; break; }
                            r.pos += 8;
                            tw.append_str(" f64");
                            break;
                        }
                        case ImmKind::BlockType: {
                            uint8_t peek = r.has(1) ? r.data[r.pos] : 0;
                            if (peek == 0x40) {
                                r.pos++;
                            } else if (peek >= 0x6F && peek <= 0x7F) {
                                r.pos++;
                                tw.append_str(" bt=");
                                tw.append_hex_byte(peek);
                            } else {
                                int64_t ti = r.read_sleb64(ok);
                                tw.append_str(" type=");
                                tw.append_i64(ti);
                            }
                            break;
                        }
                        case ImmKind::MemArg: {
                            uint32_t al = r.read_uleb(ok);
                            uint32_t off = r.read_uleb(ok);
                            tw.append_str(" a=");
                            tw.append_u32(al);
                            tw.append_str(" o=");
                            tw.append_u32(off);
                            break;
                        }
                        case ImmKind::BrTable: {
                            uint32_t cnt = r.read_uleb(ok);
                            tw.append_str(" [");
                            for (uint32_t k = 0; k <= cnt && ok; k++) {
                                uint32_t t = r.read_uleb(ok);
                                if (k > 0) tw.append_char(',');
                                tw.append_u32(t);
                            }
                            tw.append_char(']');
                            break;
                        }
                        case ImmKind::CallIndirect: {
                            uint32_t ti = r.read_uleb(ok);
                            uint32_t tbl = r.read_uleb(ok);
                            tw.append_char(' ');
                            tw.append_u32(ti);
                            tw.append_char(' ');
                            tw.append_u32(tbl);
                            break;
                        }
                        case ImmKind::MemIdx: {
                            uint8_t m = r.read_u8(ok);
                            tw.append_char(' ');
                            tw.append_u32(m);
                            break;
                        }
                        case ImmKind::DualIdx: {
                            uint32_t a = r.read_uleb(ok);
                            uint32_t b = r.read_uleb(ok);
                            tw.append_char(' ');
                            tw.append_u32(a);
                            tw.append_char(' ');
                            tw.append_u32(b);
                            break;
                        }
                        case ImmKind::DataMemIdx: {
                            uint32_t di = r.read_uleb(ok);
                            uint8_t mi = r.read_u8(ok);
                            tw.append_char(' ');
                            tw.append_u32(di);
                            tw.append_char(' ');
                            tw.append_u32(mi);
                            break;
                        }
                        case ImmKind::Lane8: {
                            uint8_t l = r.read_u8(ok);
                            tw.append_str(" lane=");
                            tw.append_u32(l);
                            break;
                        }
                        case ImmKind::MemArgLane: {
                            uint32_t al = r.read_uleb(ok);
                            uint32_t off = r.read_uleb(ok);
                            uint8_t l = r.read_u8(ok);
                            tw.append_str(" a=");
                            tw.append_u32(al);
                            tw.append_str(" o=");
                            tw.append_u32(off);
                            tw.append_str(" lane=");
                            tw.append_u32(l);
                            break;
                        }
                        case ImmKind::V128Const:
                        case ImmKind::Shuffle16: {
                            if (!r.has(16)) { ok = false; break; }
                            tw.append_str(" [");
                            for (int k = 0; k < 16; k++) {
                                tw.append_hex_byte(r.data[r.pos + k]);
                            }
                            tw.append_char(']');
                            r.pos += 16;
                            break;
                        }
                        case ImmKind::SelectTyped: {
                            uint32_t cnt = r.read_uleb(ok);
                            for (uint32_t k = 0; k < cnt && ok; k++) {
                                (void)r.read_u8(ok);
                            }
                            tw.append_str(" typed");
                            break;
                        }
                        default:
                            break;
                    }
                    tw.append_char('\n');
                }
                r.pos = body_end;
            }
        }
        r.pos = sec_end;
    }

    if (text_cap > 0) {
        text_out[tw.pos < text_cap ? tw.pos : text_cap - 1] = '\0';
    }
    res.text_len = static_cast<uint32_t>(tw.pos);
    res.ok = ok;
    return res;
}
