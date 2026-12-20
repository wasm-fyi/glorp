module geofence;

import ip_parse;

enum uint FLAG_NONE       = 0;
enum uint FLAG_VPN        = 1 << 0;
enum uint FLAG_TOR        = 1 << 1;
enum uint FLAG_DATACENTER = 1 << 2;
enum uint FLAG_PROXY      = 1 << 3;
enum uint FLAG_MOBILE     = 1 << 4;

struct GeoMeta {
    ushort countryCode; // 2-byte ISO 3166-1 alpha-2 packed: (c0 << 8) | c1
    ushort flags;
    uint asn;
}

ushort packCountry(char a, char b) @nogc nothrow pure {
    return cast(ushort)((cast(ushort)a << 8) | cast(ushort)b);
}

struct V4Rule {
    uint start;
    uint end;
    ubyte prefixLen;
    GeoMeta meta;
}

struct V4Interval {
    uint start;
    uint end;
    GeoMeta meta;
}

struct V6Rule {
    IpV6 start;
    IpV6 end;
    ubyte prefixLen;
    GeoMeta meta;
}

struct V6Interval {
    IpV6 start;
    IpV6 end;
    GeoMeta meta;
}

enum size_t MAX_V4_RULES     = 384;
enum size_t MAX_V4_INTERVALS = 1024;
enum size_t MAX_V6_RULES     = 192;
enum size_t MAX_V6_INTERVALS = 512;

struct GeoTable {
    V4Rule[MAX_V4_RULES] v4Rules;
    size_t v4RuleCount;
    V4Interval[MAX_V4_INTERVALS] v4Table;
    size_t v4Count;

    V6Rule[MAX_V6_RULES] v6Rules;
    size_t v6RuleCount;
    V6Interval[MAX_V6_INTERVALS] v6Table;
    size_t v6Count;
}

bool addV4Cidr(ref GeoTable tbl, const(char)[] cidr, GeoMeta meta) @nogc nothrow pure {
    if (tbl.v4RuleCount >= MAX_V4_RULES) return false;
    size_t slash = cidr.length;
    for (size_t i = 0; i < cidr.length; i++) {
        if (cidr[i] == '/') { slash = i; break; }
    }
    uint ip;
    if (!parseIpv4(cidr[0 .. slash], ip)) return false;
    uint pfx = 32;
    if (slash < cidr.length) {
        pfx = 0;
        if (slash + 1 >= cidr.length) return false;
        for (size_t i = slash + 1; i < cidr.length; i++) {
            char c = cidr[i];
            if (c < '0' || c > '9') return false;
            pfx = pfx * 10 + (c - '0');
            if (pfx > 32) return false;
        }
    }
    uint mask = (pfx == 0) ? 0u : (~0u << (32 - pfx));
    uint start = ip & mask;
    uint end = start | ~mask;
    tbl.v4Rules[tbl.v4RuleCount++] = V4Rule(start, end, cast(ubyte)pfx, meta);
    return true;
}

bool addV4Range(ref GeoTable tbl, uint start, uint end, ubyte pfx, GeoMeta meta) @nogc nothrow pure {
    if (tbl.v4RuleCount >= MAX_V4_RULES || start > end) return false;
    tbl.v4Rules[tbl.v4RuleCount++] = V4Rule(start, end, pfx, meta);
    return true;
}

bool addV6Cidr(ref GeoTable tbl, const(char)[] cidr, GeoMeta meta) @nogc nothrow pure {
    if (tbl.v6RuleCount >= MAX_V6_RULES) return false;
    size_t slash = cidr.length;
    for (size_t i = 0; i < cidr.length; i++) {
        if (cidr[i] == '/') { slash = i; break; }
    }
    IpV6 ip;
    if (!parseIpv6(cidr[0 .. slash], ip)) return false;
    uint pfx = 128;
    if (slash < cidr.length) {
        pfx = 0;
        if (slash + 1 >= cidr.length) return false;
        for (size_t i = slash + 1; i < cidr.length; i++) {
            char c = cidr[i];
            if (c < '0' || c > '9') return false;
            pfx = pfx * 10 + (c - '0');
            if (pfx > 128) return false;
        }
    }
    ulong maskHi = (pfx == 0) ? 0UL : (pfx >= 64 ? ~0UL : (~0UL << (64 - pfx)));
    ulong maskLo = (pfx <= 64) ? 0UL : (pfx == 128 ? ~0UL : (~0UL << (128 - pfx)));
    IpV6 start = IpV6(ip.hi & maskHi, ip.lo & maskLo);
    IpV6 end   = IpV6(start.hi | ~maskHi, start.lo | ~maskLo);
    tbl.v6Rules[tbl.v6RuleCount++] = V6Rule(start, end, cast(ubyte)pfx, meta);
    return true;
}

