module fmm_inpaint;

import types;
import heap;

@nogc nothrow:

private float solveEikonalPair(float t1, float t2) {
    float sol = 1.0e6f;
    if (t1 < 1.0e5f && t2 < 1.0e5f) {
        float d = t1 - t2;
        float disc = 2.0f - d * d;
        if (disc >= 0.0f) {
            float r = sqrtf(disc);
            float s = 0.5f * (t1 + t2 + r);
            if (s >= t1 && s >= t2) {
                sol = s;
            } else {
                float mn = (t1 < t2) ? t1 : t2;
                sol = mn + 1.0f;
            }
        } else {
            float mn = (t1 < t2) ? t1 : t2;
            sol = mn + 1.0f;
        }
    } else if (t1 < 1.0e5f) {
        sol = t1 + 1.0f;
    } else if (t2 < 1.0e5f) {
        sol = t2 + 1.0f;
    }
    return sol;
}

private float solveEikonal(const(InpaintGrid)* grid, int x, int y) {
    float tx = 1.0e6f;
    float ty = 1.0e6f;

    if (x > 0 && grid.flag[y * IMG_W + (x - 1)] == FMM_KNOWN) {
        float v = grid.dist[y * IMG_W + (x - 1)];
        if (v < tx) tx = v;
    }
    if (x + 1 < IMG_W && grid.flag[y * IMG_W + (x + 1)] == FMM_KNOWN) {
        float v = grid.dist[y * IMG_W + (x + 1)];
        if (v < tx) tx = v;
    }
    if (y > 0 && grid.flag[(y - 1) * IMG_W + x] == FMM_KNOWN) {
        float v = grid.dist[(y - 1) * IMG_W + x];
        if (v < ty) ty = v;
    }
    if (y + 1 < IMG_H && grid.flag[(y + 1) * IMG_W + x] == FMM_KNOWN) {
        float v = grid.dist[(y + 1) * IMG_W + x];
        if (v < ty) ty = v;
    }
    return solveEikonalPair(tx, ty);
}

private void computeStructureTensor(InpaintGrid* grid) {
    for (int y = 0; y < IMG_H; y++) {
        for (int x = 0; x < IMG_W; x++) {
            int idx = y * IMG_W + x;
            if (grid.mask[idx] != 0) {
                grid.jxx[idx] = 0.0f;
                grid.jxy[idx] = 0.0f;
                grid.jyy[idx] = 0.0f;
                continue;
            }
            int xm = (x > 0) ? x - 1 : x;
            int xp = (x + 1 < IMG_W) ? x + 1 : x;
            int ym = (y > 0) ? y - 1 : y;
            int yp = (y + 1 < IMG_H) ? y + 1 : y;

            float l_xm = 0.3f * grid.r[y * IMG_W + xm] + 0.59f * grid.g[y * IMG_W + xm] + 0.11f * grid.b[y * IMG_W + xm];
            float l_xp = 0.3f * grid.r[y * IMG_W + xp] + 0.59f * grid.g[y * IMG_W + xp] + 0.11f * grid.b[y * IMG_W + xp];
            float l_ym = 0.3f * grid.r[ym * IMG_W + x] + 0.59f * grid.g[ym * IMG_W + x] + 0.11f * grid.b[ym * IMG_W + x];
            float l_yp = 0.3f * grid.r[yp * IMG_W + x] + 0.59f * grid.g[yp * IMG_W + x] + 0.11f * grid.b[yp * IMG_W + x];

            float gx = (grid.mask[y * IMG_W + xm] == 0 && grid.mask[y * IMG_W + xp] == 0) ? 0.5f * (l_xp - l_xm) : 0.0f;
            float gy = (grid.mask[ym * IMG_W + x] == 0 && grid.mask[yp * IMG_W + x] == 0) ? 0.5f * (l_yp - l_ym) : 0.0f;

            grid.jxx[idx] = gx * gx;
            grid.jxy[idx] = gx * gy;
            grid.jyy[idx] = gy * gy;
        }
    }
}

