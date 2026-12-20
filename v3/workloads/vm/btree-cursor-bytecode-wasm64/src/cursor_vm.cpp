#include "cursor_vm.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

void CursorVM::init(BTreeEngine* t) {
    tree = t;
    checksum = glorp_fnv1a64_init();
    ops_executed = 0;
    for (uint32_t i = 0; i < MAX_CURSORS; ++i) {
        cursors[i].valid = false;
        cursors[i].depth = 0;
    }
    for (uint32_t i = 0; i < NUM_REGS; ++i) regs[i] = 0;
}

void CursorVM::run(const CursorInstr* prog, uint32_t count) {
    uint32_t pc = 0;
    uint8_t payload_buf[128];

    while (pc < count) {
        const CursorInstr& ins = prog[pc++];
        ops_executed += 1;

        switch (ins.op) {
        case CursorOp::OP_HALT:
            return;
        case CursorOp::OP_LOAD_IMM:
            regs[ins.a] = ins.imm;
            break;
        case CursorOp::OP_ADD_REG:
            regs[ins.a] += regs[ins.b];
            break;
        case CursorOp::OP_ADD_IMM:
            regs[ins.a] += ins.imm;
            break;
        case CursorOp::OP_SEEK_GE:
            regs[ins.c] = tree->seek_ge(&cursors[ins.a], static_cast<int32_t>(regs[ins.b])) ? 1 : 0;
            break;
        case CursorOp::OP_SEEK_EQ:
            regs[ins.c] = tree->seek_eq(&cursors[ins.a], static_cast<int32_t>(regs[ins.b])) ? 1 : 0;
            break;
        case CursorOp::OP_NEXT:
            regs[ins.c] = tree->next(&cursors[ins.a]) ? 1 : 0;
            break;
        case CursorOp::OP_PREV:
            regs[ins.c] = tree->prev(&cursors[ins.a]) ? 1 : 0;
            break;
        case CursorOp::OP_READ_KEY:
            regs[ins.b] = cursors[ins.a].valid ? cursors[ins.a].cur_key : -1;
            break;
        case CursorOp::OP_READ_HASH:
            if (cursors[ins.a].valid) {
                regs[ins.b] = static_cast<int64_t>(
                    XXH64(cursors[ins.a].cur_val, cursors[ins.a].cur_len, 0x12345678ULL)
                );
            } else {
                regs[ins.b] = 0;
            }
            break;
        case CursorOp::OP_INSERT_LEAF: {
            uint16_t len = static_cast<uint16_t>(ins.imm & 0x7F);
            if (len < 8) len = 8;
            uint64_t st = static_cast<uint64_t>(regs[ins.b]) ^ (static_cast<uint64_t>(regs[ins.a]) << 17);
            for (uint16_t i = 0; i < len; i += 8) {
                uint64_t v = glorp_splitmix64(&st);
                uint16_t chunk = (len - i < 8) ? static_cast<uint16_t>(len - i) : 8;
                for (uint16_t k = 0; k < chunk; ++k) {
                    payload_buf[i + k] = static_cast<uint8_t>((v >> (k * 8)) & 0xFF);
                }
            }
            tree->insert(static_cast<int32_t>(regs[ins.a]), payload_buf, len);
            break;
        }
        case CursorOp::OP_DELETE_LEAF:
            regs[ins.c] = tree->remove(static_cast<int32_t>(regs[ins.a])) ? 1 : 0;
            break;
        case CursorOp::OP_ACCUM_HASH:
            checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(regs[ins.a]));
            break;
        case CursorOp::OP_JMP:
            pc = static_cast<uint32_t>(ins.imm);
            break;
        case CursorOp::OP_JMP_IF_ZERO:
            if (regs[ins.a] == 0) pc = static_cast<uint32_t>(ins.imm);
            break;
        case CursorOp::OP_JMP_LT:
            if (regs[ins.a] < regs[ins.b]) pc = static_cast<uint32_t>(ins.imm);
            break;
        }
    }
}
