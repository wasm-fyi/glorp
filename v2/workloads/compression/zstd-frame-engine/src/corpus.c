#include "corpus.h"
#include "glorp_shim.h"

static size_t append_str(uint8_t *dst, size_t pos, size_t cap, const char *s) {
    while (*s && pos < cap) {
        dst[pos++] = (uint8_t)*s++;
    }
    return pos;
}

static size_t append_u32(uint8_t *dst, size_t pos, size_t cap, uint32_t v) {
    char tmp[16];
    int n = 0;
    if (v == 0) {
        tmp[n++] = '0';
    } else {
        while (v > 0) {
            tmp[n++] = (char)('0' + (v % 10u));
            v /= 10u;
        }
    }
    while (n > 0 && pos < cap) {
        dst[pos++] = (uint8_t)tmp[--n];
    }
    return pos;
}

static size_t append_hex32(uint8_t *dst, size_t pos, size_t cap, uint32_t v) {
    static const char hex[] = "0123456789abcdef";
    for (int shift = 28; shift >= 0 && pos < cap; shift -= 4) {
        dst[pos++] = (uint8_t)hex[(v >> shift) & 0xFu];
    }
    return pos;
}

size_t corpus_build_json_logs(uint8_t *buf, size_t cap) {
    static const char *const services[] = {
        "edge-router", "zstd-cache", "query-planner", "auth-signer",
        "blob-store", "metric-ingest", "wasm-worker", "search-shard"
    };
    static const char *const regions[] = {
        "us-west-2", "us-east-1", "eu-central-1", "ap-northeast-1"
    };
    static const char *const statuses[] = {
        "OK", "OK", "OK", "CACHE_HIT", "CACHE_HIT", "RETRY", "THROTTLED", "TIMEOUT"
    };

    uint64_t rng = 0x5A5354444A534F4EULL;
    size_t pos = 0;
    uint32_t ts = 1765000000u;

    for (uint32_t i = 0; i < 340 && pos + 220 < cap; i++) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        ts += (uint32_t)(r1 & 15u);

        pos = append_str(buf, pos, cap, "{\"ts\":");
        pos = append_u32(buf, pos, cap, ts);
        pos = append_str(buf, pos, cap, ",\"svc\":\"");
        pos = append_str(buf, pos, cap, services[r1 & 7u]);
        pos = append_str(buf, pos, cap, "\",\"region\":\"");
        pos = append_str(buf, pos, cap, regions[(r1 >> 4) & 3u]);
        pos = append_str(buf, pos, cap, "\",\"req_id\":\"req-");
        pos = append_hex32(buf, pos, cap, (uint32_t)(r1 >> 16));
        pos = append_str(buf, pos, cap, "\",\"status\":\"");
        pos = append_str(buf, pos, cap, statuses[(r2) & 7u]);
        pos = append_str(buf, pos, cap, "\",\"latency_us\":");
        pos = append_u32(buf, pos, cap, 120u + (uint32_t)((r2 >> 8) & 4095u));
        pos = append_str(buf, pos, cap, ",\"bytes_in\":");
        pos = append_u32(buf, pos, cap, 256u + (uint32_t)((r2 >> 20) & 8191u));
        pos = append_str(buf, pos, cap, ",\"bytes_out\":");
        pos = append_u32(buf, pos, cap, 512u + (uint32_t)((r2 >> 34) & 16383u));
        pos = append_str(buf, pos, cap, ",\"ok\":");
        pos = append_str(buf, pos, cap, ((r2 & 7u) < 5u) ? "true}\n" : "false}\n");
    }
    return pos;
}

