#include "csp_eval.hpp"
#include "csp_parser.hpp"
#include "csp_types.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

static bool verify_csp3_semantics() {
    CspPolicySet set;
    // Policy 1 has duplicate script-src (first wins!), plus strict-dynamic + nonce + base-uri
    parse_csp_header(
        "default-src 'self'; "
        "script-src 'nonce-abc123' 'strict-dynamic' https://ignored.example.com 'unsafe-inline'; "
        "script-src *; "
        "connect-src https://api.edge.net/v2/ wss://stream.edge.net:8443; "
        "object-src 'none'",
        false,
        set
    );
    // Policy 2 intersects Policy 1 (narrower connect-src + upgrade-insecure-requests)
    parse_csp_header(
        "default-src 'none'; "
        "script-src 'nonce-abc123' 'strict-dynamic'; "
        "connect-src https://*.edge.net/v2/ wss://*.edge.net:*; "
        "upgrade-insecure-requests",
        false,
        set
    );

    UrlParts doc{StrView("https"), StrView("app.edge.net"), StrView("/"), 443};

    // 1. Parser-inserted script with matching nonce passes both policies
    ResourceRequest r1;
    r1.directive = DirectiveKind::ScriptSrcElem;
    r1.doc_origin = doc;
    r1.target = {StrView("https"), StrView("cdn.other.org"), StrView("/app.js"), 443};
    r1.nonce = StrView("abc123");
    r1.is_parser_inserted = true;
    if (!evaluate_policy_set(set, r1).allowed) return false;

    // 2. Host allowlist ignored when 'strict-dynamic' is active for parser-inserted script without nonce
    ResourceRequest r2 = r1;
    r2.target = {StrView("https"), StrView("ignored.example.com"), StrView("/x.js"), 443};
    r2.nonce = StrView();
    if (evaluate_policy_set(set, r2).allowed) return false;

    // 3. Inline script without nonce blocked because 'strict-dynamic' disables 'unsafe-inline'
    ResourceRequest r3;
    r3.directive = DirectiveKind::ScriptSrcElem;
    r3.doc_origin = doc;
    r3.is_inline = true;
    if (evaluate_policy_set(set, r3).allowed) return false;

    // 4. connect-src path prefix '/v2/' matches '/v2/users' but NOT '/v1/users'
    ResourceRequest r4;
    r4.directive = DirectiveKind::ConnectSrc;
    r4.doc_origin = doc;
    r4.target = {StrView("https"), StrView("api.edge.net"), StrView("/v2/users"), 443};
    if (!evaluate_policy_set(set, r4).allowed) return false;

    ResourceRequest r5 = r4;
    r5.target.path = StrView("/v1/users");
    if (evaluate_policy_set(set, r5).allowed) return false;

    // 5. upgrade-insecure-requests upgrades http://api.edge.net/v2/items -> https://...:443
    ResourceRequest r6 = r4;
    r6.target = {StrView("http"), StrView("api.edge.net"), StrView("/v2/items"), 80};
    EvalResult er6 = evaluate_policy_set(set, r6);
    if (!er6.allowed || !er6.upgraded_scheme) return false;

    // 6. base-uri is absent in both policies and does NOT fall back to default-src 'none'
    ResourceRequest r7;
    r7.directive = DirectiveKind::BaseUri;
    r7.doc_origin = doc;
    r7.target = {StrView("https"), StrView("app.edge.net"), StrView("/base/"), 443};
    if (!evaluate_policy_set(set, r7).allowed) return false;

    // 7. object-src 'none' blocks plugins
    ResourceRequest r8;
    r8.directive = DirectiveKind::ObjectSrc;
    r8.doc_origin = doc;
    r8.target = {StrView("https"), StrView("app.edge.net"), StrView("/x.swf"), 443};
    if (evaluate_policy_set(set, r8).allowed) return false;

    return true;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    if (!verify_csp3_semantics()) {
        return 0xDEAD0001ULL;
    }

    static const char* const kEnforceSuites[] = {
        ("default-src 'self'; script-src 'self' 'nonce-edgeN0nc3' https://cdn.cloudflare.net/ajax/libs/; style-src 'self' 'unsafe-inline'; connect-src 'self' https://*.api.example.com wss://*.api.example.com:8443; img-src 'self' data: https:; object-src 'none', "
         "default-src 'none'; script-src 'self' 'nonce-edgeN0nc3' https://*.cloudflare.net/; style-src 'self' 'unsafe-inline'; connect-src 'self' https://v2.api.example.com/rpc/ wss://rt.api.example.com:8443; img-src 'self' data: https://img.example.com/"),

        "default-src 'none'; script-src 'nonce-s3cr3t' 'strict-dynamic' 'sha256-47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU='; connect-src 'self' https://telemetry.example.com/ingest; img-src 'self' blob: data:; frame-ancestors 'self'; base-uri 'self'",

        "default-src https:; script-src 'self' 'unsafe-eval' https://scripts.partner.io:8443/bundle.js; connect-src http://legacy.partner.io https://api.partner.io; upgrade-insecure-requests; form-action 'self' https://auth.partner.io/callback",

        "default-src 'self'; script-src 'self' 'nonce-edgeN0nc3'; script-src 'unsafe-inline' *; connect-src https://*.services.internal:*; worker-src 'self' blob:"
    };

    static const char* const kReportOnlySuites[] = {
        "default-src 'none'; script-src 'nonce-edgeN0nc3' 'strict-dynamic'; connect-src https://v2.api.example.com/rpc/; object-src 'none'",
        "default-src 'self'; script-src 'nonce-s3cr3t' 'strict-dynamic'; img-src 'self'"
    };

    static const UrlParts kOrigins[] = {
        {StrView("https"), StrView("www.example.com"), StrView("/"), 443},
        {StrView("https"), StrView("app.partner.io"), StrView("/dashboard"), 443},
        {StrView("http"), StrView("legacy.partner.io"), StrView("/home"), 80},
    };

    static const ResourceRequest kRequests[] = {
        {DirectiveKind::ScriptSrcElem, {}, {StrView("https"), StrView("www.example.com"), StrView("/static/main.js"), 443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::ScriptSrcElem, {}, {StrView("https"), StrView("cdn.cloudflare.net"), StrView("/ajax/libs/pkg.min.js"), 443}, StrView("edgeN0nc3"), StrView(), false, true, false},
        {DirectiveKind::ScriptSrcElem, {}, {StrView("https"), StrView("cdn.cloudflare.net"), StrView("/ajax/libs/pkg.min.js"), 443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::ScriptSrcElem, {}, {StrView("https"), StrView("cdn.cloudflare.net"), StrView("/other/bad.js"), 443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::ScriptSrcElem, {}, {StrView("https"), StrView("dynamic.chunk.net"), StrView("/chunk.js"), 443}, StrView(), StrView(), false, false, false},
        {DirectiveKind::ScriptSrcElem, {}, {}, StrView("s3cr3t"), StrView(), true, true, false},
        {DirectiveKind::ScriptSrcElem, {}, {}, StrView("wrong"), StrView("47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="), true, true, false},
        {DirectiveKind::ScriptSrcElem, {}, {}, StrView(), StrView(), true, true, false},
        {DirectiveKind::ScriptSrc,     {}, {}, StrView(), StrView(), false, true, true},
        {DirectiveKind::ConnectSrc,    {}, {StrView("https"), StrView("v2.api.example.com"), StrView("/rpc/query"), 443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::ConnectSrc,    {}, {StrView("https"), StrView("v2.api.example.com"), StrView("/admin/drop"), 443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::ConnectSrc,    {}, {StrView("wss"), StrView("rt.api.example.com"), StrView("/ws"), 8443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::ConnectSrc,    {}, {StrView("http"), StrView("api.partner.io"), StrView("/v1/ping"), 80}, StrView(), StrView(), false, true, false},
        {DirectiveKind::ConnectSrc,    {}, {StrView("https"), StrView("telemetry.example.com"), StrView("/ingest"), 443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::ConnectSrc,    {}, {StrView("https"), StrView("telemetry.example.com"), StrView("/ingest/extra"), 443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::ImgSrc,        {}, {StrView("data"), StrView(), StrView(), 0}, StrView(), StrView(), false, true, false},
        {DirectiveKind::ImgSrc,        {}, {StrView("https"), StrView("img.example.com"), StrView("/logo.webp"), 443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::StyleSrc,      {}, {}, StrView(), StrView(), true, true, false},
        {DirectiveKind::WorkerSrc,     {}, {StrView("blob"), StrView(), StrView(), 0}, StrView(), StrView(), false, true, false},
        {DirectiveKind::ObjectSrc,     {}, {StrView("https"), StrView("www.example.com"), StrView("/flash.swf"), 443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::FrameAncestors,{}, {StrView("https"), StrView("www.example.com"), StrView("/"), 443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::BaseUri,       {}, {StrView("https"), StrView("evil.org"), StrView("/"), 443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::FormAction,    {}, {StrView("https"), StrView("auth.partner.io"), StrView("/callback"), 443}, StrView(), StrView(), false, true, false},
        {DirectiveKind::ScriptSrcElem, {}, {StrView("https"), StrView("scripts.partner.io"), StrView("/bundle.js"), 8443}, StrView(), StrView(), false, true, false},
    };

    XXH64_state_t* xxh = XXH64_createState();
    XXH64_reset(xxh, 0x435350335F5631ULL);

    for (size_t s = 0; s < 4; s++) {
        CspPolicySet set;
        parse_csp_header(kEnforceSuites[s], false, set);
        parse_csp_header(kReportOnlySuites[s & 1u], true, set);

        uint32_t pol_cnt = static_cast<uint32_t>(set.policies.count);
        XXH64_update(xxh, &pol_cnt, sizeof(pol_cnt));

        for (size_t o = 0; o < 3; o++) {
            for (size_t r = 0; r < sizeof(kRequests) / sizeof(kRequests[0]); r++) {
                ResourceRequest req = kRequests[r];
                req.doc_origin = kOrigins[o];
                EvalResult res = evaluate_policy_set(set, req);
                uint32_t packed =
                    (res.allowed ? 1u : 0u) |
                    (res.upgraded_scheme ? 2u : 0u) |
                    (static_cast<uint32_t>(res.effective_dir_mask) << 8) |
                    (static_cast<uint32_t>(res.enforce_violations & 0xFu) << 16) |
                    (static_cast<uint32_t>(res.report_violations & 0xFu) << 20);
                XXH64_update(xxh, &packed, sizeof(packed));
            }
        }
    }

    uint64_t digest = XXH64_digest(xxh);
    XXH64_freeState(xxh);
    return digest;
}
