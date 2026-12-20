module main;

import pair_filter;

extern(C) @nogc nothrow:

private __gshared FilterEngine g_engine;

private ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private uint lcg(uint* state) {
    *state = (*state) * 1664525u + 1013904223u;
    return *state;
}

private bool verify_filter_rules() {
    engine_reset(&g_engine);
    g_engine.body_count = 4;

    // 0: Ragdoll limb A (groupIndex = -1, excluded from self)
    g_engine.bodies[0] = BodyFilter(LAYER_RAG_UPPER, LAYER_TERRAIN | LAYER_PROP | LAYER_RAG_UPPER, -1, 1, 0, 0);
    // 1: Ragdoll limb B (same negative groupIndex = -1 -> must reject)
    g_engine.bodies[1] = BodyFilter(LAYER_RAG_LOWER, LAYER_TERRAIN | LAYER_PROP | LAYER_RAG_UPPER, -1, 1, 0, 0);
    // 2: Dynamic prop (collides with limb A and debris bitmask, joint-excluded from 3)
    g_engine.bodies[2] = BodyFilter(LAYER_PROP, LAYER_TERRAIN | LAYER_RAG_UPPER | LAYER_PROP | LAYER_DEBRIS, 0, 0, 0, 0);
    // 3: Debris (does not accept ragdoll, excluded from 2)
    g_engine.bodies[3] = BodyFilter(LAYER_DEBRIS, LAYER_TERRAIN | LAYER_PROP, 0, 0, 0, 0);

    exclusion_insert(&g_engine, 2, 3);

    if (evaluate_pair(&g_engine, 0, 1) != VERDICT_REJECT_GROUP_INDEX) return false;
    if (evaluate_pair(&g_engine, 0, 2) != VERDICT_ACCEPT_NARROWPHASE) return false;
    if (evaluate_pair(&g_engine, 0, 3) != VERDICT_REJECT_BITMASK) return false;
    if (evaluate_pair(&g_engine, 2, 3) != VERDICT_REJECT_EXCLUSION) return false;
    return true;
}

private void populate_scene(FilterEngine* e) {
    engine_reset(e);

    uint idx = 0;
    // 0..31: Static terrain & walls
    for (uint i = 0; i < 32; i++) {
        e.bodies[idx++] = BodyFilter(
            LAYER_TERRAIN,
            LAYER_PROP | LAYER_RAG_TORSO | LAYER_RAG_UPPER | LAYER_RAG_LOWER | LAYER_PROJECTILE | LAYER_DEBRIS,
            0, 0, FLAG_STATIC, 0
        );
    }

    // 32..319: 18 articulated ragdolls x 16 limbs = 288 bodies
    for (uint r = 0; r < 18; r++) {
        uint base = idx;
        ushort rid = cast(ushort)(r + 1);
        // Every third ragdoll is sleeping
        ubyte rflag = (r % 5 == 4) ? FLAG_SLEEPING : 0;
        // Ragdolls with r % 3 == 0 disable intra-ragdoll self-collision via negative groupIndex
        short gidx = (r % 3 == 0) ? cast(short)-(cast(int)rid) : 0;

        for (uint l = 0; l < 16; l++) {
            uint grp = (l < 4) ? LAYER_RAG_TORSO : ((l < 10) ? LAYER_RAG_UPPER : LAYER_RAG_LOWER);
            uint msk = LAYER_TERRAIN | LAYER_PROP | LAYER_PROJECTILE | LAYER_TRIGGER | LAYER_RAG_TORSO | LAYER_RAG_LOWER;
            e.bodies[idx++] = BodyFilter(grp, msk, gidx, rid, rflag, 0);
        }

        // Joint exclusions: spine chain (0-1-2-3), upper/lower limbs (4..15)
        for (uint j = 0; j < 15; j++) {
            exclusion_insert(e, base + j, base + j + 1);
        }
        exclusion_insert(e, base + 0, base + 4);
        exclusion_insert(e, base + 0, base + 7);
        exclusion_insert(e, base + 2, base + 10);
        exclusion_insert(e, base + 2, base + 13);
    }

    // 320..383: 64 dynamic props (some sleeping)
    for (uint i = 0; i < 64; i++) {
        ubyte fl = (i % 4 == 0) ? FLAG_SLEEPING : 0;
        e.bodies[idx++] = BodyFilter(
            LAYER_PROP,
            LAYER_TERRAIN | LAYER_PROP | LAYER_RAG_TORSO | LAYER_RAG_UPPER | LAYER_RAG_LOWER | LAYER_PROJECTILE | LAYER_TRIGGER,
            0, 0, fl, 0
        );
    }

    // 384..431: 48 projectiles (ignore triggers & other projectiles)
    for (uint i = 0; i < 48; i++) {
        e.bodies[idx++] = BodyFilter(
            LAYER_PROJECTILE,
            LAYER_TERRAIN | LAYER_PROP | LAYER_RAG_TORSO | LAYER_RAG_UPPER | LAYER_RAG_LOWER,
            -999, 0, 0, 0
        );
    }

    // 432..463: 32 trigger sensor volumes
    for (uint i = 0; i < 32; i++) {
        e.bodies[idx++] = BodyFilter(
            LAYER_TRIGGER,
            LAYER_PROP | LAYER_RAG_TORSO | LAYER_RAG_UPPER,
            0, 0, FLAG_TRIGGER | FLAG_STATIC, 0
        );
    }

    // 464..511: 48 fine debris shards (collide only with terrain)
    for (uint i = 0; i < 48; i++) {
        e.bodies[idx++] = BodyFilter(
            LAYER_DEBRIS,
            LAYER_TERRAIN,
            0, 0, 0, 0
        );
    }

    e.body_count = idx;
}

