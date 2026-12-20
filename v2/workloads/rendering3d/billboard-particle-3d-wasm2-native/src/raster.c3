module raster;

import sim;
import radix;

const uint FB_W = 192;
const uint FB_H = 144;
const uint FB_PIXELS = FB_W * FB_H;
const uint ATLAS_SIZE = 64; // 4x4 grid of 16x16 sprite tiles

struct Camera {
    float ex, ey, ez;
    float fx, fy, fz; // forward unit vec
    float rx, ry, rz; // right unit vec
    float ux, uy, uz; // up unit vec
    float focal_x, focal_y;
}

struct ParticleRenderer {
    uint[FB_PIXELS] rgba;
    float[FB_PIXELS] scene_depth;
    char[ATLAS_SIZE * ATLAS_SIZE] sprite_alpha;
    uint pixels_blended;
    uint soft_faded_pixels;
}

fn float clamp01(float x) @inline {
    if (x < 0.0f) return 0.0f;
    if (x > 1.0f) return 1.0f;
    return x;
}

fn void Camera.look_at(&self, float ex, float ey, float ez, float tx, float ty, float tz) {
    self.ex = ex; self.ey = ey; self.ez = ez;
    float dx = tx - ex; float dy = ty - ey; float dz = tz - ez;
    float fl = sim::fsqrt32(dx * dx + dy * dy + dz * dz);
    self.fx = dx / fl; self.fy = dy / fl; self.fz = dz / fl;

    // right = normalize(cross(forward, (0,1,0)))
    float rrx = -self.fz;
    float rry = 0.0f;
    float rrz = self.fx;
    float rl = sim::fsqrt32(rrx * rrx + rrz * rrz);
    self.rx = rrx / rl; self.ry = rry; self.rz = rrz / rl;

    // up = cross(right, forward)
    self.ux = self.ry * self.fz - self.rz * self.fy;
    self.uy = self.rz * self.fx - self.rx * self.fz;
    self.uz = self.rx * self.fy - self.ry * self.fx;

    self.focal_y = (float)FB_H * 0.85f;
    self.focal_x = self.focal_y;
}

fn void ParticleRenderer.init_atlas(&self) {
    // Build 4x4 animated soft particle sprite sheet (64x64 alpha map)
    for (uint cell_y = 0; cell_y < 4; cell_y++) {
        for (uint cell_x = 0; cell_x < 4; cell_x++) {
            uint frame = cell_y * 4 + cell_x;
            float spread = 0.65f + (float)frame * 0.02f;
            for (uint ly = 0; ly < 16; ly++) {
                for (uint lx = 0; lx < 16; lx++) {
                    float u = ((float)lx + 0.5f) / 8.0f - 1.0f;
                    float v = ((float)ly + 0.5f) / 8.0f - 1.0f;
                    float r2 = u * u + v * v;
                    float wisp = 1.0f + 0.22f * sim::fsin32(u * 4.2f + (float)frame) * sim::fcos32(v * 3.8f);
                    float falloff = 1.0f - sim::fsqrt32(r2) / spread;
                    float a = clamp01(falloff * wisp);
                    a = a * a;
                    uint gx = cell_x * 16 + lx;
                    uint gy = cell_y * 16 + ly;
                    self.sprite_alpha[gy * ATLAS_SIZE + gx] = (char)(a * 255.0f + 0.5f);
                }
            }
        }
    }
}

