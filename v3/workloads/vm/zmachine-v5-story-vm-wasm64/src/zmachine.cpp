#include "zmachine.hpp"
#include <string.h>

static inline uint32_t mix32(uint32_t h, uint32_t v) {
    h ^= v;
    h *= 16777619u;
    return h;
}

void ZMachine::reset(const uint8_t *image, uint32_t len, uint32_t seed) {
    if (len > ZMEM_SIZE) len = ZMEM_SIZE;
    memset(mem, 0, ZMEM_SIZE);
    memcpy(mem, image, len);
    mem_len = len;

    high_base    = rd16(0x04);
    pc           = rd16(0x06);
    obj_table    = rd16(0x0A);
    globals_addr = rd16(0x0C);
    static_base  = rd16(0x0E);
    abbrev_addr  = rd16(0x18);

    sp = 0;
    fp = 0;
    memset(&frames[0], 0, sizeof(ZCallFrame));
    frames[0].stack_base = 0;
    frames[0].discard_result = 1;

    rng_state = seed ? seed : 0x12345679u;
    steps = 0;
    op_hash = 2166136261u;
    status = ZRunStatus::RUNNING;
    out_len = 0;
}

uint16_t ZMachine::read_var(uint8_t var) {
    if (var == 0) {
        if (sp > frames[fp].stack_base) {
            return stack[--sp];
        }
        return 0;
    }
    if (var <= 15) {
        return frames[fp].locals[var - 1];
    }
    return rd16(globals_addr + uint32_t(var - 16) * 2u);
}

void ZMachine::write_var(uint8_t var, uint16_t val) {
    if (var == 0) {
        if (sp < ZSTACK_MAX) {
            stack[sp++] = val;
        }
        return;
    }
    if (var <= 15) {
        frames[fp].locals[var - 1] = val;
        return;
    }
    wr16(globals_addr + uint32_t(var - 16) * 2u, val);
}

// --- Z-Machine v5 Object Tree (14-byte object entries after 63 default words) ---

uint32_t ZMachine::obj_addr(uint16_t obj) const {
    if (obj == 0) return 0;
    return uint32_t(obj_table) + 126u + uint32_t(obj - 1u) * 14u;
}

bool ZMachine::test_attr(uint16_t obj, uint16_t attr) const {
    if (obj == 0 || attr >= 48u) return false;
    uint32_t a = obj_addr(obj) + (attr >> 3);
    uint8_t bit = uint8_t(1u << (7u - (attr & 7u)));
    return (rd8(a) & bit) != 0;
}

void ZMachine::set_attr(uint16_t obj, uint16_t attr) {
    if (obj == 0 || attr >= 48u) return;
    uint32_t a = obj_addr(obj) + (attr >> 3);
    uint8_t bit = uint8_t(1u << (7u - (attr & 7u)));
    wr8(a, rd8(a) | bit);
}

void ZMachine::clear_attr(uint16_t obj, uint16_t attr) {
    if (obj == 0 || attr >= 48u) return;
    uint32_t a = obj_addr(obj) + (attr >> 3);
    uint8_t bit = uint8_t(1u << (7u - (attr & 7u)));
    wr8(a, rd8(a) & uint8_t(~bit));
}

uint16_t ZMachine::get_parent(uint16_t obj) const {
    return obj ? rd16(obj_addr(obj) + 6u) : 0;
}
uint16_t ZMachine::get_sibling(uint16_t obj) const {
    return obj ? rd16(obj_addr(obj) + 8u) : 0;
}
uint16_t ZMachine::get_child(uint16_t obj) const {
    return obj ? rd16(obj_addr(obj) + 10u) : 0;
}

void ZMachine::remove_obj(uint16_t obj) {
    if (obj == 0) return;
    uint16_t parent = get_parent(obj);
    if (parent == 0) return;
    uint16_t sib = get_sibling(obj);
    uint16_t first = get_child(parent);
    if (first == obj) {
        wr16(obj_addr(parent) + 10u, sib);
    } else {
        uint16_t cur = first;
        uint32_t guard = 0;
        while (cur != 0 && guard++ < 256u) {
            uint16_t nxt = get_sibling(cur);
            if (nxt == obj) {
                wr16(obj_addr(cur) + 8u, sib);
                break;
            }
            cur = nxt;
        }
    }
    wr16(obj_addr(obj) + 6u, 0);
    wr16(obj_addr(obj) + 8u, 0);
}

