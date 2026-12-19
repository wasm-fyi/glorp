#include "sanitizer.hpp"

static const char DOC_API_GUIDE[] =
"# Edge Gateway Routing & Rate Policy\n\n"
"Welcome to the **v3 Edge API** documentation. Use <kbd>Ctrl</kbd>+<kbd>K</kbd> to search.\n\n"
"## Route Precedence Matrix\n\n"
"| Priority | Matcher | Action | Timeout (ms) | Status |\n"
"| :--- | :--- | :---: | ---: | :--- |\n"
"| 10 | `/api/v3/auth/*` | `enforce_dpop` | 150 | Active |\n"
"| 20 | `/graphql` | `waf_thompson` | 500 | Active |\n"
"| 30 | `/cdn-cgi/*` | ~~legacy_proxy~~ | 50 | Deprecated |\n\n"
"### Verification Checklist\n\n"
"- [x] Validate `Strict-Transport-Security` header\n"
"- [x] Normalize canonical `@target-uri` before signing\n"
"- [ ] Enable PQ hybrid key exchange on regional PoPs\n\n"
"```json\n"
"{\n"
"  \"policy\": \"strict-allowlist\",\n"
"  \"max_nesting\": 18,\n"
"  \"schemes\": [\"https\", \"http\", \"mailto\"]\n"
"}\n"
"```\n";

static const char DOC_XSS_HOSTILE[] =
"# Untrusted User Comment\n\n"
"Hello! Check out [my safe link](https://example.com/docs?q=1&v=2) and "
"[bad js](javascript:alert(document.cookie)) or [obfuscated](&#106;&#97;vascript:alert(1)).\n\n"
"Also try [vbscript](  VbScRiPt:msgbox(1)) and [html data](data:text/html,<script>evil()</script>).\n\n"
"Inline raw HTML probes: <script>fetch('https://evil.test')</script> "
"<img src=\"x\" onerror=\"alert(1)\"> <iframe src=\"https://evil.test\"></iframe> "
"and allowed <mark>highlighted</mark> text with H<sub>2</sub>O and 2<sup>10</sup>.\n\n"
"![safe img](https://cdn.example.net/logo.png) and ![svg xss](data:image/svg+xml,<svg onload=alert(1)>)\n\n"
"<div onclick=\"steal()\">\n"
"Raw HTML block should be stripped completely!\n"
"</div>\n";

static const char DOC_DEEP_NESTING[] =
"# Deeply Nested Quote Stress\n\n"
"> Level 1\n"
"> > Level 2\n"
"> > > Level 3\n"
"> > > > Level 4\n"
"> > > > > Level 5\n"
"> > > > > > Level 6\n"
"> > > > > > > Level 7\n"
"> > > > > > > > Level 8\n"
"> > > > > > > > > Level 9\n"
"> > > > > > > > > > Level 10\n"
"> > > > > > > > > > > Level 11\n"
"> > > > > > > > > > > > Level 12 (exceeds cap=10 -> exception recovery!)\n\n"
"- Outer item\n"
"  - Nested 1\n"
"    - Nested 2\n"
"      - Nested 3\n"
"        - Nested 4\n"
"          - Nested 5\n"
"            - Nested 6\n"
"              - Nested 7\n"
"                - Nested 8\n"
"                  - Nested 9 (also tests depth guard)\n\n"
"Trailing paragraph after exception recovery stays intact: **100% deterministic**.\n";

static const char DOC_CHANGELOG[] =
"# Release Notes v3.4.0\n\n"
"See https://status.example.org/incidents/2026-12 for full postmortem.\n\n"
"1. Upgraded `md4c` GFM parser with **strict** URI scheme validation.\n"
"2. Added `rel=\"noopener noreferrer nofollow\"` to external links.\n"
"3. Preserved code fence language tags like ```rust and ```cpp-20 while rejecting `<script>`.\n\n"
"```rust\n"
"pub fn verify_digest(hdr: &[u8], expected: &[u8; 32]) -> bool {\n"
"    hdr.len() > 0 && hdr[0] == expected[0]\n"
"}\n"
"```\n\n"
"| Component | Latency p50 | Latency p99 | Memory |\n"
"| :--- | ---: | ---: | ---: |\n"
"| Lexer + Block | 14 us | 42 us | 32 KiB |\n"
"| Sanitizer | 8 us | 21 us | 16 KiB |\n";

static const CorpusDoc CORPUS[] = {
    {"api_guide", DOC_API_GUIDE, (uint32_t)(sizeof(DOC_API_GUIDE) - 1)},
    {"xss_hostile", DOC_XSS_HOSTILE, (uint32_t)(sizeof(DOC_XSS_HOSTILE) - 1)},
    {"deep_nesting", DOC_DEEP_NESTING, (uint32_t)(sizeof(DOC_DEEP_NESTING) - 1)},
    {"changelog", DOC_CHANGELOG, (uint32_t)(sizeof(DOC_CHANGELOG) - 1)},
};

uint32_t get_corpus_docs(const CorpusDoc **out_docs) {
    *out_docs = CORPUS;
    return (uint32_t)(sizeof(CORPUS) / sizeof(CORPUS[0]));
}
