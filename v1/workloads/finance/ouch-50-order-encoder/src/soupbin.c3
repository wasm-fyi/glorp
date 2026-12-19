module soupbin;

import mem;

const char PKT_DEBUG          = '+';
const char PKT_LOGIN_ACC      = 'A';
const char PKT_LOGIN_REJ      = 'J';
const char PKT_SEQUENCED_DATA = 'S';
const char PKT_SERVER_HB      = 'H';
const char PKT_END_SESSION    = 'Z';
const char PKT_LOGIN_REQ      = 'L';
const char PKT_UNSEQ_DATA     = 'U';
const char PKT_CLIENT_HB      = 'R';
const char PKT_LOGOUT_REQ     = 'O';

struct SoupFrameHeader {
    ushort payload_len; // length excluding the 2-byte length prefix itself (includes 1-byte type)
    char pkt_type;
}

/// Writes a SoupBinTCP frame [u16 BE length = 1 + payload_len][pkt_type][payload...]
/// Returns total bytes written (3 + payload_len).
fn uint write_frame(char* dst, uint cap, char pkt_type, char* payload, uint payload_len) {
    uint total = 3 + payload_len;
    if (total > cap) return 0;
    mem::put_be16(dst, (ushort)(1 + payload_len));
    dst[2] = pkt_type;
    if (payload_len > 0 && payload != null) {
        mem::memcpy(&dst[3], payload, payload_len);
    }
    return total;
}

/// Reads next SoupBinTCP frame from stream.
/// Returns total frame bytes consumed (2 + frame_len), or 0 if incomplete/EOF.
fn uint read_frame(char* src, uint avail, SoupFrameHeader* hdr, char** payload_out, uint* payload_len_out) {
    if (avail < 2) return 0;
    ushort frame_len = mem::get_be16(src);
    if (frame_len == 0) return 0;
    if (2 + (uint)frame_len > avail) return 0;
    hdr.payload_len = frame_len - 1;
    hdr.pkt_type = src[2];
    *payload_out = &src[3];
    *payload_len_out = (uint)(frame_len - 1);
    return 2 + (uint)frame_len;
}
