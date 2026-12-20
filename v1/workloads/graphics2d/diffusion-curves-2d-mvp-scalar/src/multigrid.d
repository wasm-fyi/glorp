module multigrid;

import core.simd;
import raster_bc : splat4, GRID_SIZE;

@nogc nothrow:

enum size_t NUM_LEVELS = 6; // 128, 64, 32, 16, 8, 4
enum size_t TOTAL_PYRAMID_CELLS = 128*128 + 64*64 + 32*32 + 16*16 + 8*8 + 4*4;

struct PyramidLevel {
    size_t dim;
    size_t offset;
}

__gshared PyramidLevel[NUM_LEVELS] LEVELS = [
    PyramidLevel(128, 0),
    PyramidLevel(64,  128*128),
    PyramidLevel(32,  128*128 + 64*64),
    PyramidLevel(16,  128*128 + 64*64 + 32*32),
    PyramidLevel(8,   128*128 + 64*64 + 32*32 + 16*16),
    PyramidLevel(4,   128*128 + 64*64 + 32*32 + 16*16 + 8*8),
];

/// Weighted Jacobi smoothing pass on `dim x dim` grid using SIMD128 float4 across RGBA
void smoothJacobi(
    float4* u,
    float4* scratch,
    const(float4)* rhs,
    const(ubyte)* mask,
    size_t dim,
    int iters
) {
    float4 quarter = splat4(0.25f);
    float4 omega = splat4(0.82f);
    float4 oneMinusOmega = splat4(1.0f - 0.82f);

    for (int it = 0; it < iters; ++it) {
        for (size_t y = 0; y < dim; ++y) {
            size_t yu = (y > 0) ? (y - 1) : 0;
            size_t yd = (y + 1 < dim) ? (y + 1) : (dim - 1);
            const size_t rowOff = y * dim;
            const size_t upOff = yu * dim;
            const size_t dnOff = yd * dim;

            for (size_t x = 0; x < dim; ++x) {
                size_t idx = rowOff + x;
                if (mask[idx] != 0) {
                    scratch[idx] = u[idx];
                    continue;
                }
                size_t xl = (x > 0) ? (x - 1) : 0;
                size_t xr = (x + 1 < dim) ? (x + 1) : (dim - 1);

                float4 sumN = u[upOff + x] + u[dnOff + x] + u[rowOff + xl] + u[rowOff + xr];
                float4 target = (sumN - rhs[idx]) * quarter;
                scratch[idx] = u[idx] * oneMinusOmega + target * omega;
            }
        }
        // Copy back (skip edges if masked)
        for (size_t i = 0; i < dim * dim; ++i) {
            if (mask[i] == 0) {
                u[i] = scratch[i];
            }
        }
    }
}

/// Mask-aware restriction from fine (2N x 2N) to coarse (N x N)
void restrictLevel(
    const(float4)* uFine,
    const(float4)* rhsFine,
    const(ubyte)* maskFine,
    float4* uCoarse,
    float4* rhsCoarse,
    ubyte* maskCoarse,
    size_t dimCoarse
) {
    size_t dimFine = dimCoarse << 1;
    float4 zero4 = splat4(0.0f);
    float4 four = splat4(4.0f);

    for (size_t cy = 0; cy < dimCoarse; ++cy) {
        size_t fy0 = cy << 1;
        size_t fy1 = fy0 + 1;
        for (size_t cx = 0; cx < dimCoarse; ++cx) {
            size_t fx0 = cx << 1;
            size_t fx1 = fx0 + 1;

            size_t i00 = fy0 * dimFine + fx0;
            size_t i10 = fy0 * dimFine + fx1;
            size_t i01 = fy1 * dimFine + fx0;
            size_t i11 = fy1 * dimFine + fx1;

            ubyte m00 = maskFine[i00];
            ubyte m10 = maskFine[i10];
            ubyte m01 = maskFine[i01];
            ubyte m11 = maskFine[i11];
            int bcCount = cast(int)m00 + cast(int)m10 + cast(int)m01 + cast(int)m11;

            size_t cIdx = cy * dimCoarse + cx;
            if (bcCount > 0) {
                float4 sum = zero4;
                if (m00) sum = sum + uFine[i00];
                if (m10) sum = sum + uFine[i10];
                if (m01) sum = sum + uFine[i01];
                if (m11) sum = sum + uFine[i11];
                uCoarse[cIdx] = sum / splat4(cast(float)bcCount);
                rhsCoarse[cIdx] = zero4;
                maskCoarse[cIdx] = 1;
            } else {
                // Compute fine residual r = rhsFine - (4*u - sum_neighbors) and average * 4
                float4 rSum = zero4;
                size_t[4] pts = [i00, i10, i01, i11];
                size_t[4] xs  = [fx0, fx1, fx0, fx1];
                size_t[4] ys  = [fy0, fy0, fy1, fy1];
                foreach (k; 0 .. 4) {
                    size_t idx = pts[k];
                    size_t x = xs[k];
                    size_t y = ys[k];
                    size_t xl = (x > 0) ? (x - 1) : 0;
                    size_t xr = (x + 1 < dimFine) ? (x + 1) : (dimFine - 1);
                    size_t yu = (y > 0) ? (y - 1) : 0;
                    size_t yd = (y + 1 < dimFine) ? (y + 1) : (dimFine - 1);
                    float4 lap = uFine[yu * dimFine + x] + uFine[yd * dimFine + x] +
                                 uFine[y * dimFine + xl] + uFine[y * dimFine + xr] -
                                 uFine[idx] * four;
                    float4 res = rhsFine[idx] - lap;
                    rSum = rSum + res;
                }
                uCoarse[cIdx] = zero4;
                rhsCoarse[cIdx] = rSum; // scaled by h_c^2 / h_f^2 = 4 * (rSum / 4)
                maskCoarse[cIdx] = 0;
            }
        }
    }
}

