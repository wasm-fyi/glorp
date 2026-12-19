module oidc_validator;

import sha256_b64url;

enum uint ERR_NONE             = 0;
enum uint ERR_UNKNOWN_CLIENT   = 1 << 0;
enum uint ERR_BAD_VERIFIER     = 1 << 1;
enum uint ERR_CHALLENGE_MISMATCH = 1 << 2;
enum uint ERR_PLAIN_DISALLOWED = 1 << 3;
enum uint ERR_BAD_REDIRECT     = 1 << 4;
enum uint ERR_BAD_SCOPE        = 1 << 5;
enum uint ERR_MISSING_OPENID   = 1 << 6;
enum uint ERR_STATE_MISMATCH   = 1 << 7;

enum PkceMethod : ubyte {
    S256 = 0,
    Plain = 1,
}

struct ClientPolicy {
    const(char)[] clientId;
    const(char)[][3] redirectUris;
    size_t redirectCount;
    const(char)[] allowedScopes; // space-delimited
    bool allowPlainPkce;
    bool requireOpenId;
}

struct AuthRequest {
    const(char)[] clientId;
    const(char)[] redirectUri;
    const(char)[] requestedScopes;
    const(char)[] codeChallenge;
    const(char)[] codeVerifier;
    const(char)[] expectedState;
    const(char)[] actualState;
    PkceMethod method;
}

struct ValidationResult {
    bool valid;
    uint errorMask;
    uint scopeCount;
    ulong challengeTag;
}

private bool strEq(const(char)[] a, const(char)[] b) @nogc nothrow pure {
    if (a.length != b.length) return false;
    for (size_t i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

private bool hasUriFragmentOrTraversal(const(char)[] uri) @nogc nothrow pure {
    for (size_t i = 0; i < uri.length; i++) {
        if (uri[i] == '#') return true;
        if (i + 1 < uri.length && uri[i] == '.' && uri[i + 1] == '.') {
            bool leftSlash = (i == 0 || uri[i - 1] == '/');
            bool rightSlash = (i + 2 == uri.length || uri[i + 2] == '/');
            if (leftSlash && rightSlash) return true;
        }
    }
    return false;
}

bool matchExactRedirectUri(const ref ClientPolicy pol, const(char)[] uri) @nogc nothrow pure {
    if (uri.length == 0 || hasUriFragmentOrTraversal(uri)) return false;
    for (size_t i = 0; i < pol.redirectCount; i++) {
        if (strEq(pol.redirectUris[i], uri)) return true;
    }
    return false;
}

/// Validates that every space-delimited token in `requested` exists in `allowed`,
/// has no duplicates, and contains `openid` if `requireOpenId` is set.
bool validateScopes(const(char)[] allowed, const(char)[] requested,
                    bool requireOpenId, out uint count, out bool hasOpenId) @nogc nothrow pure {
    count = 0;
    hasOpenId = false;
    if (requested.length == 0) return false;

    const(char)[][16] seen;
    size_t i = 0;
    while (i < requested.length) {
        if (requested[i] == ' ') return false; // strict single-space RFC 6749 §3.3
        size_t start = i;
        while (i < requested.length && requested[i] != ' ') {
            char c = requested[i];
            if (c < 0x21 || c > 0x7E || c == '"' || c == '\\') return false;
            i++;
        }
        const(char)[] tok = requested[start .. i];
        if (tok.length == 0 || count >= 16) return false;

        // Check duplicate
        for (uint k = 0; k < count; k++) {
            if (strEq(seen[k], tok)) return false;
        }
        seen[count++] = tok;

        if (strEq(tok, "openid")) hasOpenId = true;

        // Check membership in allowed space-delimited list
        bool found = false;
        size_t a = 0;
        while (a < allowed.length) {
            while (a < allowed.length && allowed[a] == ' ') a++;
            size_t aStart = a;
            while (a < allowed.length && allowed[a] != ' ') a++;
            if (a > aStart && strEq(allowed[aStart .. a], tok)) {
                found = true;
                break;
            }
        }
        if (!found) return false;

        if (i < requested.length) {
            i++; // consume single space
            if (i == requested.length) return false; // trailing space disallowed
        }
    }
    return !requireOpenId || hasOpenId;
}

ValidationResult validateOidcRequest(const(ClientPolicy)[] clients, const ref AuthRequest req) @nogc nothrow pure {
    ValidationResult res = ValidationResult(false, ERR_NONE, 0, 0);

    int clientIdx = -1;
    for (int i = 0; i < cast(int)clients.length; i++) {
        if (strEq(clients[i].clientId, req.clientId)) {
            clientIdx = i;
            break;
        }
    }
    if (clientIdx < 0) {
        res.errorMask |= ERR_UNKNOWN_CLIENT;
        return res;
    }

    const ref ClientPolicy pol = clients[clientIdx];

    if (!matchExactRedirectUri(pol, req.redirectUri)) {
        res.errorMask |= ERR_BAD_REDIRECT;
    }

    if (req.expectedState.length < 16 || !ctEqual(req.expectedState, req.actualState)) {
        res.errorMask |= ERR_STATE_MISMATCH;
    }

    uint scopeCnt = 0;
    bool hasOpenId = false;
    if (!validateScopes(pol.allowedScopes, req.requestedScopes, false, scopeCnt, hasOpenId)) {
        res.errorMask |= ERR_BAD_SCOPE;
    } else if (pol.requireOpenId && !hasOpenId) {
        res.errorMask |= ERR_MISSING_OPENID;
    }
    res.scopeCount = scopeCnt;

    if (!isValidPkceVerifier(req.codeVerifier)) {
        res.errorMask |= ERR_BAD_VERIFIER;
    } else if (req.method == PkceMethod.Plain) {
        if (!pol.allowPlainPkce) {
            res.errorMask |= ERR_PLAIN_DISALLOWED;
        } else if (!ctEqual(req.codeVerifier, req.codeChallenge)) {
            res.errorMask |= ERR_CHALLENGE_MISMATCH;
        }
    } else {
        ubyte[32] digest;
        sha256(cast(const(ubyte)[])req.codeVerifier, digest);
        char[43] computed;
        encodeBase64Url32(digest, computed);
        if (!ctEqual(computed[], req.codeChallenge)) {
            res.errorMask |= ERR_CHALLENGE_MISMATCH;
        }
        ulong tag = 0;
        for (int k = 0; k < 8; k++) {
            tag = (tag << 8) | digest[k];
        }
        res.challengeTag = tag;
    }

    res.valid = (res.errorMask == ERR_NONE);
    return res;
}
