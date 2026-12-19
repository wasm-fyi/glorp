module renderer;

import math3d;
import heightfield;
import stitcher;

@nogc nothrow:

enum int FB_W = 160;
enum int FB_H = 120;
enum int FB_PIXELS = FB_W * FB_H;

struct Framebuffer {
    uint[FB_PIXELS] rgba;
    float[FB_PIXELS] zbuf;
}

private uint pack_rgba(float r, float g, float b) {
    int ir = cast(int)(d_clampf(r, 0.0f, 1.0f) * 255.0f + 0.5f);
    int ig = cast(int)(d_clampf(g, 0.0f, 1.0f) * 255.0f + 0.5f);
    int ib = cast(int)(d_clampf(b, 0.0f, 1.0f) * 255.0f + 0.5f);
    return (0xFFu << 24) | (cast(uint)ib << 16) | (cast(uint)ig << 8) | cast(uint)ir;
}

void clear_framebuffer(Framebuffer* fb, Vec3 sun_dir) {
    for (int y = 0; y < FB_H; y++) {
        float t = cast(float)y / cast(float)(FB_H - 1);
        float sr = d_lerpf(0.38f, 0.72f, t);
        float sg = d_lerpf(0.58f, 0.82f, t);
        float sb = d_lerpf(0.85f, 0.94f, t);
        uint sky = pack_rgba(sr, sg, sb);
        int row = y * FB_W;
        for (int x = 0; x < FB_W; x++) {
            fb.rgba[row + x] = sky;
            fb.zbuf[row + x] = 1e9f;
        }
    }
    // Subtle sun disc glow
    float sun_gl = d_clampf(sun_dir.y, 0.0f, 1.0f);
    if (sun_gl > 0.0f) {
        fb.rgba[0] = fb.rgba[0];
    }
}

private float edge_fn(float ax, float ay, float bx, float by, float cx, float cy) {
    return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
}

