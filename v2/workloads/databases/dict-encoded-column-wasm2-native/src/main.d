module main;

import dict;
import bitpack;
import query;

@nogc nothrow:

__gshared DictBuilder g_builder;
__gshared StringDict g_regDict;
__gshared StringDict g_epDict;
__gshared PackedCodeVec g_regPacked;
__gshared PackedCodeVec g_epPacked;
__gshared uint[MAX_ROWS] g_regCodes;
__gshared uint[MAX_ROWS] g_epCodes;
__gshared uint[MAX_ROWS] g_sel1;
__gshared uint[MAX_ROWS] g_sel2;

ulong fnv64(ulong h, ulong v)
{
    h ^= v;
    return h * 0x0000_0100_0000_01b3UL;
}

uint xorshift32(uint* s)
{
    uint x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return x;
}

void writeUIntDec(ubyte* buf, uint* pos, uint val)
{
    ubyte[10] tmp = void;
    uint n = 0;
    if (val == 0)
    {
        buf[(*pos)++] = '0';
        return;
    }
    while (val > 0)
    {
        tmp[n++] = cast(ubyte) ('0' + (val % 10));
        val /= 10;
    }
    while (n > 0)
    {
        buf[(*pos)++] = tmp[--n];
    }
}

void appendLit(ubyte* buf, uint* pos, const(char)* lit, uint len)
{
    for (uint i = 0; i < len; i++)
    {
        buf[(*pos)++] = cast(ubyte) lit[i];
    }
}

void buildDatasets()
{
    static immutable const(char)*[12] REGIONS = [
        "us-east-1a  ", "us-east-1b  ", "us-west-2a  ", "us-west-2b  ",
        "eu-central-1", "eu-west-1a  ", "ap-south-1a ", "ap-east-1a  ",
        "us-central-1", "ca-central-1", "sa-east-1a  ", "eu-north-1a "
    ];
    static immutable uint[12] REG_LENS = [10, 10, 10, 10, 12, 10, 11, 10, 12, 12, 10, 11];

    static immutable const(char)*[16] SERVICES = [
        "auth", "billing", "catalog", "delivery", "events", "fraud", "gateway", "health",
        "inventory", "jobs", "ledger", "metrics", "orders", "payments", "search", "users"
    ];
    static immutable uint[16] SVC_LENS = [4, 7, 7, 8, 6, 5, 7, 6, 9, 4, 6, 7, 6, 8, 6, 5];

    static immutable const(char)*[6] ACTIONS = ["get", "list", "create", "update", "verify", "export"];
    static immutable uint[6] ACT_LENS = [3, 4, 6, 6, 6, 6];

    ubyte[64] tmp = void;
    uint rng = 0xA11CE551;

    // 1. Build region dictionary-encoded column
    initBuilder(&g_builder);
    for (uint r = 0; r < MAX_ROWS; r++)
    {
        uint v = xorshift32(&rng);
        uint idx = ((v & 3) == 0) ? (v & 3) : (v % 12);
        const(ubyte)* ptr = cast(const(ubyte)*) REGIONS[idx];
        g_builder.rowRawIds[r] = internRaw(&g_builder, ptr, REG_LENS[idx]);
    }
    finalizeSortedDict(&g_builder, MAX_ROWS, &g_regDict, g_regCodes.ptr);
    packCodes(g_regCodes.ptr, MAX_ROWS, g_regDict.numEntries, &g_regPacked);

    // 2. Build endpoint dictionary-encoded column (~192 unique structured paths)
    initBuilder(&g_builder);
    for (uint r = 0; r < MAX_ROWS; r++)
    {
        uint v = xorshift32(&rng);
        uint ver = (v % 5 == 0) ? 2 : 1;
        uint svc = (v >> 3) & 15;
        uint act = (v >> 7) % 6;
        uint shard = (v >> 11) % 3;

        uint pos = 0;
        appendLit(tmp.ptr, &pos, "/api/v", 6);
        writeUIntDec(tmp.ptr, &pos, ver);
        tmp[pos++] = '/';
        appendLit(tmp.ptr, &pos, SERVICES[svc], SVC_LENS[svc]);
        tmp[pos++] = '/';
        appendLit(tmp.ptr, &pos, ACTIONS[act], ACT_LENS[act]);
        if (shard > 0)
        {
            appendLit(tmp.ptr, &pos, "?s=", 3);
            writeUIntDec(tmp.ptr, &pos, shard);
        }
        g_builder.rowRawIds[r] = internRaw(&g_builder, tmp.ptr, pos);
    }
    finalizeSortedDict(&g_builder, MAX_ROWS, &g_epDict, g_epCodes.ptr);
    packCodes(g_epCodes.ptr, MAX_ROWS, g_epDict.numEntries, &g_epPacked);
}

