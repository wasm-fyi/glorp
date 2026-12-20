#include "glorp_shim.h"
#include "ndjson_simd.h"
#include "yyjson.h"
#include "xxhash.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define BATCH_COUNT 160
#define STREAM_CAP (128 * 1024)

static const char *const SERVICES[4] = {
    "ingest-gateway", "raft-consensus", "query-planner", "compaction-worker"
};

static const char *const TAGS[6] = {
    "prod", "canary", "us-west", "eu-central", "simd128", "bulk-mem"
};

static int run_kat(void) {
    /* 1. Escaped quotes/newlines inside string value must stay 1 NDJSON line */
    const char *kat1 =
        "{\"id\":1,\"msg\":\"alpha\\n\\\"beta\\\"\\\\gamma\"}\n"
        "{\"id\":2,\"msg\":\"delta\\r\\nepsilon\"}\n";
    ndjson_line_span_t spans[8];
    ndjson_scan_result_t res;
    ndjson_scan_simd128((const uint8_t *)kat1, strlen(kat1), spans, 8, &res);
    if (!res.valid || res.line_count != 2) return -1;
    if (spans[0].quote_count != 6 || spans[0].escape_count != 4) return -2;

    /* 2. Unescaped literal newline inside string value must fail validation */
    const char *kat_bad = "{\"id\":1,\"msg\":\"unterminated\nline\"}\n";
    ndjson_scan_simd128((const uint8_t *)kat_bad, strlen(kat_bad), spans, 8, &res);
    if (res.valid) return -3;

    /* 3. Single-line SIMD validator must reject raw newline and unbalanced quotes */
    const char *bad_line = "{\"a\":\"hello\nworld\"}";
    if (ndjson_validate_single_line_simd((const uint8_t *)bad_line, strlen(bad_line))) {
        return -4;
    }
    const char *good_line = "{\"a\":\"hello\\n\\\"world\\\"\"}";
    if (!ndjson_validate_single_line_simd((const uint8_t *)good_line, strlen(good_line))) {
        return -5;
    }

    return 0;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (run_kat() != 0) return 0xDEAD0001ULL;

    uint8_t *stream = (uint8_t *)glorp_malloc(STREAM_CAP);
    uint8_t *filtered = (uint8_t *)glorp_malloc(STREAM_CAP);
    ndjson_line_span_t *spans =
        (ndjson_line_span_t *)glorp_malloc(sizeof(ndjson_line_span_t) * BATCH_COUNT);
    if (!stream || !filtered || !spans) return 0xDEAD0002ULL;

    size_t stream_pos = 0;
    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    uint64_t build_hash = 0;

    for (uint32_t i = 0; i < BATCH_COUNT; i++) {
        uint64_t r0 = glorp_splitmix64(&rng);
        uint64_t r1 = glorp_splitmix64(&rng);

        yyjson_mut_doc *doc = yyjson_mut_doc_new(NULL);
        yyjson_mut_val *root = yyjson_mut_obj(doc);
        yyjson_mut_doc_set_root(doc, root);

        uint64_t id = (uint64_t)i * 17ULL + (r0 & 0xFULL);
        uint64_t ts = 1734500000000ULL + (uint64_t)i * 250ULL + (r1 & 0x7FULL);
        const char *svc = SERVICES[i & 3];

        char msg_buf[128];
        int msg_len = snprintf(
            msg_buf, sizeof(msg_buf),
            "op=%u \"status\"=%s\nchunk=%llu\\tail",
            (unsigned)(r0 & 0xFFu),
            (i % 5 == 0) ? "retry" : "ok",
            (unsigned long long)(r1 & 0xFFFFu));
        if (msg_len <= 0) return 0xDEAD0003ULL;

        yyjson_mut_obj_add_uint(doc, root, "id", id);
        yyjson_mut_obj_add_uint(doc, root, "ts", ts);
        yyjson_mut_obj_add_str(doc, root, "service", svc);
        yyjson_mut_obj_add_strn(doc, root, "msg", msg_buf, (size_t)msg_len);

        yyjson_mut_val *metrics = yyjson_mut_obj(doc);
        yyjson_mut_obj_add_uint(doc, metrics, "lat_us", 120u + (r0 & 0x3FFu));
        yyjson_mut_obj_add_real(doc, metrics, "cpu_pct",
                                (double)(10 + (r1 % 85)) + 0.25 * (double)(i & 3));
        yyjson_mut_obj_add_uint(doc, metrics, "bytes", 512u + ((r0 >> 16) & 0x1FFFu));
        yyjson_mut_obj_add_val(doc, root, "metrics", metrics);

        yyjson_mut_val *tags = yyjson_mut_arr(doc);
        yyjson_mut_arr_add_str(doc, tags, TAGS[i % 6]);
        yyjson_mut_arr_add_str(doc, tags, TAGS[(i + 2) % 6]);
        yyjson_mut_obj_add_bool(doc, root, "sampled", (i & 1) == 0);
        yyjson_mut_obj_add_val(doc, root, "tags", tags);

        size_t json_len = 0;
        char *json = yyjson_mut_write(doc, YYJSON_WRITE_NOFLAG, &json_len);
        if (!json || json_len == 0) {
            yyjson_mut_doc_free(doc);
            return 0xDEAD0004ULL;
        }

        if (!ndjson_validate_single_line_simd((const uint8_t *)json, json_len)) {
            free(json);
            yyjson_mut_doc_free(doc);
            return 0xDEAD0005ULL;
        }

        if (ndjson_batch_append_line(stream, &stream_pos, STREAM_CAP, json, json_len) != 0) {
            free(json);
            yyjson_mut_doc_free(doc);
            return 0xDEAD0006ULL;
        }

        build_hash ^= XXH64(json, json_len, (uint64_t)i);
        free(json);
        yyjson_mut_doc_free(doc);
    }

    /* Scan the full NDJSON batch stream with simd128 masks */
    ndjson_scan_result_t scan;
    ndjson_scan_simd128(stream, stream_pos, spans, BATCH_COUNT, &scan);
    if (!scan.valid || scan.line_count != BATCH_COUNT) return 0xDEAD0007ULL;

    /* Parse each scanned line back with yyjson and copy even-indexed lines to filtered stream */
    size_t filt_pos = 0;
    uint64_t parsed_acc = 14695981039346656037ULL;
    for (uint32_t i = 0; i < scan.line_count; i++) {
        const char *line_ptr = (const char *)(stream + spans[i].offset);
        size_t line_len = spans[i].len;

        yyjson_doc *rdoc = yyjson_read(line_ptr, line_len, YYJSON_READ_NOFLAG);
        if (!rdoc) return 0xDEAD0008ULL;
        yyjson_val *rroot = yyjson_doc_get_root(rdoc);
        yyjson_val *vid = yyjson_obj_get(rroot, "id");
        yyjson_val *vmetrics = yyjson_obj_get(rroot, "metrics");
        yyjson_val *vlat = yyjson_obj_get(vmetrics, "lat_us");
        yyjson_val *vsamp = yyjson_obj_get(rroot, "sampled");
        if (!vid || !vlat || !vsamp) {
            yyjson_doc_free(rdoc);
            return 0xDEAD0009ULL;
        }
        uint64_t id = yyjson_get_uint(vid);
        uint64_t lat = yyjson_get_uint(vlat);
        parsed_acc = glorp_fnv1a64_u64(parsed_acc, id ^ (lat << 16) ^ spans[i].quote_count);

        if (yyjson_get_bool(vsamp)) {
            if (ndjson_batch_append_line(filtered, &filt_pos, STREAM_CAP, line_ptr, line_len) != 0) {
                yyjson_doc_free(rdoc);
                return 0xDEAD000AULL;
            }
        }
        yyjson_doc_free(rdoc);
    }

    ndjson_line_span_t filt_spans[BATCH_COUNT];
    ndjson_scan_result_t filt_scan;
    ndjson_scan_simd128(filtered, filt_pos, filt_spans, BATCH_COUNT, &filt_scan);
    if (!filt_scan.valid || filt_scan.line_count != BATCH_COUNT / 2) return 0xDEAD000BULL;

    uint64_t final_h = XXH64(filtered, filt_pos, scan.mask_checksum ^ filt_scan.mask_checksum);
    final_h ^= build_hash;
    final_h = glorp_fnv1a64_u64(final_h, parsed_acc);
    final_h = glorp_fnv1a64_u64(final_h, ((uint64_t)stream_pos << 32) | filt_pos);
    return final_h;
}
