module main;

import hash;
import allocator;

TrafficLayer[allocator::MAX_LAYERS] g_layers;
uint[4][4] g_joint_matrix; // joint count of layer 0 variants x layer 1 variants

fn uint format_visitor_key(char* buf, uint id, uint country_code) {
    // Format deterministic key like "usr_000123_c07"
    buf[0] = 'u'; buf[1] = 's'; buf[2] = 'r'; buf[3] = '_';
    uint x = id;
    for (int i = 9; i >= 4; i--) {
        buf[i] = (char)('0' + (x % 10));
        x /= 10;
    }
    buf[10] = '_';
    buf[11] = 'c';
    buf[12] = (char)('0' + ((country_code / 10) % 10));
    buf[13] = (char)('0' + (country_code % 10));
    return 14;
}

fn bool verify_layer_invariants() {
    TrafficLayer* l0 = &g_layers[0];
    // Verify free_bitmap & exp slot_bitmaps partition all 1024 slots with zero overlap
    for (uint w = 0; w < allocator::BITMAP_WORDS; w++) {
        ulong union_bits = l0.free_bitmap[w];
        for (uint e = 0; e < l0.num_exps; e++) {
            if (!l0.exps[e].active) continue;
            if ((union_bits & l0.exps[e].slot_bitmap[w]) != 0) {
                return false; // overlap detected!
            }
            union_bits |= l0.exps[e].slot_bitmap[w];
        }
        if (union_bits != 0xFFFFFFFFFFFFFFFF) {
            return false; // missing slot!
        }
    }

    // Verify deterministic stickiness for the same unit_id
    char[16] key;
    uint klen = format_visitor_key(&key[0], 4242, 3);
    LayerAssignment a1 = allocator::layer_route_unit(l0, &key[0], klen);
    LayerAssignment a2 = allocator::layer_route_unit(l0, &key[0], klen);
    if (a1.slot != a2.slot || a1.exp_id != a2.exp_id || a1.variant_id != a2.variant_id) {
        return false;
    }
    // Reset hit counts altered by stickiness probe
    if (a1.exp_id >= 0) {
        for (uint e = 0; e < l0.num_exps; e++) {
            if (l0.exps[e].active && (int)l0.exps[e].id == a1.exp_id) {
                l0.exps[e].hit_count -= 2;
                l0.exps[e].variant_hits[a1.variant_id] -= 2;
            }
        }
    } else {
        l0.unassigned_hits -= 2;
    }
    return true;
}

fn void setup_layers() {
    allocator::layer_init(&g_layers[0], "layer_ui_theme_v3", 17);
    allocator::layer_init(&g_layers[1], "layer_ranker_ml_v7", 18);
    allocator::layer_init(&g_layers[2], "layer_cache_ttl_v2", 17);
    allocator::layer_init(&g_layers[3], "layer_checkout_v5", 17);

    // Layer 0: 2 mutually exclusive experiments (512 + 384 = 896 slots, 128 holdout)
    uint[4] w_ui_a = { 50, 50, 0, 0 };
    uint[4] w_ui_b = { 25, 25, 50, 0 };
    allocator::layer_allocate_experiment(&g_layers[0], 101, 512, &w_ui_a[0], 2);
    allocator::layer_allocate_experiment(&g_layers[0], 102, 384, &w_ui_b[0], 3);

    // Layer 1: 3 experiments (256 + 256 + 512 = 1024 slots)
    uint[4] w_rk_a = { 50, 50, 0, 0 };
    uint[4] w_rk_b = { 34, 33, 33, 0 };
    uint[4] w_rk_c = { 10, 20, 30, 40 };
    allocator::layer_allocate_experiment(&g_layers[1], 201, 256, &w_rk_a[0], 2);
    allocator::layer_allocate_experiment(&g_layers[1], 202, 256, &w_rk_b[0], 3);
    allocator::layer_allocate_experiment(&g_layers[1], 203, 512, &w_rk_c[0], 4);

    // Layer 2: allocate, deallocate old experiment, reallocate new one (tests slot reclamation)
    uint[4] w_c1 = { 50, 50, 0, 0 };
    uint[4] w_c2 = { 70, 30, 0, 0 };
    allocator::layer_allocate_experiment(&g_layers[2], 301, 640, &w_c1[0], 2);
    allocator::layer_allocate_experiment(&g_layers[2], 302, 300, &w_c2[0], 2);
    allocator::layer_deallocate_experiment(&g_layers[2], 301);
    uint[4] w_c3 = { 25, 25, 25, 25 };
    allocator::layer_allocate_experiment(&g_layers[2], 303, 640, &w_c3[0], 4);

    // Layer 3: checkout funnel
    uint[4] w_chk = { 60, 40, 0, 0 };
    allocator::layer_allocate_experiment(&g_layers[3], 401, 900, &w_chk[0], 2);
}

