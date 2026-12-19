module main;

import etag;
import http_date;
import precondition;

nothrow @nogc extern(C):

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

private ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong fnv1a64_u64(ulong h, ulong v) {
    h = fnv1a64_u32(h, cast(uint)(v & 0xFFFF_FFFFu));
    return fnv1a64_u32(h, cast(uint)(v >> 32));
}

private bool verifyRfc9110Vectors() {
    // All 3 RFC 9110 §5.6.7 date formats representing Sun Nov 6 08:49:37 1994 GMT = 784111777
    static immutable char* d1 = "Sun, 06 Nov 1994 08:49:37 GMT";
    static immutable char* d2 = "Sunday, 06-Nov-94 08:49:37 GMT";
    static immutable char* d3 = "Sun Nov  6 08:49:37 1994";

    HttpDate hd1 = parseHttpDate(d1, 29);
    HttpDate hd2 = parseHttpDate(d2, 30);
    HttpDate hd3 = parseHttpDate(d3, 24);
    if (!hd1.valid || !hd2.valid || !hd3.valid) return false;
    if (hd1.epochSeconds != 784111777L || hd2.epochSeconds != 784111777L || hd3.epochSeconds != 784111777L) {
        return false;
    }

    // Weak vs strong ETag parsing (case-sensitive W/)
    static immutable char* badWeak = "w/\"abc\"";
    if (parseSingleETag(badWeak, 7).valid) return false;

    static immutable char* strongStr = "\"v42\"";
    static immutable char* weakStr = "W/\"v42\"";
    EntityTag strongTag = parseSingleETag(strongStr, 5);
    EntityTag weakTag = parseSingleETag(weakStr, 7);
    if (!strongTag.valid || strongTag.weak || !weakTag.valid || !weakTag.weak) return false;
    if (etagStrongCompare(&strongTag, &weakTag)) return false;
    if (!etagWeakCompare(&strongTag, &weakTag)) return false;

    // Precedence check: If-Match overrides If-Unmodified-Since
    ResourceState res;
    res.exists = true;
    res.etag = strongTag;
    res.hasLastModified = true;
    res.lastModifiedEpoch = 1700000000L;

    ConditionalHeaders hdr;
    memset(&hdr, 0, ConditionalHeaders.sizeof);
    hdr.ifMatch = "\"v42\"";
    hdr.ifMatchLen = 5;
    hdr.ifUnmodifiedSince = "Sun, 06 Nov 1994 08:49:37 GMT"; // older than lastModified, but MUST be ignored!
    hdr.ifUnmodifiedSinceLen = 29;
    if (evaluatePreconditions(HttpMethod.PUT, &res, &hdr).status != PrecondStatus.PROCEED_200) return false;

    // Weak ETag fails If-Match -> 412
    hdr.ifMatch = "W/\"v42\"";
    hdr.ifMatchLen = 7;
    if (evaluatePreconditions(HttpMethod.PUT, &res, &hdr).status != PrecondStatus.PRECOND_FAILED_412) return false;

    // If-None-Match overrides If-Modified-Since
    memset(&hdr, 0, ConditionalHeaders.sizeof);
    hdr.ifNoneMatch = "\"other\"";
    hdr.ifNoneMatchLen = 7;
    hdr.ifModifiedSince = "Wed, 21 Oct 2037 07:28:00 GMT"; // newer than lastModified, ignored because INM present!
    hdr.ifModifiedSinceLen = 29;
    if (evaluatePreconditions(HttpMethod.GET, &res, &hdr).status != PrecondStatus.PROCEED_200) return false;

    // If-None-Match match on PUT -> 412; on GET -> 304
    hdr.ifNoneMatch = "W/\"v42\"";
    hdr.ifNoneMatchLen = 7;
    if (evaluatePreconditions(HttpMethod.GET, &res, &hdr).status != PrecondStatus.NOT_MODIFIED_304) return false;
    if (evaluatePreconditions(HttpMethod.PUT, &res, &hdr).status != PrecondStatus.PRECOND_FAILED_412) return false;

    // If-Range with weak ETag must fall back to 200 (not 206)
    memset(&hdr, 0, ConditionalHeaders.sizeof);
    hdr.hasRange = true;
    hdr.ifRange = "W/\"v42\"";
    hdr.ifRangeLen = 7;
    if (evaluatePreconditions(HttpMethod.GET, &res, &hdr).status != PrecondStatus.PROCEED_200) return false;

    return true;
}

