module allocator;

import hash;

const uint NUM_SLOTS = 1024;
const uint BITMAP_WORDS = NUM_SLOTS / 64; // 16 x 64-bit words
const uint MAX_VARIANTS = 8;
const uint MAX_EXPERIMENTS = 8;
const uint MAX_LAYERS = 6;

struct Experiment {
    uint id;
    uint num_variants;
    uint[MAX_VARIANTS] variant_weights; // sum of weights = allocated slot count
    uint[MAX_VARIANTS] variant_slot_end;
    ulong[BITMAP_WORDS] slot_bitmap;
    uint allocated_slots;
    uint hit_count;
    uint[MAX_VARIANTS] variant_hits;
    bool active;
}

struct TrafficLayer {
    char[32] salt;
    uint salt_len;
    ulong[BITMAP_WORDS] free_bitmap;
    int[NUM_SLOTS] slot_to_exp;
    char[NUM_SLOTS] slot_to_var;
    Experiment[MAX_EXPERIMENTS] exps;
    uint num_exps;
    uint unassigned_hits;
}

struct LayerAssignment {
    int exp_id;     // -1 if unallocated / holdout
    int variant_id; // -1 if unallocated
    ushort slot;
}

fn void bitmap_set(ulong* bm, uint slot) {
    bm[slot >> 6] |= (1UL << (slot & 63));
}

fn void bitmap_clear(ulong* bm, uint slot) {
    bm[slot >> 6] &= ~(1UL << (slot & 63));
}

fn bool bitmap_test(ulong* bm, uint slot) {
    return (bm[slot >> 6] & (1UL << (slot & 63))) != 0;
}

fn uint popcount64(ulong x) {
    x -= (x >> 1) & 0x5555555555555555;
    x = (x & 0x3333333333333333) + ((x >> 2) & 0x3333333333333333);
    x = (x + (x >> 4)) & 0x0f0f0f0f0f0f0f0f;
    return (uint)((x * 0x0101010101010101) >> 56);
}

fn uint layer_free_slots(TrafficLayer* layer) {
    uint total = 0;
    for (uint w = 0; w < BITMAP_WORDS; w++) {
        total += popcount64(layer.free_bitmap[w]);
    }
    return total;
}

fn void layer_init(TrafficLayer* layer, char* salt, uint salt_len) {
    uint sl = salt_len > 31 ? 31 : salt_len;
    for (uint i = 0; i < sl; i++) {
        layer.salt[i] = salt[i];
    }
    layer.salt[sl] = 0;
    layer.salt_len = sl;
    layer.num_exps = 0;
    layer.unassigned_hits = 0;

    for (uint w = 0; w < BITMAP_WORDS; w++) {
        layer.free_bitmap[w] = 0xFFFFFFFFFFFFFFFF;
    }
    for (uint s = 0; s < NUM_SLOTS; s++) {
        layer.slot_to_exp[s] = -1;
        layer.slot_to_var[s] = 255;
    }
    for (uint e = 0; e < MAX_EXPERIMENTS; e++) {
        layer.exps[e].active = false;
        layer.exps[e].allocated_slots = 0;
        layer.exps[e].hit_count = 0;
        for (uint v = 0; v < MAX_VARIANTS; v++) {
            layer.exps[e].variant_hits[v] = 0;
        }
    }
}

fn void layer_set_salt(TrafficLayer* layer, char* salt, uint salt_len) {
    uint sl = salt_len > 31 ? 31 : salt_len;
    for (uint i = 0; i < sl; i++) {
        layer.salt[i] = salt[i];
    }
    layer.salt[sl] = 0;
    layer.salt_len = sl;
}

