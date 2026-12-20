module main;

import sim;
import raster;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

ParticleSystem g_ps;
ParticleRenderer g_ren;

fn ulong benchmark() @export("benchmark") {
    g_ps.init();
    g_ren.init_atlas();

    ulong checksum = 14695981039346656037;
    Camera cam;
    const float DT = 1.0f / 30.0f;

    for (uint tick = 0; tick < 48; tick++) {
        float sim_t = (float)tick * DT;
        g_ps.step(DT, sim_t);

        if (tick == 15 || tick == 31 || tick == 47) {
            float yaw = 0.35f + (float)(tick / 16) * 0.45f;
            cam.look_at(sim::fcos32(yaw) * 6.2f, 2.3f, sim::fsin32(yaw) * 6.2f, 0.0f, 1.1f, 0.0f);
            g_ren.render_scene_backdrop(&cam);
            uint vis = raster::render_particles(&g_ren, &g_ps, &cam);
            if (vis < 150 || g_ren.pixels_blended < 2000 || g_ren.soft_faded_pixels == 0) {
                return 0xDEAD0001;
            }

            checksum = fnv1a64_u64(checksum, (ulong)vis);
            checksum = fnv1a64_u64(checksum, (ulong)g_ren.pixels_blended);
            checksum = fnv1a64_u64(checksum, (ulong)g_ren.soft_faded_pixels);

            for (uint p = 0; p < raster::FB_PIXELS; p += 4) {
                ulong w = ((ulong)g_ren.rgba[p] << 32) ^ (ulong)g_ren.rgba[p + 1] ^
                          ((ulong)g_ren.rgba[p + 2] << 16) ^ (ulong)g_ren.rgba[p + 3];
                checksum = fnv1a64_u64(checksum, w);
            }
        }
    }

    return checksum;
}
