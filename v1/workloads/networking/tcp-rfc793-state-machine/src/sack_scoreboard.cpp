#include "sack_scoreboard.hpp"

namespace tcp {

void SackScoreboard::reset() {
    count_ = 0;
    for (size_t i = 0; i < MAX_SACK_INTERVALS; i++) {
        intervals_[i] = SackBlock{};
    }
}

void SackScoreboard::advance_una(uint32_t new_una) {
    size_t write_idx = 0;
    for (size_t i = 0; i < count_; i++) {
        SackBlock b = intervals_[i];
        if (seq_leq(b.right, new_una)) {
            continue;
        }
        if (seq_lt(b.left, new_una)) {
            b.left = new_una;
        }
        intervals_[write_idx++] = b;
    }
    count_ = write_idx;
}

void SackScoreboard::record_block(uint32_t left, uint32_t right, uint32_t snd_una, uint32_t snd_nxt) {
    if (!seq_lt(left, right)) return;
    // Clamp to (snd_una, snd_nxt]
    if (seq_leq(right, snd_una) || seq_geq(left, snd_nxt)) return;
    if (seq_leq(left, snd_una)) left = snd_una;
    if (seq_gt(right, snd_nxt)) right = snd_nxt;
    if (!seq_lt(left, right)) return;

    // Insert & coalesce in modular order
    SackBlock merged[MAX_SACK_INTERVALS + 1]{};
    size_t mcount = 0;
    bool inserted = false;

    for (size_t i = 0; i < count_; i++) {
        SackBlock cur = intervals_[i];
        if (seq_lt(cur.right, left)) {
            merged[mcount++] = cur;
        } else if (seq_lt(right, cur.left)) {
            if (!inserted) {
                merged[mcount++] = SackBlock{left, right};
                inserted = true;
            }
            merged[mcount++] = cur;
        } else {
            // Overlaps or touches: merge into [left, right]
            if (seq_lt(cur.left, left)) left = cur.left;
            if (seq_gt(cur.right, right)) right = cur.right;
        }
    }
    if (!inserted) {
        merged[mcount++] = SackBlock{left, right};
    }

    if (mcount > MAX_SACK_INTERVALS) {
        mcount = MAX_SACK_INTERVALS;
    }
    count_ = mcount;
    for (size_t i = 0; i < mcount; i++) {
        intervals_[i] = merged[i];
    }
}

bool SackScoreboard::is_covered(uint32_t seq, uint32_t end) const {
    if (!seq_lt(seq, end)) return true;
    for (size_t i = 0; i < count_; i++) {
        if (seq_leq(intervals_[i].left, seq) && seq_geq(intervals_[i].right, end)) {
            return true;
        }
    }
    return false;
}

uint32_t SackScoreboard::total_sacked_bytes() const {
    uint32_t total = 0;
    for (size_t i = 0; i < count_; i++) {
        total += (intervals_[i].right - intervals_[i].left);
    }
    return total;
}

uint32_t SackScoreboard::bytes_sacked_after(uint32_t seq) const {
    uint32_t total = 0;
    for (size_t i = 0; i < count_; i++) {
        if (seq_gt(intervals_[i].right, seq)) {
            uint32_t l = seq_gt(intervals_[i].left, seq) ? intervals_[i].left : seq;
            total += (intervals_[i].right - l);
        }
    }
    return total;
}

} // namespace tcp
