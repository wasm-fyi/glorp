module ir_types;

import core.simd;

@nogc nothrow:

enum int MAX_REGS = 256;
enum int MAX_PREGS = 16;
enum int MAX_BLOCKS = 64;
enum int MAX_INSTRS = 2048;
enum int MAX_MOVES = 1024;
enum int MAX_ADJ_EDGES = 65536;
enum int MAX_MOVE_LINKS = 4096;
enum int NO_REG = -1;

// IR Opcodes
enum ubyte OP_NOP         = 0;
enum ubyte OP_MOV         = 1; // dst = src0 (coalescable move)
enum ubyte OP_CONST       = 2; // dst = imm
enum ubyte OP_ADD         = 3; // dst = src0 + src1
enum ubyte OP_SUB         = 4; // dst = src0 - src1
enum ubyte OP_MUL         = 5; // dst = src0 * src1
enum ubyte OP_XOR         = 6; // dst = src0 ^ src1
enum ubyte OP_LOAD        = 7; // dst = mem[src0 + imm]
enum ubyte OP_STORE       = 8; // mem[src0 + imm] = src1
enum ubyte OP_CALL        = 9; // dst = call(src0, src1), clobbers caller-saved pregs
enum ubyte OP_CMP         = 10; // cmp(src0, src1)
enum ubyte OP_RET         = 11; // return src0
enum ubyte OP_SPILL_LOAD  = 12; // dst = stack[imm]
enum ubyte OP_SPILL_STORE = 13; // stack[imm] = src0

// IRC Node worklist states
enum ubyte NODE_PRECOLORED = 0;
enum ubyte NODE_INITIAL    = 1;
enum ubyte NODE_SIMPLIFY   = 2;
enum ubyte NODE_FREEZE     = 3;
enum ubyte NODE_SPILL      = 4;
enum ubyte NODE_SPILLED    = 5;
enum ubyte NODE_COALESCED  = 6;
enum ubyte NODE_COLORED    = 7;
enum ubyte NODE_ON_STACK   = 8;

// IRC Move worklist states
enum ubyte MOVE_WORKLIST    = 0;
enum ubyte MOVE_ACTIVE      = 1;
enum ubyte MOVE_COALESCED   = 2;
enum ubyte MOVE_CONSTRAINED = 3;
enum ubyte MOVE_FROZEN      = 4;

// SIMD128-backed 256-bit bitset (2 x uint4 = 32 bytes)
align(16) struct BitSet256 {
    @nogc nothrow:
    uint4[2] v;

    pragma(inline, true)
    void clear() {
        uint4 z = [0u, 0u, 0u, 0u];
        v[0] = z;
        v[1] = z;
    }

    pragma(inline, true)
    void set(int bit) {
        if (bit < 0 || bit >= MAX_REGS) return;
        int vec = bit >> 7;
        int lane = (bit >> 5) & 3;
        int shift = bit & 31;
        uint* words = cast(uint*)&v[vec];
        words[lane] |= (1u << shift);
    }

    pragma(inline, true)
    void reset(int bit) {
        if (bit < 0 || bit >= MAX_REGS) return;
        int vec = bit >> 7;
        int lane = (bit >> 5) & 3;
        int shift = bit & 31;
        uint* words = cast(uint*)&v[vec];
        words[lane] &= ~(1u << shift);
    }

    pragma(inline, true)
    bool test(int bit) const {
        if (bit < 0 || bit >= MAX_REGS) return false;
        int vec = bit >> 7;
        int lane = (bit >> 5) & 3;
        int shift = bit & 31;
        const(uint)* words = cast(const(uint)*)&v[vec];
        return ((words[lane] >> shift) & 1u) != 0;
    }

    pragma(inline, true)
    void orWith(const ref BitSet256 other) {
        v[0] = v[0] | other.v[0];
        v[1] = v[1] | other.v[1];
    }

    pragma(inline, true)
    void andNotWith(const ref BitSet256 other) {
        v[0] = v[0] & (~other.v[0]);
        v[1] = v[1] & (~other.v[1]);
    }

    pragma(inline, true)
    bool equals(const ref BitSet256 other) const {
        uint4 d0 = v[0] ^ other.v[0];
        uint4 d1 = v[1] ^ other.v[1];
        uint4 d = d0 | d1;
        const(uint)* w = cast(const(uint)*)&d;
        return (w[0] | w[1] | w[2] | w[3]) == 0;
    }

    pragma(inline, true)
    uint popcount() const {
        uint c = 0;
        const(uint)* w = cast(const(uint)*)&v[0];
        foreach (i; 0 .. 8) {
            uint x = w[i];
            x = x - ((x >> 1) & 0x55555555u);
            x = (x & 0x33333333u) + ((x >> 2) & 0x33333333u);
            c += (((x + (x >> 4)) & 0x0F0F0F0Fu) * 0x01010101u) >> 24;
        }
        return c;
    }
}