fn bool layer_allocate_experiment(
    TrafficLayer* layer,
    uint exp_id,
    uint requested_slots,
    uint* weights,
    uint num_variants
) {
    if (layer.num_exps >= MAX_EXPERIMENTS || num_variants == 0 || num_variants > MAX_VARIANTS) {
        return false;
    }
    if (layer_free_slots(layer) < requested_slots) {
        return false;
    }

    uint idx = layer.num_exps;
    Experiment* exp = &layer.exps[idx];
    exp.id = exp_id;
    exp.num_variants = num_variants;
    exp.allocated_slots = 0;
    exp.hit_count = 0;
    exp.active = true;
    for (uint w = 0; w < BITMAP_WORDS; w++) {
        exp.slot_bitmap[w] = 0;
    }

    uint weight_sum = 0;
    for (uint v = 0; v < num_variants; v++) {
        exp.variant_weights[v] = weights[v];
        exp.variant_hits[v] = 0;
        weight_sum += weights[v];
    }
    if (weight_sum == 0) return false;

    // Assign proportional slot thresholds across allocated slots
    uint cum = 0;
    for (uint v = 0; v < num_variants; v++) {
        cum += weights[v];
        exp.variant_slot_end[v] = (cum * requested_slots) / weight_sum;
    }
    exp.variant_slot_end[num_variants - 1] = requested_slots;

    // Allocate free slots using deterministic strided bitmap scan so slots disperse evenly
    uint assigned = 0;
    uint cur_var = 0;
    uint stride = 19; // coprime to 1024
    uint cursor = (exp_id * 131) & (NUM_SLOTS - 1);

    for (uint tries = 0; tries < NUM_SLOTS && assigned < requested_slots; tries++) {
        if (bitmap_test(&layer.free_bitmap[0], cursor)) {
            bitmap_clear(&layer.free_bitmap[0], cursor);
            bitmap_set(&exp.slot_bitmap[0], cursor);

            while (cur_var + 1 < num_variants && assigned >= exp.variant_slot_end[cur_var]) {
                cur_var++;
            }
            layer.slot_to_exp[cursor] = (int)idx;
            layer.slot_to_var[cursor] = (char)cur_var;
            assigned++;
        }
        cursor = (cursor + stride) & (NUM_SLOTS - 1);
    }

    exp.allocated_slots = assigned;
    layer.num_exps++;
    return assigned == requested_slots;
}

fn bool layer_deallocate_experiment(TrafficLayer* layer, uint exp_id) {
    for (uint idx = 0; idx < layer.num_exps; idx++) {
        Experiment* exp = &layer.exps[idx];
        if (!exp.active || exp.id != exp_id) continue;
        for (uint w = 0; w < BITMAP_WORDS; w++) {
            layer.free_bitmap[w] |= exp.slot_bitmap[w];
            exp.slot_bitmap[w] = 0;
        }
        for (uint s = 0; s < NUM_SLOTS; s++) {
            if (layer.slot_to_exp[s] == (int)idx) {
                layer.slot_to_exp[s] = -1;
                layer.slot_to_var[s] = 255;
            }
        }
        exp.active = false;
        exp.allocated_slots = 0;
        return true;
    }
    return false;
}

fn LayerAssignment layer_route_unit(TrafficLayer* layer, char* unit_id, uint unit_len) {
    ulong h = hash::fnv1a64_salted_unit(&layer.salt[0], layer.salt_len, unit_id, unit_len);
    ushort slot = (ushort)(h & (NUM_SLOTS - 1));

    int exp_idx = layer.slot_to_exp[slot];
    if (exp_idx < 0 || (uint)exp_idx >= layer.num_exps) {
        layer.unassigned_hits++;
        return { -1, -1, slot };
    }

    Experiment* exp = &layer.exps[exp_idx];
    if (!exp.active) {
        layer.unassigned_hits++;
        return { -1, -1, slot };
    }

    char var_idx = layer.slot_to_var[slot];
    exp.hit_count++;
    if ((uint)var_idx < exp.num_variants) {
        exp.variant_hits[var_idx]++;
    }

    return { (int)exp.id, (int)var_idx, slot };
}
