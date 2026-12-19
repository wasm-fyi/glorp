module isa;

@nogc nothrow:

extern (C) {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void glorp_free(void* ptr);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
    int memcmp(const(void)* a, const(void)* b, size_t n);
    ulong XXH64(const(void)* input, size_t length, ulong seed);
}

enum uint NUM_ARCH_REGS = 32;
enum size_t GUEST_MEM_SIZE = 16384;
enum ulong GUEST_MEM_MASK = GUEST_MEM_SIZE - 1;
enum uint MAX_PROGRAM_INSNS = 2048;

enum Opcode : ubyte {
    NOP  = 0,
    HALT = 1,

    // R-type ALU
    ADD  = 2,
    SUB  = 3,
    AND  = 4,
    OR   = 5,
    XOR  = 6,
    SLL  = 7,
    SRL  = 8,
    SRA  = 9,
    SLT  = 10,
    SLTU = 11,
    MUL  = 12,

    // I-type ALU
    ADDI = 13,
    ANDI = 14,
    ORI  = 15,
    XORI = 16,
    SLTI = 17,
    SLLI = 18,
    SRLI = 19,
    SRAI = 20,
    LUI  = 21,

    // Loads
    LD   = 22,
    LW   = 23,
    LBU  = 24,

    // Stores
    SD   = 25,
    SW   = 26,
    SB   = 27,

    // Conditional Branches
    BEQ  = 28,
    BNE  = 29,
    BLT  = 30,
    BGE  = 31,
    BLTU = 32,
    BGEU = 33,

    // Jumps
    JAL  = 34,
    JALR = 35,
}

struct DecodedInsn {
    Opcode op;
    ubyte rd;
    ubyte rs1;
    ubyte rs2;
    bool hasRd;
    bool hasRs1;
    bool hasRs2;
    bool isBranch;
    bool isJump;
    bool isJalr;
    bool isLoad;
    bool isStore;
    bool isMul;
    bool isHalt;
    ubyte memSize;
    bool memSigned;
    long imm;
}

pragma(inline, true)
long signExtend(uint val, uint bits) {
    uint shift = 32u - bits;
    return cast(long)(cast(int)(val << shift) >> shift);
}

uint encNop() {
    return cast(uint)Opcode.NOP;
}

uint encHalt() {
    return cast(uint)Opcode.HALT;
}

uint encR(Opcode op, uint rd, uint rs1, uint rs2) {
    return (cast(uint)op & 0x3Fu) |
           ((rd & 0x1Fu) << 6) |
           ((rs1 & 0x1Fu) << 11) |
           ((rs2 & 0x1Fu) << 16);
}

uint encI(Opcode op, uint rd, uint rs1, int imm16) {
    return (cast(uint)op & 0x3Fu) |
           ((rd & 0x1Fu) << 6) |
           ((rs1 & 0x1Fu) << 11) |
           ((cast(uint)imm16 & 0xFFFFu) << 16);
}

uint encU(Opcode op, uint rd, int imm21) {
    return (cast(uint)op & 0x3Fu) |
           ((rd & 0x1Fu) << 6) |
           ((cast(uint)imm21 & 0x1FFFFFu) << 11);
}

uint encS(Opcode op, uint rs1, uint rs2, int imm11) {
    return (cast(uint)op & 0x3Fu) |
           ((rs1 & 0x1Fu) << 11) |
           ((rs2 & 0x1Fu) << 16) |
           ((cast(uint)imm11 & 0x7FFu) << 21);
}

uint encB(Opcode op, uint rs1, uint rs2, int imm11Words) {
    return (cast(uint)op & 0x3Fu) |
           ((rs1 & 0x1Fu) << 11) |
           ((rs2 & 0x1Fu) << 16) |
           ((cast(uint)imm11Words & 0x7FFu) << 21);
}

