#include "flexbuffers.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include "yyjson.h"
#include <stddef.h>
#include <stdint.h>
#include <string.h>

namespace {

void encode_yyjson(FlexBuilder &fb, yyjson_val *val, uint32_t key_off) {
    yyjson_type t = yyjson_get_type(val);
    switch (t) {
        case YYJSON_TYPE_NULL:
            fb.put_null(key_off);
            break;
        case YYJSON_TYPE_BOOL:
            fb.put_bool(yyjson_get_bool(val), key_off);
            break;
        case YYJSON_TYPE_NUM: {
            yyjson_subtype st = yyjson_get_subtype(val);
            if (st == YYJSON_SUBTYPE_UINT) {
                fb.put_uint(yyjson_get_uint(val), key_off);
            } else if (st == YYJSON_SUBTYPE_SINT) {
                fb.put_int(yyjson_get_sint(val), key_off);
            } else {
                fb.put_double(yyjson_get_real(val), key_off);
            }
            break;
        }
        case YYJSON_TYPE_STR: {
            const char *s = yyjson_get_str(val);
            uint32_t l = (uint32_t)yyjson_get_len(val);
            fb.put_string(s, l, key_off);
            break;
        }
        case YYJSON_TYPE_ARR: {
            uint32_t start = fb.start_vector();
            yyjson_val *elem;
            yyjson_arr_iter iter = yyjson_arr_iter_with(val);
            while ((elem = yyjson_arr_iter_next(&iter)) != nullptr) {
                encode_yyjson(fb, elem, 0);
            }
            fb.end_vector(start, key_off);
            break;
        }
        case YYJSON_TYPE_OBJ: {
            uint32_t start = fb.start_map();
            yyjson_val *k, *v;
            yyjson_obj_iter iter = yyjson_obj_iter_with(val);
            while ((k = yyjson_obj_iter_next(&iter)) != nullptr) {
                v = yyjson_obj_iter_get_val(k);
                uint32_t ko = fb.intern_key(yyjson_get_str(k), (uint32_t)yyjson_get_len(k));
                encode_yyjson(fb, v, ko);
            }
            fb.end_map(start, key_off);
            break;
        }
        default:
            fb.put_null(key_off);
            break;
    }
}

bool verify_against_yyjson(const FlexRef &ref, yyjson_val *val, uint64_t &hash_acc) {
    yyjson_type t = yyjson_get_type(val);
    switch (t) {
        case YYJSON_TYPE_NULL:
            if (!ref.is_null()) return false;
            hash_acc = glorp_fnv1a64_u64(hash_acc, 0x101);
            return true;
        case YYJSON_TYPE_BOOL:
            if (!ref.is_bool() || ref.as_bool() != yyjson_get_bool(val)) return false;
            hash_acc = glorp_fnv1a64_u64(hash_acc, ref.as_bool() ? 0x201 : 0x200);
            return true;
        case YYJSON_TYPE_NUM: {
            yyjson_subtype st = yyjson_get_subtype(val);
            if (st == YYJSON_SUBTYPE_UINT) {
                if ((!ref.is_uint() && !ref.is_int()) || ref.as_uint64() != yyjson_get_uint(val)) return false;
                hash_acc = glorp_fnv1a64_u64(hash_acc, ref.as_uint64());
            } else if (st == YYJSON_SUBTYPE_SINT) {
                if (!ref.is_int() || ref.as_int64() != yyjson_get_sint(val)) return false;
                hash_acc = glorp_fnv1a64_u64(hash_acc, (uint64_t)ref.as_int64());
            } else {
                if (!ref.is_float()) return false;
                double d = ref.as_double();
                double exp_d = yyjson_get_real(val);
                double diff = d - exp_d;
                if (diff < -1e-9 || diff > 1e-9) return false;
                uint64_t bits;
                __builtin_memcpy(&bits, &d, 8);
                hash_acc = glorp_fnv1a64_u64(hash_acc, bits);
            }
            return true;
        }
        case YYJSON_TYPE_STR: {
            if (!ref.is_str()) return false;
            uint32_t rl = 0;
            const char *rs = ref.as_str(&rl);
            uint32_t el = (uint32_t)yyjson_get_len(val);
            const char *es = yyjson_get_str(val);
            if (rl != el || memcmp(rs, es, el) != 0) return false;
            hash_acc = glorp_fnv1a64_bytes(hash_acc, rs, rl);
            return true;
        }
        case YYJSON_TYPE_ARR: {
            if (!ref.is_vec()) return false;
            uint32_t n = (uint32_t)yyjson_arr_size(val);
            if (ref.vec_len() != n) return false;
            yyjson_val *elem;
            yyjson_arr_iter iter = yyjson_arr_iter_with(val);
            uint32_t idx = 0;
            while ((elem = yyjson_arr_iter_next(&iter)) != nullptr) {
                if (!verify_against_yyjson(ref.vec_get(idx), elem, hash_acc)) return false;
                idx++;
            }
            return true;
        }
        case YYJSON_TYPE_OBJ: {
            if (!ref.is_map()) return false;
            uint32_t n = (uint32_t)yyjson_obj_size(val);
            if (ref.map_len() != n) return false;
            yyjson_val *k, *v;
            yyjson_obj_iter iter = yyjson_obj_iter_with(val);
            while ((k = yyjson_obj_iter_next(&iter)) != nullptr) {
                v = yyjson_obj_iter_get_val(k);
                FlexRef child = ref.map_get(yyjson_get_str(k), (uint32_t)yyjson_get_len(k));
                if (!verify_against_yyjson(child, v, hash_acc)) return false;
            }
            return true;
        }
        default:
            return false;
    }
}

void append_str(char *buf, uint32_t &pos, uint32_t cap, const char *s) {
    while (*s && pos + 1 < cap) {
        buf[pos++] = *s++;
    }
}

void append_int(char *buf, uint32_t &pos, uint32_t cap, int64_t v) {
    if (v < 0) {
        if (pos + 1 < cap) buf[pos++] = '-';
        v = -v;
    }
    char tmp[24];
    int k = 0;
    if (v == 0) tmp[k++] = '0';
    while (v > 0) {
        tmp[k++] = (char)('0' + (v % 10));
        v /= 10;
    }
    while (k > 0 && pos + 1 < cap) {
        buf[pos++] = tmp[--k];
    }
}

uint32_t synthesize_schemaless_json(char *out, uint32_t cap, uint64_t seed, uint32_t num_items) {
    uint32_t pos = 0;
    uint64_t rng = seed;
    append_str(out, pos, cap, "{\"service\":\"glorp-flex-codec\",\"version\":2,\"active\":true,\"meta\":{\"region\":\"eu-central-1\",\"shard\":");
    append_int(out, pos, cap, (int64_t)(seed & 0xFF));
    append_str(out, pos, cap, ",\"thresholds\":[10,20,30,40,50,60,70,80]},\"metrics\":[");

    for (uint32_t i = 0; i < num_items; i++) {
        if (i > 0) append_str(out, pos, cap, ",");
        uint64_t r = glorp_splitmix64(&rng);
        append_str(out, pos, cap, "{\"id\":");
        append_int(out, pos, cap, (int64_t)(1000 + i));
        append_str(out, pos, cap, ",\"delta\":");
        append_int(out, pos, cap, (int64_t)((int32_t)(r & 0xFFF) - 2048));
        append_str(out, pos, cap, ",\"latency_ms\":");
        append_int(out, pos, cap, (int64_t)(1 + (r % 250)));
        append_str(out, pos, cap, ".");
        append_int(out, pos, cap, (int64_t)((r >> 8) & 3) * 25);
        append_str(out, pos, cap, ",\"ok\":");
        append_str(out, pos, cap, (r & 1) ? "true" : "false");
        append_str(out, pos, cap, ",\"kind\":\"");
        const char *kinds[4] = {"rpc.unary", "stream.chunk", "cache.hit", "gc.pause"};
        append_str(out, pos, cap, kinds[i & 3]);
        append_str(out, pos, cap, "\",\"buckets\":[");
        for (uint32_t b = 0; b < 6; b++) {
            if (b > 0) append_str(out, pos, cap, ",");
            int64_t bval = (b == 0)
                ? -(int64_t)((r & 15u) + 1u)
                : ((int64_t)((r >> (b * 5)) & 0x3Fu) - 16);
            append_int(out, pos, cap, bval);
        }
        append_str(out, pos, cap, "],\"note\":");
        if ((i % 5) == 0) append_str(out, pos, cap, "null");
        else append_str(out, pos, cap, "\"ok-frame\"");
        append_str(out, pos, cap, "}");
    }
    append_str(out, pos, cap, "]}");
    out[pos] = '\0';
    return pos;
}

} /* namespace */

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    constexpr uint32_t JSON_CAP = 131072;
    char *json_buf = (char *)glorp_malloc(JSON_CAP);
    if (!json_buf) return 0xDEAD0001ULL;

    FlexBuilder fb;
    fb.init(65536);

    uint64_t acc = glorp_fnv1a64_init();

    for (uint32_t round = 0; round < 3; round++) {
        uint32_t jlen = synthesize_schemaless_json(json_buf, JSON_CAP, 0x55AA0011ULL + round, 40 + round * 24);
        yyjson_doc *doc = yyjson_read(json_buf, jlen, 0);
        if (!doc) return 0xDEAD0002ULL;

        fb.reset();
        encode_yyjson(fb, yyjson_doc_get_root(doc), 0);
        fb.finish();

        if (fb.size == 0 || fb.dedup_hits == 0) return 0xDEAD0003ULL;

        FlexRef root = FlexRef::from_buffer(fb.buf, fb.size);
        if (!verify_against_yyjson(root, yyjson_doc_get_root(doc), acc)) {
            return 0xDEAD0004ULL;
        }

        /* Verify typed vector minimization worked:
         * "thresholds" ([10..80]) -> FBT_VECTOR_UINT with 1-byte elements
         * "metrics[0].buckets" (signed deltas) -> FBT_VECTOR_INT with 1-byte elements
         */
        FlexRef meta = root.map_get("meta", 4);
        FlexRef thresh = meta.map_get("thresholds", 10);
        if (thresh.type != FBT_VECTOR_UINT || thresh.byte_width != 1 || thresh.vec_len() != 8) {
            return 0xDEAD0005ULL;
        }
        FlexRef metrics = root.map_get("metrics", 7);
        FlexRef buckets = metrics.vec_get(0).map_get("buckets", 7);
        if (buckets.type != FBT_VECTOR_INT || buckets.byte_width != 1 || buckets.vec_len() != 6) {
            return 0xDEAD0006ULL;
        }

        acc ^= XXH64(fb.buf, fb.size, round);
        acc = glorp_fnv1a64_u64(acc, fb.size);
        acc = glorp_fnv1a64_u64(acc, fb.dedup_hits);
        yyjson_doc_free(doc);
    }

    return acc;
}
