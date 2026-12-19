#include "pic_gen.h"
#include "glorp_shim.h"
#include "xxhash.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    uint64_t acc = 0xbb67ae8584caa73bULL;

    for (int round = 0; round < 40; round++) {
        glorp_heap_reset();
        pic_rt_reset();

        int32_t objs[24];
        for (int i = 0; i < 24; i++) {
            int sh = i % 6;
            objs[i] = pic_rt_alloc_obj(sh, 10 + i, 20 + (i * 3), 5 + (i & 7));
        }

        /* Site 0: Monomorphic (PT2D), Site 1: 4-entry Polymorphic, Site 2: Megamorphic (6 shapes) */
        int32_t s_mono = pic_rt_create_site();
        int32_t s_poly = pic_rt_create_site();
        int32_t s_mega = pic_rt_create_site();

        PICStub stubs[3];
        for (int k = 0; k < 3; k++) pic_init(&stubs[k]);

        for (int step = 0; step < 64; step++) {
            int o_mono = objs[(step * 6) % 24]; /* always PT2D */
            int o_poly = objs[step % 4];        /* 4 shapes: PT2D, PT3D, RECT, CIRCLE */
            int o_mega = objs[step % 6];        /* 6 shapes -> transitions to mega */

            if (pic_record_miss(&stubs[0], (uint8_t)(0), (uint8_t)(0))) {
                acc = XXH64(stubs[0].stub_bytes, (size_t)stubs[0].stub_len, acc);
            }
            if (pic_record_miss(&stubs[1], (uint8_t)(step % 4), (uint8_t)(step % 4))) {
                acc = XXH64(stubs[1].stub_bytes, (size_t)stubs[1].stub_len, acc);
            }
            if (pic_record_miss(&stubs[2], (uint8_t)(step % 6), (uint8_t)(step % 6))) {
                acc = XXH64(stubs[2].stub_bytes, (size_t)stubs[2].stub_len, acc);
            }

            int32_t r0 = pic_rt_dispatch(s_mono, o_mono, step + 1);
            int32_t r1 = pic_rt_dispatch(s_poly, o_poly, step + 2);
            int32_t r2 = pic_rt_dispatch(s_mega, o_mega, step + 3);
            int32_t row[3] = {r0, r1, r2};
            acc = XXH64(row, sizeof(row), acc + (uint64_t)(round * 97 + step));
        }

        int32_t st[3] = {
            pic_rt_site_stats(s_mono),
            pic_rt_site_stats(s_poly),
            pic_rt_site_stats(s_mega)
        };
        acc = XXH64(st, sizeof(st), acc);
    }
    return acc;
}