fn void ParticleRenderer.render_scene_backdrop(&self, Camera* cam) {
    self.pixels_blended = 0;
    self.soft_faded_pixels = 0;

    // Raycast simple solid ground plane (y=0) + 2 pillar boxes for realistic scene depth occlusion & soft fade
    for (uint py = 0; py < FB_H; py++) {
        float ndc_y = ((float)FB_H * 0.5f - ((float)py + 0.5f)) / cam.focal_y;
        for (uint px = 0; px < FB_W; px++) {
            float ndc_x = (((float)px + 0.5f) - (float)FB_W * 0.5f) / cam.focal_x;
            float rdx = cam.fx + cam.rx * ndc_x + cam.ux * ndc_y;
            float rdy = cam.fy + cam.ry * ndc_x + cam.uy * ndc_y;
            float rdz = cam.fz + cam.rz * ndc_x + cam.uz * ndc_y;
            float rl = sim::fsqrt32(rdx * rdx + rdy * rdy + rdz * rdz);
            float inv_rl = 1.0f / rl;
            rdx *= inv_rl; rdy *= inv_rl; rdz *= inv_rl;

            float view_dir_z = rdx * cam.fx + rdy * cam.fy + rdz * cam.fz;

            float best_t = 50.0f;
            uint col = 0xFF201812; // dark twilight sky

            // Ground plane y = 0
            if (rdy < -1e-4f) {
                float t = -cam.ey / rdy;
                if (t > 0.1f && t < best_t) {
                    best_t = t;
                    float hx = cam.ex + rdx * t;
                    float hz = cam.ez + rdz * t;
                    int cx = (int)(hx * 1.5f + 100.0f);
                    int cz = (int)(hz * 1.5f + 100.0f);
                    bool chk = ((cx ^ cz) & 1) == 1;
                    col = chk ? 0xFF3A342E : 0xFF282420;
                }
            }

            // Solid monolith slab around x in [-0.2, 0.5], y in [0, 2.2], z in [-0.5, 0.2]
            float tx0 = (-0.2f - cam.ex) / (rdx != 0.0f ? rdx : 1e-6f);
            float tx1 = (0.5f - cam.ex) / (rdx != 0.0f ? rdx : 1e-6f);
            float tmin = tx0 < tx1 ? tx0 : tx1;
            float tmax = tx0 > tx1 ? tx0 : tx1;

            float ty0 = (0.0f - cam.ey) / (rdy != 0.0f ? rdy : 1e-6f);
            float ty1 = (2.2f - cam.ey) / (rdy != 0.0f ? rdy : 1e-6f);
            float ty_min = ty0 < ty1 ? ty0 : ty1;
            float ty_max = ty0 > ty1 ? ty0 : ty1;
            if (ty_min > tmin) tmin = ty_min;
            if (ty_max < tmax) tmax = ty_max;

            float tz0 = (-0.5f - cam.ez) / (rdz != 0.0f ? rdz : 1e-6f);
            float tz1 = (0.2f - cam.ez) / (rdz != 0.0f ? rdz : 1e-6f);
            float tz_min = tz0 < tz1 ? tz0 : tz1;
            float tz_max = tz0 > tz1 ? tz0 : tz1;
            if (tz_min > tmin) tmin = tz_min;
            if (tz_max < tmax) tmax = tz_max;

            if (tmax >= tmin && tmin > 0.1f && tmin < best_t) {
                best_t = tmin;
                col = 0xFF5A524C;
            }

            uint idx = py * FB_W + px;
            self.rgba[idx] = col;
            self.scene_depth[idx] = best_t * view_dir_z;
        }
    }
}

fn float sample_sprite_bilinear(char* atlas, uint frame, float u, float v) @inline {
    uint cx = frame & 3u;
    uint cy = (frame >> 2) & 3u;
    float fx = clamp01(u) * 15.0f;
    float fy = clamp01(v) * 15.0f;
    uint x0 = (uint)fx;
    uint y0 = (uint)fy;
    uint x1 = x0 < 15 ? x0 + 1 : 15;
    uint y1 = y0 < 15 ? y0 + 1 : 15;
    float tx = fx - (float)x0;
    float ty = fy - (float)y0;

    uint bx = cx * 16;
    uint by = cy * 16;
    float a00 = (float)(uint)atlas[(by + y0) * ATLAS_SIZE + (bx + x0)];
    float a10 = (float)(uint)atlas[(by + y0) * ATLAS_SIZE + (bx + x1)];
    float a01 = (float)(uint)atlas[(by + y1) * ATLAS_SIZE + (bx + x0)];
    float a11 = (float)(uint)atlas[(by + y1) * ATLAS_SIZE + (bx + x1)];

    float top = a00 + (a10 - a00) * tx;
    float bot = a01 + (a11 - a01) * tx;
    return (top + (bot - top) * ty) * (1.0f / 255.0f);
}

