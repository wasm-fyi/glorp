module instances;

import types;

fn ulong splitmix64(ulong* state) {
    ulong z = (*state + 0x9e3779b97f4a7c15);
    *state = z;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

// Classic Gilmore-Gomory / Chvatal textbook test instance (L = 100, m = 4)
// widths = [45, 36, 31, 14], demands = [97, 610, 395, 211]
// Known LP optimum = 452.25 rolls, IP optimum = 453 rolls.
fn void build_classic_chvatal(CutStockInstance* inst) {
    inst.stock_len = 100;
    inst.m = 4;
    inst.widths[0] = 45; inst.demands[0] = 97;
    inst.widths[1] = 36; inst.demands[1] = 610;
    inst.widths[2] = 31; inst.demands[2] = 395;
    inst.widths[3] = 14; inst.demands[3] = 211;
}

// Industrial Paper Mill Jumbo Roll Slitting (L = 2400 mm, m = 18..36)
fn void build_industrial_instance(CutStockInstance* inst, uint stock_len, uint m, ulong seed) {
    inst.stock_len = stock_len;
    inst.m = m;
    ulong rng = seed;

    uint min_w = stock_len / 12;
    uint max_w = (stock_len * 55) / 100;
    uint span = (max_w > min_w) ? (max_w - min_w) : 1;

    for (uint i = 0; i < m; i++) {
        uint w = 0;
        for (uint tries = 0; tries < 32; tries++) {
            w = min_w + (uint)(splitmix64(&rng) % span);
            // Round to realistic 5mm increments
            w = (w / 5) * 5;
            if (w < 20) w = 20;
            bool dup = false;
            for (uint j = 0; j < i; j++) {
                if (inst.widths[j] == w) { dup = true; break; }
            }
            if (!dup) break;
        }
        inst.widths[i] = w;
        inst.demands[i] = 15 + (uint)(splitmix64(&rng) % 180);
    }
}
