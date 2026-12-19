module main;

import ringbuf;

ringbuf::RingBuf g_rb;
char[300] g_tx_buf;
char[300] g_rx_buf;

fn uint crc32_update(uint crc, char* data, uint len) {
    uint c = ~crc;
    for (uint i = 0; i < len; i++) {
        c ^= (uint)data[i];
        for (uint b = 0; b < 8; b++) {
            uint mask = (uint)(-(int)(c & 1));
            c = (c >> 1) ^ (0xEDB88320 & mask);
        }
    }
    return ~c;
}

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn uint verify_page_and_wrap_straddles() {
    uint page_idx = ringbuf::find_page_boundary_idx(&g_rb);

    // 1. Test every byte alignment -7..+7 across the exact 64KB Wasm page boundary
    for (int delta = -7; delta <= 7; delta++) {
        ringbuf::init(&g_rb);
        uint start_off = (uint)((int)page_idx + delta) & ringbuf::RING_MASK;
        g_rb.head = start_off;
        g_rb.tail = start_off;

        ushort k16 = (ushort)(0xBEE0 + (uint)(delta + 8));
        uint k32 = 0xCAFEBABE ^ ((uint)(delta + 16) * 0x01010101);
        ulong k64 = 0x0123456789ABCDEF ^ ((ulong)(delta + 32) * 0x1111111111111111);

        if (!ringbuf::write_u16_le(&g_rb, k16)) return 0xDEAD0001;
        if (!ringbuf::write_u32_le(&g_rb, k32)) return 0xDEAD0002;
        if (!ringbuf::write_u64_be(&g_rb, k64)) return 0xDEAD0003;

        if (ringbuf::available(&g_rb) != 14) return 0xDEAD0004;

        ushort r16 = 0;
        uint r32 = 0;
        ulong r64 = 0;
        if (!ringbuf::read_u16_le(&g_rb, &r16) || r16 != k16) return 0xDEAD0005;
        if (!ringbuf::read_u32_le(&g_rb, &r32) || r32 != k32) return 0xDEAD0006;
        if (!ringbuf::read_u64_be(&g_rb, &r64) || r64 != k64) return 0xDEAD0007;
        if (ringbuf::available(&g_rb) != 0) return 0xDEAD0008;
    }

    // 2. Test every byte alignment across the 128KB power-of-2 ring wraparound boundary
    for (uint off = ringbuf::RING_CAP - 15; off < ringbuf::RING_CAP; off++) {
        ringbuf::init(&g_rb);
        g_rb.head = off;
        g_rb.tail = off;

        uint k32 = 0xDEAD0000 | off;
        ulong k64 = 0xFEDCBA9876543210 ^ (ulong)off;
        if (!ringbuf::write_u32_le(&g_rb, k32)) return 0xDEAD0010;
        if (!ringbuf::write_u64_be(&g_rb, k64)) return 0xDEAD0011;

        uint r32 = 0;
        ulong r64 = 0;
        if (!ringbuf::read_u32_le(&g_rb, &r32) || r32 != k32) return 0xDEAD0012;
        if (!ringbuf::read_u64_be(&g_rb, &r64) || r64 != k64) return 0xDEAD0013;
    }

    // 3. Test capacity saturation & rejection without corruption
    ringbuf::init(&g_rb);
    g_rb.head = ringbuf::RING_CAP - 4;
    g_rb.tail = 0;
    if (ringbuf::free_space(&g_rb) != 4) return 0xDEAD0020;
    if (ringbuf::write_u64_be(&g_rb, 0x1122334455667788)) return 0xDEAD0021;
    if (!ringbuf::write_u32_le(&g_rb, 0xA5A55A5A)) return 0xDEAD0022;
    if (ringbuf::free_space(&g_rb) != 0) return 0xDEAD0023;

    return 0;
}

fn ulong benchmark() @export("benchmark") {
    uint err = verify_page_and_wrap_straddles();
    if (err != 0) return (ulong)err;

    ringbuf::init(&g_rb);
    // Start near 64KB boundary so early packets immediately cross it
    uint start_pos = (ringbuf::find_page_boundary_idx(&g_rb) - 11) & ringbuf::RING_MASK;
    g_rb.head = start_pos;
    g_rb.tail = start_pos;

    ulong h = 14695981039346656037;
    ulong rng = 0x9E3779B97F4A7C15;
    uint seq_tx = 0;
    uint seq_rx = 0;
    const uint TOTAL_PACKETS = 2400;

    while (seq_rx < TOTAL_PACKETS) {
        // Produce a burst of packets while space allows
        uint burst = 1 + (uint)(rng & 7);
        for (uint b = 0; b < burst && seq_tx < TOTAL_PACKETS; b++) {
            rng ^= rng << 13;
            rng ^= rng >> 7;
            rng ^= rng << 17;
            uint payload_len = 1 + (uint)(rng % 253);
            uint frame_len = 16 + payload_len + 4;
            if (ringbuf::free_space(&g_rb) < frame_len) break;

            ulong tag = rng ^ ((ulong)seq_tx * 0xBF58476D1CE4E5B9);
            for (uint i = 0; i < payload_len; i++) {
                g_tx_buf[i] = (char)((tag >> ((i & 7) * 8)) ^ (ulong)(i * 29 + seq_tx));
            }
            uint crc = crc32_update(0, &g_tx_buf[0], payload_len);

            ringbuf::write_u16_le(&g_rb, 0x5A7E);
            ringbuf::write_u16_le(&g_rb, (ushort)(seq_tx & 0xFFFF));
            ringbuf::write_u32_le(&g_rb, payload_len);
            ringbuf::write_u64_be(&g_rb, tag);
            ringbuf::write_bytes(&g_rb, &g_tx_buf[0], payload_len);
            ringbuf::write_u32_le(&g_rb, crc);
            seq_tx++;
        }

        // Consume packets in an asymmetric burst
        uint drain = (seq_tx == TOTAL_PACKETS) ? 10000 : (1 + (uint)((rng >> 4) & 5));
        for (uint d = 0; d < drain && ringbuf::available(&g_rb) >= 20; d++) {
            ushort magic = 0;
            ushort rx_seq_lo = 0;
            uint plen = 0;
            ulong rtag = 0;
            if (!ringbuf::read_u16_le(&g_rb, &magic) || magic != 0x5A7E) return 0xDEAD0100;
            if (!ringbuf::read_u16_le(&g_rb, &rx_seq_lo)) return 0xDEAD0101;
            if (rx_seq_lo != (ushort)(seq_rx & 0xFFFF)) return 0xDEAD0102;
            if (!ringbuf::read_u32_le(&g_rb, &plen) || plen == 0 || plen > 253) return 0xDEAD0103;
            if (!ringbuf::read_u64_be(&g_rb, &rtag)) return 0xDEAD0104;
            if (!ringbuf::read_bytes(&g_rb, &g_rx_buf[0], plen)) return 0xDEAD0105;
            uint rx_crc = 0;
            if (!ringbuf::read_u32_le(&g_rb, &rx_crc)) return 0xDEAD0106;

            uint actual_crc = crc32_update(0, &g_rx_buf[0], plen);
            if (actual_crc != rx_crc) return 0xDEAD0107;

            h = fnv1a64_u64(h, rtag ^ (ulong)actual_crc ^ ((ulong)plen << 32));
            seq_rx++;
        }
    }

    if (ringbuf::available(&g_rb) != 0) return 0xDEAD0200;
    h = fnv1a64_u64(h, (ulong)seq_rx);
    h = fnv1a64_u64(h, (ulong)g_rb.head);
    return h;
}
