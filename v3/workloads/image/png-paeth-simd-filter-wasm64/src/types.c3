module types;

const uint IMG_W = 128;
const uint IMG_H = 128;
const uint BPP = 4;
const uint STRIDE = IMG_W * BPP; // 512 bytes (multiple of 16)
const uint RAW_BYTES = IMG_H * STRIDE; // 65536 bytes
const uint ENCODED_BYTES = IMG_H * (STRIDE + 1); // +1 filter byte per scanline

alias Vec16u8 = char[<16>];
alias Vec16i8 = ichar[<16>];
alias Vec8i16 = short[<8>];
alias Vec4i32 = int[<4>];
alias Vec4u32 = uint[<4>];

fn ulong fnv1a64_init() {
    return 14695981039346656037;
}

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a64_bytes(ulong h, char* data, uint len) {
    for (uint i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 1099511628211;
    }
    return h;
}
