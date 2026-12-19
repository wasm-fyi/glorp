module mem;

fn void* memcpy(void* dst, void* src, usz n) {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

fn void* memset(void* dst, int val, usz n) {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}

fn void* memmove(void* dst, void* src, usz n) {
    char* d = (char*)dst;
    char* s = (char*)src;
    if (d < s) {
        for (usz i = 0; i < n; i++) {
            d[i] = s[i];
        }
    } else if (d > s) {
        for (usz i = n; i > 0; i--) {
            d[i - 1] = s[i - 1];
        }
    }
    return dst;
}

fn ushort read_be16(char* p) {
    return ((ushort)p[0] << 8) | (ushort)p[1];
}

fn uint read_be24(char* p) {
    return ((uint)p[0] << 16) | ((uint)p[1] << 8) | (uint)p[2];
}

fn uint read_be32(char* p) {
    return ((uint)p[0] << 24) | ((uint)p[1] << 16) | ((uint)p[2] << 8) | (uint)p[3];
}

fn void write_be16(char* p, ushort v) {
    p[0] = (char)((v >> 8) & 0xFF);
    p[1] = (char)(v & 0xFF);
}

fn void write_be24(char* p, uint v) {
    p[0] = (char)((v >> 16) & 0xFF);
    p[1] = (char)((v >> 8) & 0xFF);
    p[2] = (char)(v & 0xFF);
}

fn void write_be32(char* p, uint v) {
    p[0] = (char)((v >> 24) & 0xFF);
    p[1] = (char)((v >> 16) & 0xFF);
    p[2] = (char)((v >> 8) & 0xFF);
    p[3] = (char)(v & 0xFF);
}

fn ushort ipv4_checksum(char* hdr, uint len) {
    uint sum = 0;
    for (uint i = 0; i + 1 < len; i += 2) {
        if (i == 10) continue; // skip checksum field
        sum += read_be16(&hdr[i]);
    }
    while ((sum >> 16) != 0) {
        sum = (sum & 0xFFFF) + (sum >> 16);
    }
    return (ushort)(~sum & 0xFFFF);
}

fn ushort flow_hash_ecmp(char* inner_eth, uint inner_len) {
    uint h = 0x811C9DC5;
    if (inner_len < 14) return 49152;
    uint off = 12;
    ushort etype = read_be16(&inner_eth[off]);
    off += 2;
    if (etype == 0x8100 && inner_len >= 18) {
        etype = read_be16(&inner_eth[off + 2]);
        off += 4;
    }
    if (etype == 0x0800 && inner_len >= off + 20) {
        uint src = read_be32(&inner_eth[off + 12]);
        uint dst = read_be32(&inner_eth[off + 16]);
        uint proto = (uint)inner_eth[off + 9];
        uint ihl = ((uint)inner_eth[off] & 0x0F) * 4;
        h = (h ^ src) * 0x01000193;
        h = (h ^ dst) * 0x01000193;
        h = (h ^ proto) * 0x01000193;
        if (inner_len >= off + ihl + 4) {
            uint ports = read_be32(&inner_eth[off + ihl]);
            h = (h ^ ports) * 0x01000193;
        }
    }
    return (ushort)(49152 + (h % 16384));
}

fn ulong simd_hash_bytes(ulong seed, char* buf, uint len) {
    uint[<4>] acc = { (uint)(seed & 0xFFFFFFFF), (uint)(seed >> 32), 0x9E3779B9, 0x85EBCA6B };
    uint[<4>] mul = { 0x01000193, 0x85EBCA6B, 0xC2B2AE35, 0x27D4EB2F };
    uint i = 0;
    while (i + 16 <= len) {
        uint[<4>] v = {
            read_be32(&buf[i]),
            read_be32(&buf[i + 4]),
            read_be32(&buf[i + 8]),
            read_be32(&buf[i + 12])
        };
        acc = (acc ^ v) * mul;
        i += 16;
    }
    ulong h = seed ^ (((ulong)acc[0] << 32) | (ulong)acc[1]) ^ (((ulong)acc[2] << 32) | (ulong)acc[3]);
    while (i < len) {
        h = (h ^ (ulong)buf[i]) * 1099511628211UL;
        i++;
    }
    return h;
}
