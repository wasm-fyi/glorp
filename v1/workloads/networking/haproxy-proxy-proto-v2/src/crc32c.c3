module crc32c;

const uint POLY_CRC32C = 0x82f63b78;

fn uint crc32c_step(uint crc, char b) {
    crc ^= (uint)b;
    for (int k = 0; k < 8; k++) {
        uint mask = (crc & 1) != 0 ? POLY_CRC32C : 0;
        crc = (crc >> 1) ^ mask;
    }
    return crc;
}

fn uint crc32c_pp2(char* pkt, usz total_len, usz zero_off, usz zero_len) {
    uint crc = 0xffffffff;
    for (usz i = 0; i < total_len; i++) {
        char b = (i >= zero_off && i < zero_off + zero_len) ? 0 : pkt[i];
        crc = crc32c_step(crc, b);
    }
    return ~crc;
}
