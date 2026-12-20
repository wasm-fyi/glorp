module main;

import sha256_b64url;
import oidc_validator;

extern (C) void* memset(void* dst, int c, size_t n) @nogc nothrow {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

extern (C) void* memcpy(void* dst, const(void)* src, size_t n) @nogc nothrow {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private ulong splitmix64(ref ulong state) @nogc nothrow pure {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private ulong fnv1aU64(ulong h, ulong v) @nogc nothrow pure {
    return (h ^ v) * 1099511628211UL;
}

private __gshared ClientPolicy[6] gClients;

private void initClients() @nogc nothrow {
    gClients[0] = ClientPolicy(
        "edge-web-spa",
        ["https://app.example.com/callback", "https://app.example.com/silent-renew", ""],
        2,
        "openid profile email offline_access",
        false,
        true
    );
    gClients[1] = ClientPolicy(
        "mobile-ios-pkce",
        ["com.example.app:/oauth2redirect", "https://auth.example.com/mobile/cb", ""],
        2,
        "openid profile email phone offline_access",
        false,
        true
    );
    gClients[2] = ClientPolicy(
        "cli-dev-tool",
        ["http://127.0.0.1:8400/cb", "http://[::1]:8400/cb", ""],
        2,
        "openid profile read:api write:api",
        true,
        false
    );
    gClients[3] = ClientPolicy(
        "b2b-partner-portal",
        ["https://partner.acme.io/oidc/cb", "https://staging.acme.io/oidc/cb", "https://eu.acme.io/oidc/cb"],
        3,
        "openid email groups billing:read",
        false,
        true
    );
    gClients[4] = ClientPolicy(
        "analytics-dashboard",
        ["https://metrics.example.org/auth/callback", "", ""],
        1,
        "openid profile metrics:read exports:create",
        false,
        true
    );
    gClients[5] = ClientPolicy(
        "internal-admin",
        ["https://admin.internal.net/sso/done", "", ""],
        1,
        "openid email groups admin:audit",
        false,
        true
    );
}

private bool runKats() @nogc nothrow {
    // 1. RFC 7636 Appendix B official PKCE S256 test vector
    const(char)[] verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";
    const(char)[] expectedChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM";
    if (!isValidPkceVerifier(verifier)) return false;
    ubyte[32] dig;
    sha256(cast(const(ubyte)[])verifier, dig);
    char[43] chal;
    encodeBase64Url32(dig, chal);
    if (!ctEqual(chal[], expectedChallenge)) return false;

    // 2. Valid request succeeds
    AuthRequest okReq = AuthRequest(
        "edge-web-spa",
        "https://app.example.com/callback",
        "openid profile email",
        expectedChallenge,
        verifier,
        "st_0123456789abcdef",
        "st_0123456789abcdef",
        PkceMethod.S256
    );
    auto rOk = validateOidcRequest(gClients[], okReq);
    if (!rOk.valid || rOk.errorMask != ERR_NONE || rOk.scopeCount != 3) return false;

    // 3. Reject fragment in redirect_uri, plain downgrade, missing openid, and scope escalation
    AuthRequest badReq = AuthRequest(
        "edge-web-spa",
        "https://app.example.com/callback#frag",
        "profile admin:audit",
        verifier,
        verifier,
        "st_0123456789abcdef",
        "st_0123456789abcdeg",
        PkceMethod.Plain
    );
    auto rBad = validateOidcRequest(gClients[], badReq);
    if (rBad.valid) return false;
    uint expectedMask = ERR_BAD_REDIRECT | ERR_BAD_SCOPE | ERR_STATE_MISMATCH | ERR_PLAIN_DISALLOWED;
    if ((rBad.errorMask & expectedMask) != expectedMask) return false;

    return true;
}

extern (C) ulong benchmark() @nogc nothrow {
    initClients();
    if (!runKats()) {
        return 0xDEAD0001UL;
    }

    static immutable char[66] UNRESERVED =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~";
    static immutable char[16] HEX = "0123456789abcdef";

    static immutable const(char)[][6] SCOPES = [
        "openid profile email",
        "openid offline_access",
        "openid profile read:api",
        "openid email groups billing:read",
        "profile email",
        "openid email admin:audit"
    ];

    ulong rng = 0x517cc1b727220a95UL;
    ulong acc = 14695981039346656037UL;

    char[96] verBuf;
    char[43] chalBuf;
    char[24] stateBuf;
    char[24] stateRecvBuf;

    for (uint i = 0; i < 250; i++) {
        ulong r1 = splitmix64(rng);
        ulong r2 = splitmix64(rng);
        size_t ci = cast(size_t)(i % gClients.length);
        const ref ClientPolicy pol = gClients[ci];

        size_t vLen = 43 + cast(size_t)(r1 % 50);
        for (size_t k = 0; k < vLen; k++) {
            ulong rv = splitmix64(rng);
            verBuf[k] = UNRESERVED[cast(size_t)(rv % 66)];
        }
        // Inject invalid char in ~5% of verifiers
        if (i % 20 == 7) {
            verBuf[5] = '/';
        }

        ubyte[32] dig;
        sha256(cast(const(ubyte)[])verBuf[0 .. vLen], dig);
        encodeBase64Url32(dig, chalBuf);

        // Tamper challenge in ~10% of cases
        if (i % 10 == 3) {
            chalBuf[12] = (chalBuf[12] == 'A') ? 'B' : 'A';
        }

        for (size_t k = 0; k < 24; k++) {
            ulong rs = splitmix64(rng);
            char c = HEX[cast(size_t)(rs & 0xF)];
            stateBuf[k] = c;
            stateRecvBuf[k] = c;
        }
        if (i % 17 == 5) {
            stateRecvBuf[0] ^= 1;
        }

        const(char)[] redir = pol.redirectUris[cast(size_t)(r2 % pol.redirectCount)];
        if (i % 19 == 2) {
            redir = "https://evil.example.net/callback";
        }

        PkceMethod meth = (i % 13 == 0) ? PkceMethod.Plain : PkceMethod.S256;
        const(char)[] chalSlice = (meth == PkceMethod.Plain) ? verBuf[0 .. vLen] : chalBuf[];

        AuthRequest req = AuthRequest(
            pol.clientId,
            redir,
            SCOPES[cast(size_t)((i + (r2 & 3)) % SCOPES.length)],
            chalSlice,
            verBuf[0 .. vLen],
            stateBuf[],
            stateRecvBuf[],
            meth
        );

        ValidationResult vr = validateOidcRequest(gClients[], req);
        acc = fnv1aU64(acc, vr.valid ? 1UL : 0UL);
        acc = fnv1aU64(acc, vr.errorMask);
        acc = fnv1aU64(acc, vr.scopeCount);
        acc = fnv1aU64(acc, vr.challengeTag);
    }

    return acc;
}