fn uint render_particles(ParticleRenderer* r, ParticleSystem* ps, Camera* cam) {
    // Project alive particles into view space and build radix sort keys
    uint vis_count = 0;
    for (uint i = 0; i < sim::MAX_PARTICLES; i++) {
        Particle* p = &ps.pool[i];
        if (!p.alive) continue;
        float dx = p.x - cam.ex;
        float dy = p.y - cam.ey;
        float dz = p.z - cam.ez;
        float vz = dx * cam.fx + dy * cam.fy + dz * cam.fz;
        if (vz <= 0.35f) continue;

        ps.sort_a[vis_count] = {
            .key = radix::depth_to_desc_key(vz),
            .index = i
        };
        vis_count++;
    }

    radix::sort_back_to_front(&ps.sort_a[0], &ps.sort_b[0], vis_count);

    // Verify strictly monotonic back-to-front ordering
    for (uint k = 1; k < vis_count; k++) {
        if (ps.sort_a[k - 1].key > ps.sort_a[k].key) return 0;
    }

    // Rasterize sorted camera-aligned billboard quads with soft-depth fading
    for (uint k = 0; k < vis_count; k++) {
        Particle* p = &ps.pool[ps.sort_a[k].index];
        float dx = p.x - cam.ex;
        float dy = p.y - cam.ey;
        float dz = p.z - cam.ez;
        float vx = dx * cam.rx + dy * cam.ry + dz * cam.rz;
        float vy = dx * cam.ux + dy * cam.uy + dz * cam.uz;
        float vz = dx * cam.fx + dy * cam.fy + dz * cam.fz;

        float inv_z = 1.0f / vz;
        float cx = (float)FB_W * 0.5f + (vx * inv_z) * cam.focal_x;
        float cy = (float)FB_H * 0.5f - (vy * inv_z) * cam.focal_y;

        float life_t = clamp01(p.age / p.max_age);
        float world_r = p.base_size * (0.7f + 0.8f * life_t);
        float pix_r = world_r * inv_z * cam.focal_y;
        if (pix_r < 0.75f) continue;

        int x0 = (int)(cx - pix_r);
        int x1 = (int)(cx + pix_r + 0.5f);
        int y0 = (int)(cy - pix_r);
        int y1 = (int)(cy + pix_r + 0.5f);
        if (x1 < 0 || x0 >= (int)FB_W || y1 < 0 || y0 >= (int)FB_H) continue;

        if (x0 < 0) x0 = 0;
        if (y0 < 0) y0 = 0;
        if (x1 >= (int)FB_W) x1 = (int)FB_W - 1;
        if (y1 >= (int)FB_H) y1 = (int)FB_H - 1;

        uint sprite_frame = (uint)(life_t * 15.9f);
        float env_alpha = (1.0f - life_t) * (life_t < 0.15f ? life_t / 0.15f : 1.0f);

        float pr, pg, pb;
        bool additive = false;
        switch (p.kind) {
            case 0: pr = 140.0f; pg = 136.0f; pb = 132.0f; // smoke
            case 1: pr = 255.0f; pg = 128.0f * (1.0f - 0.5f * life_t); pb = 28.0f; additive = true; // fire
            case 2: pr = 120.0f; pg = 195.0f; pb = 248.0f; // fountain spray
            default: pr = 255.0f; pg = 225.0f; pb = 110.0f; additive = true; // sparks
        }

        float cs = sim::fcos32(p.rot);
        float sn = sim::fsin32(p.rot);
        float inv_2r = 0.5f / pix_r;
        const float SOFTNESS = 0.45f;

        for (int py = y0; py <= y1; py++) {
            float ny = ((float)py + 0.5f - cy) * inv_2r;
            for (int px = x0; px <= x1; px++) {
                uint pidx = (uint)py * FB_W + (uint)px;
                float scene_z = r.scene_depth[pidx];
                float depth_diff = scene_z - vz;
                if (depth_diff <= 0.0f) continue;

                float soft_fade = depth_diff < SOFTNESS ? (depth_diff / SOFTNESS) : 1.0f;
                if (soft_fade < 0.99f) r.soft_faded_pixels++;

                float nx = ((float)px + 0.5f - cx) * inv_2r;
                float ru = nx * cs - ny * sn + 0.5f;
                float rv = nx * sn + ny * cs + 0.5f;
                if (ru < 0.0f || ru > 1.0f || rv < 0.0f || rv > 1.0f) continue;

                float tex_a = sample_sprite_bilinear(&r.sprite_alpha[0], sprite_frame, ru, rv);
                float alpha = tex_a * env_alpha * soft_fade * 0.72f;
                if (alpha < 0.01f) continue;

                uint dst = r.rgba[pidx];
                float dr = (float)(dst & 0xFFu);
                float dg = (float)((dst >> 8) & 0xFFu);
                float db = (float)((dst >> 16) & 0xFFu);

                float out_r, out_g, out_b;
                if (additive) {
                    out_r = dr + pr * alpha;
                    out_g = dg + pg * alpha;
                    out_b = db + pb * alpha;
                } else {
                    out_r = dr * (1.0f - alpha) + pr * alpha;
                    out_g = dg * (1.0f - alpha) + pg * alpha;
                    out_b = db * (1.0f - alpha) + pb * alpha;
                }

                uint ir = out_r > 255.0f ? 255u : (uint)(out_r + 0.5f);
                uint ig = out_g > 255.0f ? 255u : (uint)(out_g + 0.5f);
                uint ib = out_b > 255.0f ? 255u : (uint)(out_b + 0.5f);
                r.rgba[pidx] = ir | (ig << 8) | (ib << 16) | (0xFFu << 24);
                r.pixels_blended++;
            }
        }
    }

    return vis_count;
}
