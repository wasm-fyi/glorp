module dhcp_wire;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memmove(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

ushort read_u16_be(const(ubyte)* p) {
    return cast(ushort)((cast(ushort)p[0] << 8) | cast(ushort)p[1]);
}

uint read_u32_be(const(ubyte)* p) {
    return (cast(uint)p[0] << 24) | (cast(uint)p[1] << 16) |
           (cast(uint)p[2] << 8) | cast(uint)p[3];
}

void write_u16_be(ubyte* p, ushort v) {
    p[0] = cast(ubyte)(v >> 8);
    p[1] = cast(ubyte)(v & 0xFF);
}

void write_u32_be(ubyte* p, uint v) {
    p[0] = cast(ubyte)(v >> 24);
    p[1] = cast(ubyte)((v >> 16) & 0xFF);
    p[2] = cast(ubyte)((v >> 8) & 0xFF);
    p[3] = cast(ubyte)(v & 0xFF);
}

ulong fnv1a64_bytes(ulong h, const(ubyte)* p, size_t n) {
    for (size_t i = 0; i < n; i++) {
        h ^= cast(ulong)p[i];
        h *= 1099511628211UL;
    }
    return h;
}

ulong fnv1a64_u64(ulong h, ulong v) {
    for (int s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

enum uint DHCP_MAGIC_COOKIE = 0x63825363u;
enum size_t BOOTP_HEADER_LEN = 236;
enum size_t DHCP_MIN_LEN = 240;

enum DhcpMsgType : ubyte {
    Invalid  = 0,
    Discover = 1,
    Offer    = 2,
    Request  = 3,
    Decline  = 4,
    Ack      = 5,
    Nak      = 6,
    Release  = 7,
    Inform   = 8
}

enum ubyte OPT_PAD = 0;
enum ubyte OPT_SUBNET_MASK = 1;
enum ubyte OPT_ROUTER = 3;
enum ubyte OPT_DNS = 6;
enum ubyte OPT_HOSTNAME = 12;
enum ubyte OPT_DOMAIN_NAME = 15;
enum ubyte OPT_REQUESTED_IP = 50;
enum ubyte OPT_LEASE_TIME = 51;
enum ubyte OPT_OVERLOAD = 52;
enum ubyte OPT_MSG_TYPE = 53;
enum ubyte OPT_SERVER_ID = 54;
enum ubyte OPT_PARAM_REQ_LIST = 55;
enum ubyte OPT_T1_RENEWAL = 58;
enum ubyte OPT_T2_REBIND = 59;
enum ubyte OPT_CLIENT_ID = 61;
enum ubyte OPT_RELAY_AGENT = 82;
enum ubyte OPT_END = 255;

struct DhcpPacket {
    ubyte op;
    ubyte htype;
    ubyte hlen;
    ubyte hops;
    uint xid;
    ushort secs;
    ushort flags;
    uint ciaddr;
    uint yiaddr;
    uint siaddr;
    uint giaddr;
    ubyte[16] chaddr;

    DhcpMsgType msg_type;
    ubyte overload_flags; // bit 0: file, bit 1: sname
    uint requested_ip;
    bool has_requested_ip;
    uint server_id;
    bool has_server_id;
    uint lease_time;
    uint subnet_mask;
    uint router;
    uint[2] dns_servers;
    ubyte dns_count;
    uint t1_time;
    uint t2_time;

    ubyte[16] client_id;
    ubyte client_id_len;
    ubyte[16] param_req_list;
    ubyte param_req_len;
    ubyte[32] hostname;
    ubyte hostname_len;
    ulong relay_digest;
    bool has_relay;
    uint option_count;
}

private bool scan_option_slice(const(ubyte)* slice, size_t len, DhcpPacket* pkt, bool allow_overload) {
    size_t pos = 0;
    while (pos < len) {
        ubyte code = slice[pos++];
        if (code == OPT_PAD) continue;
        if (code == OPT_END) return true;
        if (pos >= len) return false;
        ubyte olen = slice[pos++];
        if (pos + olen > len) return false;
        const(ubyte)* val = slice + pos;
        pos += olen;
        pkt.option_count++;

        switch (code) {
            case OPT_MSG_TYPE:
                if (olen != 1) return false;
                pkt.msg_type = cast(DhcpMsgType)val[0];
                break;
            case OPT_OVERLOAD:
                if (olen != 1 || !allow_overload) return false;
                pkt.overload_flags = val[0] & 0x03;
                break;
            case OPT_REQUESTED_IP:
                if (olen != 4) return false;
                pkt.requested_ip = read_u32_be(val);
                pkt.has_requested_ip = true;
                break;
            case OPT_SERVER_ID:
                if (olen != 4) return false;
                pkt.server_id = read_u32_be(val);
                pkt.has_server_id = true;
                break;
            case OPT_LEASE_TIME:
                if (olen != 4) return false;
                pkt.lease_time = read_u32_be(val);
                break;
            case OPT_SUBNET_MASK:
                if (olen != 4) return false;
                pkt.subnet_mask = read_u32_be(val);
                break;
            case OPT_ROUTER:
                if (olen >= 4) pkt.router = read_u32_be(val);
                break;
            case OPT_DNS:
                pkt.dns_count = 0;
                for (size_t i = 0; i + 4 <= olen && pkt.dns_count < 2; i += 4) {
                    pkt.dns_servers[pkt.dns_count++] = read_u32_be(val + i);
                }
                break;
            case OPT_T1_RENEWAL:
                if (olen != 4) return false;
                pkt.t1_time = read_u32_be(val);
                break;
            case OPT_T2_REBIND:
                if (olen != 4) return false;
                pkt.t2_time = read_u32_be(val);
                break;
            case OPT_CLIENT_ID:
                pkt.client_id_len = cast(ubyte)(olen > 16 ? 16 : olen);
                memcpy(pkt.client_id.ptr, val, pkt.client_id_len);
                break;
            case OPT_PARAM_REQ_LIST:
                pkt.param_req_len = cast(ubyte)(olen > 16 ? 16 : olen);
                memcpy(pkt.param_req_list.ptr, val, pkt.param_req_len);
                break;
            case OPT_HOSTNAME:
                pkt.hostname_len = cast(ubyte)(olen > 32 ? 32 : olen);
                memcpy(pkt.hostname.ptr, val, pkt.hostname_len);
                break;
            case OPT_RELAY_AGENT:
                // Parse Option 82 sub-options (Circuit-ID=1, Remote-ID=2)
                pkt.has_relay = true;
                pkt.relay_digest = 0xcbf29ce484222325UL;
                {
                    size_t sp = 0;
                    while (sp + 2 <= olen) {
                        ubyte sub_id = val[sp++];
                        ubyte sub_len = val[sp++];
                        if (sp + sub_len > olen) return false;
                        pkt.relay_digest = fnv1a64_u64(pkt.relay_digest, sub_id);
                        pkt.relay_digest = fnv1a64_bytes(pkt.relay_digest, val + sp, sub_len);
                        sp += sub_len;
                    }
                }
                break;
            default:
                break;
        }
    }
    return true;
}

bool dhcp_decode(const(ubyte)* wire, size_t len, DhcpPacket* pkt) {
    if (len < DHCP_MIN_LEN) return false;
    memset(pkt, 0, DhcpPacket.sizeof);

    pkt.op = wire[0];
    pkt.htype = wire[1];
    pkt.hlen = wire[2];
    pkt.hops = wire[3];
    if ((pkt.op != 1 && pkt.op != 2) || pkt.hlen > 16) return false;

    pkt.xid = read_u32_be(wire + 4);
    pkt.secs = read_u16_be(wire + 8);
    pkt.flags = read_u16_be(wire + 10);
    pkt.ciaddr = read_u32_be(wire + 12);
    pkt.yiaddr = read_u32_be(wire + 16);
    pkt.siaddr = read_u32_be(wire + 20);
    pkt.giaddr = read_u32_be(wire + 24);
    memcpy(pkt.chaddr.ptr, wire + 28, 16);

    uint cookie = read_u32_be(wire + BOOTP_HEADER_LEN);
    if (cookie != DHCP_MAGIC_COOKIE) return false;

    if (!scan_option_slice(wire + DHCP_MIN_LEN, len - DHCP_MIN_LEN, pkt, true)) {
        return false;
    }

    // RFC 2131 / RFC 2132 Option 52 overloading:
    // bit 0 (1): file[128] at offset 108..236
    // bit 1 (2): sname[64] at offset 44..108
    if (pkt.overload_flags & 0x01) {
        if (!scan_option_slice(wire + 108, 128, pkt, false)) return false;
    }
    if (pkt.overload_flags & 0x02) {
        if (!scan_option_slice(wire + 44, 64, pkt, false)) return false;
    }

    return pkt.msg_type != DhcpMsgType.Invalid;
}

private void put_opt_u8(ubyte* buf, ref size_t pos, ubyte code, ubyte v) {
    buf[pos++] = code;
    buf[pos++] = 1;
    buf[pos++] = v;
}

private void put_opt_u32(ubyte* buf, ref size_t pos, ubyte code, uint v) {
    buf[pos++] = code;
    buf[pos++] = 4;
    write_u32_be(buf + pos, v);
    pos += 4;
}

size_t dhcp_encode(const(DhcpPacket)* pkt, ubyte* wire, size_t cap) {
    if (cap < 576) return 0;
    memset(wire, 0, 576);

    wire[0] = pkt.op;
    wire[1] = pkt.htype;
    wire[2] = pkt.hlen;
    wire[3] = pkt.hops;
    write_u32_be(wire + 4, pkt.xid);
    write_u16_be(wire + 8, pkt.secs);
    write_u16_be(wire + 10, pkt.flags);
    write_u32_be(wire + 12, pkt.ciaddr);
    write_u32_be(wire + 16, pkt.yiaddr);
    write_u32_be(wire + 20, pkt.siaddr);
    write_u32_be(wire + 24, pkt.giaddr);
    memcpy(wire + 28, pkt.chaddr.ptr, 16);

    write_u32_be(wire + BOOTP_HEADER_LEN, DHCP_MAGIC_COOKIE);

    size_t pos = DHCP_MIN_LEN;
    put_opt_u8(wire, pos, OPT_MSG_TYPE, cast(ubyte)pkt.msg_type);
    if (pkt.has_server_id) put_opt_u32(wire, pos, OPT_SERVER_ID, pkt.server_id);
    if (pkt.has_requested_ip) put_opt_u32(wire, pos, OPT_REQUESTED_IP, pkt.requested_ip);
    if (pkt.lease_time > 0) put_opt_u32(wire, pos, OPT_LEASE_TIME, pkt.lease_time);
    if (pkt.t1_time > 0) put_opt_u32(wire, pos, OPT_T1_RENEWAL, pkt.t1_time);
    if (pkt.t2_time > 0) put_opt_u32(wire, pos, OPT_T2_REBIND, pkt.t2_time);
    if (pkt.subnet_mask > 0) put_opt_u32(wire, pos, OPT_SUBNET_MASK, pkt.subnet_mask);
    if (pkt.router > 0) put_opt_u32(wire, pos, OPT_ROUTER, pkt.router);
    if (pkt.dns_count > 0) {
        wire[pos++] = OPT_DNS;
        wire[pos++] = cast(ubyte)(pkt.dns_count * 4);
        for (ubyte i = 0; i < pkt.dns_count; i++) {
            write_u32_be(wire + pos, pkt.dns_servers[i]);
            pos += 4;
        }
    }
    if (pkt.client_id_len > 0) {
        wire[pos++] = OPT_CLIENT_ID;
        wire[pos++] = pkt.client_id_len;
        memcpy(wire + pos, pkt.client_id.ptr, pkt.client_id_len);
        pos += pkt.client_id_len;
    }
    if (pkt.param_req_len > 0) {
        wire[pos++] = OPT_PARAM_REQ_LIST;
        wire[pos++] = pkt.param_req_len;
        memcpy(wire + pos, pkt.param_req_list.ptr, pkt.param_req_len);
        pos += pkt.param_req_len;
    }
    if (pkt.hostname_len > 0) {
        wire[pos++] = OPT_HOSTNAME;
        wire[pos++] = pkt.hostname_len;
        memcpy(wire + pos, pkt.hostname.ptr, pkt.hostname_len);
        pos += pkt.hostname_len;
    }
    wire[pos++] = OPT_END;
    return pos < 300 ? 300 : pos;
}