bool addV6Range(ref GeoTable tbl, IpV6 start, IpV6 end, ubyte pfx, GeoMeta meta) @nogc nothrow pure {
    if (tbl.v6RuleCount >= MAX_V6_RULES || cmpV6(start, end) > 0) return false;
    tbl.v6Rules[tbl.v6RuleCount++] = V6Rule(start, end, pfx, meta);
    return true;
}

private void sortV4Rules(V4Rule[] rules) @nogc nothrow pure {
    // Insertion sort by (start asc, prefixLen asc, end desc) so broader prefixes come before narrower
    for (size_t i = 1; i < rules.length; i++) {
        V4Rule key = rules[i];
        size_t j = i;
        while (j > 0) {
            V4Rule prev = rules[j - 1];
            bool swap = (prev.start > key.start) ||
                        (prev.start == key.start && prev.prefixLen > key.prefixLen);
            if (!swap) break;
            rules[j] = prev;
            j--;
        }
        rules[j] = key;
    }
}

/// Flatten overlapping/nested CIDRs into a strictly non-overlapping sorted [start, end, meta] table
/// using longest-prefix-wins semantics via boundary sweep.
void buildV4Index(ref GeoTable tbl) @nogc nothrow pure {
    tbl.v4Count = 0;
    if (tbl.v4RuleCount == 0) return;

    // Sort rules by prefixLen asc (most specific last) or resolve intervals with sweep points
    sortV4Rules(tbl.v4Rules[0 .. tbl.v4RuleCount]);

    // Collect boundary endpoints: rule.start and (rule.end + 1 if < uint.max)
    // Use stack-friendly static buffer in GeoTable-like sweep: max 2*MAX_V4_RULES endpoints
    ulong[MAX_V4_RULES * 2] pts;
    size_t ptCount = 0;
    for (size_t i = 0; i < tbl.v4RuleCount; i++) {
        pts[ptCount++] = cast(ulong)tbl.v4Rules[i].start;
        pts[ptCount++] = cast(ulong)tbl.v4Rules[i].end + 1UL;
    }
    // Shell sort boundary points
    for (size_t gap = ptCount / 2; gap > 0; gap /= 2) {
        for (size_t i = gap; i < ptCount; i++) {
            ulong v = pts[i];
            size_t j = i;
            while (j >= gap && pts[j - gap] > v) {
                pts[j] = pts[j - gap];
                j -= gap;
            }
            pts[j] = v;
        }
    }
    // Deduplicate
    size_t uniq = 0;
    for (size_t i = 0; i < ptCount; i++) {
        if (uniq == 0 || pts[i] != pts[uniq - 1]) {
            pts[uniq++] = pts[i];
        }
    }

    for (size_t k = 0; k + 1 < uniq; k++) {
        ulong segStart = pts[k];
        ulong segEnd = pts[k + 1] - 1UL;
        if (segStart > segEnd || segStart > 0xFFFFFFFFUL) continue;
        uint s32 = cast(uint)segStart;
        uint e32 = cast(uint)segEnd;

        // Find highest-specificity matching rule for [s32, e32]
        int bestPfx = -1;
        GeoMeta bestMeta;
        for (size_t r = 0; r < tbl.v4RuleCount; r++) {
            if (tbl.v4Rules[r].start > s32) break;
            if (tbl.v4Rules[r].end >= e32) {
                if (cast(int)tbl.v4Rules[r].prefixLen >= bestPfx) {
                    bestPfx = tbl.v4Rules[r].prefixLen;
                    bestMeta = tbl.v4Rules[r].meta;
                }
            }
        }
        if (bestPfx >= 0) {
            if (tbl.v4Count > 0 &&
                cast(ulong)tbl.v4Table[tbl.v4Count - 1].end + 1UL == segStart &&
                tbl.v4Table[tbl.v4Count - 1].meta.countryCode == bestMeta.countryCode &&
                tbl.v4Table[tbl.v4Count - 1].meta.asn == bestMeta.asn &&
                tbl.v4Table[tbl.v4Count - 1].meta.flags == bestMeta.flags) {
                tbl.v4Table[tbl.v4Count - 1].end = e32;
            } else if (tbl.v4Count < MAX_V4_INTERVALS) {
                tbl.v4Table[tbl.v4Count++] = V4Interval(s32, e32, bestMeta);
            }
        }
    }
}

private void sortV6Rules(V6Rule[] rules) @nogc nothrow pure {
    for (size_t i = 1; i < rules.length; i++) {
        V6Rule key = rules[i];
        size_t j = i;
        while (j > 0) {
            V6Rule prev = rules[j - 1];
            int c = cmpV6(prev.start, key.start);
            bool swap = (c > 0) || (c == 0 && prev.prefixLen > key.prefixLen);
            if (!swap) break;
            rules[j] = prev;
            j--;
        }
        rules[j] = key;
    }
}

