#include "slug.h"
#include "glorp_shim.h"
#include <string.h>

static void band_push(SlugBandList *list, uint16_t curve_idx) {
    if (list->count == list->cap) {
        int next_cap = list->cap ? list->cap * 2 : 16;
        uint16_t *next = (uint16_t *)glorp_malloc((size_t)next_cap * sizeof(uint16_t));
        if (list->indices && list->count > 0) {
            memcpy(next, list->indices, (size_t)list->count * sizeof(uint16_t));
            glorp_free(list->indices);
        }
        list->indices = next;
        list->cap = next_cap;
    }
    list->indices[list->count++] = curve_idx;
}

// Sort curves in horizontal band by descending max_x for O(1) ray early-out
static void sort_band_desc_x(SlugBandList *list, const SlugGlyph *g) {
    for (int i = 1; i < list->count; ++i) {
        uint16_t key = list->indices[i];
        float key_x = g->curves[key].max_x;
        int j = i - 1;
        while (j >= 0 && g->curves[list->indices[j]].max_x < key_x) {
            list->indices[j + 1] = list->indices[j];
            --j;
        }
        list->indices[j + 1] = key;
    }
}

// Sort curves in vertical band by descending max_y for O(1) ray early-out
static void sort_band_desc_y(SlugBandList *list, const SlugGlyph *g) {
    for (int i = 1; i < list->count; ++i) {
        uint16_t key = list->indices[i];
        float key_y = g->curves[key].max_y;
        int j = i - 1;
        while (j >= 0 && g->curves[list->indices[j]].max_y < key_y) {
            list->indices[j + 1] = list->indices[j];
            --j;
        }
        list->indices[j + 1] = key;
    }
}

void slug_index_glyph(const SlugGlyph *g, SlugBandIndex *idx) {
    memset(idx, 0, sizeof(*idx));
    float w = g->bbox_max_x - g->bbox_min_x;
    float h = g->bbox_max_y - g->bbox_min_y;
    if (w < 1e-5f) w = 1.0f;
    if (h < 1e-5f) h = 1.0f;

    idx->band_scale_x = (float)SLUG_NUM_BANDS / w;
    idx->band_offset_x = -g->bbox_min_x * idx->band_scale_x;
    idx->band_scale_y = (float)SLUG_NUM_BANDS / h;
    idx->band_offset_y = -g->bbox_min_y * idx->band_scale_y;

    for (int ci = 0; ci < g->num_curves; ++ci) {
        const SlugQuad *q = &g->curves[ci];
        // Horizontal band range (by y)
        int hb0 = (int)(q->min_y * idx->band_scale_y + idx->band_offset_y);
        int hb1 = (int)(q->max_y * idx->band_scale_y + idx->band_offset_y);
        if (hb0 < 0) hb0 = 0;
        if (hb1 >= SLUG_NUM_BANDS) hb1 = SLUG_NUM_BANDS - 1;
        for (int b = hb0; b <= hb1; ++b) {
            band_push(&idx->h_bands[b], (uint16_t)ci);
        }

        // Vertical band range (by x)
        int vb0 = (int)(q->min_x * idx->band_scale_x + idx->band_offset_x);
        int vb1 = (int)(q->max_x * idx->band_scale_x + idx->band_offset_x);
        if (vb0 < 0) vb0 = 0;
        if (vb1 >= SLUG_NUM_BANDS) vb1 = SLUG_NUM_BANDS - 1;
        for (int b = vb0; b <= vb1; ++b) {
            band_push(&idx->v_bands[b], (uint16_t)ci);
        }
    }

    for (int b = 0; b < SLUG_NUM_BANDS; ++b) {
        sort_band_desc_x(&idx->h_bands[b], g);
        sort_band_desc_y(&idx->v_bands[b], g);
    }
}

void slug_free_index(SlugBandIndex *idx) {
    for (int b = 0; b < SLUG_NUM_BANDS; ++b) {
        if (idx->h_bands[b].indices) glorp_free(idx->h_bands[b].indices);
        if (idx->v_bands[b].indices) glorp_free(idx->v_bands[b].indices);
    }
}