/// Prolongate coarse correction (or initial solution) onto fine free pixels
void prolongateLevel(
    const(float4)* uCoarse,
    float4* uFine,
    const(ubyte)* maskFine,
    size_t dimCoarse,
    bool overwrite
) {
    size_t dimFine = dimCoarse << 1;
    float4 w9 = splat4(9.0f / 16.0f);
    float4 w3 = splat4(3.0f / 16.0f);
    float4 w1 = splat4(1.0f / 16.0f);

    for (size_t fy = 0; fy < dimFine; ++fy) {
        size_t cy0 = fy >> 1;
        int dy = ((fy & 1) == 0) ? -1 : 1;
        int cy1i = cast(int)cy0 + dy;
        if (cy1i < 0) cy1i = 0;
        if (cy1i >= cast(int)dimCoarse) cy1i = cast(int)dimCoarse - 1;
        size_t cy1 = cast(size_t)cy1i;

        for (size_t fx = 0; fx < dimFine; ++fx) {
            size_t fIdx = fy * dimFine + fx;
            if (maskFine[fIdx] != 0) continue;

            size_t cx0 = fx >> 1;
            int dx = ((fx & 1) == 0) ? -1 : 1;
            int cx1i = cast(int)cx0 + dx;
            if (cx1i < 0) cx1i = 0;
            if (cx1i >= cast(int)dimCoarse) cx1i = cast(int)dimCoarse - 1;
            size_t cx1 = cast(size_t)cx1i;

            float4 val = uCoarse[cy0 * dimCoarse + cx0] * w9 +
                         uCoarse[cy0 * dimCoarse + cx1] * w3 +
                         uCoarse[cy1 * dimCoarse + cx0] * w3 +
                         uCoarse[cy1 * dimCoarse + cx1] * w1;

            if (overwrite) {
                uFine[fIdx] = val;
            } else {
                uFine[fIdx] = uFine[fIdx] + val;
            }
        }
    }
}

void solveMultigridPyramid(
    float4* uPyr,
    float4* rhsPyr,
    ubyte* maskPyr,
    float4* scratch
) {
    // Clear rhs at level 0 (harmonic Laplace equation: L*u = 0)
    float4 zero4 = splat4(0.0f);
    for (size_t i = 0; i < GRID_SIZE * GRID_SIZE; ++i) {
        rhsPyr[i] = zero4;
    }

    // Build initial boundary mask hierarchy and coarse-to-fine warm start (Full Multigrid init)
    for (size_t lvl = 0; lvl + 1 < NUM_LEVELS; ++lvl) {
        size_t fOff = LEVELS[lvl].offset;
        size_t cOff = LEVELS[lvl + 1].offset;
        restrictLevel(
            uPyr + fOff, rhsPyr + fOff, maskPyr + fOff,
            uPyr + cOff, rhsPyr + cOff, maskPyr + cOff,
            LEVELS[lvl + 1].dim
        );
    }

    // Solve coarsest level (4x4) directly with 16 Jacobi iterations
    size_t coarsestOff = LEVELS[NUM_LEVELS - 1].offset;
    size_t coarsestDim = LEVELS[NUM_LEVELS - 1].dim;
    smoothJacobi(uPyr + coarsestOff, scratch, rhsPyr + coarsestOff, maskPyr + coarsestOff, coarsestDim, 16);

    // Coarse-to-fine Full Multigrid initialization
    for (int lvl = cast(int)NUM_LEVELS - 2; lvl >= 0; --lvl) {
        size_t fOff = LEVELS[lvl].offset;
        size_t cOff = LEVELS[lvl + 1].offset;
        prolongateLevel(uPyr + cOff, uPyr + fOff, maskPyr + fOff, LEVELS[lvl + 1].dim, true);
        smoothJacobi(uPyr + fOff, scratch, rhsPyr + fOff, maskPyr + fOff, LEVELS[lvl].dim, 4);
    }

    // Run 8 V-cycles for smooth harmonic convergence
    for (int cyc = 0; cyc < 8; ++cyc) {
        // Downstroke
        for (size_t lvl = 0; lvl + 1 < NUM_LEVELS; ++lvl) {
            size_t fOff = LEVELS[lvl].offset;
            size_t cOff = LEVELS[lvl + 1].offset;
            smoothJacobi(uPyr + fOff, scratch, rhsPyr + fOff, maskPyr + fOff, LEVELS[lvl].dim, 3);
            restrictLevel(
                uPyr + fOff, rhsPyr + fOff, maskPyr + fOff,
                uPyr + cOff, rhsPyr + cOff, maskPyr + cOff,
                LEVELS[lvl + 1].dim
            );
            // Residual correction solve at coarse level needs BC correction = 0
            for (size_t i = 0; i < LEVELS[lvl + 1].dim * LEVELS[lvl + 1].dim; ++i) {
                if (maskPyr[cOff + i] != 0) {
                    uPyr[cOff + i] = zero4;
                }
            }
        }

        smoothJacobi(uPyr + coarsestOff, scratch, rhsPyr + coarsestOff, maskPyr + coarsestOff, coarsestDim, 12);

        // Upstroke
        for (int lvl = cast(int)NUM_LEVELS - 2; lvl >= 0; --lvl) {
            size_t fOff = LEVELS[lvl].offset;
            size_t cOff = LEVELS[lvl + 1].offset;
            prolongateLevel(uPyr + cOff, uPyr + fOff, maskPyr + fOff, LEVELS[lvl + 1].dim, false);
            smoothJacobi(uPyr + fOff, scratch, rhsPyr + fOff, maskPyr + fOff, LEVELS[lvl].dim, 3);
        }
    }
}
