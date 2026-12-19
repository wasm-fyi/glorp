#include "opcode_lut.hpp"

const OpcodeDesc PRIMARY_LUT[256] = {
    /* 0x00 */ {"unreachable", InsnCat::Ctrl, ImmKind::None},
    /* 0x01 */ {"nop", InsnCat::Ctrl, ImmKind::None},
    /* 0x02 */ {"block", InsnCat::Ctrl, ImmKind::BlockType},
    /* 0x03 */ {"loop", InsnCat::Ctrl, ImmKind::BlockType},
    /* 0x04 */ {"if", InsnCat::Ctrl, ImmKind::BlockType},
    /* 0x05 */ {"else", InsnCat::Ctrl, ImmKind::None},
    /* 0x06 */ {nullptr, InsnCat::Invalid, ImmKind::None},
    /* 0x07 */ {nullptr, InsnCat::Invalid, ImmKind::None},
    /* 0x08 */ {nullptr, InsnCat::Invalid, ImmKind::None},
    /* 0x09 */ {nullptr, InsnCat::Invalid, ImmKind::None},
    /* 0x0A */ {nullptr, InsnCat::Invalid, ImmKind::None},
    /* 0x0B */ {"end", InsnCat::Ctrl, ImmKind::None},
    /* 0x0C */ {"br", InsnCat::Ctrl, ImmKind::U32},
    /* 0x0D */ {"br_if", InsnCat::Ctrl, ImmKind::U32},
    /* 0x0E */ {"br_table", InsnCat::Ctrl, ImmKind::BrTable},
    /* 0x0F */ {"return", InsnCat::Ctrl, ImmKind::None},
    /* 0x10 */ {"call", InsnCat::Call, ImmKind::U32},
    /* 0x11 */ {"call_indirect", InsnCat::Call, ImmKind::CallIndirect},
    /* 0x12..0x19 */
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    /* 0x1A */ {"drop", InsnCat::Ctrl, ImmKind::None},
    /* 0x1B */ {"select", InsnCat::Ctrl, ImmKind::None},
    /* 0x1C */ {"select_t", InsnCat::Ctrl, ImmKind::SelectTyped},
    /* 0x1D..0x1F */
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None},
    /* 0x20 */ {"local.get", InsnCat::Var, ImmKind::U32},
    /* 0x21 */ {"local.set", InsnCat::Var, ImmKind::U32},
    /* 0x22 */ {"local.tee", InsnCat::Var, ImmKind::U32},
    /* 0x23 */ {"global.get", InsnCat::Var, ImmKind::U32},
    /* 0x24 */ {"global.set", InsnCat::Var, ImmKind::U32},
    /* 0x25 */ {"table.get", InsnCat::Ref, ImmKind::U32},
    /* 0x26 */ {"table.set", InsnCat::Ref, ImmKind::U32},
    /* 0x27 */ {nullptr, InsnCat::Invalid, ImmKind::None},
    /* 0x28 */ {"i32.load", InsnCat::Mem, ImmKind::MemArg},
    /* 0x29 */ {"i64.load", InsnCat::Mem, ImmKind::MemArg},
    /* 0x2A */ {"f32.load", InsnCat::Mem, ImmKind::MemArg},
    /* 0x2B */ {"f64.load", InsnCat::Mem, ImmKind::MemArg},
    /* 0x2C */ {"i32.load8_s", InsnCat::Mem, ImmKind::MemArg},
    /* 0x2D */ {"i32.load8_u", InsnCat::Mem, ImmKind::MemArg},
    /* 0x2E */ {"i32.load16_s", InsnCat::Mem, ImmKind::MemArg},
    /* 0x2F */ {"i32.load16_u", InsnCat::Mem, ImmKind::MemArg},
    /* 0x30 */ {"i64.load8_s", InsnCat::Mem, ImmKind::MemArg},
    /* 0x31 */ {"i64.load8_u", InsnCat::Mem, ImmKind::MemArg},
    /* 0x32 */ {"i64.load16_s", InsnCat::Mem, ImmKind::MemArg},
    /* 0x33 */ {"i64.load16_u", InsnCat::Mem, ImmKind::MemArg},
    /* 0x34 */ {"i64.load32_s", InsnCat::Mem, ImmKind::MemArg},
    /* 0x35 */ {"i64.load32_u", InsnCat::Mem, ImmKind::MemArg},
    /* 0x36 */ {"i32.store", InsnCat::Mem, ImmKind::MemArg},
    /* 0x37 */ {"i64.store", InsnCat::Mem, ImmKind::MemArg},
    /* 0x38 */ {"f32.store", InsnCat::Mem, ImmKind::MemArg},
    /* 0x39 */ {"f64.store", InsnCat::Mem, ImmKind::MemArg},
    /* 0x3A */ {"i32.store8", InsnCat::Mem, ImmKind::MemArg},
    /* 0x3B */ {"i32.store16", InsnCat::Mem, ImmKind::MemArg},
    /* 0x3C */ {"i64.store8", InsnCat::Mem, ImmKind::MemArg},
    /* 0x3D */ {"i64.store16", InsnCat::Mem, ImmKind::MemArg},
    /* 0x3E */ {"i64.store32", InsnCat::Mem, ImmKind::MemArg},
    /* 0x3F */ {"memory.size", InsnCat::Mem, ImmKind::MemIdx},
    /* 0x40 */ {"memory.grow", InsnCat::Mem, ImmKind::MemIdx},
    /* 0x41 */ {"i32.const", InsnCat::Const, ImmKind::S32},
    /* 0x42 */ {"i64.const", InsnCat::Const, ImmKind::S64},
    /* 0x43 */ {"f32.const", InsnCat::Const, ImmKind::F32},
    /* 0x44 */ {"f64.const", InsnCat::Const, ImmKind::F64},
    /* 0x45 */ {"i32.eqz", InsnCat::AluInt, ImmKind::None},
    /* 0x46 */ {"i32.eq", InsnCat::AluInt, ImmKind::None},
    /* 0x47 */ {"i32.ne", InsnCat::AluInt, ImmKind::None},
    /* 0x48 */ {"i32.lt_s", InsnCat::AluInt, ImmKind::None},
    /* 0x49 */ {"i32.lt_u", InsnCat::AluInt, ImmKind::None},
    /* 0x4A */ {"i32.gt_s", InsnCat::AluInt, ImmKind::None},
    /* 0x4B */ {"i32.gt_u", InsnCat::AluInt, ImmKind::None},
    /* 0x4C */ {"i32.le_s", InsnCat::AluInt, ImmKind::None},
    /* 0x4D */ {"i32.le_u", InsnCat::AluInt, ImmKind::None},
    /* 0x4E */ {"i32.ge_s", InsnCat::AluInt, ImmKind::None},
    /* 0x4F */ {"i32.ge_u", InsnCat::AluInt, ImmKind::None},
    /* 0x50..0x69 */
    {"i64.eqz", InsnCat::AluInt, ImmKind::None}, {"i64.eq", InsnCat::AluInt, ImmKind::None},
    {"i64.ne", InsnCat::AluInt, ImmKind::None}, {"i64.lt_s", InsnCat::AluInt, ImmKind::None},
    {"i64.lt_u", InsnCat::AluInt, ImmKind::None}, {"i64.gt_s", InsnCat::AluInt, ImmKind::None},
    {"i64.gt_u", InsnCat::AluInt, ImmKind::None}, {"i64.le_s", InsnCat::AluInt, ImmKind::None},
    {"i64.le_u", InsnCat::AluInt, ImmKind::None}, {"i64.ge_s", InsnCat::AluInt, ImmKind::None},
    {"i64.ge_u", InsnCat::AluInt, ImmKind::None}, {"f32.eq", InsnCat::Float, ImmKind::None},
    {"f32.ne", InsnCat::Float, ImmKind::None}, {"f32.lt", InsnCat::Float, ImmKind::None},
    {"f32.gt", InsnCat::Float, ImmKind::None}, {"f32.le", InsnCat::Float, ImmKind::None},
    {"f32.ge", InsnCat::Float, ImmKind::None}, {"f64.eq", InsnCat::Float, ImmKind::None},
    {"f64.ne", InsnCat::Float, ImmKind::None}, {"f64.lt", InsnCat::Float, ImmKind::None},
    {"f64.gt", InsnCat::Float, ImmKind::None}, {"f64.le", InsnCat::Float, ImmKind::None},
    {"f64.ge", InsnCat::Float, ImmKind::None}, {"i32.clz", InsnCat::AluInt, ImmKind::None},
    {"i32.ctz", InsnCat::AluInt, ImmKind::None}, {"i32.popcnt", InsnCat::AluInt, ImmKind::None},
    /* 0x6A..0x8A */
    {"i32.add", InsnCat::AluInt, ImmKind::None}, {"i32.sub", InsnCat::AluInt, ImmKind::None},
    {"i32.mul", InsnCat::AluInt, ImmKind::None}, {"i32.div_s", InsnCat::AluInt, ImmKind::None},
    {"i32.div_u", InsnCat::AluInt, ImmKind::None}, {"i32.rem_s", InsnCat::AluInt, ImmKind::None},
    {"i32.rem_u", InsnCat::AluInt, ImmKind::None}, {"i32.and", InsnCat::AluInt, ImmKind::None},
    {"i32.or", InsnCat::AluInt, ImmKind::None}, {"i32.xor", InsnCat::AluInt, ImmKind::None},
    {"i32.shl", InsnCat::AluInt, ImmKind::None}, {"i32.shr_s", InsnCat::AluInt, ImmKind::None},
    {"i32.shr_u", InsnCat::AluInt, ImmKind::None}, {"i32.rotl", InsnCat::AluInt, ImmKind::None},
    {"i32.rotr", InsnCat::AluInt, ImmKind::None}, {"i64.clz", InsnCat::AluInt, ImmKind::None},
    {"i64.ctz", InsnCat::AluInt, ImmKind::None}, {"i64.popcnt", InsnCat::AluInt, ImmKind::None},
    {"i64.add", InsnCat::AluInt, ImmKind::None}, {"i64.sub", InsnCat::AluInt, ImmKind::None},
    {"i64.mul", InsnCat::AluInt, ImmKind::None}, {"i64.div_s", InsnCat::AluInt, ImmKind::None},
    {"i64.div_u", InsnCat::AluInt, ImmKind::None}, {"i64.rem_s", InsnCat::AluInt, ImmKind::None},
    {"i64.rem_u", InsnCat::AluInt, ImmKind::None}, {"i64.and", InsnCat::AluInt, ImmKind::None},
    {"i64.or", InsnCat::AluInt, ImmKind::None}, {"i64.xor", InsnCat::AluInt, ImmKind::None},
    {"i64.shl", InsnCat::AluInt, ImmKind::None}, {"i64.shr_s", InsnCat::AluInt, ImmKind::None},
    {"i64.shr_u", InsnCat::AluInt, ImmKind::None}, {"i64.rotl", InsnCat::AluInt, ImmKind::None},
    {"i64.rotr", InsnCat::AluInt, ImmKind::None},
    /* 0x8B..0xBF */
    {"f32.abs", InsnCat::Float, ImmKind::None}, {"f32.neg", InsnCat::Float, ImmKind::None},
    {"f32.ceil", InsnCat::Float, ImmKind::None}, {"f32.floor", InsnCat::Float, ImmKind::None},
    {"f32.trunc", InsnCat::Float, ImmKind::None}, {"f32.nearest", InsnCat::Float, ImmKind::None},
    {"f32.sqrt", InsnCat::Float, ImmKind::None}, {"f32.add", InsnCat::Float, ImmKind::None},
    {"f32.sub", InsnCat::Float, ImmKind::None}, {"f32.mul", InsnCat::Float, ImmKind::None},
    {"f32.div", InsnCat::Float, ImmKind::None}, {"f32.min", InsnCat::Float, ImmKind::None},
    {"f32.max", InsnCat::Float, ImmKind::None}, {"f32.copysign", InsnCat::Float, ImmKind::None},
    {"f64.abs", InsnCat::Float, ImmKind::None}, {"f64.neg", InsnCat::Float, ImmKind::None},
    {"f64.ceil", InsnCat::Float, ImmKind::None}, {"f64.floor", InsnCat::Float, ImmKind::None},
    {"f64.trunc", InsnCat::Float, ImmKind::None}, {"f64.nearest", InsnCat::Float, ImmKind::None},
    {"f64.sqrt", InsnCat::Float, ImmKind::None}, {"f64.add", InsnCat::Float, ImmKind::None},
    {"f64.sub", InsnCat::Float, ImmKind::None}, {"f64.mul", InsnCat::Float, ImmKind::None},
    {"f64.div", InsnCat::Float, ImmKind::None}, {"f64.min", InsnCat::Float, ImmKind::None},
    {"f64.max", InsnCat::Float, ImmKind::None}, {"f64.copysign", InsnCat::Float, ImmKind::None},
    {"i32.wrap_i64", InsnCat::AluInt, ImmKind::None}, {"i32.trunc_f32_s", InsnCat::Float, ImmKind::None},
    {"i32.trunc_f32_u", InsnCat::Float, ImmKind::None}, {"i32.trunc_f64_s", InsnCat::Float, ImmKind::None},
    {"i32.trunc_f64_u", InsnCat::Float, ImmKind::None}, {"i64.extend_i32_s", InsnCat::AluInt, ImmKind::None},
    {"i64.extend_i32_u", InsnCat::AluInt, ImmKind::None}, {"i64.trunc_f32_s", InsnCat::Float, ImmKind::None},
    {"i64.trunc_f32_u", InsnCat::Float, ImmKind::None}, {"i64.trunc_f64_s", InsnCat::Float, ImmKind::None},
    {"i64.trunc_f64_u", InsnCat::Float, ImmKind::None}, {"f32.convert_i32_s", InsnCat::Float, ImmKind::None},
    {"f32.convert_i32_u", InsnCat::Float, ImmKind::None}, {"f32.convert_i64_s", InsnCat::Float, ImmKind::None},
    {"f32.convert_i64_u", InsnCat::Float, ImmKind::None}, {"f32.demote_f64", InsnCat::Float, ImmKind::None},
    {"f64.convert_i32_s", InsnCat::Float, ImmKind::None}, {"f64.convert_i32_u", InsnCat::Float, ImmKind::None},
    {"f64.convert_i64_s", InsnCat::Float, ImmKind::None}, {"f64.convert_i64_u", InsnCat::Float, ImmKind::None},
    {"f64.promote_f32", InsnCat::Float, ImmKind::None}, {"i32.reinterpret_f32", InsnCat::Float, ImmKind::None},
    {"i64.reinterpret_f64", InsnCat::Float, ImmKind::None}, {"f32.reinterpret_i32", InsnCat::Float, ImmKind::None},
    {"f64.reinterpret_i64", InsnCat::Float, ImmKind::None},
    /* 0xC0..0xC4 sign-ext */
    {"i32.extend8_s", InsnCat::SignExt, ImmKind::None},
    {"i32.extend16_s", InsnCat::SignExt, ImmKind::None},
    {"i64.extend8_s", InsnCat::SignExt, ImmKind::None},
    {"i64.extend16_s", InsnCat::SignExt, ImmKind::None},
    {"i64.extend32_s", InsnCat::SignExt, ImmKind::None},
    /* 0xC5..0xCF */
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None},
    /* 0xD0..0xD2 ref */
    {"ref.null", InsnCat::Ref, ImmKind::U32},
    {"ref.is_null", InsnCat::Ref, ImmKind::None},
    {"ref.func", InsnCat::Ref, ImmKind::U32},
    /* 0xD3..0xFB */
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None}, {nullptr, InsnCat::Invalid, ImmKind::None},
    {nullptr, InsnCat::Invalid, ImmKind::None},
    /* 0xFC */ {"prefix.fc", InsnCat::PrefixFC_Bulk, ImmKind::PrefixFC},
    /* 0xFD */ {"prefix.fd", InsnCat::PrefixFD_Arith, ImmKind::PrefixFD},
    /* 0xFE */ {nullptr, InsnCat::Invalid, ImmKind::None},
    /* 0xFF */ {nullptr, InsnCat::Invalid, ImmKind::None},
};

