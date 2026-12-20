module gcra;

const uint TABLE_CAP = 8192;
const uint TABLE_MASK = TABLE_CAP - 1;
const uint MAX_POLICIES = 8;

const char SLOT_EMPTY = 0;
const char SLOT_OCCUPIED = 1;
const char SLOT_TOMBSTONE = 2;

struct GcraPolicy {
    ulong emission_ns;      // T: interval per token
    ulong delay_tol_ns;     // DVT = burst * T
    uint burst_capacity;
}

struct GcraSlot {
    ulong key_id;
    ulong tat_ns;
    uint policy_id;
    uint allowed_count;
    uint denied_count;
    char state;
}

struct GcraDecision {
    bool allowed;
    uint remaining;
    ulong retry_after_ns;
    ulong reset_after_ns;
    ulong tat_ns;
}

struct GcraLimiter {
    GcraPolicy[MAX_POLICIES] policies;
    uint num_policies;
    GcraSlot[TABLE_CAP] slots;
    uint live_entries;
    uint evictions;
}

fn ulong mix_key(ulong key, uint policy_id) @inline {
    ulong h = key ^ ((ulong)policy_id * 0x9e3779b97f4a7c15);
    h = (h ^ (h >> 30)) * 0xbf58476d1ce4e5b9;
    h = (h ^ (h >> 27)) * 0x94d049bb133111eb;
    return h ^ (h >> 31);
}

fn void GcraLimiter.reset(&self) {
    self.num_policies = 0;
    self.live_entries = 0;
    self.evictions = 0;
    for (uint i = 0; i < TABLE_CAP; i++) {
        self.slots[i].state = SLOT_EMPTY;
        self.slots[i].key_id = 0;
        self.slots[i].tat_ns = 0;
        self.slots[i].policy_id = 0;
        self.slots[i].allowed_count = 0;
        self.slots[i].denied_count = 0;
    }
}

fn uint GcraLimiter.add_policy(&self, ulong emission_ns, uint burst_capacity) {
    if (self.num_policies >= MAX_POLICIES || burst_capacity == 0 || emission_ns == 0) {
        return 0xFFFFFFFF;
    }
    uint id = self.num_policies++;
    self.policies[id].emission_ns = emission_ns;
    self.policies[id].burst_capacity = burst_capacity;
    self.policies[id].delay_tol_ns = emission_ns * (ulong)burst_capacity;
    return id;
}

fn uint GcraLimiter.find_or_insert(&self, ulong key_id, uint policy_id, ulong now_ns) {
    ulong h = mix_key(key_id, policy_id);
    uint idx = (uint)(h & TABLE_MASK);
    uint first_reclaimable = 0xFFFFFFFF;

    for (uint probe = 0; probe < TABLE_CAP; probe++) {
        uint pos = (idx + probe) & TABLE_MASK;
        char st = self.slots[pos].state;
        if (st == SLOT_EMPTY) {
            uint target = first_reclaimable != 0xFFFFFFFF ? first_reclaimable : pos;
            if (self.slots[target].state == SLOT_OCCUPIED) {
                self.evictions++;
            } else {
                self.live_entries++;
            }
            self.slots[target].state = SLOT_OCCUPIED;
            self.slots[target].key_id = key_id;
            self.slots[target].policy_id = policy_id;
            self.slots[target].tat_ns = now_ns;
            self.slots[target].allowed_count = 0;
            self.slots[target].denied_count = 0;
            return target;
        }
        if (st == SLOT_OCCUPIED) {
            if (self.slots[pos].key_id == key_id && self.slots[pos].policy_id == policy_id) {
                return pos;
            }
            // Expired TAT means bucket has completely drained; safe to reclaim when table gets dense.
            if (first_reclaimable == 0xFFFFFFFF && self.slots[pos].tat_ns <= now_ns && probe > 4) {
                first_reclaimable = pos;
            }
        } else if (first_reclaimable == 0xFFFFFFFF) {
            first_reclaimable = pos;
        }
    }
    if (first_reclaimable != 0xFFFFFFFF) {
        if (self.slots[first_reclaimable].state == SLOT_OCCUPIED) {
            self.evictions++;
        } else {
            self.live_entries++;
        }
        self.slots[first_reclaimable].state = SLOT_OCCUPIED;
        self.slots[first_reclaimable].key_id = key_id;
        self.slots[first_reclaimable].policy_id = policy_id;
        self.slots[first_reclaimable].tat_ns = now_ns;
        self.slots[first_reclaimable].allowed_count = 0;
        self.slots[first_reclaimable].denied_count = 0;
        return first_reclaimable;
    }
    return 0xFFFFFFFF;
}

fn GcraDecision GcraLimiter.check(&self, ulong key_id, uint policy_id, ulong now_ns, uint cost) {
    GcraDecision dec;
    dec.allowed = false;
    dec.remaining = 0;
    dec.retry_after_ns = 0;
    dec.reset_after_ns = 0;
    dec.tat_ns = 0;

    if (policy_id >= self.num_policies || cost == 0) {
        return dec;
    }

    uint slot_idx = self.find_or_insert(key_id, policy_id, now_ns);
    if (slot_idx == 0xFFFFFFFF) {
        return dec;
    }

    GcraPolicy* pol = &self.policies[policy_id];
    GcraSlot* slot = &self.slots[slot_idx];

    ulong tat = slot.tat_ns > now_ns ? slot.tat_ns : now_ns;
    ulong increment = (ulong)cost * pol.emission_ns;
    ulong new_tat = tat + increment;
    ulong dvt = pol.delay_tol_ns;

    // Allow iff new_tat - now_ns <= dvt  <=>  new_tat <= now_ns + dvt
    if (new_tat <= now_ns + dvt) {
        slot.tat_ns = new_tat;
        slot.allowed_count++;
        dec.allowed = true;
        ulong headroom = (now_ns + dvt) - new_tat;
        dec.remaining = (uint)(headroom / pol.emission_ns);
        dec.reset_after_ns = new_tat - now_ns;
        dec.tat_ns = new_tat;
    } else {
        slot.denied_count++;
        dec.allowed = false;
        dec.retry_after_ns = new_tat - (now_ns + dvt);
        dec.reset_after_ns = tat > now_ns ? tat - now_ns : 0;
        dec.tat_ns = tat;
        ulong headroom = (now_ns + dvt) > tat ? (now_ns + dvt) - tat : 0;
        dec.remaining = (uint)(headroom / pol.emission_ns);
    }

    return dec;
}

fn uint GcraLimiter.sweep_expired(&self, ulong now_ns) {
    uint swept = 0;
    for (uint i = 0; i < TABLE_CAP; i++) {
        if (self.slots[i].state == SLOT_OCCUPIED && self.slots[i].tat_ns <= now_ns) {
            self.slots[i].state = SLOT_TOMBSTONE;
            self.live_entries--;
            swept++;
        }
    }
    return swept;
}