DecodedInsn decodeInsn(uint raw) {
    DecodedInsn d;
    d.op = cast(Opcode)(raw & 0x3Fu);
    d.rd = cast(ubyte)((raw >> 6) & 0x1Fu);
    d.rs1 = cast(ubyte)((raw >> 11) & 0x1Fu);
    d.rs2 = cast(ubyte)((raw >> 16) & 0x1Fu);

    switch (d.op) {
        case Opcode.NOP:
            break;
        case Opcode.HALT:
            d.isHalt = true;
            break;

        case Opcode.ADD:
        case Opcode.SUB:
        case Opcode.AND:
        case Opcode.OR:
        case Opcode.XOR:
        case Opcode.SLL:
        case Opcode.SRL:
        case Opcode.SRA:
        case Opcode.SLT:
        case Opcode.SLTU:
            d.hasRd = (d.rd != 0);
            d.hasRs1 = true;
            d.hasRs2 = true;
            break;

        case Opcode.MUL:
            d.hasRd = (d.rd != 0);
            d.hasRs1 = true;
            d.hasRs2 = true;
            d.isMul = true;
            break;

        case Opcode.ADDI:
        case Opcode.ANDI:
        case Opcode.ORI:
        case Opcode.XORI:
        case Opcode.SLTI:
        case Opcode.SLLI:
        case Opcode.SRLI:
        case Opcode.SRAI:
            d.hasRd = (d.rd != 0);
            d.hasRs1 = true;
            d.imm = signExtend((raw >> 16) & 0xFFFFu, 16);
            break;

        case Opcode.LUI:
            d.hasRd = (d.rd != 0);
            d.imm = signExtend((raw >> 11) & 0x1FFFFFu, 21);
            break;

        case Opcode.LD:
            d.hasRd = (d.rd != 0);
            d.hasRs1 = true;
            d.isLoad = true;
            d.memSize = 8;
            d.memSigned = false;
            d.imm = signExtend((raw >> 16) & 0xFFFFu, 16);
            break;

        case Opcode.LW:
            d.hasRd = (d.rd != 0);
            d.hasRs1 = true;
            d.isLoad = true;
            d.memSize = 4;
            d.memSigned = true;
            d.imm = signExtend((raw >> 16) & 0xFFFFu, 16);
            break;

        case Opcode.LBU:
            d.hasRd = (d.rd != 0);
            d.hasRs1 = true;
            d.isLoad = true;
            d.memSize = 1;
            d.memSigned = false;
            d.imm = signExtend((raw >> 16) & 0xFFFFu, 16);
            break;

        case Opcode.SD:
            d.hasRs1 = true;
            d.hasRs2 = true;
            d.isStore = true;
            d.memSize = 8;
            d.imm = signExtend((raw >> 21) & 0x7FFu, 11);
            break;

        case Opcode.SW:
            d.hasRs1 = true;
            d.hasRs2 = true;
            d.isStore = true;
            d.memSize = 4;
            d.imm = signExtend((raw >> 21) & 0x7FFu, 11);
            break;

        case Opcode.SB:
            d.hasRs1 = true;
            d.hasRs2 = true;
            d.isStore = true;
            d.memSize = 1;
            d.imm = signExtend((raw >> 21) & 0x7FFu, 11);
            break;

        case Opcode.BEQ:
        case Opcode.BNE:
        case Opcode.BLT:
        case Opcode.BGE:
        case Opcode.BLTU:
        case Opcode.BGEU:
            d.hasRs1 = true;
            d.hasRs2 = true;
            d.isBranch = true;
            d.imm = signExtend((raw >> 21) & 0x7FFu, 11);
            break;

        case Opcode.JAL:
            d.hasRd = (d.rd != 0);
            d.isJump = true;
            d.imm = signExtend((raw >> 11) & 0x1FFFFFu, 21);
            break;

        case Opcode.JALR:
            d.hasRd = (d.rd != 0);
            d.hasRs1 = true;
            d.isJump = true;
            d.isJalr = true;
            d.imm = signExtend((raw >> 16) & 0xFFFFu, 16);
            break;

        default:
            break;
    }

    if (!d.hasRs1) d.rs1 = 0;
    if (!d.hasRs2) d.rs2 = 0;
    return d;
}

ulong evalAlu(ref const(DecodedInsn) insn, ulong a, ulong b, uint pc) {
    final switch (insn.op) {
        case Opcode.NOP:
        case Opcode.HALT:
            return 0;
        case Opcode.ADD:  return a + b;
        case Opcode.SUB:  return a - b;
        case Opcode.AND:  return a & b;
        case Opcode.OR:   return a | b;
        case Opcode.XOR:  return a ^ b;
        case Opcode.SLL:  return a << (b & 63UL);
        case Opcode.SRL:  return a >> (b & 63UL);
        case Opcode.SRA:  return cast(ulong)(cast(long)a >> (b & 63UL));
        case Opcode.SLT:  return (cast(long)a < cast(long)b) ? 1UL : 0UL;
        case Opcode.SLTU: return (a < b) ? 1UL : 0UL;
        case Opcode.MUL:  return a * b;

        case Opcode.ADDI: return a + cast(ulong)insn.imm;
        case Opcode.ANDI: return a & cast(ulong)insn.imm;
        case Opcode.ORI:  return a | cast(ulong)insn.imm;
        case Opcode.XORI: return a ^ cast(ulong)insn.imm;
        case Opcode.SLTI: return (cast(long)a < insn.imm) ? 1UL : 0UL;
        case Opcode.SLLI: return a << (cast(ulong)insn.imm & 63UL);
        case Opcode.SRLI: return a >> (cast(ulong)insn.imm & 63UL);
        case Opcode.SRAI: return cast(ulong)(cast(long)a >> (cast(ulong)insn.imm & 63UL));
        case Opcode.LUI:  return cast(ulong)(insn.imm << 12);

        case Opcode.LD:
        case Opcode.LW:
        case Opcode.LBU:
        case Opcode.SD:
        case Opcode.SW:
        case Opcode.SB:
            return (a + cast(ulong)insn.imm) & GUEST_MEM_MASK;

        case Opcode.BEQ:
        case Opcode.BNE:
        case Opcode.BLT:
        case Opcode.BGE:
        case Opcode.BLTU:
        case Opcode.BGEU:
            return 0;

        case Opcode.JAL:
        case Opcode.JALR:
            return cast(ulong)(pc + 4u);
    }
}

