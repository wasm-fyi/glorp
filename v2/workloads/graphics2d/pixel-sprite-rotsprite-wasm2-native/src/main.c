#include "rotsprite.h"
#include "glorp_shim.h"
#include <math.h>

static uint32_t pack_rgba(uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    return (uint32_t)r | ((uint32_t)g << 8) | ((uint32_t)b << 16) | ((uint32_t)a << 24);
}

static Sprite make_sprite(int w, int h) {
    Sprite s;
    s.width = w;
    s.height = h;
    s.pixels = (uint32_t *)glorp_calloc((size_t)w * (size_t)h, sizeof(uint32_t));
    return s;
}

static Sprite build_shield_sprite(int w, int h) {
    Sprite s = make_sprite(w, h);
    uint32_t outline = pack_rgba(24, 20, 37, 255);
    uint32_t rim = pack_rgba(192, 203, 220, 255);
    uint32_t fill_a = pack_rgba(62, 137, 72, 255);
    uint32_t fill_b = pack_rgba(228, 166, 114, 255);

    int cx = w / 2;
    for (int y = 1; y < h - 1; y++) {
        int half_w = (y < h / 2) ? (w / 2 - 2) : ((w / 2 - 2) * (h - 1 - y)) / (h / 2);
        if (half_w < 1) continue;
        for (int x = cx - half_w; x <= cx + half_w; x++) {
            uint32_t c;
            if (y == 1 || x == cx - half_w || x == cx + half_w || y == h - 2) {
                c = outline;
            } else if (y == 2 || x == cx - half_w + 1 || x == cx + half_w - 1) {
                c = rim;
            } else if (((x < cx) ^ (y < h / 2))) {
                c = fill_a;
            } else {
                c = fill_b;
            }
            s.pixels[y * w + x] = c;
        }
    }
    return s;
}

static Sprite build_sword_sprite(int w, int h) {
    Sprite s = make_sprite(w, h);
    uint32_t edge = pack_rgba(240, 244, 255, 255);
    uint32_t spine = pack_rgba(116, 132, 158, 255);
    uint32_t hilt = pack_rgba(215, 118, 67, 255);
    uint32_t grip = pack_rgba(90, 56, 39, 255);

    for (int i = 2; i < w - 5; i++) {
        int x = i;
        int y = h - 1 - i;
        s.pixels[y * w + x] = spine;
        if (x + 1 < w) s.pixels[y * w + (x + 1)] = edge;
        if (y - 1 >= 0) s.pixels[(y - 1) * w + x] = edge;
    }
    for (int d = -3; d <= 3; d++) {
        int gx = 4 + d;
        int gy = h - 5 + d;
        if (gx >= 0 && gx < w && gy >= 0 && gy < h) {
            s.pixels[gy * w + gx] = hilt;
        }
    }
    for (int i = 0; i < 3; i++) {
        s.pixels[(h - 2 - i) * w + (1 + i)] = grip;
    }
    return s;
}

static Sprite build_gem_sprite(int w, int h, uint64_t *rng) {
    Sprite s = make_sprite(w, h);
    double cx = (double)(w - 1) * 0.5;
    double cy = (double)(h - 1) * 0.5;
    double rmax = (double)(w < h ? w : h) * 0.42;

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            double dx = fabs((double)x - cx);
            double dy = fabs((double)y - cy);
            double d = dx * 0.9 + dy * 1.1;
            if (d <= rmax) {
                uint8_t shade = (uint8_t)(240.0 - (d / rmax) * 140.0);
                uint8_t jitter = (uint8_t)(glorp_splitmix64(rng) & 7u);
                if (d > rmax - 1.2) {
                    s.pixels[y * w + x] = pack_rgba(30, 12, 48, 255);
                } else if (x < w / 2 && y < h / 2) {
                    s.pixels[y * w + x] = pack_rgba(255, (uint8_t)(160 + jitter), 220, 255);
                } else {
                    s.pixels[y * w + x] = pack_rgba(shade, (uint8_t)(48 + jitter), (uint8_t)(168 + jitter), 255);
                }
            }
        }
    }
    return s;
}

static Sprite build_glyph_sprite(int w, int h) {
    Sprite s = make_sprite(w, h);
    uint32_t fg = pack_rgba(255, 224, 102, 255);
    uint32_t sh = pack_rgba(120, 72, 24, 255);

    for (int y = 2; y < h - 2; y++) {
        int left = 3 + ((h - 2 - y) * (w / 2 - 4)) / (h - 4);
        int right = w - 1 - left;
        if (left >= 0 && left < w) {
            s.pixels[y * w + left] = fg;
            if (left + 1 < w) s.pixels[y * w + left + 1] = sh;
        }
        if (right >= 0 && right < w) {
            s.pixels[y * w + right] = fg;
            if (right + 1 < w) s.pixels[y * w + right + 1] = sh;
        }
        if (y == (h * 5) / 8) {
            for (int x = left; x <= right; x++) {
                s.pixels[y * w + x] = fg;
            }
        }
    }
    return s;
}

static uint64_t hash_sprite(uint64_t h, const Sprite *s) {
    h = glorp_fnv1a64_u64(h, (uint64_t)s->width);
    h = glorp_fnv1a64_u64(h, (uint64_t)s->height);
    if (s->pixels && s->width > 0 && s->height > 0) {
        size_t n = (size_t)s->width * (size_t)s->height;
        h = glorp_fnv1a64_bytes(h, s->pixels, n * sizeof(uint32_t));
    }
    return h;
}

static int count_opaque(const Sprite *s) {
    int cnt = 0;
    size_t n = (size_t)s->width * (size_t)s->height;
    for (size_t i = 0; i < n; i++) {
        if ((s->pixels[i] >> 24) != 0) cnt++;
    }
    return cnt;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x517cc1b727220a95ULL;
    Sprite sprites[6];
    sprites[0] = build_shield_sprite(16, 16);
    sprites[1] = build_sword_sprite(20, 20);
    sprites[2] = build_gem_sprite(24, 24, &rng);
    sprites[3] = build_glyph_sprite(16, 16);
    sprites[4] = build_shield_sprite(24, 24);
    sprites[5] = build_gem_sprite(32, 32, &rng);

    static const double angles_deg[9] = {
        0.0, 15.0, 27.5, 45.0, 67.5, 90.0, 135.0, 203.0, 315.0
    };

    uint64_t h = glorp_fnv1a64_init();

    for (int i = 0; i < 6; i++) {
        int orig_opaque = count_opaque(&sprites[i]);
        uint32_t thresh = (i == 2 || i == 5) ? 600u : 0u;

        /* Verify 0-degree identity */
        Sprite id = rotsprite_rotate(&sprites[i], 0.0, thresh, 0);
        if (id.width != sprites[i].width || id.height != sprites[i].height) {
            return 0xDEAD0001ULL;
        }
        if (count_opaque(&id) != orig_opaque) {
            return 0xDEAD0002ULL;
        }
        glorp_free(id.pixels);

        for (int a = 0; a < 9; a++) {
            double rad = angles_deg[a] * (M_PI / 180.0);
            int majority = (a & 1);
            Sprite rot = rotsprite_rotate(&sprites[i], rad, thresh, majority);
            if (!rot.pixels) return 0xDEAD0003ULL;
            h = hash_sprite(h, &rot);
            glorp_free(rot.pixels);
        }
    }

    for (int i = 0; i < 6; i++) {
        glorp_free(sprites[i].pixels);
    }

    return h;
}
