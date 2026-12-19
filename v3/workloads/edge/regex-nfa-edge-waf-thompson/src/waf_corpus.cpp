#include "waf.hpp"

static const WafRule WAF_RULES[] = {
    {0, "sqli-union-select", "(?:union[ \\t]+(?:all[ \\t]+)?select|select[ \\t]+.+[ \\t]+from)", true},
    {1, "sqli-tautology", "(?:'[ \\t]*or[ \\t]*'?[0-9a-z]+'?[ \\t]*=[ \\t]*'?[0-9a-z]+)", true},
    {2, "xss-script-tag", "<[ \\t]*/?[ \\t]*script[^>]*>", true},
    {3, "xss-event-handler", "(?:on(?:error|load|click|mouseover)|javascript:)[ \\t]*=", true},
    {4, "lfi-path-traversal", "(?:\\.\\./|\\.\\.\\\\|%2e%2e%2f|%2e%2e/){2,3}", true},
    {5, "rce-cmd-injection", "(?:;|\\|\\||&&)[ \\t]*(?:cat|sh|bash|curl|wget|nc)[ \\t]+", true},
    {6, "ssrf-metadata-ip", "169\\.254\\.169\\.254/latest/meta-data", false},
    {7, "redos-evil-guard", "aaaa(?:a+)+b", false},
};

uint32_t get_waf_rules(const WafRule **out_rules) {
    *out_rules = WAF_RULES;
    return (uint32_t)(sizeof(WAF_RULES) / sizeof(WAF_RULES[0]));
}

static const char *HTTP_REQS[] = {
    "GET /api/v3/products?category=edge&limit=50 HTTP/1.1\r\nHost: api.example.com\r\nUser-Agent: Mozilla/5.0\r\n\r\n",
    "POST /api/v3/auth/token HTTP/1.1\r\nHost: auth.example.com\r\nUser-Agent: glorp-client/3.0\r\n\r\n{\"grant\":\"client_credentials\"}",
    "GET /search?q=1'%20OR%20'1'='1&sort=asc HTTP/1.1\r\nHost: shop.example.com\r\nUser-Agent: sqlmap/1.8\r\n\r\n",
    "GET /items?id=42%20UNION%20ALL%20SELECT%20username,password%20FROM%20accounts-- HTTP/1.1\r\nHost: shop.example.com\r\nUser-Agent: curl/8.4\r\n\r\n",
    "POST /comments HTTP/1.1\r\nHost: blog.example.com\r\nUser-Agent: Chrome/131.0\r\n\r\nbody=<script src=https://evil.test/x.js></script>",
    "GET /profile?bio=hello&cb=onerror=alert(1) HTTP/1.1\r\nHost: app.example.com\r\nUser-Agent: Chrome/131.0\r\n\r\n",
    "GET /static/../../../etc/passwd HTTP/1.1\r\nHost: cdn.example.com\r\nUser-Agent: Go-http-client/2.0\r\n\r\n",
    "GET /assets/%2e%2e%2f%2e%2e/etc/shadow HTTP/1.1\r\nHost: cdn.example.com\r\nUser-Agent: python-requests/2.31\r\n\r\n",
    "POST /webhook HTTP/1.1\r\nHost: hooks.example.com\r\nUser-Agent: curl/8.0\r\n\r\nhost=127.0.0.1; cat /etc/passwd",
    "GET /proxy?url=http://169.254.169.254/latest/meta-data/iam HTTP/1.1\r\nHost: gw.example.com\r\nUser-Agent: wget/1.21\r\n\r\n",
    "GET /healthz HTTP/1.1\r\nHost: edge.example.com\r\nUser-Agent: kube-probe/1.30\r\n\r\n",
    "POST /stress/redos HTTP/1.1\r\nHost: waf.example.com\r\nUser-Agent: redos-probe\r\n\r\npayload=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaac",
    "POST /stress/redos-hit HTTP/1.1\r\nHost: waf.example.com\r\nUser-Agent: redos-probe\r\n\r\npayload=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab",
    "GET /docs/markdown?section=tables&align=center HTTP/1.1\r\nHost: docs.example.com\r\nUser-Agent: Firefox/134.0\r\n\r\n",
};

static const uint32_t HTTP_REQ_LENS[] = {
    sizeof("GET /api/v3/products?category=edge&limit=50 HTTP/1.1\r\nHost: api.example.com\r\nUser-Agent: Mozilla/5.0\r\n\r\n") - 1,
    sizeof("POST /api/v3/auth/token HTTP/1.1\r\nHost: auth.example.com\r\nUser-Agent: glorp-client/3.0\r\n\r\n{\"grant\":\"client_credentials\"}") - 1,
    sizeof("GET /search?q=1'%20OR%20'1'='1&sort=asc HTTP/1.1\r\nHost: shop.example.com\r\nUser-Agent: sqlmap/1.8\r\n\r\n") - 1,
    sizeof("GET /items?id=42%20UNION%20ALL%20SELECT%20username,password%20FROM%20accounts-- HTTP/1.1\r\nHost: shop.example.com\r\nUser-Agent: curl/8.4\r\n\r\n") - 1,
    sizeof("POST /comments HTTP/1.1\r\nHost: blog.example.com\r\nUser-Agent: Chrome/131.0\r\n\r\nbody=<script src=https://evil.test/x.js></script>") - 1,
    sizeof("GET /profile?bio=hello&cb=onerror=alert(1) HTTP/1.1\r\nHost: app.example.com\r\nUser-Agent: Chrome/131.0\r\n\r\n") - 1,
    sizeof("GET /static/../../../etc/passwd HTTP/1.1\r\nHost: cdn.example.com\r\nUser-Agent: Go-http-client/2.0\r\n\r\n") - 1,
    sizeof("GET /assets/%2e%2e%2f%2e%2e/etc/shadow HTTP/1.1\r\nHost: cdn.example.com\r\nUser-Agent: python-requests/2.31\r\n\r\n") - 1,
    sizeof("POST /webhook HTTP/1.1\r\nHost: hooks.example.com\r\nUser-Agent: curl/8.0\r\n\r\nhost=127.0.0.1; cat /etc/passwd") - 1,
    sizeof("GET /proxy?url=http://169.254.169.254/latest/meta-data/iam HTTP/1.1\r\nHost: gw.example.com\r\nUser-Agent: wget/1.21\r\n\r\n") - 1,
    sizeof("GET /healthz HTTP/1.1\r\nHost: edge.example.com\r\nUser-Agent: kube-probe/1.30\r\n\r\n") - 1,
    sizeof("POST /stress/redos HTTP/1.1\r\nHost: waf.example.com\r\nUser-Agent: redos-probe\r\n\r\npayload=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaac") - 1,
    sizeof("POST /stress/redos-hit HTTP/1.1\r\nHost: waf.example.com\r\nUser-Agent: redos-probe\r\n\r\npayload=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab") - 1,
    sizeof("GET /docs/markdown?section=tables&align=center HTTP/1.1\r\nHost: docs.example.com\r\nUser-Agent: Firefox/134.0\r\n\r\n") - 1,
};

uint32_t get_http_corpus(const char ***out_reqs, const uint32_t **out_lens) {
    *out_reqs = HTTP_REQS;
    *out_lens = HTTP_REQ_LENS;
    return (uint32_t)(sizeof(HTTP_REQS) / sizeof(HTTP_REQS[0]));
}