ulong benchmark() {
    if (!verify_filter_rules()) {
        return 0xDEAD000600000001UL;
    }

    populate_scene(&g_engine);

    ulong h = 14695981039346656037UL;
    uint rng = 0xA5A53C3Cu;

    // Simulate 12 broadphase frames with shifting AABB candidate overlap batches
    for (uint frame = 0; frame < 12; frame++) {
        uint c = 0;
        // Intra-ragdoll candidate pairs
        for (uint r = 0; r < 18; r++) {
            uint base = 32 + r * 16;
            for (uint i = 0; i < 16; i++) {
                for (uint j = i + 1; j < 16; j++) {
                    if (((i + j + frame) & 1u) == 0u && c < MAX_CANDIDATES) {
                        g_engine.cand_keys[c++] = pack_pair_key(base + i, base + j);
                    }
                }
            }
        }
        // Cross-layer broadphase candidates (terrain, props, projectiles, triggers, debris)
        while (c < MAX_CANDIDATES) {
            uint a = lcg(&rng) % g_engine.body_count;
            uint b = lcg(&rng) % g_engine.body_count;
            if (a == b) continue;
            g_engine.cand_keys[c++] = pack_pair_key(a, b);
        }
        g_engine.cand_count = c;

        run_broadphase_filter(&g_engine);

        h = fnv1a64(h, g_engine.stats.total_candidates);
        h = fnv1a64(h, g_engine.stats.reject_sleep_static);
        h = fnv1a64(h, g_engine.stats.reject_group_index);
        h = fnv1a64(h, g_engine.stats.reject_bitmask);
        h = fnv1a64(h, g_engine.stats.reject_exclusion);
        h = fnv1a64(h, g_engine.stats.accept_narrowphase);
        h = fnv1a64(h, g_engine.stats.accept_trigger);

        for (uint k = 0; k < g_engine.accepted_count; k += 17) {
            h = fnv1a64(h, g_engine.accepted_keys[k]);
        }

        // Wake/sleep toggle on a rotating subset of props & ragdolls
        uint toggle_idx = 32 + (frame * 16);
        for (uint t = 0; t < 16; t++) {
            g_engine.bodies[toggle_idx + t].flags ^= FLAG_SLEEPING;
        }
    }

    return h;
}