size_t corpus_build_source_code(uint8_t *buf, size_t cap) {
    static const char *const types[] = { "uint32_t", "uint64_t", "size_t", "int32_t" };
    static const char *const ops[] = { "^=", "+=", "|=", "*=" };
    static const char *const vars[] = { "acc", "state", "window", "symbol", "offset", "lit_len" };

    uint64_t rng = 0x5A535444434F4445ULL;
    size_t pos = 0;

    pos = append_str(buf, pos, cap, "/* Auto-generated Zstd FSE kernel table module */\n");
    pos = append_str(buf, pos, cap, "#include <stdint.h>\n#include <stddef.h>\n\n");

    for (uint32_t fn = 0; fn < 110 && pos + 420 < cap; fn++) {
        uint64_t r = glorp_splitmix64(&rng);
        const char *ty = types[r & 3u];
        pos = append_str(buf, pos, cap, "static inline ");
        pos = append_str(buf, pos, cap, ty);
        pos = append_str(buf, pos, cap, " fse_stage_");
        pos = append_u32(buf, pos, cap, fn);
        pos = append_str(buf, pos, cap, "(const ");
        pos = append_str(buf, pos, cap, ty);
        pos = append_str(buf, pos, cap, " *table, size_t count, ");
        pos = append_str(buf, pos, cap, ty);
        pos = append_str(buf, pos, cap, " seed) {\n    ");
        pos = append_str(buf, pos, cap, ty);
        pos = append_str(buf, pos, cap, " acc = seed ^ 0x");
        pos = append_hex32(buf, pos, cap, (uint32_t)(r >> 12));
        pos = append_str(buf, pos, cap, "u;\n    for (size_t i = 0; i < count; i++) {\n        ");
        pos = append_str(buf, pos, cap, ty);
        pos = append_str(buf, pos, cap, " ");
        pos = append_str(buf, pos, cap, vars[(r >> 4) & 5u]);
        pos = append_str(buf, pos, cap, " = table[i & 255u];\n        acc ");
        pos = append_str(buf, pos, cap, ops[(r >> 8) & 3u]);
        pos = append_str(buf, pos, cap, " (");
        pos = append_str(buf, pos, cap, vars[(r >> 4) & 5u]);
        pos = append_str(buf, pos, cap, " >> ");
        pos = append_u32(buf, pos, cap, (uint32_t)((r >> 20) & 7u) + 1u);
        pos = append_str(buf, pos, cap, ") + ");
        pos = append_u32(buf, pos, cap, (uint32_t)((r >> 28) & 1023u));
        pos = append_str(buf, pos, cap, "u;\n    }\n    return acc;\n}\n\n");
    }
    return pos;
}

size_t corpus_build_columnar_metrics(uint8_t *buf, size_t cap) {
    /* 32-byte structured telemetry records combining monotonic counters,
       quantized metrics, repeated host tags, and pseudo-random payload digests. */
    uint64_t rng = 0x5A5354444D455452ULL;
    size_t count = cap / 32u;
    if (count > 1280u) count = 1280u;

    uint64_t ts = 1765000000000ULL;
    uint32_t cpu_milli = 2400u;
    uint32_t mem_pages = 65536u;

    for (size_t i = 0; i < count; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        ts += 1000ULL + (r & 63ULL);
        cpu_milli = (uint32_t)((int32_t)cpu_milli + (int32_t)((r >> 8) & 31u) - 15);
        mem_pages = (uint32_t)((int32_t)mem_pages + (int32_t)((r >> 16) & 15u) - 7);

        uint8_t *rec = buf + i * 32u;
        for (int b = 0; b < 8; b++) rec[b] = (uint8_t)(ts >> (b * 8));
        rec[8]  = (uint8_t)(cpu_milli);
        rec[9]  = (uint8_t)(cpu_milli >> 8);
        rec[10] = (uint8_t)(cpu_milli >> 16);
        rec[11] = (uint8_t)(cpu_milli >> 24);
        rec[12] = (uint8_t)(mem_pages);
        rec[13] = (uint8_t)(mem_pages >> 8);
        rec[14] = (uint8_t)(mem_pages >> 16);
        rec[15] = (uint8_t)(mem_pages >> 24);

        /* Repeated 8-byte cluster tag */
        uint32_t host = (uint32_t)(i & 7u);
        rec[16] = 'n'; rec[17] = 'o'; rec[18] = 'd'; rec[19] = 'e';
        rec[20] = '-'; rec[21] = '0'; rec[22] = (uint8_t)('1' + host); rec[23] = '\0';

        /* Checksum/trace suffix with periodic reuse */
        uint64_t tag = (i % 5u == 0u) ? (r ^ 0xA5A5A5A5ULL) : (0x0102030405060708ULL ^ (host * 0x11111111ULL));
        for (int b = 0; b < 8; b++) rec[24 + b] = (uint8_t)(tag >> (b * 8));
    }
    return count * 32u;
}

