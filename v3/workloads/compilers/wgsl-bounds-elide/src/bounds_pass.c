#include "wgsl_ir.h"
#include "glorp_shim.h"

uint32_t build_wgsl_kernels(WgslKernel* out_kernels, uint32_t max_k) {
    uint32_t cnt = 0;
    uint64_t rng = 0x9e3779b97f4a7c15ULL;

    while (cnt < max_k) {
        WgslKernel* k = &out_kernels[cnt];
        uint64_t r = glorp_splitmix64(&rng);

        k->wg_x = (r & 1) ? 16u : 8u;
        k->wg_y = (r & 2) ? 16u : 8u;
        k->logical_w = 64u + (uint32_t)((r >> 4) % 192u);
        k->logical_h = 64u + (uint32_t)((r >> 12) % 192u);
        k->disp_x = (k->logical_w + k->wg_x - 1u) / k->wg_x;
        k->disp_y = (k->logical_h + k->wg_y - 1u) / k->wg_y;
        k->n_accesses = 0;

        uint32_t stride_w = k->logical_w;
        uint32_t full_buf = k->logical_w * k->logical_h;

        /* 1. Guarded 2D image access: if (gid.x < W && gid.y < H) buf[gid.y * W + gid.x] -> ELIDABLE! */
        k->accesses[k->n_accesses++] = (BufferAccess){
            0, full_buf,
            {1, (int32_t)stride_w, 0, 0, 0, 0, 0, 0},
            GUARD_BOTH_LT, false, 0, 0, true, false
        };

        /* 2. Unguarded padded workgroup dispatch: gid.x can overshoot logical_w! -> MUST KEEP CLAMP! */
        k->accesses[k->n_accesses++] = (BufferAccess){
            0, full_buf,
            {1, (int32_t)stride_w, 0, 0, 0, 0, 0, 0},
            GUARD_NONE, false, 0, 0, true, false
        };

        /* 3. Halo 3x3 stencil accesses under GUARD_HALO_1 (1 <= gid < W-1): neighbors [-1..+1] -> ELIDABLE! */
        for (int32_t dy = -1; dy <= 1; dy++) {
            for (int32_t dx = -1; dx <= 1; dx++) {
                k->accesses[k->n_accesses++] = (BufferAccess){
                    1, full_buf,
                    {1, (int32_t)stride_w, 0, 0, 0, 0, 0, dy * (int32_t)stride_w + dx},
                    GUARD_HALO_1, false, 0, 0, true, false
                };
            }
        }

        /* 4. Tiled GEMM loop over K_tiles with local_invocation_id & workgroup_id */
        int32_t k_dim = 32;
        uint32_t a_len = k->disp_y * k->wg_y * (uint32_t)k_dim;
        k->accesses[k->n_accesses++] = (BufferAccess){
            2, a_len,
            {0, (int32_t)k_dim, 0, 0, 0, 0, 1, 0},
            GUARD_NONE, true, 0, k_dim, true, false
        };

        /* 5. Deliberate out-of-bounds loop offset -> MUST KEEP CLAMP! */
        k->accesses[k->n_accesses++] = (BufferAccess){
            2, a_len,
            {0, (int32_t)k_dim, 0, 0, 0, 0, 1, 4},
            GUARD_NONE, true, 0, k_dim, true, false
        };

        /* 6. Shared workgroup tile array [wg_x * wg_y] indexed by lid.y * wg_x + lid.x -> ELIDABLE! */
        k->accesses[k->n_accesses++] = (BufferAccess){
            3, k->wg_x * k->wg_y,
            {0, 0, 1, (int32_t)k->wg_x, 0, 0, 0, 0},
            GUARD_NONE, false, 0, 0, true, false
        };

        cnt++;
    }
    return cnt;
}

uint32_t run_bounds_elision_pass(WgslKernel* k, uint32_t proof_base_idx) {
    Interval base_gx = iv_make(0, (int64_t)k->disp_x * k->wg_x - 1);
    Interval base_gy = iv_make(0, (int64_t)k->disp_y * k->wg_y - 1);
    Interval base_lx = iv_make(0, (int64_t)k->wg_x - 1);
    Interval base_ly = iv_make(0, (int64_t)k->wg_y - 1);
    Interval base_wx = iv_make(0, (int64_t)k->disp_x - 1);
    Interval base_wy = iv_make(0, (int64_t)k->disp_y - 1);

    uint32_t elided_cnt = 0;
    for (uint32_t i = 0; i < k->n_accesses; i++) {
        BufferAccess* acc = &k->accesses[i];
        Interval gx = base_gx;
        Interval gy = base_gy;

        if (acc->guard == GUARD_GX_LT_W || acc->guard == GUARD_BOTH_LT) {
            gx = iv_clamp_max(gx, (int64_t)k->logical_w - 1);
        }
        if (acc->guard == GUARD_GY_LT_H || acc->guard == GUARD_BOTH_LT) {
            gy = iv_clamp_max(gy, (int64_t)k->logical_h - 1);
        }
        if (acc->guard == GUARD_HALO_1) {
            gx = iv_clamp_min(iv_clamp_max(gx, (int64_t)k->logical_w - 2), 1);
            gy = iv_clamp_min(iv_clamp_max(gy, (int64_t)k->logical_h - 2), 1);
        }

        Interval iv_loop = acc->has_loop ? iv_make(acc->loop_lo, acc->loop_hi - 1) : iv_make(0, 0);

        Interval idx = iv_make(acc->sub.offset, acc->sub.offset);
        idx = iv_add(idx, iv_scale(gx, acc->sub.c_gx));
        idx = iv_add(idx, iv_scale(gy, acc->sub.c_gy));
        idx = iv_add(idx, iv_scale(base_lx, acc->sub.c_lx));
        idx = iv_add(idx, iv_scale(base_ly, acc->sub.c_ly));
        idx = iv_add(idx, iv_scale(base_wx, acc->sub.c_wx));
        idx = iv_add(idx, iv_scale(base_wy, acc->sub.c_wy));
        idx = iv_add(idx, iv_scale(iv_loop, acc->sub.c_loop));

        bool safe = (idx.lo >= 0) && (idx.hi < (int64_t)acc->buf_len);
        acc->elided = safe;
        acc->clamped = !safe;
        if (safe) elided_cnt++;

        mm_record_proof(proof_base_idx + i, (int32_t)idx.lo, (int32_t)idx.hi, (int32_t)acc->buf_len, safe ? 1 : 0);
    }
    return elided_cnt;
}