bool evalBranchTaken(Opcode op, ulong a, ulong b) {
    switch (op) {
        case Opcode.BEQ:  return a == b;
        case Opcode.BNE:  return a != b;
        case Opcode.BLT:  return cast(long)a < cast(long)b;
        case Opcode.BGE:  return cast(long)a >= cast(long)b;
        case Opcode.BLTU: return a < b;
        case Opcode.BGEU: return a >= b;
        default:          return false;
    }
}

ulong loadMem(const(ubyte)* mem, ulong addr, ubyte size, bool isSigned) {
    ulong v = 0;
    for (uint i = 0; i < size; i++) {
        v |= cast(ulong)(mem[(addr + i) & GUEST_MEM_MASK]) << (i * 8u);
    }
    if (size == 4 && isSigned) {
        v = cast(ulong)cast(long)cast(int)(v & 0xFFFF_FFFFUL);
    }
    return v;
}

void storeMem(ubyte* mem, ulong addr, ulong val, ubyte size) {
    for (uint i = 0; i < size; i++) {
        mem[(addr + i) & GUEST_MEM_MASK] = cast(ubyte)((val >> (i * 8u)) & 0xFFUL);
    }
}

struct GoldenState {
    ulong[NUM_ARCH_REGS] regs;
    ubyte[GUEST_MEM_SIZE] mem;
    uint pc;
    ulong insns;
    ulong branches;
    ulong loads;
    ulong stores;
    bool halted;
    bool timedOut;
}

void runGoldenOracle(ref GoldenState st, const(uint)* imem, uint imemCount, const(ubyte)* initMem, ulong maxInsns) {
    memset(st.regs.ptr, 0, st.regs.sizeof);
    memcpy(st.mem.ptr, initMem, GUEST_MEM_SIZE);
    st.pc = 0;
    st.insns = 0;
    st.branches = 0;
    st.loads = 0;
    st.stores = 0;
    st.halted = false;
    st.timedOut = false;

    uint imemBytes = imemCount * 4u;
    while (st.insns < maxInsns) {
        if ((st.pc & 3u) != 0 || st.pc >= imemBytes) {
            st.timedOut = true;
            return;
        }
        uint raw = imem[st.pc >> 2];
        DecodedInsn d = decodeInsn(raw);
        st.insns++;

        if (d.isHalt) {
            st.halted = true;
            st.pc += 4u;
            return;
        }

        ulong a = d.hasRs1 ? st.regs[d.rs1] : 0UL;
        ulong b = d.hasRs2 ? st.regs[d.rs2] : 0UL;
        uint nextPc = st.pc + 4u;

        if (d.isLoad) {
            ulong addr = (a + cast(ulong)d.imm) & GUEST_MEM_MASK;
            ulong val = loadMem(st.mem.ptr, addr, d.memSize, d.memSigned);
            if (d.hasRd) st.regs[d.rd] = val;
            st.loads++;
        } else if (d.isStore) {
            ulong addr = (a + cast(ulong)d.imm) & GUEST_MEM_MASK;
            storeMem(st.mem.ptr, addr, b, d.memSize);
            st.stores++;
        } else if (d.isBranch) {
            st.branches++;
            if (evalBranchTaken(d.op, a, b)) {
                nextPc = cast(uint)(cast(long)st.pc + d.imm * 4L);
            }
        } else if (d.op == Opcode.JAL) {
            if (d.hasRd) st.regs[d.rd] = cast(ulong)(st.pc + 4u);
            nextPc = cast(uint)(cast(long)st.pc + d.imm * 4L);
        } else if (d.op == Opcode.JALR) {
            if (d.hasRd) st.regs[d.rd] = cast(ulong)(st.pc + 4u);
            nextPc = cast(uint)((a + cast(ulong)d.imm) & ~3UL);
        } else {
            ulong res = evalAlu(d, a, b, st.pc);
            if (d.hasRd) st.regs[d.rd] = res;
        }

        st.regs[0] = 0;
        st.pc = nextPc;
    }

    st.timedOut = true;
}