size_t corpus_build_rpc_dict(uint8_t *buf, size_t cap) {
    /* Shared domain dictionary containing common RPC headers, field names, and enum values */
    static const char *const phrases[] = {
        "{\"rpc\":\"v2.BlockService/Commit\",\"cluster\":\"prod-us-west\",\"tenant\":\"",
        "\",\"compression\":\"zstd-fse\",\"checksum\":\"xxh64\",\"window_log\":16,\"seq_count\":",
        ",\"lit_encoding\":\"huffman_4stream\",\"repeat_offsets\":[1,4,8],\"status\":\"COMMITTED\",",
        "\"headers\":{\"content-type\":\"application/zstd\",\"x-trace-id\":\"tr-",
        "\",\"x-shard-epoch\":42,\"x-retry-budget\":3},\"payload_summary\":{\"blocks\":",
        "{\"rpc\":\"v2.QueryService/Scan\",\"cluster\":\"prod-eu-central\",\"tenant\":\"",
        "\",\"filter\":{\"min_ts\":1765000000,\"max_ts\":1765999999,\"include_deleted\":false},",
        "\"projection\":[\"doc_id\",\"score\",\"snippet\",\"vector_norm\"],\"limit\":128}\n"
    };
    size_t pos = 0;
    for (uint32_t rep = 0; rep < 32 && pos + 512 < cap; rep++) {
        for (size_t k = 0; k < 8 && pos + 96 < cap; k++) {
            pos = append_str(buf, pos, cap, phrases[k]);
            pos = append_u32(buf, pos, cap, (rep * 13u + (uint32_t)k) & 255u);
        }
    }
    return pos;
}

size_t corpus_build_rpc_message(uint8_t *buf, size_t cap, uint32_t msg_id) {
    uint64_t rng = 0x5250434D53470000ULL ^ ((uint64_t)msg_id * 0x9e3779b97f4a7c15ULL);
    uint64_t r = glorp_splitmix64(&rng);
    size_t pos = 0;
    if ((msg_id & 1u) == 0u) {
        pos = append_str(buf, pos, cap, "{\"rpc\":\"v2.BlockService/Commit\",\"cluster\":\"prod-us-west\",\"tenant\":\"acct-");
        pos = append_u32(buf, pos, cap, (uint32_t)(r & 63u));
        pos = append_str(buf, pos, cap, "\",\"compression\":\"zstd-fse\",\"checksum\":\"xxh64\",\"window_log\":16,\"seq_count\":");
        pos = append_u32(buf, pos, cap, 64u + (uint32_t)((r >> 8) & 1023u));
        pos = append_str(buf, pos, cap, ",\"lit_encoding\":\"huffman_4stream\",\"repeat_offsets\":[1,4,8],\"status\":\"COMMITTED\",");
        pos = append_str(buf, pos, cap, "\"headers\":{\"content-type\":\"application/zstd\",\"x-trace-id\":\"tr-");
        pos = append_hex32(buf, pos, cap, (uint32_t)(r >> 20));
        pos = append_str(buf, pos, cap, "\",\"x-shard-epoch\":42,\"x-retry-budget\":3},\"payload_summary\":{\"blocks\":");
        pos = append_u32(buf, pos, cap, 1u + (msg_id & 15u));
        pos = append_str(buf, pos, cap, "}}\n");
    } else {
        pos = append_str(buf, pos, cap, "{\"rpc\":\"v2.QueryService/Scan\",\"cluster\":\"prod-eu-central\",\"tenant\":\"acct-");
        pos = append_u32(buf, pos, cap, (uint32_t)(r & 63u));
        pos = append_str(buf, pos, cap, "\",\"filter\":{\"min_ts\":1765000000,\"max_ts\":1765999999,\"include_deleted\":false},");
        pos = append_str(buf, pos, cap, "\"projection\":[\"doc_id\",\"score\",\"snippet\",\"vector_norm\"],\"limit\":");
        pos = append_u32(buf, pos, cap, 32u + (uint32_t)((r >> 12) & 255u));
        pos = append_str(buf, pos, cap, ",\"cursor\":\"cur-");
        pos = append_hex32(buf, pos, cap, (uint32_t)(r >> 24));
        pos = append_str(buf, pos, cap, "\"}\n");
    }
    return pos;
}