struct Instr {
    ubyte op;
    short dst;
    short src0;
    short src1;
    short imm;
    ubyte dead;
}

struct BasicBlock {
    int first_instr;
    int instr_count;
    int[2] succ;
    int num_succ;
    int loop_depth;
    BitSet256 use_set;
    BitSet256 def_set;
    BitSet256 live_in;
    BitSet256 live_out;
}

struct MoveEdge {
    short dst;
    short src;
    ubyte state;
}

struct AdjEntry {
    short node;
    int next;
}

struct MoveLink {
    short move_id;
    int next;
}

struct RegAllocStats {
    int rewrite_rounds;
    int total_spills;
    int stack_slots;
    int coalesced_moves;
    int frozen_moves;
    int constrained_moves;
    int simplified_nodes;
    int interference_edges;
    int liveness_iters;
    int verified_ok;
}

// Unified static workspace so allocation is 100% pure, bounded, and idempotent
struct RegAllocWorkspace {
    // Program IR
    int num_pregs;       // K physical registers (0 .. K-1)
    int num_caller_saved; // 0 .. num_caller_saved-1 clobbered by OP_CALL
    int num_regs;        // total regs = K + virtual regs
    int num_blocks;
    int num_instrs;
    BasicBlock[MAX_BLOCKS] blocks;
    Instr[MAX_INSTRS] instrs;
    Instr[MAX_INSTRS] rewrite_buf;

    // Register metadata
    double[MAX_REGS] spill_cost;
    ubyte[MAX_REGS] is_spill_temp; // tiny reload/store temp -> avoid re-spilling
    int[MAX_REGS] def_count;
    int[MAX_REGS] use_count;

    // Interference Graph: SIMD128 bitmatrix + adjacency lists
    BitSet256[MAX_REGS] adj_bitmat;
    int[MAX_REGS] adj_head;
    AdjEntry[MAX_ADJ_EDGES] adj_pool;
    int adj_pool_top;

    // Move Graph
    MoveEdge[MAX_MOVES] moves;
    int num_moves;
    int[MAX_REGS] move_head;
    MoveLink[MAX_MOVE_LINKS] move_pool;
    int move_pool_top;

    // IRC State & Worklists
    ubyte[MAX_REGS] node_state;
    int[MAX_REGS] degree;
    int[MAX_REGS] alias_of;
    int[MAX_REGS] color;

    int[MAX_REGS] select_stack;
    int stack_top;

    int[MAX_REGS] simplify_wl;
    int simplify_top;
    int[MAX_REGS] freeze_wl;
    int freeze_top;
    int[MAX_REGS] spill_wl;
    int spill_top;
    int[MAX_REGS] spilled_nodes;
    int spilled_top;
    int[MAX_REGS] coalesced_nodes;
    int coalesced_top;

    int[MAX_MOVES] worklist_moves;
    int wl_moves_top;

    int[MAX_REGS] spill_slot;
    int next_stack_slot;

    RegAllocStats stats;
}

pragma(inline, true)
ulong splitmix64(ref ulong state) {
    state += 0x9E3779B97F4A7C15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}
