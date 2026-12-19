module cairo_isa;

import felt252;

@nogc nothrow:

/// Cairo instruction register selectors & field enums
enum uint REG_AP = 0;
enum uint REG_FP = 1;

enum uint OP1_DBL_OP0 = 0; // [op0 + off_op1]
enum uint OP1_IMM     = 1; // [pc + 1] (off_op1 == 1)
enum uint OP1_FP      = 2; // [fp + off_op1]
enum uint OP1_AP      = 4; // [ap + off_op1]

enum uint RES_OP1 = 0;
enum uint RES_ADD = 1;
enum uint RES_MUL = 2;
enum uint RES_UNCONSTRAINED = 3; // used by JNZ

enum uint PC_REGULAR = 0;
enum uint PC_ABS     = 1;
enum uint PC_REL     = 2;
enum uint PC_JNZ     = 4;

enum uint AP_SAME = 0;
enum uint AP_ADD  = 1;
enum uint AP_INC  = 2;

enum uint OPCODE_NOP       = 0;
enum uint OPCODE_CALL      = 1;
enum uint OPCODE_RET       = 2;
enum uint OPCODE_ASSERT_EQ = 4;

/// 40-byte memory cell matching cairo_bh64_rt.wat layout
struct MemCell {
    Felt val;         // +0..32
    uint initialized; // +32
    uint flags;       // +36 (bit 0 = filled by hint)
}
static assert(MemCell.sizeof == 40);

/// 32-byte execution trace entry matching cairo_bh64_rt.wat layout
struct TraceEntry {
    ulong pc;    // +0
    ulong ap;    // +8
    ulong fp;    // +16
    uint opcode; // +24
    uint flags;  // +28
}
static assert(TraceEntry.sizeof == 32);

struct DecodedInsn {
    int offDst;
    int offOp0;
    int offOp1;
    uint dstReg;
    uint op0Reg;
    uint op1Src;
    uint resLogic;
    uint pcUpdate;
    uint apUpdate;
    uint opcode;
    uint size;
}

pragma(inline, true)
ushort biasOff(int off) {
    return cast(ushort)(off + 32768);
}

pragma(inline, true)
int unbiasOff(ushort raw) {
    return cast(int)raw - 32768;
}

ulong encodeInsn(
    int offDst, int offOp0, int offOp1,
    uint dstReg, uint op0Reg, uint op1Src,
    uint resLogic, uint pcUpdate, uint apUpdate, uint opcode
) {
    ulong w = cast(ulong)biasOff(offDst);
    w |= (cast(ulong)biasOff(offOp0)) << 16;
    w |= (cast(ulong)biasOff(offOp1)) << 32;
    ulong flags = (dstReg & 1u)
        | ((op0Reg & 1u) << 1)
        | ((op1Src & 7u) << 2)
        | ((resLogic & 3u) << 5)
        | ((pcUpdate & 7u) << 7)
        | ((apUpdate & 3u) << 10)
        | ((opcode & 7u) << 12);
    w |= (flags << 48);
    return w;
}

DecodedInsn decodeInsn(ulong word) {
    DecodedInsn d;
    d.offDst = unbiasOff(cast(ushort)(word & 0xFFFFUL));
    d.offOp0 = unbiasOff(cast(ushort)((word >> 16) & 0xFFFFUL));
    d.offOp1 = unbiasOff(cast(ushort)((word >> 32) & 0xFFFFUL));
    uint flags = cast(uint)((word >> 48) & 0x7FFFUL);
    d.dstReg   = flags & 1u;
    d.op0Reg   = (flags >> 1) & 1u;
    d.op1Src   = (flags >> 2) & 7u;
    d.resLogic = (flags >> 5) & 3u;
    d.pcUpdate = (flags >> 7) & 7u;
    d.apUpdate = (flags >> 10) & 3u;
    d.opcode   = (flags >> 12) & 7u;
    d.size     = (d.op1Src == OP1_IMM) ? 2u : 1u;
    return d;
}

/// Hint descriptors attached to specific PCs
enum uint HINT_NONE         = 0;
enum uint HINT_INV_AT_AP    = 1; // [ap + dst] = inv([ap + arg0])
enum uint HINT_SQRT_AT_AP   = 2; // [ap + dst] = sqrt([ap + arg0])
enum uint HINT_DIVMOD_AT_AP = 3; // [ap + dst] = n / d, [ap + dst + 1] = n % d (u64)
enum uint HINT_RANGE_CHK    = 4; // decompose [fp + arg0] into 4 x 16-bit limbs at [ap..ap+4]

struct CairoHint {
    ulong pc;
    uint kind;
    int dstOff;
    int arg0Off;
    int arg1Off;
}

struct CairoProgram {
    const(ulong)* words;
    const(Felt)* immData;
    const(ubyte)* isImm;
    uint len;
    ulong startPc;
    ulong haltPc;
    const(CairoHint)* hints;
    uint nHints;
    ulong expectedResult;
}