extern (C) ulong benchmark()
{
    buildDatasets();

    ulong h = 0xcbf29ce484222325UL;
    h = fnv64(h, cast(ulong) g_regDict.numEntries);
    h = fnv64(h, cast(ulong) g_epDict.numEntries);
    h = fnv64(h, cast(ulong) g_regPacked.bitWidth);
    h = fnv64(h, cast(ulong) g_epPacked.bitWidth);

    // Verify sorted dictionary invariant & order-preserving codes
    for (uint i = 1; i < g_epDict.numEntries; i++)
    {
        uint offA = g_epDict.offsets[i - 1];
        uint lenA = g_epDict.offsets[i] - offA;
        uint offB = g_epDict.offsets[i];
        uint lenB = g_epDict.offsets[i + 1] - offB;
        if (compareBytes(&g_epDict.blob[offA], lenA, &g_epDict.blob[offB], lenB) >= 0)
        {
            return 0xDEAD0001UL + i;
        }
    }

    // Verify bit-packed code round-trip
    for (uint r = 0; r < MAX_ROWS; r++)
    {
        if (unpackCodeAt(&g_regPacked, r) != g_regCodes[r]) return 0xDEAD0010UL + r;
        if (unpackCodeAt(&g_epPacked, r) != g_epCodes[r]) return 0xDEAD0020UL + r;
    }

    // Rewrite prefix predicate "us-" on region column
    uint regLo = 0, regHi = 0;
    const(ubyte)* pfx = cast(const(ubyte)*) "us-".ptr;
    prefixBounds(&g_regDict, pfx, 3, &regLo, &regHi);

    // Rewrite range predicate ["/api/v1/billing", "/api/v1/orders~"] on endpoint column
    const(ubyte)* loKey = cast(const(ubyte)*) "/api/v1/billing".ptr;
    const(ubyte)* hiKey = cast(const(ubyte)*) "/api/v1/orders~".ptr;
    uint epLo = lowerBound(&g_epDict, loKey, 15);
    uint epHi = upperBound(&g_epDict, hiKey, 15);

    h = fnv64(h, (cast(ulong) regLo << 32) | regHi);
    h = fnv64(h, (cast(ulong) epLo << 32) | epHi);

    // Scan compressed region codes -> sel1, then filter sel1 on compressed endpoint codes -> sel2
    uint c1 = scanCodeRange(&g_regPacked, regLo, regHi, g_sel1.ptr);
    uint c2 = filterSelectionByCodeRange(&g_epPacked, g_sel1.ptr, c1, epLo, epHi, g_sel2.ptr);

    // Reference eager check directly against unpacked string dictionary
    uint refCount = 0;
    for (uint r = 0; r < MAX_ROWS; r++)
    {
        uint rc = g_regCodes[r];
        uint ro = g_regDict.offsets[rc];
        uint rl = g_regDict.offsets[rc + 1] - ro;
        uint ec = g_epCodes[r];
        uint eo = g_epDict.offsets[ec];
        uint el = g_epDict.offsets[ec + 1] - eo;

        bool regOk = startsWith(&g_regDict.blob[ro], rl, pfx, 3);
        bool epOk = compareBytes(&g_epDict.blob[eo], el, loKey, 15) >= 0 &&
                    compareBytes(&g_epDict.blob[eo], el, hiKey, 15) <= 0;
        if (regOk && epOk)
        {
            if (refCount >= c2 || g_sel2[refCount] != r) return 0xDEAD0030UL + r;
            refCount++;
        }
    }
    if (refCount != c2) return 0xDEAD0040UL + refCount;

    h = fnv64(h, cast(ulong) c1);
    h = fnv64(h, cast(ulong) c2);
    h = lateMaterializeAndHash(&g_regDict, &g_regPacked, &g_epDict, &g_epPacked, g_sel2.ptr, c2, h);

    return h;
}
