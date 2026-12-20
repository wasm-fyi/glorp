module codegen;
import polyhedron;
import fm_project;
import mem;

const int BUF_STRIDE = 24;
const int BUF_CELLS = BUF_STRIDE * BUF_STRIDE;

struct SimBuffers {
    long[BUF_CELLS] grid_orig;
    long[BUF_CELLS] grid_opt;
    long[BUF_CELLS] mat_a;
    long[BUF_CELLS] mat_b;
    long[BUF_CELLS] mat_c_orig;
    long[BUF_CELLS] mat_c_opt;
}

// Generic recursive polyhedral loop-nest executor up to 6 nested loops,
// recording total iterations and invoking kernel_id at leaf.
fn ulong run_poly_rec(
    fm_project::LoopNestBounds* bounds,
    int level,
    long* vals,
    int kernel_id,
    long* buf_dst,
    long* buf_a,
    long* buf_b,
    polyhedron::UnimodularMat* inv_map,
    int orig_loops,
    ulong* out_iters
) {
    if (level == bounds.num_loops) {
        *out_iters += 1;
        // Recover original loop coordinates x = U^{-1} * x_inner
        int np = bounds.num_params;
        int offset_inner = bounds.num_vars_base();
        long[6] x_orig;
        for (int i = 0; i < orig_loops; i++) {
            if (inv_map != null) {
                long s = 0;
                for (int j = 0; j < orig_loops; j++) {
                    s += inv_map.inv[i][j] * vals[offset_inner + j];
                }
                x_orig[i] = s;
            } else {
                x_orig[i] = vals[np + bounds.num_loops - orig_loops + i];
            }
        }

        if (kernel_id == 0) {
            // 2D Wavefront Gauss-Seidel stencil:
            // A[i][j] = A[i-1][j] + A[i-1][j+1] + (i*3 + j*5)
            long i = x_orig[0];
            long j = x_orig[1];
            int idx = (int)(i * BUF_STRIDE + j);
            long v_up = (i > 0) ? buf_dst[(int)((i - 1) * BUF_STRIDE + j)] : 1;
            long v_ur = (i > 0 && j + 1 < (int)vals[1]) ? buf_dst[(int)((i - 1) * BUF_STRIDE + (j + 1))] : 2;
            buf_dst[idx] = (v_up ^ (v_ur + i * 3 + j * 5)) + 7;
            return (ulong)buf_dst[idx];
        } else if (kernel_id == 1) {
            // Triangular 2D symmetric accumulation: 0 <= i < N, i <= j < N
            long i = x_orig[0];
            long j = x_orig[1];
            int idx = (int)(i * BUF_STRIDE + j);
            buf_dst[idx] += (i + 1) * (j + 3) + (buf_a[idx] ^ buf_b[idx]);
            return (ulong)buf_dst[idx];
        } else if (kernel_id == 2) {
            // 3D GEMM: C[i, j] += A[i, k] * B[k, j]
            long i = x_orig[0];
            long j = x_orig[1];
            long k = x_orig[2];
            buf_dst[(int)(i * BUF_STRIDE + j)] +=
                buf_a[(int)(i * BUF_STRIDE + k)] * buf_b[(int)(k * BUF_STRIDE + j)];
            return (ulong)buf_dst[(int)(i * BUF_STRIDE + j)];
        }
        return 0;
    }

    long lb = 0;
    long ub = -1;
    int v_idx = bounds.num_params + level;
    if (!fm_project::eval_level_bounds(&bounds.levels[level], vals, v_idx, &lb, &ub)) {
        return 0;
    }

    ulong acc = 0;
    for (long x = lb; x <= ub; x++) {
        vals[v_idx] = x;
        acc ^= run_poly_rec(bounds, level + 1, vals, kernel_id, buf_dst, buf_a, buf_b, inv_map, orig_loops, out_iters);
    }
    return acc;
}

fn int fm_project::LoopNestBounds.num_vars_base(fm_project::LoopNestBounds* self) {
    // Point loop coordinates start after params + tile loops when tiled
    return self.num_params + (self.num_loops / 2);
}