const OpcodeDesc FC_LUT[18] = {
    {"i32.trunc_sat_f32_s", InsnCat::PrefixFC_Sat, ImmKind::None},
    {"i32.trunc_sat_f32_u", InsnCat::PrefixFC_Sat, ImmKind::None},
    {"i32.trunc_sat_f64_s", InsnCat::PrefixFC_Sat, ImmKind::None},
    {"i32.trunc_sat_f64_u", InsnCat::PrefixFC_Sat, ImmKind::None},
    {"i64.trunc_sat_f32_s", InsnCat::PrefixFC_Sat, ImmKind::None},
    {"i64.trunc_sat_f32_u", InsnCat::PrefixFC_Sat, ImmKind::None},
    {"i64.trunc_sat_f64_s", InsnCat::PrefixFC_Sat, ImmKind::None},
    {"i64.trunc_sat_f64_u", InsnCat::PrefixFC_Sat, ImmKind::None},
    {"memory.init", InsnCat::PrefixFC_Bulk, ImmKind::DataMemIdx},
    {"data.drop", InsnCat::PrefixFC_Bulk, ImmKind::U32},
    {"memory.copy", InsnCat::PrefixFC_Bulk, ImmKind::DualIdx},
    {"memory.fill", InsnCat::PrefixFC_Bulk, ImmKind::MemIdx},
    {"table.init", InsnCat::PrefixFC_Bulk, ImmKind::DualIdx},
    {"elem.drop", InsnCat::PrefixFC_Bulk, ImmKind::U32},
    {"table.copy", InsnCat::PrefixFC_Bulk, ImmKind::DualIdx},
    {"table.grow", InsnCat::PrefixFC_Bulk, ImmKind::U32},
    {"table.size", InsnCat::PrefixFC_Bulk, ImmKind::U32},
    {"table.fill", InsnCat::PrefixFC_Bulk, ImmKind::U32},
};