void render_terrain_mesh(
    Framebuffer* fb,
    const TerrainMesh* mesh,
    const Heightfield* hf,
    const ref Mat4 vp,
    Vec3 cam_pos,
    Vec3 sun_dir
) {
    clear_framebuffer(fb, sun_dir);
    Vec3 sun_n = v3_norm(sun_dir);
    float half_w = 0.5f * cast(float)FB_W;
    float half_h = 0.5f * cast(float)FB_H;

    for (int t = 0; t < mesh.tri_count; t++) {
        uint i0 = mesh.indices[t * 3 + 0];
        uint i1 = mesh.indices[t * 3 + 1];
        uint i2 = mesh.indices[t * 3 + 2];

        const TerrainVertex* v0 = &mesh.verts[i0];
        const TerrainVertex* v1 = &mesh.verts[i1];
        const TerrainVertex* v2 = &mesh.verts[i2];

        Vec4 c0 = mat4_mul_v4(vp, v0.pos, 1.0f);
        Vec4 c1 = mat4_mul_v4(vp, v1.pos, 1.0f);
        Vec4 c2 = mat4_mul_v4(vp, v2.pos, 1.0f);

        if (c0.w <= 0.25f || c1.w <= 0.25f || c2.w <= 0.25f) continue;

        float iw0 = 1.0f / c0.w;
        float iw1 = 1.0f / c1.w;
        float iw2 = 1.0f / c2.w;

        float sx0 = (c0.x * iw0 + 1.0f) * half_w;
        float sy0 = (1.0f - c0.y * iw0) * half_h;
        float sz0 = c0.z * iw0;

        float sx1 = (c1.x * iw1 + 1.0f) * half_w;
        float sy1 = (1.0f - c1.y * iw1) * half_h;
        float sz1 = c1.z * iw1;

        float sx2 = (c2.x * iw2 + 1.0f) * half_w;
        float sy2 = (1.0f - c2.y * iw2) * half_h;
        float sz2 = c2.z * iw2;

        float area = edge_fn(sx0, sy0, sx1, sy1, sx2, sy2);
        if (d_fabsf(area) < 1e-4f) continue;
        // Backface cull in screen space (negative or positive depending on Y-flip)
        if (area > 0.0f) continue;
        float inv_area = 1.0f / area;

        int min_x = d_floori(d_minf(sx0, d_minf(sx1, sx2)));
        int max_x = d_floori(d_maxf(sx0, d_maxf(sx1, sx2))) + 1;
        int min_y = d_floori(d_minf(sy0, d_minf(sy1, sy2)));
        int max_y = d_floori(d_maxf(sy0, d_maxf(sy1, sy2))) + 1;

        if (max_x < 0 || min_x >= FB_W || max_y < 0 || min_y >= FB_H) continue;
        if (min_x < 0) min_x = 0;
        if (max_x >= FB_W) max_x = FB_W - 1;
        if (min_y < 0) min_y = 0;
        if (max_y >= FB_H) max_y = FB_H - 1;

        for (int py = min_y; py <= max_y; py++) {
            float fy = cast(float)py + 0.5f;
            for (int px = min_x; px <= max_x; px++) {
                float fx = cast(float)px + 0.5f;
                float w0 = edge_fn(sx1, sy1, sx2, sy2, fx, fy);
                float w1 = edge_fn(sx2, sy2, sx0, sy0, fx, fy);
                float w2 = edge_fn(sx0, sy0, sx1, sy1, fx, fy);
                if (w0 > 0.0f || w1 > 0.0f || w2 > 0.0f) continue;

                float b0 = w0 * inv_area;
                float b1 = w1 * inv_area;
                float b2 = w2 * inv_area;

                float depth = b0 * sz0 + b1 * sz1 + b2 * sz2;
                if (depth < -1.0f || depth > 1.0f) continue;

                int pidx = py * FB_W + px;
                if (depth >= fb.zbuf[pidx]) continue;
                fb.zbuf[pidx] = depth;

                float inv_w = b0 * iw0 + b1 * iw1 + b2 * iw2;
                float w = 1.0f / inv_w;

                float wx = (b0 * v0.pos.x * iw0 + b1 * v1.pos.x * iw1 + b2 * v2.pos.x * iw2) * w;
                float wy = (b0 * v0.pos.y * iw0 + b1 * v1.pos.y * iw1 + b2 * v2.pos.y * iw2) * w;
                float wz = (b0 * v0.pos.z * iw0 + b1 * v1.pos.z * iw1 + b2 * v2.pos.z * iw2) * w;

                Vec3 n = v3_norm(v3(
                    (b0 * v0.norm.x * iw0 + b1 * v1.norm.x * iw1 + b2 * v2.norm.x * iw2) * w,
                    (b0 * v0.norm.y * iw0 + b1 * v1.norm.y * iw1 + b2 * v2.norm.y * iw2) * w,
                    (b0 * v0.norm.z * iw0 + b1 * v1.norm.z * iw1 + b2 * v2.norm.z * iw2) * w
                ));

                // Slope/altitude material blending (grass -> granite -> snow)
                float h_norm = d_clampf(wy / HEIGHT_SCALE, 0.0f, 1.5f);
                float slope = 1.0f - d_clampf(n.y, 0.0f, 1.0f);
                float snow_w = d_smoothstep(0.68f, 0.95f, h_norm) * (1.0f - d_smoothstep(0.28f, 0.50f, slope));
                float rock_w = d_smoothstep(0.18f, 0.42f, slope);

                // Base grass/moss
                float alb_r = 0.22f;
                float alb_g = 0.34f;
                float alb_b = 0.16f;
                // Blend granite rock
                alb_r = d_lerpf(alb_r, 0.42f, rock_w);
                alb_g = d_lerpf(alb_g, 0.40f, rock_w);
                alb_b = d_lerpf(alb_b, 0.38f, rock_w);
                // Blend alpine snow
                alb_r = d_lerpf(alb_r, 0.92f, snow_w);
                alb_g = d_lerpf(alb_g, 0.94f, snow_w);
                alb_b = d_lerpf(alb_b, 0.98f, snow_w);

                // Horizon-map self-shadowing
                float shadow = sample_horizon_shadow(hf, wx, wz, sun_n);
                float ndotl = d_maxf(v3_dot(n, sun_n), 0.0f);

                // Specular highlight on snow/wet rock
                Vec3 view_dir = v3_norm(v3_sub(cam_pos, v3(wx, wy, wz)));
                Vec3 half_v = v3_norm(v3_add(sun_n, view_dir));
                float spec = d_powf_pos(d_maxf(v3_dot(n, half_v), 0.0f), 24.0f) * (0.08f + 0.35f * snow_w) * shadow;

                // Sky hemisphere ambient + sun direct
                float sky_amb = 0.24f + 0.14f * d_maxf(n.y, 0.0f);
                float lit_r = alb_r * (sky_amb * 0.85f + 1.05f * ndotl * shadow) + spec * 0.95f;
                float lit_g = alb_g * (sky_amb * 0.95f + 1.00f * ndotl * shadow) + spec * 0.92f;
                float lit_b = alb_b * (sky_amb * 1.15f + 0.88f * ndotl * shadow) + spec * 0.85f;

                // Exponential aerial perspective fog
                float dist = v3_len(v3_sub(cam_pos, v3(wx, wy, wz)));
                float fog = 1.0f - d_expf(-dist * 0.0028f);
                fog = d_clampf(fog, 0.0f, 0.82f);
                lit_r = d_lerpf(lit_r, 0.62f, fog);
                lit_g = d_lerpf(lit_g, 0.74f, fog);
                lit_b = d_lerpf(lit_b, 0.88f, fog);

                fb.rgba[pidx] = pack_rgba(lit_r, lit_g, lit_b);
            }
        }
    }
}