void ZMachine::insert_obj(uint16_t obj, uint16_t dest) {
    if (obj == 0 || dest == 0) return;
    remove_obj(obj);
    uint16_t old_child = get_child(dest);
    wr16(obj_addr(obj) + 6u, dest);
    wr16(obj_addr(obj) + 8u, old_child);
    wr16(obj_addr(dest) + 10u, obj);
}

uint32_t ZMachine::find_prop_entry(uint16_t obj, uint16_t prop, uint16_t *out_len) const {
    if (obj == 0) return 0;
    uint32_t ptab = rd16(obj_addr(obj) + 12u);
    uint8_t name_words = rd8(ptab);
    uint32_t ptr = ptab + 1u + uint32_t(name_words) * 2u;
    uint32_t guard = 0;
    while (guard++ < 128u) {
        uint8_t b0 = rd8(ptr);
        if (b0 == 0) break;
        uint16_t pnum = b0 & 0x3Fu;
        uint16_t plen = 0;
        uint32_t data_addr = 0;
        if (b0 & 0x80u) {
            uint8_t b1 = rd8(ptr + 1u);
            plen = b1 & 0x3Fu;
            if (plen == 0) plen = 64u;
            data_addr = ptr + 2u;
        } else {
            plen = (b0 & 0x40u) ? 2u : 1u;
            data_addr = ptr + 1u;
        }
        if (pnum == prop) {
            if (out_len) *out_len = plen;
            return data_addr;
        }
        if (pnum < prop) break;
        ptr = data_addr + plen;
    }
    return 0;
}

uint16_t ZMachine::get_prop(uint16_t obj, uint16_t prop) const {
    uint16_t plen = 0;
    uint32_t addr = find_prop_entry(obj, prop, &plen);
    if (addr == 0) {
        if (prop == 0 || prop > 63u) return 0;
        return rd16(uint32_t(obj_table) + uint32_t(prop - 1u) * 2u);
    }
    return (plen == 1u) ? uint16_t(rd8(addr)) : rd16(addr);
}

uint16_t ZMachine::get_prop_addr(uint16_t obj, uint16_t prop) const {
    return uint16_t(find_prop_entry(obj, prop, nullptr));
}

uint16_t ZMachine::get_next_prop(uint16_t obj, uint16_t prop) const {
    if (obj == 0) return 0;
    uint32_t ptab = rd16(obj_addr(obj) + 12u);
    uint8_t name_words = rd8(ptab);
    uint32_t ptr = ptab + 1u + uint32_t(name_words) * 2u;
    if (prop == 0) {
        uint8_t b0 = rd8(ptr);
        return b0 & 0x3Fu;
    }
    uint32_t guard = 0;
    while (guard++ < 128u) {
        uint8_t b0 = rd8(ptr);
        if (b0 == 0) return 0;
        uint16_t pnum = b0 & 0x3Fu;
        uint16_t plen = (b0 & 0x80u) ? (rd8(ptr + 1u) & 0x3Fu) : ((b0 & 0x40u) ? 2u : 1u);
        if ((b0 & 0x80u) && plen == 0) plen = 64u;
        uint32_t data_addr = ptr + ((b0 & 0x80u) ? 2u : 1u);
        if (pnum == prop) {
            uint8_t nb0 = rd8(data_addr + plen);
            return nb0 & 0x3Fu;
        }
        if (pnum < prop) return 0;
        ptr = data_addr + plen;
    }
    return 0;
}

void ZMachine::put_prop(uint16_t obj, uint16_t prop, uint16_t val) {
    uint16_t plen = 0;
    uint32_t addr = find_prop_entry(obj, prop, &plen);
    if (addr == 0) return;
    if (plen == 1u) wr8(addr, uint8_t(val & 0xFFu));
    else wr16(addr, val);
}

uint16_t ZMachine::get_prop_len(uint16_t data_addr) const {
    if (data_addr == 0) return 0;
    uint8_t b = rd8(data_addr - 1u);
    if (b & 0x80u) {
        uint16_t len = b & 0x3Fu;
        return len ? len : 64u;
    }
    return (b & 0x40u) ? 2u : 1u;
}

// --- Z-String 5-bit Unpacker & Abbreviation Expander ---

static const char Z_ALPHABET_0[27] = "abcdefghijklmnopqrstuvwxyz";
static const char Z_ALPHABET_1[27] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
static const char Z_ALPHABET_2[27] = " \n0123456789.,!?_#'\"/\\-:()";

