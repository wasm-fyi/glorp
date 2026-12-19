#include "cJSON.h"
#include "glorp_shim.h"
#include "xxhash.h"

#include <stdint.h>
#include <stdio.h>
#include <string.h>

extern "C" {
void json_mm_reset(uint32_t len);
uint32_t json_emit_raw(const char *src, uint32_t len, uint32_t out_pos);
uint32_t json_emit_byte(uint32_t byte_val, uint32_t out_pos);
uint32_t json_emit_quoted_str(const char *src, uint32_t len, uint32_t out_pos);
void json_copy_to_mem0(char *dst, uint32_t out_off, uint32_t len);
uint64_t json_hash_out(uint32_t len);
}

namespace {

struct TelemetryRecord {
    uint32_t id;
    const char *service;
    const char *region;
    char message[96];
    uint32_t latency_us;
    bool ok;
};

static inline uint32_t emitLiteral(const char *lit, uint32_t out_pos) {
    return json_emit_raw(lit, static_cast<uint32_t>(strlen(lit)), out_pos);
}

static inline uint32_t emitKey(const char *key, uint32_t out_pos) {
    out_pos = json_emit_quoted_str(key, static_cast<uint32_t>(strlen(key)), out_pos);
    return json_emit_byte(':', out_pos);
}

static inline uint32_t emitU32(uint32_t val, uint32_t out_pos) {
    char buf[16];
    snprintf(buf, sizeof(buf), "%u", val);
    return emitLiteral(buf, out_pos);
}

static uint32_t serializeRecords(const TelemetryRecord *recs, size_t count) {
    uint32_t out = json_emit_byte('[', 0);

    for (size_t i = 0; i < count; ++i) {
        if (i > 0) out = json_emit_byte(',', out);
        out = json_emit_byte('{', out);

        out = emitKey("id", out);
        out = emitU32(recs[i].id, out);
        out = json_emit_byte(',', out);

        out = emitKey("service", out);
        out = json_emit_quoted_str(recs[i].service, static_cast<uint32_t>(strlen(recs[i].service)), out);
        out = json_emit_byte(',', out);

        out = emitKey("region", out);
        out = json_emit_quoted_str(recs[i].region, static_cast<uint32_t>(strlen(recs[i].region)), out);
        out = json_emit_byte(',', out);

        out = emitKey("message", out);
        out = json_emit_quoted_str(recs[i].message, static_cast<uint32_t>(strlen(recs[i].message)), out);
        out = json_emit_byte(',', out);

        out = emitKey("latency_us", out);
        out = emitU32(recs[i].latency_us, out);
        out = json_emit_byte(',', out);

        out = emitKey("ok", out);
        out = emitLiteral(recs[i].ok ? "true" : "false", out);

        out = json_emit_byte('}', out);
    }

    out = json_emit_byte(']', out);
    return out;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    // Wire cJSON allocator to resettable glorp_malloc/glorp_free
    cJSON_Hooks hooks;
    hooks.malloc_fn = glorp_malloc;
    hooks.free_fn = glorp_free;
    cJSON_InitHooks(&hooks);

    constexpr size_t kCount = 140;
    TelemetryRecord *recs = static_cast<TelemetryRecord *>(glorp_malloc(kCount * sizeof(TelemetryRecord)));

    static const char *const kServices[] = {
        "ingress-gateway-edge-v3",
        "kv-raft-state-replicator",
        "blob-chunk-compactor",
        "auth-token-introspector"
    };
    static const char *const kRegions[] = {
        "us-west-2a/prod/rack-04",
        "eu-central-1b/prod/rack-11",
        "ap-northeast-1c/prod/rack-02"
    };

    uint64_t rng = 0x4A534F4E5F434A53ULL;
    for (size_t i = 0; i < kCount; ++i) {
        uint64_t r = glorp_splitmix64(&rng);
        recs[i].id = static_cast<uint32_t>(10000 + i);
        recs[i].service = kServices[i % 4];
        recs[i].region = kRegions[i % 3];
        recs[i].latency_us = static_cast<uint32_t>(120 + (r & 0x1FFFu));
        recs[i].ok = ((i % 11) != 0);

        if ((i % 9) == 0) {
            snprintf(recs[i].message, sizeof(recs[i].message),
                     "upstream \"shard-%02zu\"\\retry timeout\nstatus=%u\tctrl=\x07",
                     i % 16, static_cast<unsigned>(r & 0xFFu));
        } else {
            snprintf(recs[i].message, sizeof(recs[i].message),
                     "GET /v3/catalog/shards/%03zu/snapshot?epoch=%u HTTP/2 200 OK",
                     i, static_cast<unsigned>(r & 0xFFFFu));
        }
    }

    uint32_t wire_len = serializeRecords(recs, kCount);
    uint64_t out_hash = json_hash_out(wire_len);

    // Copy serialized array from auxiliary memory $json_out into $mem0 and verify via vendored cJSON
    char *json_buf = static_cast<char *>(glorp_malloc(wire_len + 1));
    json_copy_to_mem0(json_buf, 0, wire_len);
    json_buf[wire_len] = '\0';

    cJSON *root = cJSON_ParseWithLength(json_buf, wire_len);
    if (!root || !cJSON_IsArray(root)) {
        json_mm_reset(wire_len);
        return 0xBAD1ULL;
    }

    int arr_size = cJSON_GetArraySize(root);
    if (arr_size != static_cast<int>(kCount)) {
        cJSON_Delete(root);
        json_mm_reset(wire_len);
        return 0xBAD2ULL;
    }

    uint64_t dom_digest = glorp_fnv1a64_init();
    for (int i = 0; i < arr_size; ++i) {
        cJSON *item = cJSON_GetArrayItem(root, i);
        cJSON *id_item = cJSON_GetObjectItemCaseSensitive(item, "id");
        cJSON *msg_item = cJSON_GetObjectItemCaseSensitive(item, "message");
        cJSON *lat_item = cJSON_GetObjectItemCaseSensitive(item, "latency_us");
        cJSON *ok_item = cJSON_GetObjectItemCaseSensitive(item, "ok");
        if (!cJSON_IsNumber(id_item) || !cJSON_IsString(msg_item) ||
            !cJSON_IsNumber(lat_item) || !cJSON_IsBool(ok_item)) {
            cJSON_Delete(root);
            json_mm_reset(wire_len);
            return 0xBAD3ULL;
        }
        if (strcmp(msg_item->valuestring, recs[i].message) != 0) {
            cJSON_Delete(root);
            json_mm_reset(wire_len);
            return 0xBAD4ULL;
        }
        dom_digest = glorp_fnv1a64_u64(dom_digest, static_cast<uint64_t>(id_item->valueint));
        dom_digest = glorp_fnv1a64_u64(dom_digest, static_cast<uint64_t>(lat_item->valueint));
        dom_digest = glorp_fnv1a64_bytes(dom_digest, msg_item->valuestring, strlen(msg_item->valuestring));
    }

    // Re-serialize first 8 records through cJSON_PrintUnformatted to verify cJSON emitter path too
    cJSON *head_slice = cJSON_CreateArray();
    for (int i = 0; i < 8; ++i) {
        cJSON_AddItemToArray(head_slice, cJSON_Duplicate(cJSON_GetArrayItem(root, i), 1));
    }
    char *reprinted = cJSON_PrintUnformatted(head_slice);
    uint64_t reprint_xxh = XXH64(reprinted, strlen(reprinted), 0xC1504EULL);

    cJSON_free(reprinted);
    cJSON_Delete(head_slice);
    cJSON_Delete(root);
    json_mm_reset(wire_len);

    uint64_t final_digest = glorp_fnv1a64_init();
    final_digest = glorp_fnv1a64_u64(final_digest, wire_len);
    final_digest = glorp_fnv1a64_u64(final_digest, out_hash);
    final_digest = glorp_fnv1a64_u64(final_digest, dom_digest);
    final_digest = glorp_fnv1a64_u64(final_digest, reprint_xxh);
    return final_digest;
}
