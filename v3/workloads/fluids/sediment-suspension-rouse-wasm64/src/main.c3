module main;

import math_util;
import rouse;
import river_exner;

RiverModel g_river;

fn ulong hash_river(ulong h, RiverModel* m) {
    for (usz i = 0; i < river_exner::NCELLS; i++) {
        h = math_util::fnv1a64_f64_quant(h, m.zb[i], 1e5);
        h = math_util::fnv1a64_f64_quant(h, m.conc[i], 1e7);
        h = math_util::fnv1a64_f64_quant(h, m.ro_num[i], 1e4);
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong checksum = 14695981039346656037;

    // Scenario 1: Dual bridge piers with horseshoe-vortex scour and wake deposition
    river_exner::init_channel(&g_river, true, 1.8);
    double zb_init_pier = g_river.zb[river_exner::idx(13, 7)];
    for (uint step = 0; step < 65; step++) {
        double hydro = 1.0 + 0.25 * math_util::sin_d(2.0 * math_util::PI * (double)step / 65.0);
        river_exner::update_hydrodynamics(&g_river, hydro, 1.8);
        river_exner::step_sediment_and_exner(&g_river, 0.35);
    }
    // Verify scour occurred near pier nose and values are finite/bounded
    double zb_final_pier = g_river.zb[river_exner::idx(13, 7)];
    if (zb_final_pier >= zb_init_pier) {
        return 0xDEAD1001;
    }
    checksum = hash_river(checksum, &g_river);

    // Scenario 2: Meandering sandbar migration under flood pulse
    river_exner::init_channel(&g_river, false, 3.6);
    for (uint step = 0; step < 50; step++) {
        double flood = 1.15 + 0.35 * math_util::sin_d(math_util::PI * (double)step / 50.0);
        river_exner::update_hydrodynamics(&g_river, flood, 3.6);
        river_exner::step_sediment_and_exner(&g_river, 0.35);
    }
    checksum = hash_river(checksum, &g_river);

    return checksum;
}
