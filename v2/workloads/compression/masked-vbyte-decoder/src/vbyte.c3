module vbyte;
import lut;

extern fn uint mv_bitmask_16(char* ptr);
extern fn void mv_simd_decode_4(char* in_ptr, char* perm_ptr, uint* out_ptr);

fn usz encode_leb128(uint* src, usz n, char* dst) {
    usz op = 0;
    for (usz i = 0; i < n; i++) {
        uint v = src[i];
        while (v >= 0x80) {
            dst[op++] = (char)((v & 0x7F) | 0x80);
            v >>= 7;
        }
        dst[op++] = (char)v;
    }
    return op;
}

fn usz decode_scalar_leb128(char* src, usz src_len, uint* dst) {
    usz ip = 0;
    usz op = 0;
    while (ip < src_len) {
        uint val = 0;
        uint shift = 0;
        while (ip < src_len) {
            uint b = (uint)src[ip++];
            val |= (b & 0x7F) << shift;
            if ((b & 0x80) == 0) break;
            shift += 7;
        }
        dst[op++] = val;
    }
    return op;
}

// Masked-VByte parallel SIMD decoder: processes up to 4 varints per iteration
// using i8x16.bitmask + 4096-entry LUT + i8x16.swizzle.
// Requires 16 bytes of readable padding past src[src_len] and 4 u32s past dst[expected_n].
fn usz decode_masked_vbyte(char* src, usz src_len, uint* dst) {
    lut::init_masked_vbyte_lut();
    usz ip = 0;
    usz op = 0;

    // Fast SIMD loop while at least 16 bytes remain from ip (with padded tail buffer)
    while (ip + 16 <= src_len) {
        uint mask = mv_bitmask_16(&src[ip]);
        uint m12 = mask & 0x0FFF;
        MaskLutEntry* ent = &lut::mv_lut[m12];

        if (ent.has_long5 != 0 || ent.count == 0) {
            // Decode one 1..5 byte varint scalarly
            uint val = 0;
            uint shift = 0;
            while (ip < src_len) {
                uint b = (uint)src[ip++];
                val |= (b & 0x7F) << shift;
                if ((b & 0x80) == 0) break;
                shift += 7;
            }
            dst[op++] = val;
        } else {
            mv_simd_decode_4(&src[ip], &ent.perm[0], &dst[op]);
            ip += (usz)ent.consumed;
            op += (usz)ent.count;
        }
    }

    // Scalar tail for remaining < 16 bytes
    while (ip < src_len) {
        uint val = 0;
        uint shift = 0;
        while (ip < src_len) {
            uint b = (uint)src[ip++];
            val |= (b & 0x7F) << shift;
            if ((b & 0x80) == 0) break;
            shift += 7;
        }
        dst[op++] = val;
    }
    return op;
}
