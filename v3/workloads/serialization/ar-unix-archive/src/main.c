#include "ar_codec.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static void fill_object_blob(uint8_t *dst, size_t n, uint64_t seed) {
    uint64_t st = seed;
    size_t i = 0;
    while (i < n) {
        uint64_t v = glorp_splitmix64(&st);
        size_t take = n - i < 8u ? n - i : 8u;
        memcpy(dst + i, &v, take);
        i += take;
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    static const char *const NAMES[] = {
        "init.o",
        "wasm_gc_struct_deserializer_impl.o",
        "aarch64_neon_simd_matrix_transpose.o",
        "crc32c.o",
        "ieee1609_coer_certificate_validator.o",
        "reloc with spaces.o"
    };
    static const char *const SYMS[] = {
        "_glorp_init",
        "wasm_gc_deserialize",
        "neon_transpose_8x8",
        "crc32c_hw_step",
        "coer_verify_cert",
        NULL
    };
    static const size_t SIZES[] = { 137u, 513u, 1024u, 77u, 769u, 255u };

    const size_t n_members = sizeof(NAMES) / sizeof(NAMES[0]);
    ar_member_input_t inputs[6];
    for (size_t i = 0; i < n_members; i++) {
        uint8_t *blob = (uint8_t *)glorp_malloc(SIZES[i]);
        fill_object_blob(blob, SIZES[i], 0x1000ULL + (uint64_t)i * 0x9e3779b9ULL);
        inputs[i].name = NAMES[i];
        inputs[i].name_len = strlen(NAMES[i]);
        inputs[i].mtime = 1766100000u + (uint32_t)i * 17u;
        inputs[i].uid = 1000u;
        inputs[i].gid = 1000u;
        inputs[i].mode = 0100644u;
        inputs[i].data = blob;
        inputs[i].size = SIZES[i];
        inputs[i].sym_name = SYMS[i];
    }

    uint64_t acc = (uint64_t)(uint32_t)ar_magic_seed();

    for (int round = 0; round < 16; round++) {
        /* 1. Encode & decode GNU ar format (with // long-filename table & / symtab) */
        uint8_t *gnu_buf = NULL;
        size_t gnu_len = 0;
        if (ar_encode_archive(AR_FMT_GNU, inputs, n_members, true, &gnu_buf, &gnu_len) != 0) {
            return 0xDEAD0001ULL;
        }
        acc = XXH64(gnu_buf, gnu_len, acc);

        ar_archive_view_t gnu_view;
        if (ar_decode_archive(gnu_buf, gnu_len, &gnu_view) != 0) {
            return 0xDEAD0002ULL;
        }
        if (gnu_view.member_count != n_members || gnu_view.sym_count != 5u) {
            return 0xDEAD0003ULL;
        }

        /* 2. Re-encode decoded members into BSD #1/ long-filename format & decode */
        ar_member_input_t bsd_inputs[6];
        for (size_t i = 0; i < n_members; i++) {
            const ar_member_view_t *mv = &gnu_view.members[i];
            if (mv->size != SIZES[i] || memcmp(mv->data, inputs[i].data, SIZES[i]) != 0) {
                return 0xDEAD0004ULL;
            }
            bsd_inputs[i].name = mv->name;
            bsd_inputs[i].name_len = mv->name_len;
            bsd_inputs[i].mtime = mv->mtime;
            bsd_inputs[i].uid = mv->uid;
            bsd_inputs[i].gid = mv->gid;
            bsd_inputs[i].mode = mv->mode;
            bsd_inputs[i].data = mv->data;
            bsd_inputs[i].size = mv->size;
            bsd_inputs[i].sym_name = NULL;
        }

        uint8_t *bsd_buf = NULL;
        size_t bsd_len = 0;
        if (ar_encode_archive(AR_FMT_BSD, bsd_inputs, n_members, false, &bsd_buf, &bsd_len) != 0) {
            return 0xDEAD0005ULL;
        }
        acc = XXH64(bsd_buf, bsd_len, acc);

        ar_archive_view_t bsd_view;
        if (ar_decode_archive(bsd_buf, bsd_len, &bsd_view) != 0) {
            return 0xDEAD0006ULL;
        }
        if (bsd_view.member_count != n_members) {
            return 0xDEAD0007ULL;
        }
        for (size_t i = 0; i < n_members; i++) {
            const ar_member_view_t *bm = &bsd_view.members[i];
            if (bm->name_len != inputs[i].name_len ||
                memcmp(bm->name, inputs[i].name, bm->name_len) != 0 ||
                bm->size != SIZES[i] ||
                memcmp(bm->data, inputs[i].data, SIZES[i]) != 0) {
                return 0xDEAD0008ULL;
            }
            acc = XXH64(bm->name, bm->name_len, acc);
            acc = XXH64(bm->data, bm->size, acc);
        }

        /* Mix symbol table offsets */
        const char *sname = gnu_view.sym_names;
        for (size_t s = 0; s < gnu_view.sym_count; s++) {
            acc = glorp_fnv1a64_u64(acc, gnu_view.sym_offsets[s]);
            size_t slen = strlen(sname);
            acc = XXH64(sname, slen, acc);
            sname += slen + 1u;
        }
    }

    return acc;
}
