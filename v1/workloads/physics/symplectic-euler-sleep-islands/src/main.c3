module main;

import physics;
import mem;

physics::PhysicsWorld g_world;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong q64(double v, double scale) {
    double x = v * scale;
    double r = x >= 0.0 ? (double)(long)(x + 0.5) : (double)(long)(x - 0.5);
    return (ulong)(long)r;
}

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn bool verify_kats(ulong* h) {
    // KAT 1: Two separate clusters on shelves settle into sleeping islands;
    // impacting cluster 0 wakes cluster 0 while cluster 1 remains asleep!
    g_world.init(9.81);
    g_world.add_shelf(-10.0, -1.0, 10.0, 0.0); // floor y=0

    // Cluster 0 around x = -3.0
    int b0 = g_world.add_disc(-3.4, 0.52, 0.5, 1.0, 0.05, 0.7);
    int b1 = g_world.add_disc(-2.4, 0.52, 0.5, 1.0, 0.05, 0.7);
    int b2 = g_world.add_disc(-2.9, 1.40, 0.5, 1.0, 0.05, 0.7);

    // Cluster 1 around x = +3.5
    int c0 = g_world.add_disc(3.1, 0.52, 0.5, 1.0, 0.05, 0.7);
    int c1 = g_world.add_disc(4.1, 0.52, 0.5, 1.0, 0.05, 0.7);

    physics::StepStats st = {};
    for (int s = 0; s < 160; s++) {
        st = g_world.step(1.0 / 60.0);
    }
    if (st.sleeping_bodies != 5 || st.active_bodies != 0) return false;
    if (st.islands_sleeping != 2) return false;

    // Wake only cluster 0 via impulse on b2
    g_world.apply_impulse(b2, 4.5, 0.8);
    st = g_world.step(1.0 / 60.0);
    if (g_world.bodies[b0].sleeping || g_world.bodies[b1].sleeping || g_world.bodies[b2].sleeping) {
        return false;
    }
    if (!g_world.bodies[c0].sleeping || !g_world.bodies[c1].sleeping) {
        return false; // Cluster 1 must stay asleep!
    }

    *h = fnv1a64_u64(*h, (ulong)st.active_bodies | ((ulong)st.sleeping_bodies << 16));
    *h = fnv1a64_u64(*h, q64(g_world.bodies[b0].x, 65536.0));
    return true;
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037;
    if (!verify_kats(&h)) {
        return 0xDEAD0001;
    }

    g_world.init(9.81);
    // Floor + side walls + 4 staggered shelves creating distinct island pockets
    g_world.add_shelf(-18.0, -1.0, 18.0, 0.0);
    g_world.add_shelf(-19.0, -1.0, -18.0, 18.0);
    g_world.add_shelf(18.0, -1.0, 19.0, 18.0);
    g_world.add_shelf(-15.0, 3.2, -5.0, 3.8);
    g_world.add_shelf(5.0, 3.2, 15.0, 3.8);
    g_world.add_shelf(-9.0, 7.2, -1.0, 7.8);
    g_world.add_shelf(1.0, 7.2, 9.0, 7.8);

    ulong rng = 0x51ee9151a4d50001;
    // Place 64 settling discs on shelves & floor
    for (uint i = 0; i < 64; i++) {
        uint pocket = i & 3;
        uint row = (i >> 2) & 3;
        uint col = (i >> 4) & 3;
        double base_x = -12.5 + (double)pocket * 7.2 + (double)col * 0.95;
        double base_y = (pocket == 0 || pocket == 3 ? 4.3 : 0.6) + (double)row * 0.92;
        double r = 0.36 + (double)(splitmix64(&rng) & 15) * 0.008;
        int id = g_world.add_disc(base_x, base_y, r, 1.0, 0.08, 0.65);
        g_world.bodies[id].vx = ((double)(int)(splitmix64(&rng) % 21) - 10.0) * 0.04;
    }

    // Add 2 heavy striker projectiles delayed/high up
    int s1 = g_world.add_disc(-16.0, 11.5, 0.55, 3.5, 0.3, 0.4);
    g_world.bodies[s1].vx = 6.2;
    int s2 = g_world.add_disc(16.0, 12.2, 0.55, 3.5, 0.3, 0.4);
    g_world.bodies[s2].vx = -6.0;

    double dt = 1.0 / 60.0;
    for (uint step = 0; step < 260; step++) {
        // At step 180, fire a late wake impulse at pocket 1 to test island re-awakening
        if (step == 180) {
            g_world.apply_impulse(1, 5.5, 3.2);
        }
        physics::StepStats st = g_world.step(dt);
        if ((step & 7) == 0) {
            ulong packed = ((ulong)st.active_bodies) |
                           ((ulong)st.sleeping_bodies << 12) |
                           ((ulong)st.islands_total << 24) |
                           ((ulong)st.islands_sleeping << 36) |
                           ((ulong)st.pair_checks_skipped << 48);
            h = fnv1a64_u64(h, packed);
        }
    }

    for (uint i = 0; i < g_world.num_bodies; i++) {
        physics::RigidBody* b = &g_world.bodies[i];
        h = fnv1a64_u64(h, q64(b.x, 65536.0));
        h = fnv1a64_u64(h, q64(b.y, 65536.0));
        h = fnv1a64_u64(h, (ulong)(b.sleeping ? 1 : 0));
    }
    return h;
}
