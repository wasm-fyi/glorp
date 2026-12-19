#include "mesh_codec.h"
#include "meshoptimizer.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static uint64_t process_mesh(const ProcMesh *mesh, int v_level, int i_ver, uint64_t h) {
    size_t vcount = mesh->vertex_count;
    size_t icount = mesh->index_count;

    uint32_t *opt_idx = (uint32_t *)glorp_malloc(icount * sizeof(uint32_t));
    MeshVertex *opt_verts = (MeshVertex *)glorp_malloc(vcount * sizeof(MeshVertex));

    /* 1. Optimize vertex cache & vertex fetch order */
    meshopt_optimizeVertexCache(opt_idx, mesh->indices, icount, vcount);
    size_t unique_verts = meshopt_optimizeVertexFetch(
        opt_verts, opt_idx, icount, mesh->vertices, vcount, sizeof(MeshVertex));

    /* 2. Encode vertex buffer (transposed byte-plane zigzag delta codec) */
    (void)v_level;
    meshopt_encodeVertexVersion(0);
    size_t vbound = meshopt_encodeVertexBufferBound(unique_verts, sizeof(MeshVertex));
    unsigned char *vbuf = (unsigned char *)glorp_malloc(vbound);
    unsigned char *vstage = (unsigned char *)glorp_malloc(vbound);
    size_t vsize = meshopt_encodeVertexBuffer(vbuf, vbound, opt_verts, unique_verts, sizeof(MeshVertex));

    int32_t vstage_rc = exn_stage_stream(vbuf, (uint64_t)vsize, vstage, (uint64_t)vbound, 0xa0, 0);
    MeshVertex *vdec = (MeshVertex *)glorp_malloc(unique_verts * sizeof(MeshVertex));
    int vdec_rc = meshopt_decodeVertexBuffer(vdec, unique_verts, sizeof(MeshVertex), vstage, vsize);

    uint64_t vmatch = (vstage_rc == 0 && vdec_rc == 0 &&
                       memcmp(opt_verts, vdec, unique_verts * sizeof(MeshVertex)) == 0) ? 1ULL : 0ULL;

    /* 3. Encode index buffer (16-entry vertex FIFO ring codec) */
    meshopt_encodeIndexVersion(i_ver);
    size_t ibound = meshopt_encodeIndexBufferBound(icount, unique_verts);
    unsigned char *ibuf = (unsigned char *)glorp_malloc(ibound);
    unsigned char *istage = (unsigned char *)glorp_malloc(ibound);
    size_t isize = meshopt_encodeIndexBuffer(ibuf, ibound, opt_idx, icount);

    int32_t istage_rc = exn_stage_stream(ibuf, (uint64_t)isize, istage, (uint64_t)ibound, 0xe0, 0);
    uint32_t *idec = (uint32_t *)glorp_malloc(icount * sizeof(uint32_t));
    int idec_rc = meshopt_decodeIndexBuffer(idec, icount, sizeof(uint32_t), istage, isize);

    uint64_t imatch = (istage_rc == 0 && idec_rc == 0 &&
                       memcmp(opt_idx, idec, icount * sizeof(uint32_t)) == 0) ? 1ULL : 0ULL;

    /* 4. Also encode index sequence */
    size_t sbound = meshopt_encodeIndexSequenceBound(icount, unique_verts);
    unsigned char *sbuf = (unsigned char *)glorp_malloc(sbound);
    size_t ssize = meshopt_encodeIndexSequence(sbuf, sbound, opt_idx, icount);
    uint32_t *sdec = (uint32_t *)glorp_malloc(icount * sizeof(uint32_t));
    int sdec_rc = meshopt_decodeIndexSequence(sdec, icount, sizeof(uint32_t), sbuf, ssize);
    uint64_t smatch = (sdec_rc == 0 && memcmp(opt_idx, sdec, icount * sizeof(uint32_t)) == 0) ? 1ULL : 0ULL;

    /* 5. Exercise Wasm 3.0 exception handling on corrupted & truncated streams */
    unsigned char corrupt_v[32];
    memcpy(corrupt_v, vbuf, vsize < 32 ? vsize : 32);
    corrupt_v[0] = 0x55; /* invalid header tag */
    int32_t ex_corrupt = exn_stage_stream(corrupt_v, 32, vstage, (uint64_t)vbound, 0xa0, -7);
    int32_t ex_trunc = exn_stage_stream(vbuf, 2, vstage, (uint64_t)vbound, 0xa0, 0);

    unsigned char corrupt_i[32];
    memcpy(corrupt_i, ibuf, isize < 32 ? isize : 32);
    corrupt_i[isize > 8 ? 5 : 1] ^= 0xff;
    int bad_dec_rc = meshopt_decodeIndexBuffer(idec, icount, sizeof(uint32_t), corrupt_i, 12);
    int32_t ex_bad_dec = exn_stage_stream(ibuf, (uint64_t)isize, istage, (uint64_t)ibound, 0xe0, bad_dec_rc ? bad_dec_rc : -3);

    uint64_t meta_words[9] = {
        (uint64_t)unique_verts, (uint64_t)vsize, (uint64_t)isize, (uint64_t)ssize,
        vmatch, imatch, smatch,
        (uint64_t)(int64_t)ex_corrupt ^ ((uint64_t)(int64_t)ex_trunc << 16),
        (uint64_t)(int64_t)ex_bad_dec
    };
    h = XXH64(meta_words, sizeof(meta_words), h);
    h = XXH64(vbuf, vsize, h);
    h = XXH64(ibuf, isize, h);
    h = XXH64(sbuf, ssize, h);
    return h;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    exn_codec_reset();
    meshopt_setAllocator(glorp_malloc, glorp_free);

    ProcMesh grid, torus, sphere;
    mesh_gen_grid(&grid, 48, 48, 0x13579bdf2468ace0ULL);
    mesh_gen_torus(&torus, 40, 28, 0xdeadbeefcafebabeULL);
    mesh_gen_sphere(&sphere, 32, 48, 0x9e3779b97f4a7c15ULL);

    uint64_t h = 0x243f6a8885a308d3ULL;
    h = process_mesh(&grid, 2, 1, h);
    h = process_mesh(&grid, 3, 1, h);
    h = process_mesh(&torus, 2, 0, h);
    h = process_mesh(&torus, 3, 1, h);
    h = process_mesh(&sphere, 2, 1, h);
    h ^= exn_get_digest();
    return h;
}
