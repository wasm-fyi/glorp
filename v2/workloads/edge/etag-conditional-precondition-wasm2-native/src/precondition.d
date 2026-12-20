module precondition;

import etag;
import http_date;

nothrow @nogc extern(C):

enum HttpMethod : ubyte {
    GET = 0,
    HEAD = 1,
    PUT = 2,
    POST = 3,
    DELETE = 4,
    PATCH = 5,
}

enum PrecondStatus : ushort {
    PROCEED_200 = 200,
    PARTIAL_206 = 206,
    NOT_MODIFIED_304 = 304,
    PRECOND_FAILED_412 = 412,
}

struct ResourceState {
    bool exists;
    EntityTag etag;
    bool hasLastModified;
    long lastModifiedEpoch;
}

struct ConditionalHeaders {
    const(char)* ifMatch;
    size_t ifMatchLen;
    const(char)* ifNoneMatch;
    size_t ifNoneMatchLen;
    const(char)* ifModifiedSince;
    size_t ifModifiedSinceLen;
    const(char)* ifUnmodifiedSince;
    size_t ifUnmodifiedSinceLen;
    const(char)* ifRange;
    size_t ifRangeLen;
    bool hasRange;
}

struct EvalTrace {
    PrecondStatus status;
    ubyte stepHit;
    ubyte parsedListCount;
    ubyte weakFlags;
    long parsedDateEpoch;
}

private bool isSafeReadMethod(HttpMethod m) {
    return m == HttpMethod.GET || m == HttpMethod.HEAD;
}

private bool isQuotedETagCandidate(const(char)* s, size_t len) {
    if (s is null || len < 2) return false;
    size_t i = 0;
    while (i < len && (s[i] == ' ' || s[i] == '\t')) i++;
    if (i >= len) return false;
    if (s[i] == '"') return true;
    if (i + 2 < len && s[i] == 'W' && s[i + 1] == '/' && s[i + 2] == '"') return true;
    return false;
}

/// Evaluates RFC 9110 §13.2.2 Conditional Request Precedence FSM.
EvalTrace evaluatePreconditions(
    HttpMethod method,
    const ResourceState* res,
    const ConditionalHeaders* hdr
) {
    EvalTrace trace;
    trace.status = PrecondStatus.PROCEED_200;
    trace.stepHit = 0;
    trace.parsedListCount = 0;
    trace.weakFlags = res.etag.weak ? 1 : 0;
    trace.parsedDateEpoch = 0;

    // Step 1: If-Match (strong comparison)
    if (hdr.ifMatch !is null && hdr.ifMatchLen > 0) {
        ETagList imList = parseETagList(hdr.ifMatch, hdr.ifMatchLen);
        trace.parsedListCount += cast(ubyte)imList.count;
        if (!etagListMatches(&imList, &res.etag, res.exists, true)) {
            trace.status = PrecondStatus.PRECOND_FAILED_412;
            trace.stepHit = 1;
            return trace;
        }
    } else if (hdr.ifUnmodifiedSince !is null && hdr.ifUnmodifiedSinceLen > 0) {
        // Step 2: If-Unmodified-Since (only evaluated when If-Match is absent)
        HttpDate ius = parseHttpDate(hdr.ifUnmodifiedSince, hdr.ifUnmodifiedSinceLen);
        if (ius.valid) {
            trace.parsedDateEpoch = ius.epochSeconds;
            if (res.exists && res.hasLastModified && res.lastModifiedEpoch > ius.epochSeconds) {
                trace.status = PrecondStatus.PRECOND_FAILED_412;
                trace.stepHit = 2;
                return trace;
            }
        }
    }

    // Step 3: If-None-Match (weak comparison)
    if (hdr.ifNoneMatch !is null && hdr.ifNoneMatchLen > 0) {
        ETagList inmList = parseETagList(hdr.ifNoneMatch, hdr.ifNoneMatchLen);
        trace.parsedListCount += cast(ubyte)inmList.count;
        if (etagListMatches(&inmList, &res.etag, res.exists, false)) {
            trace.stepHit = 3;
            trace.status = isSafeReadMethod(method)
                ? PrecondStatus.NOT_MODIFIED_304
                : PrecondStatus.PRECOND_FAILED_412;
            return trace;
        }
    } else if (isSafeReadMethod(method) && hdr.ifModifiedSince !is null && hdr.ifModifiedSinceLen > 0) {
        // Step 4: If-Modified-Since (only for GET/HEAD when If-None-Match is absent)
        HttpDate ims = parseHttpDate(hdr.ifModifiedSince, hdr.ifModifiedSinceLen);
        if (ims.valid) {
            trace.parsedDateEpoch = ims.epochSeconds;
            if (res.exists && res.hasLastModified && res.lastModifiedEpoch <= ims.epochSeconds) {
                trace.status = PrecondStatus.NOT_MODIFIED_304;
                trace.stepHit = 4;
                return trace;
            }
        }
    }

    // Step 5: If-Range / Range negotiation for GET/HEAD
    if (hdr.hasRange && isSafeReadMethod(method)) {
        if (hdr.ifRange !is null && hdr.ifRangeLen > 0) {
            if (isQuotedETagCandidate(hdr.ifRange, hdr.ifRangeLen)) {
                EntityTag irTag = parseSingleETag(hdr.ifRange, hdr.ifRangeLen);
                // RFC 9110 §13.1.5: If-Range MUST use strong comparison
                if (res.exists && etagStrongCompare(&irTag, &res.etag)) {
                    trace.status = PrecondStatus.PARTIAL_206;
                    trace.stepHit = 5;
                    return trace;
                }
            } else {
                HttpDate irDate = parseHttpDate(hdr.ifRange, hdr.ifRangeLen);
                if (irDate.valid) {
                    trace.parsedDateEpoch = irDate.epochSeconds;
                    if (res.exists && res.hasLastModified && res.lastModifiedEpoch == irDate.epochSeconds) {
                        trace.status = PrecondStatus.PARTIAL_206;
                        trace.stepHit = 5;
                        return trace;
                    }
                }
            }
            trace.status = PrecondStatus.PROCEED_200;
            trace.stepHit = 6;
            return trace;
        }
        trace.status = PrecondStatus.PARTIAL_206;
        trace.stepHit = 5;
        return trace;
    }

    trace.status = PrecondStatus.PROCEED_200;
    trace.stepHit = 7;
    return trace;
}
