module nanbox;

// 64-bit NaN-boxing layout:
// Quiet NaN prefix: 0x7FF8_0000_0000_0000
// Tags in bits 48..63:
//   TAG_INT    = 0x7FFC (payload: 32-bit signed int)
//   TAG_BOOL   = 0x7FFD (payload: 0 or 1)
//   TAG_NIL    = 0x7FFE
//   TAG_EXTERN = 0x7FFF (payload: (gen << 16) | slot_idx into Wasm externref table)

const ulong QNAN_PREFIX = 0x7FFC_0000_0000_0000;
const ulong TAG_MASK    = 0xFFFF_0000_0000_0000;
const ulong PAYLOAD32   = 0x0000_0000_FFFF_FFFF;

const ushort TAG_INT    = 0x7FFC;
const ushort TAG_BOOL   = 0x7FFD;
const ushort TAG_NIL    = 0x7FFE;
const ushort TAG_EXTERN = 0x7FFF;

alias Value = ulong;

fn ulong f64_to_bits(double d) @inline {
    return *(ulong*)(&d);
}

fn double bits_to_f64(ulong b) @inline {
    return *(double*)(&b);
}

fn Value box_f64(double d) @inline {
    ulong bits = f64_to_bits(d);
    if ((bits & QNAN_PREFIX) == QNAN_PREFIX) {
        // Canonicalize any NaN float outside our tagged NaN space
        return 0x7FF8_0000_0000_0000;
    }
    return bits;
}

fn bool is_f64(Value v) @inline {
    return (v & QNAN_PREFIX) != QNAN_PREFIX;
}

fn ushort value_tag(Value v) @inline {
    return (ushort)(v >> 48);
}

fn Value box_tag_u32(ushort tag, uint payload) @inline {
    return ((ulong)tag << 48) | (ulong)payload;
}

fn Value box_i32(int i) @inline {
    return box_tag_u32(TAG_INT, (uint)i);
}

fn Value box_i8_sext(ichar b) @inline {
    int extended = (int)b;
    return box_i32(extended);
}

fn Value box_i16_sext(short s) @inline {
    int extended = (int)s;
    return box_i32(extended);
}

fn int unbox_i32(Value v) @inline {
    return (int)(uint)(v & PAYLOAD32);
}

fn double unbox_f64(Value v) @inline {
    if (is_f64(v)) {
        return bits_to_f64(v);
    }
    if (value_tag(v) == TAG_INT) {
        return (double)unbox_i32(v);
    }
    return 0.0;
}

fn Value box_bool(bool b) @inline {
    return box_tag_u32(TAG_BOOL, b ? 1 : 0);
}

fn Value box_nil() @inline {
    return box_tag_u32(TAG_NIL, 0);
}

fn Value box_extern(ushort slot, ushort gen) @inline {
    uint handle = ((uint)gen << 16) | (uint)slot;
    return box_tag_u32(TAG_EXTERN, handle);
}

fn bool is_extern(Value v) @inline {
    return value_tag(v) == TAG_EXTERN;
}

fn ushort extern_slot(Value v) @inline {
    return (ushort)(v & 0xFFFF);
}

fn ushort extern_gen(Value v) @inline {
    return (ushort)((v >> 16) & 0xFFFF);
}
