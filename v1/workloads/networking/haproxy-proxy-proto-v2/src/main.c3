module main;
import proxy_proto;
import crc32c;

fn ulong fnv1a_mix(ulong h, char* data, usz len) {
    for (usz i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 0x100000001b3;
    }
    return h;
}

fn ulong fnv1a_u64(ulong h, ulong v) {
    return (h ^ v) * 0x100000001b3;
}

fn usz write_str(char* dst, usz pos, char* s, usz len) {
    for (usz i = 0; i < len; i++) dst[pos + i] = s[i];
    return pos + len;
}

fn void write_u16_be(char* dst, ushort v) {
    dst[0] = (char)(v >> 8);
    dst[1] = (char)(v & 0xff);
}

fn void write_u32_be(char* dst, uint v) {
    dst[0] = (char)((v >> 24) & 0xff);
    dst[1] = (char)((v >> 16) & 0xff);
    dst[2] = (char)((v >> 8) & 0xff);
    dst[3] = (char)(v & 0xff);
}

fn usz append_tlv(char* buf, usz pos, char type, char* val, ushort len) {
    buf[pos] = type;
    write_u16_be(buf + pos + 1, len);
    for (ushort i = 0; i < len; i++) buf[pos + 3 + (usz)i] = val[i];
    return pos + 3 + (usz)len;
}

fn usz build_v2_packet(char* buf, int kind, int round) {
    char[12] sig = { 0x0d, 0x0a, 0x0d, 0x0a, 0x00, 0x0d, 0x0a, 0x51, 0x55, 0x49, 0x54, 0x0a };
    for (usz i = 0; i < 12; i++) buf[i] = sig[i];

    usz pos = 16;
    if (kind == 0) {
        // LOCAL UNSPEC + NOOP
        buf[12] = 0x20;
        buf[13] = 0x00;
        char[4] noop = { 0, 0, 0, 0 };
        pos = append_tlv(buf, pos, proxy_proto::PP2_TYPE_NOOP, &noop[0], 4);
    } else if (kind == 1) {
        // PROXY TCP4 + ALPN + AUTHORITY + CRC32C
        buf[12] = 0x21;
        buf[13] = 0x11;
        buf[16] = 198; buf[17] = 51; buf[18] = 100; buf[19] = (char)(10 + (round & 63));
        buf[20] = 203; buf[21] = 0;  buf[22] = 113; buf[23] = 42;
        write_u16_be(buf + 24, (ushort)(30000 + (round & 4095)));
        write_u16_be(buf + 26, 443);
        pos = 28;

        char[2] alpn = { 'h', '2' };
        char[19] auth = { 'a', 'p', 'i', '.', 'e', 'd', 'g', 'e', '.', 'w', 'a', 's', 'm', '.', 'l', 'o', 'c', 'a', 'l' };
        pos = append_tlv(buf, pos, proxy_proto::PP2_TYPE_ALPN, &alpn[0], 2);
        pos = append_tlv(buf, pos, proxy_proto::PP2_TYPE_AUTHORITY, &auth[0], 19);

        usz crc_val_off = pos + 3;
        char[4] zero_crc = { 0, 0, 0, 0 };
        pos = append_tlv(buf, pos, proxy_proto::PP2_TYPE_CRC32C, &zero_crc[0], 4);
        write_u16_be(buf + 14, (ushort)(pos - 16));
        uint c = crc32c::crc32c_pp2(buf, pos, crc_val_off, 4);
        write_u32_be(buf + crc_val_off, c);
        return pos;
    } else if (kind == 2) {
        // PROXY TCP6 + SSL (with sub-TLVs) + UNIQUE_ID + CRC32C
        buf[12] = 0x21;
        buf[13] = 0x21;
        for (usz i = 0; i < 16; i++) {
            buf[16 + i] = (char)((i == 0) ? 0x20 : (i == 1 ? 0x01 : (i == 15 ? (round & 0xff) : 0)));
            buf[32 + i] = (char)((i == 0) ? 0xfd : (i == 15 ? 1 : 0));
        }
        write_u16_be(buf + 48, (ushort)(40000 + (round & 2047)));
        write_u16_be(buf + 50, 8443);
        pos = 52;

        // Build nested SSL TLV payload
        char[64] ssl_buf;
        ssl_buf[0] = 0x07; // PP2_CLIENT_SSL | PP2_CLIENT_CERT_CONN | PP2_CLIENT_CERT_SESS
        write_u32_be(&ssl_buf[1], 0);
        usz spos = 5;
        char[7] ver = { 'T', 'L', 'S', 'v', '1', '.', '3' };
        char[22] cipher = { 'T', 'L', 'S', '_', 'A', 'E', 'S', '_', '1', '2', '8', '_', 'G', 'C', 'M', '_', 'S', 'H', 'A', '2', '5', '6' };
        char[11] cn = { 'm', 't', 'l', 's', '.', 'c', 'l', 'i', 'e', 'n', 't' };
        spos = append_tlv(&ssl_buf[0], spos, proxy_proto::PP2_SUBTYPE_SSL_VERSION, &ver[0], 7);
        spos = append_tlv(&ssl_buf[0], spos, proxy_proto::PP2_SUBTYPE_SSL_CIPHER, &cipher[0], 22);
        spos = append_tlv(&ssl_buf[0], spos, proxy_proto::PP2_SUBTYPE_SSL_CN, &cn[0], 11);

        pos = append_tlv(buf, pos, proxy_proto::PP2_TYPE_SSL, &ssl_buf[0], (ushort)spos);

        char[8] uid = { (char)(round & 0xff), 0xde, 0xad, 0xbe, 0xef, 0x01, 0x02, 0x03 };
        pos = append_tlv(buf, pos, proxy_proto::PP2_TYPE_UNIQUE_ID, &uid[0], 8);

        usz crc_val_off = pos + 3;
        char[4] zero_crc = { 0, 0, 0, 0 };
        pos = append_tlv(buf, pos, proxy_proto::PP2_TYPE_CRC32C, &zero_crc[0], 4);
        write_u16_be(buf + 14, (ushort)(pos - 16));
        uint c = crc32c::crc32c_pp2(buf, pos, crc_val_off, 4);
        write_u32_be(buf + crc_val_off, c);
        return pos;
    } else {
        // UNIX STREAM + NETNS
        buf[12] = 0x21;
        buf[13] = 0x31;
        for (usz i = 0; i < 216; i++) buf[16 + i] = 0;
        char[14] spath = { '/', 'r', 'u', 'n', '/', 's', 'r', 'c', '.', 's', 'o', 'c', 'k', 0 };
        char[14] dpath = { '/', 'r', 'u', 'n', '/', 'd', 's', 't', '.', 's', 'o', 'c', 'k', 0 };
        for (usz i = 0; i < 14; i++) {
            buf[16 + i] = spath[i];
            buf[124 + i] = dpath[i];
        }
        pos = 232;
        char[8] ns = { 'p', 'r', 'o', 'd', '-', 'n', 's', '1' };
        pos = append_tlv(buf, pos, proxy_proto::PP2_TYPE_NETNS, &ns[0], 8);
    }

    write_u16_be(buf + 14, (ushort)(pos - 16));
    return pos;
}