const OpcodeDesc& lookup_fd_opcode(uint32_t sub) {
    static const OpcodeDesc kInvalid = {"simd.unknown", InsnCat::Invalid, ImmKind::None};
    switch (sub) {
        case 0:  { static const OpcodeDesc d{"v128.load", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 1:  { static const OpcodeDesc d{"v128.load8x8_s", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 2:  { static const OpcodeDesc d{"v128.load8x8_u", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 3:  { static const OpcodeDesc d{"v128.load16x4_s", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 4:  { static const OpcodeDesc d{"v128.load16x4_u", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 5:  { static const OpcodeDesc d{"v128.load32x2_s", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 6:  { static const OpcodeDesc d{"v128.load32x2_u", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 7:  { static const OpcodeDesc d{"v128.load8_splat", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 8:  { static const OpcodeDesc d{"v128.load16_splat", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 9:  { static const OpcodeDesc d{"v128.load32_splat", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 10: { static const OpcodeDesc d{"v128.load64_splat", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 11: { static const OpcodeDesc d{"v128.store", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 12: { static const OpcodeDesc d{"v128.const", InsnCat::PrefixFD_Lane, ImmKind::V128Const}; return d; }
        case 13: { static const OpcodeDesc d{"i8x16.shuffle", InsnCat::PrefixFD_Lane, ImmKind::Shuffle16}; return d; }
        case 14: { static const OpcodeDesc d{"i8x16.swizzle", InsnCat::PrefixFD_Lane, ImmKind::None}; return d; }
        case 15: { static const OpcodeDesc d{"i8x16.splat", InsnCat::PrefixFD_Lane, ImmKind::None}; return d; }
        case 16: { static const OpcodeDesc d{"i16x8.splat", InsnCat::PrefixFD_Lane, ImmKind::None}; return d; }
        case 17: { static const OpcodeDesc d{"i32x4.splat", InsnCat::PrefixFD_Lane, ImmKind::None}; return d; }
        case 18: { static const OpcodeDesc d{"i64x2.splat", InsnCat::PrefixFD_Lane, ImmKind::None}; return d; }
        case 19: { static const OpcodeDesc d{"f32x4.splat", InsnCat::PrefixFD_Lane, ImmKind::None}; return d; }
        case 20: { static const OpcodeDesc d{"f64x2.splat", InsnCat::PrefixFD_Lane, ImmKind::None}; return d; }
        case 21: { static const OpcodeDesc d{"i8x16.extract_lane_s", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 22: { static const OpcodeDesc d{"i8x16.extract_lane_u", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 23: { static const OpcodeDesc d{"i8x16.replace_lane", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 24: { static const OpcodeDesc d{"i16x8.extract_lane_s", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 25: { static const OpcodeDesc d{"i16x8.extract_lane_u", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 26: { static const OpcodeDesc d{"i16x8.replace_lane", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 27: { static const OpcodeDesc d{"i32x4.extract_lane", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 28: { static const OpcodeDesc d{"i32x4.replace_lane", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 29: { static const OpcodeDesc d{"i64x2.extract_lane", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 30: { static const OpcodeDesc d{"i64x2.replace_lane", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 31: { static const OpcodeDesc d{"f32x4.extract_lane", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 32: { static const OpcodeDesc d{"f32x4.replace_lane", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 33: { static const OpcodeDesc d{"f64x2.extract_lane", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 34: { static const OpcodeDesc d{"f64x2.replace_lane", InsnCat::PrefixFD_Lane, ImmKind::Lane8}; return d; }
        case 81: { static const OpcodeDesc d{"v128.xor", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 82: { static const OpcodeDesc d{"v128.bitselect", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 83: { static const OpcodeDesc d{"v128.any_true", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 84: { static const OpcodeDesc d{"v128.load8_lane", InsnCat::PrefixFD_Mem, ImmKind::MemArgLane}; return d; }
        case 85: { static const OpcodeDesc d{"v128.load16_lane", InsnCat::PrefixFD_Mem, ImmKind::MemArgLane}; return d; }
        case 86: { static const OpcodeDesc d{"v128.load32_lane", InsnCat::PrefixFD_Mem, ImmKind::MemArgLane}; return d; }
        case 87: { static const OpcodeDesc d{"v128.load64_lane", InsnCat::PrefixFD_Mem, ImmKind::MemArgLane}; return d; }
        case 88: { static const OpcodeDesc d{"v128.store8_lane", InsnCat::PrefixFD_Mem, ImmKind::MemArgLane}; return d; }
        case 89: { static const OpcodeDesc d{"v128.store16_lane", InsnCat::PrefixFD_Mem, ImmKind::MemArgLane}; return d; }
        case 90: { static const OpcodeDesc d{"v128.store32_lane", InsnCat::PrefixFD_Mem, ImmKind::MemArgLane}; return d; }
        case 91: { static const OpcodeDesc d{"v128.store64_lane", InsnCat::PrefixFD_Mem, ImmKind::MemArgLane}; return d; }
        case 92: { static const OpcodeDesc d{"v128.load32_zero", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 93: { static const OpcodeDesc d{"v128.load64_zero", InsnCat::PrefixFD_Mem, ImmKind::MemArg}; return d; }
        case 99:  { static const OpcodeDesc d{"i8x16.all_true", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 100: { static const OpcodeDesc d{"i8x16.bitmask", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 110: { static const OpcodeDesc d{"i8x16.add", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 130: { static const OpcodeDesc d{"i16x8.q15mulr_sat_s", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 135: { static const OpcodeDesc d{"i16x8.extend_low_i8x16_s", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 136: { static const OpcodeDesc d{"i16x8.extend_high_i8x16_s", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 142: { static const OpcodeDesc d{"i16x8.add", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 174: { static const OpcodeDesc d{"i32x4.add", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 181: { static const OpcodeDesc d{"i32x4.mul", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 186: { static const OpcodeDesc d{"i32x4.dot_i16x8_s", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 228: { static const OpcodeDesc d{"f32x4.add", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        case 230: { static const OpcodeDesc d{"f32x4.mul", InsnCat::PrefixFD_Arith, ImmKind::None}; return d; }
        default: {
            if (sub < 256) {
                static const OpcodeDesc d{"simd.v128_op", InsnCat::PrefixFD_Arith, ImmKind::None};
                return d;
            }
            return kInvalid;
        }
    }
}
