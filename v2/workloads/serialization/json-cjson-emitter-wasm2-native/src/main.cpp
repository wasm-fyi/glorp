#include "emitter.hpp"
#include "glorp_shim.h"
#include "cJSON.h"
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

#define JSON_CAP 131072
static char g_stream_buf[JSON_CAP];
static char g_cjson_buf[JSON_CAP];

static void gen_escaped_str(uint64_t *rng, char *dst, size_t max_len) {
    static const char UTF8_2B[4][3] = { "\xc3\xa9", "\xc3\xbc", "\xcf\x80", "\xce\xa9" };
    static const char UTF8_3B[2][4] = { "\xe2\x82\xac", "\xe2\x9c\x93" };
    size_t pos = 0;
    size_t target = 12 + (size_t)(glorp_splitmix64(rng) % 24u);
    while (pos + 6 < max_len && pos < target) {
        uint64_t r = glorp_splitmix64(rng);
        uint32_t sel = (uint32_t)(r & 0x1Fu);
        if (sel == 0) dst[pos++] = '"';
        else if (sel == 1) dst[pos++] = '\\';
        else if (sel == 2) dst[pos++] = '\n';
        else if (sel == 3) dst[pos++] = '\t';
        else if (sel == 4) dst[pos++] = '\r';
        else if (sel == 5) dst[pos++] = '\b';
        else if (sel == 6) dst[pos++] = (char)(0x01 + ((r >> 8) % 28)); /* control char -> \u00XX */
        else if (sel == 7) {
            const char *u = UTF8_2B[(r >> 12) & 3];
            dst[pos++] = u[0]; dst[pos++] = u[1];
        } else if (sel == 8) {
            const char *u = UTF8_3B[(r >> 12) & 1];
            dst[pos++] = u[0]; dst[pos++] = u[1]; dst[pos++] = u[2];
        } else {
            dst[pos++] = (char)('a' + ((r >> 16) % 26));
        }
    }
    dst[pos] = '\0';
}

static cJSON *build_telemetry_doc(uint64_t *rng, int round) {
    cJSON *root = cJSON_CreateObject();
    cJSON_AddNumberToObject(root, "schema_version", 3);
    cJSON_AddBoolToObject(root, "active", (round & 1) == 0);
    cJSON_AddNullToObject(root, "deprecated_tag");

    char str_buf[96];
    gen_escaped_str(rng, str_buf, sizeof(str_buf));
    cJSON_AddStringToObject(root, "node_label", str_buf);

    cJSON *metrics = cJSON_AddObjectToObject(root, "metrics");
    static const double SPECIAL_FLOATS[6] = {
        0.0, -42.125, 3.141592653589793, 1.23456789012345e-9, 9.8765432109876e18, -0.00025
    };
    cJSON_AddNumberToObject(metrics, "pi", SPECIAL_FLOATS[2]);
    cJSON_AddNumberToObject(metrics, "tiny", SPECIAL_FLOATS[3]);
    cJSON_AddNumberToObject(metrics, "huge", SPECIAL_FLOATS[4]);
    cJSON_AddNumberToObject(metrics, "delta", SPECIAL_FLOATS[round % 6] + (double)(round + 1) * 0.125);

    cJSON *records = cJSON_AddArrayToObject(root, "records");
    for (int i = 0; i < 8; i++) {
        cJSON *rec = cJSON_CreateObject();
        cJSON_AddNumberToObject(rec, "seq", round * 100 + i);
        gen_escaped_str(rng, str_buf, sizeof(str_buf));
        cJSON_AddStringToObject(rec, "msg", str_buf);

        cJSON *samples = cJSON_AddArrayToObject(rec, "samples");
        for (int s = 0; s < 6; s++) {
            uint64_t r = glorp_splitmix64(rng);
            double v = ((double)((int64_t)(r & 0xFFFFF) - 0x80000)) / 1024.0;
            cJSON_AddItemToArray(samples, cJSON_CreateNumber(v));
        }

        cJSON *tags = cJSON_AddObjectToObject(rec, "tags");
        cJSON_AddBoolToObject(tags, "verified", (i & 1) == 0);
        cJSON_AddNumberToObject(tags, "crc", (double)(glorp_splitmix64(rng) & 0xFFFFFFFFULL));
        cJSON_AddItemToArray(records, rec);
    }
    return root;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    /* Phase 1: RFC 8259 official parse & escape round-trip checks */
    static const char *RFC_SAMPLE =
        "{\"esc\":\"a\\b\\f\\n\\r\\t\\\"\\\\\\u001f\",\"utf8\":\"\xc3\xa9\xe2\x82\xac\","
        "\"nums\":[0,-1,42,3.141592653589793,1e-7,true,false,null]}";
    cJSON *rfc_ast = cJSON_Parse(RFC_SAMPLE);
    if (!rfc_ast) return 0xDEAD0001ULL;

    json_emit::RingSink rfc_sink(g_stream_buf, JSON_CAP);
    json_emit::StreamingEmitter rfc_emit(rfc_sink, false);
    if (!rfc_emit.emit(rfc_ast)) return 0xDEAD0002ULL;

    cJSON *rfc_rt = cJSON_Parse(g_stream_buf);
    if (!rfc_rt || !cJSON_Compare(rfc_ast, rfc_rt, true)) return 0xDEAD0003ULL;

    uint64_t checksum = rfc_sink.stream_hash();
    uint64_t rng = 0x4a534f4e5f434a53ULL; /* "JSON_CJS" */

    /* Phase 2: 12 rounds of compact & pretty streaming emission + cJSON cross-check */
    for (int round = 0; round < 12; round++) {
        glorp_heap_reset();
        cJSON *doc = build_telemetry_doc(&rng, round);
        if (!doc) return 0xDEAD0004ULL;

        bool pretty = (round & 1) != 0;
        json_emit::RingSink sink(g_stream_buf, JSON_CAP);
        json_emit::StreamingEmitter emitter(sink, pretty);
        if (!emitter.emit(doc)) return 0xDEAD0005ULL;

        /* Cross-verify by parsing streamed JSON with vendored cJSON parser */
        cJSON *parsed_stream = cJSON_Parse(g_stream_buf);
        if (!parsed_stream || !cJSON_Compare(doc, parsed_stream, true)) {
            return 0xDEAD0006ULL;
        }

        /* Also exercise vendored cJSON_PrintPreallocated & round-trip */
        if (!cJSON_PrintPreallocated(doc, g_cjson_buf, JSON_CAP, pretty)) {
            return 0xDEAD0007ULL;
        }
        cJSON *parsed_cjson = cJSON_Parse(g_cjson_buf);
        if (!parsed_cjson || !cJSON_Compare(doc, parsed_cjson, true)) {
            return 0xDEAD0008ULL;
        }

        checksum = glorp_fnv1a64_u64(checksum, sink.stream_hash());
        checksum = glorp_fnv1a64_bytes(checksum, g_cjson_buf, strlen(g_cjson_buf));

        cJSON_Delete(parsed_cjson);
        cJSON_Delete(parsed_stream);
        cJSON_Delete(doc);
    }

    return checksum;
}