void ZMachine::emit_char(char c) {
    op_hash = mix32(op_hash, uint32_t(uint8_t(c)));
    if (out_len < ZOUT_MAX) {
        out_buf[out_len++] = c;
    }
}

uint32_t ZMachine::print_zstr(uint32_t addr, bool allow_abbrev) {
    uint8_t alphabet = 0;
    uint8_t abbrev_set = 0;
    uint8_t zscii_state = 0;
    uint16_t zscii_hi = 0;

    uint32_t cur = addr;
    uint32_t guard = 0;
    while (guard++ < 512u) {
        uint16_t w = rd16(cur);
        cur += 2u;
        uint8_t z[3] = {
            uint8_t((w >> 10) & 0x1Fu),
            uint8_t((w >> 5) & 0x1Fu),
            uint8_t(w & 0x1Fu)
        };
        for (int i = 0; i < 3; i++) {
            uint8_t c = z[i];
            if (zscii_state == 1) {
                zscii_hi = c;
                zscii_state = 2;
                continue;
            }
            if (zscii_state == 2) {
                uint16_t ch = (zscii_hi << 5) | c;
                if (ch >= 32u && ch <= 126u) emit_char(char(ch));
                zscii_state = 0;
                alphabet = 0;
                continue;
            }
            if (abbrev_set != 0) {
                uint32_t idx = uint32_t(abbrev_set - 1u) * 32u + uint32_t(c);
                uint32_t ab_ptr = uint32_t(rd16(uint32_t(abbrev_addr) + idx * 2u)) * 2u;
                if (ab_ptr != 0) {
                    print_zstr(ab_ptr, false);
                }
                abbrev_set = 0;
                alphabet = 0;
                continue;
            }
            if (c == 0) {
                emit_char(' ');
                alphabet = 0;
            } else if (c >= 1 && c <= 3) {
                if (allow_abbrev) abbrev_set = c;
            } else if (c == 4) {
                alphabet = 1;
            } else if (c == 5) {
                alphabet = 2;
            } else {
                uint8_t idx = c - 6u;
                if (alphabet == 2 && idx == 0) {
                    zscii_state = 1;
                } else if (alphabet == 0) {
                    emit_char(Z_ALPHABET_0[idx]);
                } else if (alphabet == 1) {
                    emit_char(Z_ALPHABET_1[idx]);
                } else {
                    emit_char(Z_ALPHABET_2[idx]);
                }
                alphabet = 0;
            }
        }
        if (w & 0x8000u) break;
    }
    return cur;
}

// --- Call / Return / Branch ---

void ZMachine::do_call(uint16_t packed_addr, uint8_t argc, const uint16_t *argv, uint8_t store_var, bool discard) {
    if (packed_addr == 0) {
        if (!discard) write_var(store_var, 0);
        return;
    }
    if (fp + 1u >= ZFRAMES_MAX) {
        status = ZRunStatus::ERROR;
        return;
    }
    uint32_t target = uint32_t(packed_addr) * 4u;
    uint8_t n_locals = rd8(target);
    if (n_locals > 15u) n_locals = 15u;

    fp++;
    ZCallFrame &fr = frames[fp];
    fr.return_pc = pc;
    fr.num_locals = n_locals;
    fr.store_var = store_var;
    fr.discard_result = discard ? 1u : 0u;
    fr.stack_base = sp;
    for (uint8_t i = 0; i < 15u; i++) {
        fr.locals[i] = (i < argc && i < n_locals) ? argv[i] : 0;
    }
    pc = target + 1u;
}

void ZMachine::do_ret(uint16_t val) {
    if (fp == 0) {
        status = ZRunStatus::HALTED;
        op_hash = mix32(op_hash, val);
        return;
    }
    ZCallFrame &fr = frames[fp];
    sp = fr.stack_base;
    pc = fr.return_pc;
    uint8_t sv = fr.store_var;
    bool discard = fr.discard_result != 0;
    fp--;
    if (!discard) {
        write_var(sv, val);
    }
}

