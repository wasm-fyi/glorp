module mem;

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}

fn void put_be16(char* p, ushort v) @inline {
    p[0] = (char)((v >> 8) & 0xFF);
    p[1] = (char)(v & 0xFF);
}

fn void put_be32(char* p, uint v) @inline {
    p[0] = (char)((v >> 24) & 0xFF);
    p[1] = (char)((v >> 16) & 0xFF);
    p[2] = (char)((v >> 8) & 0xFF);
    p[3] = (char)(v & 0xFF);
}

fn void put_be64(char* p, ulong v) @inline {
    p[0] = (char)((v >> 56) & 0xFF);
    p[1] = (char)((v >> 48) & 0xFF);
    p[2] = (char)((v >> 40) & 0xFF);
    p[3] = (char)((v >> 32) & 0xFF);
    p[4] = (char)((v >> 24) & 0xFF);
    p[5] = (char)((v >> 16) & 0xFF);
    p[6] = (char)((v >> 8) & 0xFF);
    p[7] = (char)(v & 0xFF);
}

fn ushort get_be16(char* p) @inline {
    return ((ushort)p[0] << 8) | (ushort)p[1];
}

fn uint get_be32(char* p) @inline {
    return ((uint)p[0] << 24) | ((uint)p[1] << 16) | ((uint)p[2] << 8) | (uint)p[3];
}

fn ulong get_be64(char* p) @inline {
    return ((ulong)p[0] << 56) | ((ulong)p[1] << 48) | ((ulong)p[2] << 40) | ((ulong)p[3] << 32) |
           ((ulong)p[4] << 24) | ((ulong)p[5] << 16) | ((ulong)p[6] << 8) | (ulong)p[7];
}