fn ulong hash_view(ulong h, char* buf, ProxyHeaderView* v) {
    h = fnv1a_u64(h, (ulong)v.version);
    h = fnv1a_u64(h, (ulong)v.command);
    h = fnv1a_u64(h, (ulong)v.family);
    h = fnv1a_u64(h, (ulong)v.transport);
    h = fnv1a_mix(h, &v.src_ip[0], 16);
    h = fnv1a_mix(h, &v.dst_ip[0], 16);
    h = fnv1a_u64(h, ((ulong)v.src_port << 16) | (ulong)v.dst_port);
    h = fnv1a_u64(h, (ulong)v.tlv_count);
    for (ushort i = 0; i < v.tlv_count; i++) {
        h = fnv1a_u64(h, (ulong)v.tlvs[i].type);
        h = fnv1a_mix(h, buf + v.tlvs[i].offset, (usz)v.tlvs[i].len);
    }
    if (v.ssl.present) {
        h = fnv1a_u64(h, (ulong)v.ssl.client_flags);
        h = fnv1a_mix(h, buf + v.ssl.version_off, (usz)v.ssl.version_len);
        h = fnv1a_mix(h, buf + v.ssl.cn_off, (usz)v.ssl.cn_len);
        h = fnv1a_mix(h, buf + v.ssl.cipher_off, (usz)v.ssl.cipher_len);
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong checksum = 0xcbf29ce484222325;
    char[512] pkt;
    ProxyHeaderView view;

    // 1. Fixed v1 text corpus
    String v1_tcp4 = "PROXY TCP4 192.0.2.15 198.51.100.2 51234 443\r\n";
    if (proxy_proto::decode_proxy_header((char*)v1_tcp4.ptr, v1_tcp4.len, &view) != PpError.OK) return 0;
    checksum = hash_view(checksum, (char*)v1_tcp4.ptr, &view);

    String v1_tcp6 = "PROXY TCP6 2001:db8::1 2001:db8:cafe::2 44123 8443\r\n";
    if (proxy_proto::decode_proxy_header((char*)v1_tcp6.ptr, v1_tcp6.len, &view) != PpError.OK) return 0;
    checksum = hash_view(checksum, (char*)v1_tcp6.ptr, &view);

    String v1_unk = "PROXY UNKNOWN\r\n";
    if (proxy_proto::decode_proxy_header((char*)v1_unk.ptr, v1_unk.len, &view) != PpError.OK) return 0;
    checksum = hash_view(checksum, (char*)v1_unk.ptr, &view);

    // 2. Adversarial rejections (invalid port, corrupted CRC32C)
    String bad_port = "PROXY TCP4 192.0.2.15 198.51.100.2 70000 443\r\n";
    PpError e_bp = proxy_proto::decode_proxy_header((char*)bad_port.ptr, bad_port.len, &view);
    if (e_bp != PpError.BAD_PORT) return 0;
    checksum = fnv1a_u64(checksum, (ulong)e_bp);

    // 3. v2 corpus rounds + periodic CRC corruption check
    for (int round = 0; round < 300; round++) {
        int kind = round & 3;
        usz len = build_v2_packet(&pkt[0], kind, round);
        PpError err = proxy_proto::decode_proxy_header(&pkt[0], len, &view);
        if (err != PpError.OK) return 0;
        checksum = hash_view(checksum, &pkt[0], &view);

        if ((round & 7) == 1 && view.has_crc32c) {
            pkt[18] ^= 0x80; // corrupt src IP -> CRC32C must catch it
            PpError cerr = proxy_proto::decode_proxy_header(&pkt[0], len, &view);
            if (cerr != PpError.BAD_CRC32C) return 0;
            checksum = fnv1a_u64(checksum, (ulong)cerr);
        }
    }

    return checksum;
}