void ZMachine::do_branch(bool cond) {
    uint8_t b0 = rd8(pc++);
    bool on_true = (b0 & 0x80u) != 0;
    int32_t off = 0;
    if (b0 & 0x40u) {
        off = int32_t(b0 & 0x3Fu);
    } else {
        uint8_t b1 = rd8(pc++);
        int32_t raw = (int32_t(b0 & 0x3Fu) << 8) | int32_t(b1);
        if (raw & 0x2000) raw -= 0x4000;
        off = raw;
    }
    if (cond == on_true) {
        if (off == 0) do_ret(0);
        else if (off == 1) do_ret(1);
        else pc = uint32_t(int32_t(pc) + off - 2);
    }
}

// --- Multi-value Decoder + Reference-Types Indirect Dispatch ---

__attribute__((noinline))
ZDecodeRet ZMachine::decode_at(uint32_t addr, ZDecodedOp *out) {
    uint32_t p = addr;
    uint8_t op = rd8(p++);
    uint8_t form = 0;
    uint8_t opcode = 0;
    uint8_t argc = 0;

    auto read_operand = [&](uint8_t t) -> uint16_t {
        if (t == 0) { uint16_t v = rd16(p); p += 2u; return v; }
        if (t == 1) { return uint16_t(rd8(p++)); }
        return read_var(rd8(p++));
    };

    if (op == 0xBEu) {
        form = 4;
        opcode = rd8(p++);
        uint8_t types = rd8(p++);
        for (int i = 0; i < 4; i++) {
            uint8_t t = (types >> (6 - i * 2)) & 3u;
            if (t == 3u) break;
            out->args[argc++] = read_operand(t);
        }
    } else if ((op & 0xC0u) == 0xC0u) {
        opcode = op & 0x1Fu;
        form = (op & 0x20u) ? 3u : 2u;
        uint8_t types0 = rd8(p++);
        uint8_t types1 = (op == 0xECu || op == 0xFAu) ? rd8(p++) : 0xFFu;
        for (int i = 0; i < 4; i++) {
            uint8_t t = (types0 >> (6 - i * 2)) & 3u;
            if (t == 3u) goto done_var;
            out->args[argc++] = read_operand(t);
        }
        if (types1 != 0xFFu) {
            for (int i = 0; i < 4; i++) {
                uint8_t t = (types1 >> (6 - i * 2)) & 3u;
                if (t == 3u) break;
                out->args[argc++] = read_operand(t);
            }
        }
        done_var:;
    } else if ((op & 0xC0u) == 0x80u) {
        uint8_t t = (op >> 4) & 3u;
        opcode = op & 0x0Fu;
        if (t == 3u) {
            form = 0;
        } else {
            form = 1;
            out->args[argc++] = read_operand(t);
        }
    } else {
        form = 2;
        opcode = op & 0x1Fu;
        out->args[argc++] = read_operand((op & 0x40u) ? 2u : 1u);
        out->args[argc++] = read_operand((op & 0x20u) ? 2u : 1u);
    }

    out->form = form;
    out->opcode = opcode;
    out->argc = argc;
    ZDecodeRet ret{ p, uint32_t(form) | (uint32_t(opcode) << 8) | (uint32_t(argc) << 16) };
    return ret;
}

typedef uint32_t (*AluDispatchFn)(uint16_t a, uint16_t b);

static uint32_t alu_add(uint16_t a, uint16_t b) { return uint16_t(int16_t(a) + int16_t(b)); }
static uint32_t alu_sub(uint16_t a, uint16_t b) { return uint16_t(int16_t(a) - int16_t(b)); }
static uint32_t alu_mul(uint16_t a, uint16_t b) { return uint16_t(int32_t(int16_t(a)) * int32_t(int16_t(b))); }
static uint32_t alu_div(uint16_t a, uint16_t b) { return b ? uint16_t(int16_t(a) / int16_t(b)) : 0u; }
static uint32_t alu_mod(uint16_t a, uint16_t b) { return b ? uint16_t(int16_t(a) % int16_t(b)) : 0u; }
static uint32_t alu_or (uint16_t a, uint16_t b) { return a | b; }
static uint32_t alu_and(uint16_t a, uint16_t b) { return a & b; }

AluDispatchFn g_alu_table[7] = {
    alu_add, alu_sub, alu_mul, alu_div, alu_mod, alu_or, alu_and
};

