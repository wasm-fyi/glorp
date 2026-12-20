module main;
import mem;
import hdlc;

const usz MAX_PAYLOAD = 1024;
const usz MAX_WIRE    = 65536;

char[MAX_PAYLOAD] g_payload;
char[MAX_WIRE]    g_wire;
char[MAX_PAYLOAD + 16] g_decoded;

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn bool verify_rfc1662_vectors() {
    // 1. Standard LCP-like control frame containing 0x7E and 0x7D and control bytes
    char[10] sample = { 0xff, 0x03, 0xc0, 0x21, 0x7e, 0x7d, 0x00, 0x11, 0x13, 0x42 };
    char[64] wire;
    usz wire_len = 0;
    if (!hdlc::encode_frame(&sample[0], 10, 0xffffffff, true, &wire[0], 64, &wire_len)) return false;

    // Must start and end with 0x7E and contain no interior 0x7E or 0x7D unescaped
    if (wire[0] != 0x7e || wire[wire_len - 1] != 0x7e) return false;
    for (usz i = 1; i + 1 < wire_len; i++) {
        if (wire[i] == 0x7e) return false;
    }

    char[64] dec_buf;
    hdlc::StreamDecoder dec;
    hdlc::decoder_init(&dec, &dec_buf[0], 64, 0xffffffff);
    usz consumed = 0;
    bool got = false;
    usz plen = hdlc::decoder_feed_until_frame(&dec, &wire[0], wire_len, &consumed, &got);
    if (!got || plen != 10 || !mem::bytes_equal(&sample[0], &dec_buf[0], 10)) return false;

    // 2. Corrupted single bit must be rejected by FCS-CCITT
    wire[wire_len / 2] ^= 0x01;
    hdlc::decoder_init(&dec, &dec_buf[0], 64, 0xffffffff);
    hdlc::decoder_feed_until_frame(&dec, &wire[0], wire_len, &consumed, &got);
    if (got || dec.fcs_errors != 1) return false;

    // 3. Abort sequence (0x7D 0x7E) followed by valid frame
    char[64] abort_stream;
    abort_stream[0] = 0x7e;
    abort_stream[1] = 0xaa;
    abort_stream[2] = 0x7d;
    abort_stream[3] = 0x7e; // abort
    usz tail_len = 0;
    if (!hdlc::encode_frame(&sample[0], 10, 0x000a0000, false, &abort_stream[4], 60, &tail_len)) return false;
    hdlc::decoder_init(&dec, &dec_buf[0], 64, 0x000a0000);
    usz pos = 0;
    usz total = 4 + tail_len;
    bool recovered = false;
    while (pos < total) {
        usz step = 0;
        plen = hdlc::decoder_feed_until_frame(&dec, &abort_stream[pos], total - pos, &step, &got);
        pos += step;
        if (got) {
            if (plen != 10 || !mem::bytes_equal(&sample[0], &dec_buf[0], 10)) return false;
            recovered = true;
        }
    }
    if (!recovered || dec.abort_errors != 1 || dec.valid_frames != 1) return false;
    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_rfc1662_vectors()) {
        return 0xDEAD0001;
    }

    ulong checksum = 0xcbf29ce484222325;
    ulong rng = 0x48444c435f505050; // "HDLC_PPP"

    uint[4] accms = { 0xffffffff, 0x000a0000, 0x00000000, 0xf0f00f0f };

    for (usz round = 0; round < 32; round++) {
        uint accm = accms[round & 3];
        usz wire_pos = 0;
        usz[16] frame_lens;
        ulong[16] frame_hashes;

        // Pack 16 back-to-back telemetry frames using shared 0x7E flag boundaries
        for (usz f = 0; f < 16; f++) {
            usz plen = 16 + (usz)(splitmix64(&rng) % 480);
            frame_lens[f] = plen;
            for (usz j = 0; j < plen; j++) {
                ulong r = splitmix64(&rng);
                uint sel = (uint)(r & 0x1f);
                if (sel == 0) {
                    g_payload[j] = hdlc::FLAG_BYTE;
                } else if (sel == 1) {
                    g_payload[j] = hdlc::ESC_BYTE;
                } else if (sel < 6) {
                    g_payload[j] = (char)((r >> 8) & 0x1f);
                } else {
                    g_payload[j] = (char)(r >> 16);
                }
            }
            frame_hashes[f] = mem::fnv1a_bytes(0xcbf29ce484222325, &g_payload[0], plen);

            usz flen = 0;
            bool leading = (f == 0);
            if (!hdlc::encode_frame(&g_payload[0], plen, accm, leading, &g_wire[wire_pos], MAX_WIRE - wire_pos, &flen)) {
                return 0xDEAD0002;
            }
            wire_pos += flen;
        }

        checksum = mem::fnv1a_bytes(checksum, &g_wire[0], wire_pos);

        // Stream-decode in irregular chunk sizes (7..61 bytes) to stress state transitions
        hdlc::StreamDecoder dec;
        hdlc::decoder_init(&dec, &g_decoded[0], MAX_PAYLOAD + 16, accm);
        usz woff = 0;
        usz fidx = 0;
        while (woff < wire_pos) {
            usz chunk = 7 + (usz)(splitmix64(&rng) % 55);
            if (chunk > wire_pos - woff) chunk = wire_pos - woff;
            usz sub = 0;
            while (sub < chunk) {
                usz step = 0;
                bool got = false;
                usz dlen = hdlc::decoder_feed_until_frame(&dec, &g_wire[woff + sub], chunk - sub, &step, &got);
                sub += step;
                if (got) {
                    if (fidx >= 16 || dlen != frame_lens[fidx]) return 0xDEAD0003;
                    ulong dh = mem::fnv1a_bytes(0xcbf29ce484222325, &g_decoded[0], dlen);
                    if (dh != frame_hashes[fidx]) return 0xDEAD0004;
                    checksum = mem::fnv1a_u64(checksum, dh);
                    fidx++;
                }
            }
            woff += chunk;
        }
        if (fidx != 16 || dec.valid_frames != 16 || dec.fcs_errors != 0) {
            return 0xDEAD0005;
        }

        // Flip 1 bit in the encoded stream and confirm FCS error detection catches it
        usz corrupt_pos = 3 + (usz)(splitmix64(&rng) % (ulong)(wire_pos - 6));
        if (g_wire[corrupt_pos] != hdlc::FLAG_BYTE && g_wire[corrupt_pos] != hdlc::ESC_BYTE) {
            char saved = g_wire[corrupt_pos];
            g_wire[corrupt_pos] ^= 0x04;
            hdlc::decoder_init(&dec, &g_decoded[0], MAX_PAYLOAD + 16, accm);
            usz p = 0;
            while (p < wire_pos) {
                usz step = 0;
                bool got = false;
                hdlc::decoder_feed_until_frame(&dec, &g_wire[p], wire_pos - p, &step, &got);
                p += step;
            }
            g_wire[corrupt_pos] = saved;
            if (dec.fcs_errors == 0 && dec.abort_errors == 0) {
                return 0xDEAD0006;
            }
            checksum = mem::fnv1a_u64(checksum, dec.valid_frames ^ (dec.fcs_errors << 8));
        }
    }

    return checksum;
}
