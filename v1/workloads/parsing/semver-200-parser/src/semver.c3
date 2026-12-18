module semver;

const usz MAX_PRERELEASE = 8;

struct PreToken {
    ulong num;
    char* ptr;
    uint len;
    bool is_num;
}

struct SemVer {
    uint major;
    uint minor;
    uint patch;
    PreToken[MAX_PRERELEASE] pre;
    usz pre_len;
    char* build_ptr;
    usz build_len;
}

fn bool is_digit(char c) @inline {
    return c >= '0' && c <= '9';
}

fn bool is_ident_char(char c) @inline {
    return (c >= '0' && c <= '9') ||
           (c >= 'a' && c <= 'z') ||
           (c >= 'A' && c <= 'Z') ||
           c == '-';
}

fn bool parse_uint_strict(char* buf, usz len, usz* pos, uint* out_val) {
    usz p = *pos;
    if (p >= len || !is_digit(buf[p])) return false;
    if (buf[p] == '0') {
        if (p + 1 < len && is_digit(buf[p + 1])) return false; // no leading zeros
        *pos = p + 1;
        *out_val = 0;
        return true;
    }
    ulong val = 0;
    while (p < len && is_digit(buf[p])) {
        val = val * 10 + (ulong)(buf[p] - '0');
        if (val > 0x7fffffff) return false;
        p++;
    }
    *pos = p;
    *out_val = (uint)val;
    return true;
}

fn int cmp_bytes(char* a, usz alen, char* b, usz blen) {
    usz minlen = alen < blen ? alen : blen;
    for (usz i = 0; i < minlen; i++) {
        if (a[i] < b[i]) return -1;
        if (a[i] > b[i]) return 1;
    }
    if (alen < blen) return -1;
    if (alen > blen) return 1;
    return 0;
}

fn bool parse_prerelease_list(char* buf, usz len, usz* pos, PreToken* out_pre, usz* out_len) {
    usz p = *pos;
    usz count = 0;
    while (true) {
        if (p >= len || count >= MAX_PRERELEASE) return false;
        usz start = p;
        bool all_digits = true;
        while (p < len && is_ident_char(buf[p])) {
            if (!is_digit(buf[p])) all_digits = false;
            p++;
        }
        usz tlen = p - start;
        if (tlen == 0) return false;

        PreToken tok;
        tok.ptr = buf + start;
        tok.len = (uint)tlen;
        tok.is_num = all_digits;
        tok.num = 0;

        if (all_digits) {
            if (tlen > 1 && buf[start] == '0') return false; // SemVer 2.0.0: numeric pre-id must not have leading zero
            ulong val = 0;
            for (usz i = 0; i < tlen; i++) {
                if (val > 0x0fffffffffffffff) return false;
                val = val * 10 + (ulong)(buf[start + i] - '0');
            }
            tok.num = val;
        }
        out_pre[count++] = tok;

        if (p < len && buf[p] == '.') {
            p++;
            continue;
        }
        break;
    }
    *pos = p;
    *out_len = count;
    return true;
}

fn bool parse_build_list(char* buf, usz len, usz* pos, char** out_ptr, usz* out_len) {
    usz p = *pos;
    usz start = p;
    while (true) {
        if (p >= len) return false;
        usz seg_start = p;
        while (p < len && is_ident_char(buf[p])) p++;
        if (p == seg_start) return false;
        if (p < len && buf[p] == '.') {
            p++;
            continue;
        }
        break;
    }
    *pos = p;
    *out_ptr = buf + start;
    *out_len = p - start;
    return true;
}

fn bool parse_semver(char* buf, usz len, SemVer* out) {
    usz pos = 0;
    uint maj = 0;
    uint min = 0;
    uint pat = 0;
    if (!parse_uint_strict(buf, len, &pos, &maj)) return false;
    if (pos >= len || buf[pos] != '.') return false;
    pos++;
    if (!parse_uint_strict(buf, len, &pos, &min)) return false;
    if (pos >= len || buf[pos] != '.') return false;
    pos++;
    if (!parse_uint_strict(buf, len, &pos, &pat)) return false;

    out.major = maj;
    out.minor = min;
    out.patch = pat;
    out.pre_len = 0;
    out.build_ptr = null;
    out.build_len = 0;

    if (pos < len && buf[pos] == '-') {
        pos++;
        if (!parse_prerelease_list(buf, len, &pos, &out.pre[0], &out.pre_len)) return false;
    }
    if (pos < len && buf[pos] == '+') {
        pos++;
        if (!parse_build_list(buf, len, &pos, &out.build_ptr, &out.build_len)) return false;
    }
    return pos == len;
}

fn int compare_semver(SemVer* a, SemVer* b) {
    if (a.major != b.major) return a.major < b.major ? -1 : 1;
    if (a.minor != b.minor) return a.minor < b.minor ? -1 : 1;
    if (a.patch != b.patch) return a.patch < b.patch ? -1 : 1;

    // A normal version has higher precedence than a pre-release version
    if (a.pre_len == 0 && b.pre_len == 0) return 0;
    if (a.pre_len == 0) return 1;
    if (b.pre_len == 0) return -1;

    usz n = a.pre_len < b.pre_len ? a.pre_len : b.pre_len;
    for (usz i = 0; i < n; i++) {
        PreToken* pa = &a.pre[i];
        PreToken* pb = &b.pre[i];
        if (pa.is_num && pb.is_num) {
            if (pa.num != pb.num) return pa.num < pb.num ? -1 : 1;
        } else if (pa.is_num != pb.is_num) {
            // Numeric identifiers always have lower precedence than non-numeric identifiers
            return pa.is_num ? -1 : 1;
        } else {
            int c = cmp_bytes(pa.ptr, pa.len, pb.ptr, pb.len);
            if (c != 0) return c;
        }
    }
    if (a.pre_len != b.pre_len) return a.pre_len < b.pre_len ? -1 : 1;
    return 0;
}