void buildV6Index(ref GeoTable tbl) @nogc nothrow pure {
    tbl.v6Count = 0;
    if (tbl.v6RuleCount == 0) return;
    sortV6Rules(tbl.v6Rules[0 .. tbl.v6RuleCount]);

    // Half-open / inclusive boundary sweep using (IpV6 point, isEnd)
    struct Bound6 { IpV6 addr; bool isAfterEnd; }
    Bound6[MAX_V6_RULES * 2] pts;
    size_t ptCount = 0;
    for (size_t i = 0; i < tbl.v6RuleCount; i++) {
        pts[ptCount++] = Bound6(tbl.v6Rules[i].start, false);
        if (tbl.v6Rules[i].end.hi == ~0UL && tbl.v6Rules[i].end.lo == ~0UL) {
            pts[ptCount++] = Bound6(tbl.v6Rules[i].end, true);
        } else {
            pts[ptCount++] = Bound6(addOneV6(tbl.v6Rules[i].end), false);
        }
    }
    for (size_t gap = ptCount / 2; gap > 0; gap /= 2) {
        for (size_t i = gap; i < ptCount; i++) {
            Bound6 v = pts[i];
            size_t j = i;
            while (j >= gap) {
                int c = cmpV6(pts[j - gap].addr, v.addr);
                if (c < 0 || (c == 0 && (pts[j - gap].isAfterEnd <= v.isAfterEnd))) break;
                pts[j] = pts[j - gap];
                j -= gap;
            }
            pts[j] = v;
        }
    }
    size_t uniq = 0;
    for (size_t i = 0; i < ptCount; i++) {
        if (uniq == 0 || cmpV6(pts[i].addr, pts[uniq - 1].addr) != 0 ||
            pts[i].isAfterEnd != pts[uniq - 1].isAfterEnd) {
            pts[uniq++] = pts[i];
        }
    }

    for (size_t k = 0; k + 1 < uniq; k++) {
        if (pts[k].isAfterEnd) continue;
        IpV6 segStart = pts[k].addr;
        IpV6 segEnd = pts[k + 1].isAfterEnd ? pts[k + 1].addr : subOneV6(pts[k + 1].addr);
        if (cmpV6(segStart, segEnd) > 0) continue;

        int bestPfx = -1;
        GeoMeta bestMeta;
        for (size_t r = 0; r < tbl.v6RuleCount; r++) {
            if (cmpV6(tbl.v6Rules[r].start, segStart) > 0) break;
            if (cmpV6(tbl.v6Rules[r].end, segEnd) >= 0) {
                if (cast(int)tbl.v6Rules[r].prefixLen >= bestPfx) {
                    bestPfx = tbl.v6Rules[r].prefixLen;
                    bestMeta = tbl.v6Rules[r].meta;
                }
            }
        }
        if (bestPfx >= 0 && tbl.v6Count < MAX_V6_INTERVALS) {
            tbl.v6Table[tbl.v6Count++] = V6Interval(segStart, segEnd, bestMeta);
        }
    }
}

bool lookupV4(const ref GeoTable tbl, uint ip, out GeoMeta meta) @nogc nothrow pure {
    meta = GeoMeta(packCountry('Z', 'Z'), 0, 0);
    if (tbl.v4Count == 0) return false;
    size_t lo = 0;
    size_t hi = tbl.v4Count;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        if (tbl.v4Table[mid].start <= ip) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    if (lo == 0) return false;
    const ref V4Interval iv = tbl.v4Table[lo - 1];
    if (ip >= iv.start && ip <= iv.end) {
        meta = iv.meta;
        return true;
    }
    return false;
}

bool lookupV6(const ref GeoTable tbl, IpV6 ip, out GeoMeta meta) @nogc nothrow pure {
    uint mappedV4;
    if (isIpv4Mapped(ip, mappedV4)) {
        return lookupV4(tbl, mappedV4, meta);
    }
    meta = GeoMeta(packCountry('Z', 'Z'), 0, 0);
    if (tbl.v6Count == 0) return false;
    size_t lo = 0;
    size_t hi = tbl.v6Count;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        if (cmpV6(tbl.v6Table[mid].start, ip) <= 0) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    if (lo == 0) return false;
    const ref V6Interval iv = tbl.v6Table[lo - 1];
    if (cmpV6(ip, iv.start) >= 0 && cmpV6(ip, iv.end) <= 0) {
        meta = iv.meta;
        return true;
    }
    return false;
}
