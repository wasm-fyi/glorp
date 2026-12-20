#pragma once
#include "btree.hpp"

enum class CursorOp : uint8_t {
    OP_HALT = 0,
    OP_LOAD_IMM,      // reg[a] = imm
    OP_ADD_REG,       // reg[a] += reg[b]
    OP_ADD_IMM,       // reg[a] += imm
    OP_SEEK_GE,       // seek cursor[a] to key reg[b]; reg[c] = found ? 1 : 0
    OP_SEEK_EQ,       // seek cursor[a] eq key reg[b]; reg[c] = found ? 1 : 0
    OP_NEXT,          // advance cursor[a]; reg[c] = valid ? 1 : 0
    OP_PREV,          // step back cursor[a]; reg[c] = valid ? 1 : 0
    OP_READ_KEY,      // reg[b] = cursor[a].cur_key
    OP_READ_HASH,     // reg[b] = xxhash32(cursor[a].cur_val)
    OP_INSERT_LEAF,   // insert (key=reg[a], payload derived from reg[b], len=imm)
    OP_DELETE_LEAF,   // delete (key=reg[a]); reg[c] = deleted ? 1 : 0
    OP_ACCUM_HASH,    // mix reg[a] into vm->checksum
    OP_JMP,           // pc = imm
    OP_JMP_IF_ZERO,   // if (reg[a] == 0) pc = imm
    OP_JMP_LT,        // if (reg[a] < reg[b]) pc = imm
};

struct CursorInstr {
    CursorOp op;
    uint8_t  a;
    uint8_t  b;
    uint8_t  c;
    int32_t  imm;
};

struct CursorVM {
    static constexpr uint32_t MAX_CURSORS = 4;
    static constexpr uint32_t NUM_REGS = 12;

    BTreeEngine* tree;
    BTreeCursor  cursors[MAX_CURSORS];
    int64_t      regs[NUM_REGS];
    uint64_t     checksum;
    uint64_t     ops_executed;

    void init(BTreeEngine* t);
    void run(const CursorInstr* prog, uint32_t count);
};
