#include "klt.hpp"

namespace klt {

struct CornerCand {
    int16_t x;
    int16_t y;
    float score;
};

int reseed_shi_tomasi(
    const PyrLevel& lvl0,
    FeatureTrack* pool,
    int max_tracks,
    uint32_t& next_id,
    float min_eigen_th,
    float min_dist
) {
    const int w = lvl0.img.w;
    const int h = lvl0.img.h;
    const int border = 6;

    float* eig = static_cast<float*>(glorp_calloc(static_cast<size_t>(w) * h, sizeof(float)));

    /* Compute Shi-Tomasi min eigenvalue of 5x5 structure tensor */
    for (int y = border; y < h - border; ++y) {
        for (int x = border; x < w - border; ++x) {
            float gxx = 0.0f, gyy = 0.0f, gxy = 0.0f;
            for (int dy = -2; dy <= 2; ++dy) {
                for (int dx = -2; dx <= 2; ++dx) {
                    float ix = lvl0.ix.at(x + dx, y + dy);
                    float iy = lvl0.iy.at(x + dx, y + dy);
                    gxx += ix * ix;
                    gyy += iy * iy;
                    gxy += ix * iy;
                }
            }
            float tr = gxx + gyy;
            float diff = gxx - gyy;
            float disc = sqrtf(diff * diff + 4.0f * gxy * gxy);
            eig[y * w + x] = 0.5f * (tr - disc);
        }
    }

    /* Collect local 3x3 maxima above threshold */
    const int max_cands = 1024;
    CornerCand* cands = static_cast<CornerCand*>(glorp_malloc(max_cands * sizeof(CornerCand)));
    int n_cands = 0;

    for (int y = border; y < h - border; ++y) {
        for (int x = border; x < w - border; ++x) {
            float s = eig[y * w + x];
            if (s < min_eigen_th) continue;
            bool is_max = true;
            for (int dy = -1; dy <= 1 && is_max; ++dy) {
                for (int dx = -1; dx <= 1; ++dx) {
                    if (dx == 0 && dy == 0) continue;
                    if (eig[(y + dy) * w + (x + dx)] > s) {
                        is_max = false;
                        break;
                    }
                }
            }
            if (is_max && n_cands < max_cands) {
                cands[n_cands++] = { static_cast<int16_t>(x), static_cast<int16_t>(y), s };
            }
        }
    }

    /* Sort candidates descending by Shi-Tomasi eigenvalue */
    for (int i = 1; i < n_cands; ++i) {
        CornerCand key = cands[i];
        int j = i - 1;
        while (j >= 0 && cands[j].score < key.score) {
            cands[j + 1] = cands[j];
            --j;
        }
        cands[j + 1] = key;
    }

    const float min_d2 = min_dist * min_dist;
    int added = 0;

    for (int c = 0; c < n_cands; ++c) {
        int free_slot = -1;
        for (int i = 0; i < max_tracks; ++i) {
            if (!pool[i].active) {
                if (free_slot < 0) free_slot = i;
            }
        }
        if (free_slot < 0) break;

        float cx = static_cast<float>(cands[c].x);
        float cy = static_cast<float>(cands[c].y);
        bool too_close = false;
        for (int i = 0; i < max_tracks; ++i) {
            if (!pool[i].active) continue;
            float dx = pool[i].x - cx;
            float dy = pool[i].y - cy;
            if (dx * dx + dy * dy < min_d2) {
                too_close = true;
                break;
            }
        }
        if (too_close) continue;

        pool[free_slot].id = next_id++;
        pool[free_slot].x = cx;
        pool[free_slot].y = cy;
        pool[free_slot].score = cands[c].score;
        pool[free_slot].fb_err = 0.0f;
        pool[free_slot].age = 1;
        pool[free_slot].active = true;
        ++added;
    }

    glorp_free(cands);
    glorp_free(eig);
    return added;
}

} // namespace klt