fn ulong benchmark() @export("benchmark") {
    setup_layers();
    if (!verify_layer_invariants()) {
        return 0xDEAD0001;
    }

    for (uint i = 0; i < 4; i++) {
        for (uint j = 0; j < 4; j++) {
            g_joint_matrix[i][j] = 0;
        }
    }

    ulong h = hash::FNV_OFFSET_64;
    char[16] key;

    // Route 8,192 visitors across all 4 orthogonal layers
    for (uint u = 0; u < 8192; u++) {
        uint klen = format_visitor_key(&key[0], u + 100000, (u * 7) % 50);
        LayerAssignment a0 = allocator::layer_route_unit(&g_layers[0], &key[0], klen);
        LayerAssignment a1 = allocator::layer_route_unit(&g_layers[1], &key[0], klen);
        LayerAssignment a2 = allocator::layer_route_unit(&g_layers[2], &key[0], klen);
        LayerAssignment a3 = allocator::layer_route_unit(&g_layers[3], &key[0], klen);

        uint c0 = a0.variant_id >= 0 ? (uint)a0.variant_id : 3;
        uint c1 = a1.variant_id >= 0 ? (uint)a1.variant_id : 3;
        g_joint_matrix[c0 & 3][c1 & 3]++;

        uint packed = ((uint)a0.slot & 0x3FF) |
                      (((uint)a1.slot & 0x3FF) << 10) |
                      (((uint)(a2.variant_id + 1) & 0xF) << 20) |
                      (((uint)(a3.exp_id & 0xFF)) << 24);
        h = hash::fnv1a64_u32(h, packed);
    }

    // Rotate salt on layer 2 and re-evaluate 2,048 users to verify re-bucketing
    allocator::layer_set_salt(&g_layers[2], "layer_cache_ttl_v3", 18);
    for (uint u = 0; u < 2048; u++) {
        uint klen = format_visitor_key(&key[0], u + 100000, u % 20);
        LayerAssignment a2 = allocator::layer_route_unit(&g_layers[2], &key[0], klen);
        h = hash::fnv1a64_u32(h, ((uint)a2.slot << 8) | (uint)(a2.variant_id + 1));
    }

    for (uint l = 0; l < 4; l++) {
        h = hash::fnv1a64_u32(h, g_layers[l].unassigned_hits);
        for (uint e = 0; e < g_layers[l].num_exps; e++) {
            h = hash::fnv1a64_u32(h, g_layers[l].exps[e].hit_count);
            for (uint v = 0; v < g_layers[l].exps[e].num_variants; v++) {
                h = hash::fnv1a64_u32(h, g_layers[l].exps[e].variant_hits[v]);
            }
        }
    }
    for (uint i = 0; i < 4; i++) {
        for (uint j = 0; j < 4; j++) {
            h = hash::fnv1a64_u32(h, g_joint_matrix[i][j]);
        }
    }

    return h;
}