__attribute__((noinline))
ZStepRet ZMachine::step() {
    if (status != ZRunStatus::RUNNING) {
        return ZStepRet{ pc, uint32_t(status) };
    }

    ZDecodedOp ins{};
    ZDecodeRet dec = decode_at(pc, &ins);
    pc = dec.next_pc;
    steps++;
    op_hash = mix32(op_hash, dec.packed_meta);

    if (ins.form == 2) {
        // 2OP instructions
        uint16_t a = ins.args[0];
        uint16_t b = ins.args[1];
        switch (ins.opcode) {
            case 1: { // je
                bool eq = false;
                for (uint8_t i = 1; i < ins.argc; i++) {
                    if (a == ins.args[i]) { eq = true; break; }
                }
                do_branch(eq);
                break;
            }
            case 2: do_branch(int16_t(a) < int16_t(b)); break;  // jl
            case 3: do_branch(int16_t(a) > int16_t(b)); break;  // jg
            case 4: { // dec_chk
                int16_t v = int16_t(read_var(uint8_t(a))) - 1;
                write_var(uint8_t(a), uint16_t(v));
                do_branch(v < int16_t(b));
                break;
            }
            case 5: { // inc_chk
                int16_t v = int16_t(read_var(uint8_t(a))) + 1;
                write_var(uint8_t(a), uint16_t(v));
                do_branch(v > int16_t(b));
                break;
            }
            case 6: do_branch(get_parent(a) == b); break;       // jin
            case 7: do_branch((a & b) == b); break;             // test
            case 8:
            case 9:
                write_var(rd8(pc++), uint16_t(g_alu_table[ins.opcode - 3u](a, b)));
                break; // or / and
            case 10: do_branch(test_attr(a, b)); break;         // test_attr
            case 11: set_attr(a, b); break;                     // set_attr
            case 12: clear_attr(a, b); break;                   // clear_attr
            case 13: write_var(uint8_t(a), b); break;           // store
            case 14: insert_obj(a, b); break;                   // insert_obj
            case 15: write_var(rd8(pc++), rd16(uint32_t(a) + uint32_t(b) * 2u)); break; // loadw
            case 16: write_var(rd8(pc++), rd8(uint32_t(a) + uint32_t(b))); break;       // loadb
            case 17: write_var(rd8(pc++), get_prop(a, b)); break;      // get_prop
            case 18: write_var(rd8(pc++), get_prop_addr(a, b)); break; // get_prop_addr
            case 19: write_var(rd8(pc++), get_next_prop(a, b)); break; // get_next_prop
            case 20:
            case 21:
            case 22:
            case 23:
            case 24:
                write_var(rd8(pc++), uint16_t(g_alu_table[ins.opcode - 20u](a, b)));
                break; // add / sub / mul / div / mod
            case 25: { // call_2s
                uint8_t sv = rd8(pc++);
                do_call(a, 1, &b, sv, false);
                break;
            }
            case 26: do_call(a, 1, &b, 0, true); break; // call_2n
            default: status = ZRunStatus::ERROR; break;
        }
    } else if (ins.form == 1) {
        // 1OP instructions
        uint16_t a = ins.args[0];
        switch (ins.opcode) {
            case 0: do_branch(a == 0); break; // jz
            case 1: { uint16_t s = get_sibling(a); write_var(rd8(pc++), s); do_branch(s != 0); break; }
            case 2: { uint16_t c = get_child(a); write_var(rd8(pc++), c); do_branch(c != 0); break; }
            case 3: write_var(rd8(pc++), get_parent(a)); break;
            case 4: write_var(rd8(pc++), get_prop_len(a)); break;
            case 5: write_var(uint8_t(a), uint16_t(int16_t(read_var(uint8_t(a))) + 1)); break; // inc
            case 6: write_var(uint8_t(a), uint16_t(int16_t(read_var(uint8_t(a))) - 1)); break; // dec
            case 7: print_zstr(a, true); break;                 // print_addr
            case 8: { uint8_t sv = rd8(pc++); do_call(a, 0, nullptr, sv, false); break; } // call_1s
            case 9: remove_obj(a); break;                       // remove_obj
            case 10: { // print_obj
                if (a != 0) print_zstr(rd16(obj_addr(a) + 12u) + 1u, true);
                break;
            }
            case 11: do_ret(a); break;                          // ret
            case 12: pc = uint32_t(int32_t(pc) + int16_t(a) - 2); break; // jump
            case 13: print_zstr(uint32_t(a) * 4u, true); break; // print_paddr
            case 14: write_var(rd8(pc++), read_var(uint8_t(a))); break; // load
            case 15: do_call(a, 0, nullptr, 0, true); break;    // call_1n (v5!)
            default: status = ZRunStatus::ERROR; break;
        }
    } else if (ins.form == 0) {
        // 0OP instructions
        switch (ins.opcode) {
            case 0: do_ret(1); break; // rtrue
            case 1: do_ret(0); break; // rfalse
            case 2: pc = print_zstr(pc, true); break; // print
            case 3: pc = print_zstr(pc, true); emit_char('\n'); do_ret(1); break; // print_ret
            case 4: break; // nop
            case 8: do_ret(read_var(0)); break; // ret_popped
            case 10: status = ZRunStatus::HALTED; break; // quit
            case 11: emit_char('\n'); break; // new_line
            case 13: { // verify (v5 checksum check)
                uint32_t flen = uint32_t(rd16(0x1A)) * 4u;
                uint16_t expected = rd16(0x1C);
                uint16_t sum = 0;
                for (uint32_t i = 0x40u; i < flen && i < mem_len; i++) {
                    sum += rd8(i);
                }
                do_branch(sum == expected);
                break;
            }
            default: status = ZRunStatus::ERROR; break;
        }
    } else if (ins.form == 3) {
        // VAR instructions
        switch (ins.opcode) {
            case 0: { // call_vs
                uint8_t sv = rd8(pc++);
                do_call(ins.args[0], ins.argc > 0 ? ins.argc - 1u : 0u, &ins.args[1], sv, false);
                break;
            }
            case 1: wr16(uint32_t(ins.args[0]) + uint32_t(ins.args[1]) * 2u, ins.args[2]); break; // storew
            case 2: wr8(uint32_t(ins.args[0]) + uint32_t(ins.args[1]), uint8_t(ins.args[2])); break; // storeb
            case 3: put_prop(ins.args[0], ins.args[1], ins.args[2]); break; // put_prop
            case 5: { // print_char
                emit_char(char(ins.args[0] & 0x7Fu));
                break;
            }
            case 6: { // print_num
                int16_t v = int16_t(ins.args[0]);
                if (v < 0) { emit_char('-'); v = -v; }
                char tmp[8];
                int n = 0;
                do { tmp[n++] = char('0' + (v % 10)); v /= 10; } while (v > 0);
                while (n > 0) emit_char(tmp[--n]);
                break;
            }
            case 7: { // random
                int16_t range = int16_t(ins.args[0]);
                uint8_t sv = rd8(pc++);
                if (range <= 0) {
                    rng_state = range < 0 ? uint32_t(-range) : 0x9E3779B9u;
                    write_var(sv, 0);
                } else {
                    rng_state = rng_state * 1664525u + 1013904223u;
                    uint16_t val = uint16_t(((rng_state >> 16) % uint32_t(range)) + 1u);
                    write_var(sv, val);
                }
                break;
            }
            case 8: write_var(0, ins.args[0]); break; // push
            case 9: write_var(uint8_t(ins.args[0]), read_var(0)); break; // pull
            case 25: { // call_vn
                do_call(ins.args[0], ins.argc > 0 ? ins.argc - 1u : 0u, &ins.args[1], 0, true);
                break;
            }
            default: status = ZRunStatus::ERROR; break;
        }
    } else if (ins.form == 4) {
        // EXT (v5 extended opcodes)
        switch (ins.opcode) {
            case 2: { // log_shift
                uint16_t num = ins.args[0];
                int16_t places = int16_t(ins.args[1]);
                uint16_t res = (places >= 0) ? uint16_t(num << places) : uint16_t(num >> (-places));
                write_var(rd8(pc++), res);
                break;
            }
            case 3: { // art_shift
                int16_t num = int16_t(ins.args[0]);
                int16_t places = int16_t(ins.args[1]);
                uint16_t res = (places >= 0) ? uint16_t(num << places) : uint16_t(num >> (-places));
                write_var(rd8(pc++), res);
                break;
            }
            case 4: { // set_font
                write_var(rd8(pc++), 1);
                break;
            }
            default: status = ZRunStatus::ERROR; break;
        }
    }

    return ZStepRet{ pc, (uint32_t(status) << 28) ^ op_hash };
}

uint32_t ZMachine::run(uint32_t max_steps) {
    while (status == ZRunStatus::RUNNING && steps < max_steps) {
        ZStepRet r = step();
        op_hash = mix32(op_hash, r.status_and_hash);
    }
    return op_hash;
}
