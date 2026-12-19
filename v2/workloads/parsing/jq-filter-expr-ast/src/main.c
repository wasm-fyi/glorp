#include "jq.h"
#include "xxhash.h"

static const char *SAMPLE_JSON =
"{"
"  \"cluster\": \"us-west-2a\","
"  \"epoch\": 42,"
"  \"services\": ["
"    {\"name\": \"auth\", \"healthy\": true, \"latency_ms\": 12.5, \"port\": \"8443\", \"tags\": [\"tls\", \"edge\"], \"meta\": {\"owner\": \"sec\", \"tier\": 1}},"
"    {\"name\": \"billing\", \"healthy\": false, \"latency_ms\": 240.0, \"port\": \"bad\", \"tags\": [\"pci\", \"core\"], \"meta\": {\"owner\": \"fin\", \"error\": \"timeout\"}},"
"    {\"name\": \"search\", \"healthy\": true, \"latency_ms\": 34.2, \"port\": \"9200\", \"tags\": [\"index\", \"simd\"], \"meta\": {\"owner\": \"data\", \"tier\": 2}},"
"    {\"name\": \"ingest\", \"healthy\": true, \"latency_ms\": 18.8, \"port\": \"8080\", \"tags\": [\"kafka\"], \"meta\": {\"owner\": \"stream\", \"tier\": 1}}"
"  ],"
"  \"limits\": {\"max_conn\": 4096, \"retry\": 3}"
"}";

static const char *JQ_QUERIES[] = {
    ".services[] | select(.healthy and .latency_ms < 50) | { (.name): .meta.tier, tags: [.tags[] | ascii_upcase?] }",
    ".services[] | .name, .latency_ms + 10",
    "[.services[] | select(.healthy | not) | .name]",
    ".. | objects | select(has(\"error\")) | .error",
    ".services | map({ name, ok: .healthy, port_num: (try (.port | tonumber) catch -1) })",
    ".cluster as $c | .services[] | { cluster: $c, svc: .name, fast: (if .latency_ms < 20 then \"fast\" elif .latency_ms < 50 then \"ok\" else \"slow\" end) }",
    ".services[1:3] | .[] | .tags[0]?",
    "{ keys_count: (.limits | keys | length), total_svcs: (.services | length), first_type: (.services[0] | type) }",
    ".services[] | (.meta.tier // 99) + 1",
    ".. | numbers",
    ".services[] | .nonexistent.deep? // \"fallback\"",
    ".services[] | select(has(\"port\")) | { (.name): (.tags | length) }"
};

uint64_t benchmark(void) {
    glorp_heap_reset();

    yyjson_doc *doc = yyjson_read(SAMPLE_JSON, strlen(SAMPLE_JSON), 0);
    if (!doc) return 0xDEAD0001ULL;
    JqVal root_val = jq_val_from_yyjson(yyjson_doc_get_root(doc));

    uint64_t h = 0x9E3779B97F4A7C15ULL;
    uint32_t qcount = (uint32_t)(sizeof(JQ_QUERIES) / sizeof(JQ_QUERIES[0]));

    for (uint32_t pass = 0; pass < 8; pass++) {
        for (uint32_t qi = 0; qi < qcount; qi++) {
            JqParser *p = (JqParser *)glorp_malloc(sizeof(JqParser));
            jq_parser_init(p, JQ_QUERIES[qi], (uint32_t)strlen(JQ_QUERIES[qi]));
            int32_t ast = jq_parse(p);
            h = jq_eval_and_hash(p, ast, root_val, h);
        }

        // Procedural dynamic jq filter expressions
        for (uint32_t k = 0; k < 24; k++) {
            char qbuf[256];
            const char *field = (k & 1) ? "latency_ms" : "meta.tier";
            int thresh = 15 + (int)((k * 17) % 100);
            int n = 0;
            const char *p1 = "   .services[] | select(.";
            const char *p2 = " < ";
            const char *p3 = ") | { (.name): (.tags[0]? // \"none\"), lat: .latency_ms }";
            memcpy(qbuf + n, p1, strlen(p1)); n += (int)strlen(p1);
            memcpy(qbuf + n, field, strlen(field)); n += (int)strlen(field);
            memcpy(qbuf + n, p2, strlen(p2)); n += (int)strlen(p2);
            if (thresh >= 100) { qbuf[n++] = (char)('0' + (thresh / 100)); }
            if (thresh >= 10)  { qbuf[n++] = (char)('0' + ((thresh / 10) % 10)); }
            qbuf[n++] = (char)('0' + (thresh % 10));
            memcpy(qbuf + n, p3, strlen(p3)); n += (int)strlen(p3);
            qbuf[n] = '\0';

            JqParser *p = (JqParser *)glorp_malloc(sizeof(JqParser));
            jq_parser_init(p, qbuf, (uint32_t)n);
            int32_t ast = jq_parse(p);
            h = jq_eval_and_hash(p, ast, root_val, h);
        }
    }

    yyjson_doc_free(doc);
    return h;
}
