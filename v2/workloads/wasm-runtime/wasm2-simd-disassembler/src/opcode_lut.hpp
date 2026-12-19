#pragma once
#include <stdint.h>

enum class InsnCat : uint8_t {
    Invalid = 0,
    Ctrl,
    Call,
    Var,
    Mem,
    Const,
    AluInt,
    Float,
    SignExt,
    Ref,
    PrefixFC_Sat,
    PrefixFC_Bulk,
    PrefixFD_Mem,
    PrefixFD_Lane,
    PrefixFD_Arith,
    NumCats
};

enum class ImmKind : uint8_t {
    None = 0,
    U32,
    S32,
    S64,
    F32,
    F64,
    BlockType,
    MemArg,
    BrTable,
    CallIndirect,
    MemIdx,
    DualIdx,
    DataMemIdx,
    Lane8,
    MemArgLane,
    V128Const,
    Shuffle16,
    SelectTyped,
    PrefixFC,
    PrefixFD
};

struct OpcodeDesc {
    const char* name;
    InsnCat cat;
    ImmKind imm;
};

extern const OpcodeDesc PRIMARY_LUT[256];
extern const OpcodeDesc FC_LUT[18];
const OpcodeDesc& lookup_fd_opcode(uint32_t sub);