private void inpaintPixel(InpaintGrid* grid, int x, int y) {
    int idx = y * IMG_W + x;

    /* Estimate local eikonal normal gradT */
    float grad_tx = 0.0f;
    float grad_ty = 0.0f;
    if (x > 0 && x + 1 < IMG_W && grid.flag[idx - 1] == FMM_KNOWN && grid.flag[idx + 1] == FMM_KNOWN) {
        grad_tx = 0.5f * (grid.dist[idx + 1] - grid.dist[idx - 1]);
    } else if (x > 0 && grid.flag[idx - 1] == FMM_KNOWN) {
        grad_tx = grid.dist[idx] - grid.dist[idx - 1];
    } else if (x + 1 < IMG_W && grid.flag[idx + 1] == FMM_KNOWN) {
        grad_tx = grid.dist[idx + 1] - grid.dist[idx];
    }

    if (y > 0 && y + 1 < IMG_H && grid.flag[idx - IMG_W] == FMM_KNOWN && grid.flag[idx + IMG_W] == FMM_KNOWN) {
        grad_ty = 0.5f * (grid.dist[idx + IMG_W] - grid.dist[idx - IMG_W]);
    } else if (y > 0 && grid.flag[idx - IMG_W] == FMM_KNOWN) {
        grad_ty = grid.dist[idx] - grid.dist[idx - IMG_W];
    } else if (y + 1 < IMG_H && grid.flag[idx + IMG_W] == FMM_KNOWN) {
        grad_ty = grid.dist[idx + IMG_W] - grid.dist[idx];
    }

    enum int RAD = 4;
    float w_sum = 0.0f;
    float sum_r = 0.0f, sum_g = 0.0f, sum_b = 0.0f;
    float sum_jxx = 0.0f, sum_jxy = 0.0f, sum_jyy = 0.0f;

    /* Accumulate structure tensor over known neighborhood to find dominant edge tangent */
    for (int dy = -RAD; dy <= RAD; dy++) {
        int ny = y + dy;
        if (ny < 0 || ny >= IMG_H) continue;
        for (int dx = -RAD; dx <= RAD; dx++) {
            int nx = x + dx;
            if (nx < 0 || nx >= IMG_W) continue;
            if (dx * dx + dy * dy > RAD * RAD) continue;
            int nidx = ny * IMG_W + nx;
            if (grid.flag[nidx] != FMM_KNOWN) continue;
            sum_jxx += grid.jxx[nidx];
            sum_jxy += grid.jxy[nidx];
            sum_jyy += grid.jyy[nidx];
        }
    }

    float trace = sum_jxx + sum_jyy;
    float diff = sum_jxx - sum_jyy;
    float rad_eig = sqrtf(diff * diff + 4.0f * sum_jxy * sum_jxy);
    float coh = (trace > 1e-3f) ? (rad_eig / trace) : 0.0f;
    /* Isophote tangent vector orthogonal to largest gradient eigenvector */
    float tx_iso = 1.0f, ty_iso = 0.0f;
    if (rad_eig > 1e-5f) {
        float vx = 2.0f * sum_jxy;
        float vy = -(sum_jxx - sum_jyy + rad_eig);
        float vn = sqrtf(vx * vx + vy * vy) + 1e-6f;
        /* Tangent is (-vy, vx) or (vx, vy) depending on sign */
        tx_iso = -vy / vn;
        ty_iso = vx / vn;
    }

    float t_cur = grid.dist[idx];

    for (int dy = -RAD; dy <= RAD; dy++) {
        int ny = y + dy;
        if (ny < 0 || ny >= IMG_H) continue;
        for (int dx = -RAD; dx <= RAD; dx++) {
            int nx = x + dx;
            if (nx < 0 || nx >= IMG_W) continue;
            int d2 = dx * dx + dy * dy;
            if (d2 == 0 || d2 > RAD * RAD) continue;
            int nidx = ny * IMG_W + nx;
            if (grid.flag[nidx] != FMM_KNOWN) continue;

            float rx = cast(float)dx;
            float ry = cast(float)dy;
            float dist_r = sqrtf(cast(float)d2);

            /* Telea weights: directional * geometric * level-set + coherence alignment */
            float dir_w = fabsf(rx * grad_tx + ry * grad_ty) / dist_r;
            if (dir_w < 1e-3f) dir_w = 1e-3f;
            float dst_w = 1.0f / (cast(float)d2 * dist_r);
            float lev_w = 1.0f / (1.0f + fabsf(t_cur - grid.dist[nidx]));

            float iso_dot = fabsf(rx * tx_iso + ry * ty_iso) / dist_r;
            float coh_w = (1.0f - coh) + coh * (0.25f + 0.75f * iso_dot);

            float w = dir_w * dst_w * lev_w * coh_w;

            /* First-order Taylor gradient extrapolation from known neighborhood */
            float gr_x = 0.0f, gr_y = 0.0f;
            float gg_x = 0.0f, gg_y = 0.0f;
            float gb_x = 0.0f, gb_y = 0.0f;
            if (nx > 0 && nx + 1 < IMG_W && grid.flag[nidx - 1] == FMM_KNOWN && grid.flag[nidx + 1] == FMM_KNOWN) {
                gr_x = 0.5f * (grid.r[nidx + 1] - grid.r[nidx - 1]);
                gg_x = 0.5f * (grid.g[nidx + 1] - grid.g[nidx - 1]);
                gb_x = 0.5f * (grid.b[nidx + 1] - grid.b[nidx - 1]);
            }
            if (ny > 0 && ny + 1 < IMG_H && grid.flag[nidx - IMG_W] == FMM_KNOWN && grid.flag[nidx + IMG_W] == FMM_KNOWN) {
                gr_y = 0.5f * (grid.r[nidx + IMG_W] - grid.r[nidx - IMG_W]);
                gg_y = 0.5f * (grid.g[nidx + IMG_W] - grid.g[nidx - IMG_W]);
                gb_y = 0.5f * (grid.b[nidx + IMG_W] - grid.b[nidx - IMG_W]);
            }

            float ir = grid.r[nidx] - (gr_x * rx + gr_y * ry) * 0.35f;
            float ig = grid.g[nidx] - (gg_x * rx + gg_y * ry) * 0.35f;
            float ib = grid.b[nidx] - (gb_x * rx + gb_y * ry) * 0.35f;

            if (ir < 0.0f) ir = 0.0f; else if (ir > 255.0f) ir = 255.0f;
            if (ig < 0.0f) ig = 0.0f; else if (ig > 255.0f) ig = 255.0f;
            if (ib < 0.0f) ib = 0.0f; else if (ib > 255.0f) ib = 255.0f;

            sum_r += w * ir;
            sum_g += w * ig;
            sum_b += w * ib;
            w_sum += w;
        }
    }

    if (w_sum > 1e-12f) {
        grid.r[idx] = sum_r / w_sum;
        grid.g[idx] = sum_g / w_sum;
        grid.b[idx] = sum_b / w_sum;
    }
}

