#include "kv_fsm.hpp"

namespace raft {

static constexpr uint32_t KV_MASK = KV_CAPACITY - 1;

namespace {

struct DigestHeader {
    uint64_t applied_ops;
    uint64_t cas_successes;
    uint64_t cas_failures;
    uint32_t entry_count;
    uint32_t magic;
};

static_assert(sizeof(DigestHeader) == 32, "DigestHeader must be tightly packed");

// Shellsort with Ciura gaps — deterministic, in-place, zero recursion, fast for <= 256 items
void sort_snap_entries(KvSnapEntry* arr, uint32_t n) {
    static constexpr uint32_t kGaps[] = {132, 57, 23, 10, 4, 1};
    for (uint32_t g : kGaps) {
        if (g >= n) continue;
        for (uint32_t i = g; i < n; ++i) {
            KvSnapEntry tmp = arr[i];
            uint32_t j = i;
            while (j >= g && arr[j - g].key > tmp.key) {
                arr[j] = arr[j - g];
                j -= g;
            }
            arr[j] = tmp;
        }
    }
}

}  // namespace

KvFsm::KvFsm() {
    reset();
}

void KvFsm::reset() {
    memset(table_, 0, sizeof(table_));
    live_count_ = 0;
    tombstones_ = 0;
    applied_ops_ = 0;
    cas_successes_ = 0;
    cas_failures_ = 0;
}

int32_t KvFsm::find_slot(uint32_t key) const {
    uint32_t idx = hash_key(key) & KV_MASK;
    for (uint32_t probe = 0; probe < KV_CAPACITY; ++probe) {
        const Slot& s = table_[idx];
        if (s.state == SLOT_EMPTY) {
            return -1;
        }
        if (s.state == SLOT_OCCUPIED && s.key == key) {
            return static_cast<int32_t>(idx);
        }
        idx = (idx + 1) & KV_MASK;
    }
    return -1;
}

void KvFsm::rehash_in_place() {
    KvSnapEntry live[KV_CAPACITY];
    uint32_t n = 0;
    for (uint32_t i = 0; i < KV_CAPACITY; ++i) {
        if (table_[i].state == SLOT_OCCUPIED) {
            live[n].key = table_[i].key;
            live[n].version = table_[i].version;
            live[n].value = table_[i].value;
            ++n;
        }
    }
    memset(table_, 0, sizeof(table_));
    live_count_ = 0;
    tombstones_ = 0;
    for (uint32_t i = 0; i < n; ++i) {
        put_internal(live[i].key, live[i].value, live[i].version, true);
    }
}

void KvFsm::put_internal(uint32_t key, int64_t value, uint32_t version, bool force_version) {
    if (live_count_ + tombstones_ >= (KV_CAPACITY * 3u) / 4u) {
        rehash_in_place();
    }
    uint32_t idx = hash_key(key) & KV_MASK;
    int32_t first_tomb = -1;
    for (uint32_t probe = 0; probe < KV_CAPACITY; ++probe) {
        Slot& s = table_[idx];
        if (s.state == SLOT_OCCUPIED) {
            if (s.key == key) {
                s.value = value;
                s.version = force_version ? version : (s.version + 1u);
                return;
            }
        } else if (s.state == SLOT_TOMBSTONE) {
            if (first_tomb < 0) first_tomb = static_cast<int32_t>(idx);
        } else {
            uint32_t target = (first_tomb >= 0) ? static_cast<uint32_t>(first_tomb) : idx;
            if (first_tomb >= 0 && tombstones_ > 0) --tombstones_;
            table_[target].key = key;
            table_[target].value = value;
            table_[target].version = force_version ? version : 1u;
            table_[target].state = SLOT_OCCUPIED;
            ++live_count_;
            return;
        }
        idx = (idx + 1) & KV_MASK;
    }
    if (first_tomb >= 0) {
        uint32_t target = static_cast<uint32_t>(first_tomb);
        if (tombstones_ > 0) --tombstones_;
        table_[target].key = key;
        table_[target].value = value;
        table_[target].version = force_version ? version : 1u;
        table_[target].state = SLOT_OCCUPIED;
        ++live_count_;
    }
}

void KvFsm::erase_internal(uint32_t key) {
    int32_t pos = find_slot(key);
    if (pos >= 0) {
        table_[pos].state = SLOT_TOMBSTONE;
        --live_count_;
        ++tombstones_;
    }
}

bool KvFsm::get(uint32_t key, int64_t& out_val, uint32_t& out_version) const {
    int32_t pos = find_slot(key);
    if (pos < 0) return false;
    out_val = table_[pos].value;
    out_version = table_[pos].version;
    return true;
}

void KvFsm::apply(const LogEntry& entry) {
    ++applied_ops_;
    switch (static_cast<OpKind>(entry.op)) {
        case OpKind::OP_NOOP:
            break;
        case OpKind::OP_PUT:
            put_internal(entry.key, entry.val, 0, false);
            break;
        case OpKind::OP_ADD: {
            int32_t pos = find_slot(entry.key);
            if (pos >= 0) {
                table_[pos].value += entry.val;
                table_[pos].version += 1u;
            } else {
                put_internal(entry.key, entry.val, 0, false);
            }
            break;
        }
        case OpKind::OP_CAS: {
            int32_t pos = find_slot(entry.key);
            if (pos >= 0 && table_[pos].value == entry.expected_val) {
                table_[pos].value = entry.val;
                table_[pos].version += 1u;
                ++cas_successes_;
            } else {
                ++cas_failures_;
            }
            break;
        }
        case OpKind::OP_DEL:
            erase_internal(entry.key);
            break;
    }
}

uint32_t KvFsm::collect_sorted(KvSnapEntry* out) const {
    uint32_t n = 0;
    for (uint32_t i = 0; i < KV_CAPACITY; ++i) {
        if (table_[i].state == SLOT_OCCUPIED) {
            out[n].key = table_[i].key;
            out[n].version = table_[i].version;
            out[n].value = table_[i].value;
            ++n;
        }
    }
    sort_snap_entries(out, n);
    return n;
}

uint64_t KvFsm::compute_snapshot_digest(const KvSnapEntry* sorted_entries,
                                        uint32_t count,
                                        uint64_t applied_ops,
                                        uint64_t cas_successes,
                                        uint64_t cas_failures) {
    uint8_t buf[sizeof(DigestHeader) + KV_CAPACITY * sizeof(KvSnapEntry)];
    DigestHeader hdr;
    hdr.applied_ops = applied_ops;
    hdr.cas_successes = cas_successes;
    hdr.cas_failures = cas_failures;
    hdr.entry_count = count;
    hdr.magic = 0x52414654u;  // "RAFT"
    memcpy(buf, &hdr, sizeof(hdr));
    if (count > 0) {
        memcpy(buf + sizeof(hdr), sorted_entries, static_cast<size_t>(count) * sizeof(KvSnapEntry));
    }
    return XXH3_64bits(buf, sizeof(hdr) + static_cast<size_t>(count) * sizeof(KvSnapEntry));
}

uint64_t KvFsm::state_digest() const {
    KvSnapEntry sorted[KV_CAPACITY];
    uint32_t n = collect_sorted(sorted);
    return compute_snapshot_digest(sorted, n, applied_ops_, cas_successes_, cas_failures_);
}

void KvFsm::serialize_snapshot(SnapshotData& out,
                               uint32_t last_included_index,
                               uint32_t last_included_term,
                               uint64_t last_included_hash) const {
    out.last_included_index = last_included_index;
    out.last_included_term = last_included_term;
    out.last_included_hash = last_included_hash;
    out.applied_ops = applied_ops_;
    out.cas_successes = cas_successes_;
    out.cas_failures = cas_failures_;
    out.reserved = 0;
    out.entry_count = collect_sorted(out.entries);
    out.state_digest = compute_snapshot_digest(
        out.entries, out.entry_count, out.applied_ops, out.cas_successes, out.cas_failures);
}

bool KvFsm::restore_snapshot(const SnapshotData& snap) {
    if (snap.entry_count > KV_CAPACITY) {
        return false;
    }
    uint64_t expected_digest = compute_snapshot_digest(
        snap.entries, snap.entry_count, snap.applied_ops, snap.cas_successes, snap.cas_failures);
    if (expected_digest != snap.state_digest) {
        return false;
    }
    reset();
    for (uint32_t i = 0; i < snap.entry_count; ++i) {
        put_internal(snap.entries[i].key, snap.entries[i].value, snap.entries[i].version, true);
    }
    applied_ops_ = snap.applied_ops;
    cas_successes_ = snap.cas_successes;
    cas_failures_ = snap.cas_failures;
    return true;
}

}  // namespace raft
