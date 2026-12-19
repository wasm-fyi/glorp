#include "glorp_shim.h"
#include "json_types.hpp"
#include "simd_stage1.hpp"
#include "tape_validator.hpp"
#include "corpus.hpp"
#include "yyjson.h"
#include "xxhash.h"

static void count_yyjson_val(yyjson_val *val, JsonStats *st) {
    yyjson_type t = yyjson_get_type(val);
    switch (t) {
        case YYJSON_TYPE_OBJ: {
            st->object_count++;
            yyjson_obj_iter it = yyjson_obj_iter_with(val);
            yyjson_val *k, *v;
            while ((k = yyjson_obj_iter_next(&it)) != nullptr) {
                v = yyjson_obj_iter_get_val(k);
                st->string_count++; /* key */
                count_yyjson_val(v, st);
            }
            break;
        }
        case YYJSON_TYPE_ARR: {
            st->array_count++;
            yyjson_arr_iter it = yyjson_arr_iter_with(val);
            yyjson_val *v;
            while ((v = yyjson_arr_iter_next(&it)) != nullptr) {
                count_yyjson_val(v, st);
            }
            break;
        }
        case YYJSON_TYPE_STR:  st->string_count++; break;
        case YYJSON_TYPE_NUM:  st->number_count++; break;
        case YYJSON_TYPE_BOOL: st->bool_count++;   break;
        case YYJSON_TYPE_NULL: st->null_count++;   break;
        default: break;
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    JsonCorpusDoc docs[4];
    docs[0] = generate_escaped_json_doc(0x53494D444A534F31ULL, 90);
    docs[1] = generate_nested_tree_doc(0x53494D444A534F32ULL, 80);
    docs[2] = generate_escaped_json_doc(0x53494D444A534F33ULL, 64);
    docs[3] = generate_nested_tree_doc(0x53494D444A534F34ULL, 48);

    uint32_t *indices = (uint32_t *)glorp_malloc(32768u * sizeof(uint32_t));
    if (!indices) return 0xdead0001ULL;

    uint64_t acc = glorp_fnv1a64_init();

    for (int d = 0; d < 4; d++) {
        Stage1Index s1 = simd_stage1_scan(docs[d].data, docs[d].len, indices, 32768u);
        if (s1.error_code != 0 || s1.count == 0) {
            return 0xdead0010ULL + (uint64_t)d;
        }

        JsonStats simd_st{};
        if (!validate_and_walk_stage2(docs[d].data, docs[d].len, s1.indices, s1.count, &simd_st)) {
            return 0xdead0020ULL + (uint64_t)d;
        }

        /* Cross-validate every token count against yyjson reference parser */
        yyjson_alc alc;
        alc.malloc = [](void *, size_t size) { return glorp_malloc(size); };
        alc.realloc = [](void *, void *ptr, size_t, size_t size) { return glorp_realloc(ptr, size); };
        alc.free = [](void *, void *ptr) { glorp_free(ptr); };
        alc.ctx = nullptr;

        yyjson_doc *ydoc = yyjson_read_opts((char *)docs[d].data, docs[d].len, 0, &alc, nullptr);
        if (!ydoc) return 0xdead0030ULL + (uint64_t)d;

        JsonStats ref_st{};
        count_yyjson_val(yyjson_doc_get_root(ydoc), &ref_st);
        yyjson_doc_free(ydoc);

        if (simd_st.object_count != ref_st.object_count ||
            simd_st.array_count  != ref_st.array_count  ||
            simd_st.string_count != ref_st.string_count ||
            simd_st.number_count != ref_st.number_count ||
            simd_st.bool_count   != ref_st.bool_count   ||
            simd_st.null_count   != ref_st.null_count) {
            return 0xdead0040ULL + (uint64_t)d;
        }

        uint64_t idx_hash = XXH64(s1.indices, s1.count * sizeof(uint32_t), (uint64_t)d + 1ULL);
        acc = glorp_fnv1a64_u64(acc, idx_hash ^ simd_st.value_hash ^ ((uint64_t)s1.count << 32));
    }

    return acc;
}
