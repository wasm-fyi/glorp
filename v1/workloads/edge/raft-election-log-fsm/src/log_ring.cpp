#include "log_ring.hpp"

namespace raft {

bool LogRing::init(uint32_t capacity) {
    if (capacity < 16 || (capacity & (capacity - 1)) != 0) {
        return false;
    }
    slots_ = static_cast<LogEntry*>(glorp_calloc(capacity, sizeof(LogEntry)));
    if (!slots_) {
        return false;
    }
    cap_ = capacity;
    mask_ = capacity - 1;
    reset();
    return true;
}

void LogRing::reset() {
    base_index_ = 0;
    base_term_ = 0;
    base_hash_ = 0;
    last_index_ = 0;
    last_term_ = 0;
    if (slots_ && cap_ > 0) {
        memset(slots_, 0, static_cast<size_t>(cap_) * sizeof(LogEntry));
    }
}

bool LogRing::term_at(uint32_t idx, uint32_t& out_term) const {
    if (idx == base_index_) {
        out_term = base_term_;
        return true;
    }
    if (idx > base_index_ && idx <= last_index_) {
        out_term = slots_[idx & mask_].term;
        return true;
    }
    return false;
}

uint64_t LogRing::hash_at(uint32_t idx) const {
    if (idx == base_index_) {
        return base_hash_;
    }
    if (idx > base_index_ && idx <= last_index_) {
        return slots_[idx & mask_].hash;
    }
    return 0;
}

const LogEntry* LogRing::entry_at(uint32_t idx) const {
    if (!has_index(idx)) {
        return nullptr;
    }
    return &slots_[idx & mask_];
}

bool LogRing::append(const LogEntry& entry) {
    if (entry.index != last_index_ + 1) {
        return false;
    }
    if (size() >= cap_) {
        return false;
    }
    LogEntry stored = entry;
    if (stored.hash == 0) {
        stored.hash = compute_entry_hash(hash_at(last_index_), stored);
    }
    slots_[stored.index & mask_] = stored;
    last_index_ = stored.index;
    last_term_ = stored.term;
    return true;
}

uint32_t LogRing::truncate_from(uint32_t from_idx) {
    if (from_idx <= base_index_) {
        from_idx = base_index_ + 1;
    }
    if (from_idx > last_index_) {
        return 0;
    }
    uint32_t removed = last_index_ - from_idx + 1;
    last_index_ = from_idx - 1;
    uint32_t t = base_term_;
    term_at(last_index_, t);
    last_term_ = t;
    return removed;
}

bool LogRing::compact_to(uint32_t snap_index, uint32_t snap_term, uint64_t snap_hash) {
    if (snap_index <= base_index_ || snap_index > last_index_) {
        return false;
    }
    base_index_ = snap_index;
    base_term_ = snap_term;
    base_hash_ = snap_hash;
    return true;
}

bool LogRing::install_snapshot(uint32_t snap_index, uint32_t snap_term, uint64_t snap_hash) {
    if (snap_index <= base_index_) {
        return false;
    }
    uint32_t existing_term = 0;
    if (snap_index <= last_index_ && term_at(snap_index, existing_term) &&
        existing_term == snap_term && hash_at(snap_index) == snap_hash) {
        base_index_ = snap_index;
        base_term_ = snap_term;
        base_hash_ = snap_hash;
        return true;
    }
    base_index_ = snap_index;
    base_term_ = snap_term;
    base_hash_ = snap_hash;
    last_index_ = snap_index;
    last_term_ = snap_term;
    return true;
}

uint32_t LogRing::find_first_index_of_term(uint32_t term, uint32_t hint_idx) const {
    if (last_index_ <= base_index_) {
        return base_index_ + 1;
    }
    uint32_t idx = hint_idx;
    if (idx > last_index_) idx = last_index_;
    if (idx <= base_index_) return base_index_ + 1;
    while (idx > base_index_ + 1 && slots_[(idx - 1) & mask_].term == term) {
        --idx;
    }
    return idx;
}

uint32_t LogRing::find_last_index_of_term(uint32_t term) const {
    for (uint32_t idx = last_index_; idx > base_index_; --idx) {
        if (slots_[idx & mask_].term == term) {
            return idx;
        }
    }
    if (base_index_ > 0 && base_term_ == term) {
        return base_index_;
    }
    return 0;
}

}  // namespace raft
