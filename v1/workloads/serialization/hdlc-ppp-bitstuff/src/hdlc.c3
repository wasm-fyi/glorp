module hdlc;

const char FLAG_BYTE = 0x7e;
const char ESC_BYTE  = 0x7d;
const char ESC_XOR   = 0x20;
const ushort PPP_INIT_FCS = 0xffff;
const ushort PPP_GOOD_FCS = 0xf0b8;

// 256-entry reflected CRC-16-CCITT table (poly 0x8408, RFC 1662)
ushort[256] g_fcs_table;
bool g_table_init = false;

fn void init_fcs_table() {
    if (g_table_init) return;
    for (uint b = 0; b < 256; b++) {
        ushort v = (ushort)b;
        for (int i = 0; i < 8; i++) {
            if ((v & 1) != 0) {
                v = (v >> 1) ^ 0x8408;
            } else {
                v = v >> 1;
            }
        }
        g_fcs_table[b] = v;
    }
    g_table_init = true;
}

fn ushort fcs16_update(ushort fcs, char* data, usz len) {
    for (usz i = 0; i < len; i++) {
        uint idx = ((uint)fcs ^ (uint)(char)data[i]) & 0xff;
        fcs = (fcs >> 8) ^ g_fcs_table[idx];
    }
    return fcs;
}

fn bool needs_escape(char b, uint accm) {
    if (b == FLAG_BYTE || b == ESC_BYTE) return true;
    if ((uint)b < 32) {
        return ((accm >> (uint)b) & 1) != 0;
    }
    return false;
}

fn usz emit_stuffed_byte(char* out, usz pos, usz cap, char b, uint accm, bool* ok) {
    if (needs_escape(b, accm)) {
        if (pos + 2 > cap) {
            *ok = false;
            return pos;
        }
        out[pos++] = ESC_BYTE;
        out[pos++] = b ^ ESC_XOR;
    } else {
        if (pos + 1 > cap) {
            *ok = false;
            return pos;
        }
        out[pos++] = b;
    }
    return pos;
}

// Encodes payload into HDLC/PPP frame: [0x7E] <stuffed payload + inverted LE FCS-16> [0x7E]
fn bool encode_frame(char* payload, usz len, uint accm, bool emit_leading_flag, char* out, usz cap, usz* out_len) {
    init_fcs_table();
    usz pos = 0;
    if (emit_leading_flag) {
        if (pos >= cap) return false;
        out[pos++] = FLAG_BYTE;
    }

    ushort fcs = fcs16_update(PPP_INIT_FCS, payload, len);
    ushort fcs_final = fcs ^ 0xffff;

    bool ok = true;
    for (usz i = 0; i < len; i++) {
        pos = emit_stuffed_byte(out, pos, cap, payload[i], accm, &ok);
        if (!ok) return false;
    }

    char fcs_lo = (char)(fcs_final & 0xff);
    char fcs_hi = (char)((fcs_final >> 8) & 0xff);
    pos = emit_stuffed_byte(out, pos, cap, fcs_lo, accm, &ok);
    if (!ok) return false;
    pos = emit_stuffed_byte(out, pos, cap, fcs_hi, accm, &ok);
    if (!ok) return false;

    if (pos >= cap) return false;
    out[pos++] = FLAG_BYTE;
    *out_len = pos;
    return true;
}

enum DecodeState : char {
    IDLE,
    IN_FRAME,
    ESCAPED,
}

struct StreamDecoder {
    DecodeState state;
    uint accm;
    ushort fcs;
    usz frame_len;
    usz max_frame;
    char* frame_buf;
    ulong valid_frames;
    ulong fcs_errors;
    ulong abort_errors;
    ulong overflow_errors;
}

fn void decoder_init(StreamDecoder* dec, char* buf, usz max_frame, uint accm) {
    init_fcs_table();
    dec.state = DecodeState.IDLE;
    dec.accm = accm;
    dec.fcs = PPP_INIT_FCS;
    dec.frame_len = 0;
    dec.max_frame = max_frame;
    dec.frame_buf = buf;
    dec.valid_frames = 0;
    dec.fcs_errors = 0;
    dec.abort_errors = 0;
    dec.overflow_errors = 0;
}

// Feeds wire bytes into the HDLC decoder; invokes callback-free per-frame handling via return status.
// Returns true when a valid frame was completed in dec.frame_buf[0 .. dec.frame_len - 2].
fn usz decoder_feed_until_frame(StreamDecoder* dec, char* wire, usz wire_len, usz* consumed, bool* got_frame) {
    *got_frame = false;
    usz i = 0;
    while (i < wire_len) {
        char b = wire[i++];
        if (b == FLAG_BYTE) {
            if (dec.state == DecodeState.ESCAPED) {
                // 0x7D immediately followed by 0x7E aborts the frame
                dec.abort_errors++;
                dec.state = DecodeState.IN_FRAME;
                dec.fcs = PPP_INIT_FCS;
                dec.frame_len = 0;
                continue;
            }
            if (dec.state == DecodeState.IN_FRAME && dec.frame_len > 0) {
                if (dec.frame_len >= 3 && dec.fcs == PPP_GOOD_FCS) {
                    dec.valid_frames++;
                    *got_frame = true;
                    *consumed = i;
                    usz payload_len = dec.frame_len - 2;
                    // Stay ready for shared-flag back-to-back frame
                    dec.state = DecodeState.IN_FRAME;
                    dec.fcs = PPP_INIT_FCS;
                    dec.frame_len = 0;
                    return payload_len;
                } else {
                    dec.fcs_errors++;
                }
            }
            dec.state = DecodeState.IN_FRAME;
            dec.fcs = PPP_INIT_FCS;
            dec.frame_len = 0;
            continue;
        }

        if (dec.state == DecodeState.IDLE) {
            continue;
        }

        if (dec.state == DecodeState.ESCAPED) {
            char unstuffed = b ^ ESC_XOR;
            dec.state = DecodeState.IN_FRAME;
            if (dec.frame_len >= dec.max_frame) {
                dec.overflow_errors++;
                dec.state = DecodeState.IDLE;
                dec.frame_len = 0;
                continue;
            }
            dec.frame_buf[dec.frame_len++] = unstuffed;
            uint idx = ((uint)dec.fcs ^ (uint)unstuffed) & 0xff;
            dec.fcs = (dec.fcs >> 8) ^ g_fcs_table[idx];
            continue;
        }

        if (b == ESC_BYTE) {
            dec.state = DecodeState.ESCAPED;
            continue;
        }

        // RFC 1662: unescaped control chars mapped in ACCM are silently dropped in async framing
        if ((uint)b < 32 && (((dec.accm >> (uint)b) & 1) != 0)) {
            continue;
        }

        if (dec.frame_len >= dec.max_frame) {
            dec.overflow_errors++;
            dec.state = DecodeState.IDLE;
            dec.frame_len = 0;
            continue;
        }
        dec.frame_buf[dec.frame_len++] = b;
        uint idx = ((uint)dec.fcs ^ (uint)b) & 0xff;
        dec.fcs = (dec.fcs >> 8) ^ g_fcs_table[idx];
    }
    *consumed = i;
    return 0;
}
