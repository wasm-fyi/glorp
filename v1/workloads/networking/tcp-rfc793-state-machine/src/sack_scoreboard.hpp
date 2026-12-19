#pragma once

#include "tcp_types.hpp"

namespace tcp {

// Sorted, non-overlapping modular interval list for RFC 2018 / RFC 6675 SACK scoreboard.
class SackScoreboard {
public:
    void reset();

    // Advances SND.UNA and prunes/trims intervals covered by cumulative ACK.
    void advance_una(uint32_t new_una);

    // Records a SACK block [left, right) within (snd_una, snd_nxt], coalescing overlaps.
    void record_block(uint32_t left, uint32_t right, uint32_t snd_una, uint32_t snd_nxt);

    // True if the byte interval [seq, end) is completely covered by SACK intervals.
    bool is_covered(uint32_t seq, uint32_t end) const;

    // Total sacked bytes ahead of snd_una.
    uint32_t total_sacked_bytes() const;

    // Total sacked bytes strictly ahead of seq (used for RFC 6675 DupThresh=3 loss detection).
    uint32_t bytes_sacked_after(uint32_t seq) const;

    size_t interval_count() const { return count_; }
    const SackBlock& interval(size_t i) const { return intervals_[i]; }

private:
    size_t count_ = 0;
    SackBlock intervals_[MAX_SACK_INTERVALS]{};
};

} // namespace tcp
