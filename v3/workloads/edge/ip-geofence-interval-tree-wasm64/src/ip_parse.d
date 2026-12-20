module ip_parse;

struct IpV6 {
    ulong hi;
    ulong lo;
}

int cmpV6(IpV6 a, IpV6 b) @nogc nothrow pure {
    if (a.hi != b.hi) return a.hi < b.hi ? -1 : 1;
    if (a.lo != b.lo) return a.lo < b.lo ? -1 : 1;
    return 0;
}

IpV6 addOneV6(IpV6 x) @nogc nothrow pure {
    IpV6 r = x;
    r.lo += 1;
    if (r.lo == 0) r.hi += 1;
    return r;
}

IpV6 subOneV6(IpV6 x) @nogc nothrow pure {
    IpV6 r = x;
    if (r.lo == 0) r.hi -= 1;
    r.lo -= 1;
    return r;
}

bool parseIpv4(const(char)[] s, out uint addr) @nogc nothrow pure {
    addr = 0;
    if (s.length == 0) return false;
    uint part = 0;
    int digits = 0;
    int octets = 0;
    foreach (c; s) {
        if (c >= '0' && c <= '9') {
            if (digits > 0 && part == 0) return false; // no leading zeros
            part = part * 10 + (c - '0');
            if (part > 255) return false;
            digits++;
        } else if (c == '.') {
            if (digits == 0 || octets >= 3) return false;
            addr = (addr << 8) | part;
            part = 0;
            digits = 0;
            octets++;
        } else {
            return false;
        }
    }
    if (digits == 0 || octets != 3) return false;
    addr = (addr << 8) | part;
    return true;
}

private int hexVal(char c) @nogc nothrow pure {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

bool parseIpv6(const(char)[] s, out IpV6 addr) @nogc nothrow pure {
    addr = IpV6(0, 0);
    if (s.length < 2) return false;

    ushort[8] groups = 0;
    int count = 0;
    int doubleColonIdx = -1;
    size_t i = 0;

    if (s[0] == ':') {
        if (s.length < 2 || s[1] != ':') return false;
        doubleColonIdx = 0;
        i = 2;
    }

    while (i < s.length) {
        // Check if remaining segment is an embedded IPv4 address (e.g. ::ffff:10.0.0.1)
        bool hasDot = false;
        for (size_t j = i; j < s.length; j++) {
            if (s[j] == ':') break;
            if (s[j] == '.') { hasDot = true; break; }
        }
        if (hasDot) {
            uint v4;
            if (!parseIpv4(s[i .. $], v4)) return false;
            if (count + 2 > 8) return false;
            groups[count++] = cast(ushort)(v4 >> 16);
            groups[count++] = cast(ushort)(v4 & 0xFFFF);
            i = s.length;
            break;
        }

        uint val = 0;
        int digits = 0;
        while (i < s.length && s[i] != ':') {
            int hv = hexVal(s[i]);
            if (hv < 0 || digits >= 4) return false;
            val = (val << 4) | cast(uint)hv;
            digits++;
            i++;
        }
        if (digits == 0 || count >= 8) return false;
        groups[count++] = cast(ushort)val;

        if (i < s.length) {
            // s[i] == ':'
            i++;
            if (i < s.length && s[i] == ':') {
                if (doubleColonIdx >= 0) return false; // only one :: allowed
                doubleColonIdx = count;
                i++;
                if (i == s.length) break;
            } else if (i == s.length) {
                return false; // trailing single ':'
            }
        }
    }

    if (doubleColonIdx >= 0) {
        int zeros = 8 - count;
        if (zeros < 1) return false;
        // Shift groups[doubleColonIdx .. count] right by zeros
        for (int k = count - 1; k >= doubleColonIdx; k--) {
            groups[k + zeros] = groups[k];
        }
        for (int k = 0; k < zeros; k++) {
            groups[doubleColonIdx + k] = 0;
        }
    } else if (count != 8) {
        return false;
    }

    ulong hi = 0;
    ulong lo = 0;
    for (int g = 0; g < 4; g++) {
        hi = (hi << 16) | groups[g];
    }
    for (int g = 4; g < 8; g++) {
        lo = (lo << 16) | groups[g];
    }
    addr = IpV6(hi, lo);
    return true;
}

bool isIpv4Mapped(IpV6 v6, out uint v4) @nogc nothrow pure {
    if (v6.hi == 0 && ((v6.lo >> 32) == 0x0000FFFFUL)) {
        v4 = cast(uint)(v6.lo & 0xFFFFFFFFUL);
        return true;
    }
    v4 = 0;
    return false;
}