uint runTeleaFmmInpaint(InpaintGrid* grid, MinHeap* heap) {
    computeStructureTensor(grid);
    heap.reset(grid);

    for (int i = 0; i < IMG_PIX; i++) {
        if (grid.mask[i] == 0) {
            grid.flag[i] = FMM_KNOWN;
            grid.dist[i] = 0.0f;
        } else {
            grid.flag[i] = FMM_INSIDE;
            grid.dist[i] = 1.0e6f;
        }
    }

    /* Seed initial narrow band along mask boundary */
    immutable int[4] dx4 = [1, -1, 0, 0];
    immutable int[4] dy4 = [0, 0, 1, -1];

    for (int y = 0; y < IMG_H; y++) {
        for (int x = 0; x < IMG_W; x++) {
            int idx = y * IMG_W + x;
            if (grid.flag[idx] != FMM_INSIDE) continue;
            bool touches_known = false;
            for (int k = 0; k < 4; k++) {
                int nx = x + dx4[k];
                int ny = y + dy4[k];
                if (nx >= 0 && nx < IMG_W && ny >= 0 && ny < IMG_H) {
                    if (grid.flag[ny * IMG_W + nx] == FMM_KNOWN) {
                        touches_known = true;
                        break;
                    }
                }
            }
            if (touches_known) {
                grid.flag[idx] = FMM_BAND;
                grid.dist[idx] = solveEikonal(grid, x, y);
                heap.pushOrUpdate(grid, idx);
            }
        }
    }

    uint marched = 0;
    while (heap.size > 0) {
        int pix = heap.popMin(grid);
        int x = pix % IMG_W;
        int y = pix / IMG_W;

        inpaintPixel(grid, x, y);
        grid.flag[pix] = FMM_KNOWN;
        marched++;

        for (int k = 0; k < 4; k++) {
            int nx = x + dx4[k];
            int ny = y + dy4[k];
            if (nx < 0 || nx >= IMG_W || ny < 0 || ny >= IMG_H) continue;
            int nidx = ny * IMG_W + nx;
            if (grid.flag[nidx] == FMM_KNOWN) continue;

            float new_t = solveEikonal(grid, nx, ny);
            if (new_t < grid.dist[nidx]) {
                grid.dist[nidx] = new_t;
            }
            if (grid.flag[nidx] == FMM_INSIDE) {
                grid.flag[nidx] = FMM_BAND;
            }
            heap.pushOrUpdate(grid, nidx);
        }
    }

    return marched;
}