export ulong benchmark() {
    if (!verifyRfc9110Vectors()) {
        return 0xDEAD_0001UL;
    }

    ResourceState[4] resources;
    // 0: strong ETag + recent timestamp
    resources[0].exists = true;
    resources[0].etag = parseSingleETag("\"r88-strong\"", 12);
    resources[0].hasLastModified = true;
    resources[0].lastModifiedEpoch = 1750000000L;

    // 1: weak ETag + older timestamp
    resources[1].exists = true;
    resources[1].etag = parseSingleETag("W/\"r88-strong\"", 14);
    resources[1].hasLastModified = true;
    resources[1].lastModifiedEpoch = 1700000000L;

    // 2: comma-containing ETag
    resources[2].exists = true;
    resources[2].etag = parseSingleETag("\"shard,1,eu\"", 12);
    resources[2].hasLastModified = true;
    resources[2].lastModifiedEpoch = 1750000000L;

    // 3: non-existent resource (404 / new PUT target)
    resources[3].exists = false;
    resources[3].etag.valid = false;
    resources[3].hasLastModified = false;
    resources[3].lastModifiedEpoch = 0;

    struct CaseSpec {
        string im;
        string inm;
        string ims;
        string ius;
        string ir;
        bool hasRange;
    }

    static immutable CaseSpec[14] cases = [
        CaseSpec(null, null, null, null, null, false),
        CaseSpec("\"r88-strong\"", null, null, null, null, false),
        CaseSpec("W/\"r88-strong\"", null, null, null, null, false),
        CaseSpec("\"other\", \"shard,1,eu\", \"r88-strong\"", null, null, null, null, false),
        CaseSpec("*", null, null, null, null, false),
        CaseSpec(null, "*", null, null, null, false),
        CaseSpec(null, "W/\"r88-strong\", \"v0\"", "Wed, 21 Oct 2037 07:28:00 GMT", null, null, false),
        CaseSpec(null, "\"miss\"", "Fri, 14 Jun 2024 00:00:00 GMT", null, null, false),
        CaseSpec(null, null, "Mon, 16 Jun 2025 12:00:00 GMT", null, null, false),
        CaseSpec(null, null, "Sunday, 06-Nov-94 08:49:37 GMT", null, null, false),
        CaseSpec(null, null, "not-a-valid-http-date", "Sun Nov  6 08:49:37 1994", null, false),
        CaseSpec(null, null, null, "Mon, 16 Jun 2025 12:00:00 GMT", null, false),
        CaseSpec(null, null, null, null, "\"r88-strong\"", true),
        CaseSpec(null, null, null, null, "W/\"r88-strong\"", true),
    ];

    static immutable HttpMethod[6] methods = [
        HttpMethod.GET, HttpMethod.HEAD, HttpMethod.PUT,
        HttpMethod.POST, HttpMethod.DELETE, HttpMethod.PATCH,
    ];

    ulong h = 14695981039346656037UL;

    for (uint round = 0; round < 16; round++) {
        for (uint r = 0; r < 4; r++) {
            for (uint c = 0; c < 14; c++) {
                ConditionalHeaders hdr;
                hdr.ifMatch = cases[c].im.ptr;
                hdr.ifMatchLen = cases[c].im.length;
                hdr.ifNoneMatch = cases[c].inm.ptr;
                hdr.ifNoneMatchLen = cases[c].inm.length;
                hdr.ifModifiedSince = cases[c].ims.ptr;
                hdr.ifModifiedSinceLen = cases[c].ims.length;
                hdr.ifUnmodifiedSince = cases[c].ius.ptr;
                hdr.ifUnmodifiedSinceLen = cases[c].ius.length;
                hdr.ifRange = cases[c].ir.ptr;
                hdr.ifRangeLen = cases[c].ir.length;
                hdr.hasRange = cases[c].hasRange;

                for (uint m = 0; m < 6; m++) {
                    EvalTrace tr = evaluatePreconditions(methods[m], &resources[r], &hdr);
                    uint packed = cast(uint)tr.status |
                                  (cast(uint)tr.stepHit << 12) |
                                  (cast(uint)tr.parsedListCount << 16) |
                                  (cast(uint)tr.weakFlags << 24);
                    h = fnv1a64_u32(h, packed);
                    h = fnv1a64_u64(h, cast(ulong)tr.parsedDateEpoch);
                }
            }
        }
    }

    return h;
}
