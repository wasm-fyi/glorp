#include "lzf.hpp"

namespace lzf {

static inline uint32_t frst(const uint8_t* p) {
    return (static_cast<uint32_t>(p[0]) << 8) | static_cast<uint32_t>(p[1]);
}

static inline uint32_t next_hval(uint32_t v, const uint8_t* p) {
    return (v << 8) | static_cast<uint32_t>(p[2]);
}

static inline uint32_t idx_hash(uint32_t h) {
    return ((h >> (3u * 8u - HLOG)) - h * 5u) & (HSIZE - 1u);
}

uint32_t compress(
    CodecState& state,
    const uint8_t* in_data,
    uint32_t in_len,
    uint8_t* out_data,
    uint32_t out_cap
) {
    if (in_len == 0 || out_cap == 0) {
        return 0;
    }

    for (uint32_t i = 0; i < HSIZE; ++i) {
        state.htab[i] = 0;
    }

    uint32_t ip = 0;
    uint32_t op = 0;
    uint32_t lit = 0;

    // Reserve byte at out_data[0] for the initial literal run length token
    op = 1;

    uint32_t hval = (in_len >= 2) ? frst(in_data) : 0;

    while (ip + 2 < in_len) {
        hval = next_hval(hval, in_data + ip);
        uint32_t hslot = idx_hash(hval);
        uint32_t ref = state.htab[hslot];
        state.htab[hslot] = ip;

        int32_t off = static_cast<int32_t>(ip) - static_cast<int32_t>(ref) - 1;

        if (off >= 0 && static_cast<uint32_t>(off) < MAX_OFF &&
            ip + 4 < in_len && ref < ip &&
            in_data[ref] == in_data[ip] &&
            in_data[ref + 1] == in_data[ip + 1] &&
            in_data[ref + 2] == in_data[ip + 2]) {

            uint32_t maxlen = in_len - ip - 2;
            if (maxlen > MAX_REF) {
                maxlen = MAX_REF;
            }

            // Early bailout check before flushing current literal run + backref token
            uint32_t worst_extra = (lit ? 1u : 0u) + 3u;
            if (op + worst_extra >= out_cap) {
                state.bailouts++;
                return 0;
            }

            uint32_t len = 3;
            while (len < maxlen && in_data[ref + len] == in_data[ip + len]) {
                ++len;
            }

            // Finalize pending literal run or reclaim its reserved length byte
            if (lit != 0) {
                out_data[op - lit - 1] = static_cast<uint8_t>(lit - 1u);
                lit = 0;
                ++op; // reserve space for next literal token
            }
            // Note: op - 1 is now the write position for the backref token!
            --op;

            uint32_t match_len = len - 2u; // >= 1
            uint32_t uoff = static_cast<uint32_t>(off);
            state.matches_found++;

            if (match_len < 7u) {
                out_data[op++] = static_cast<uint8_t>((match_len << 5) | (uoff >> 8));
            } else {
                state.long_matches++;
                out_data[op++] = static_cast<uint8_t>((7u << 5) | (uoff >> 8));
                out_data[op++] = static_cast<uint8_t>(match_len - 7u);
            }
            out_data[op++] = static_cast<uint8_t>(uoff & 0xFFu);

            // Reserve byte for potential next literal run
            ++op;
            if (op >= out_cap) {
                state.bailouts++;
                return 0;
            }

            // Advance ip across match while keeping hash table warm for boundary positions
            ip += len - 2u;
            if (ip + 2 < in_len) {
                hval = frst(in_data + ip);
                hval = next_hval(hval, in_data + ip);
                state.htab[idx_hash(hval)] = ip;
                ++ip;
                if (ip + 2 < in_len) {
                    hval = next_hval(hval, in_data + ip);
                    state.htab[idx_hash(hval)] = ip;
                }
                ++ip;
            } else {
                ip += 2u;
            }
            continue;
        }

        // Emit literal byte
        if (op >= out_cap) {
            state.bailouts++;
            return 0;
        }
        out_data[op++] = in_data[ip++];
        ++lit;

        if (lit == MAX_LIT) {
            out_data[op - lit - 1] = static_cast<uint8_t>(lit - 1u);
            lit = 0;
            ++op;
            if (op > out_cap) {
                state.bailouts++;
                return 0;
            }
        }
    }

    // Emit remaining tail bytes (at most 2-3 bytes) as literals
    while (ip < in_len) {
        if (op >= out_cap) {
            state.bailouts++;
            return 0;
        }
        out_data[op++] = in_data[ip++];
        ++lit;
        if (lit == MAX_LIT) {
            out_data[op - lit - 1] = static_cast<uint8_t>(lit - 1u);
            lit = 0;
            ++op;
        }
    }

    if (lit != 0) {
        out_data[op - lit - 1] = static_cast<uint8_t>(lit - 1u);
    } else {
        --op;
    }

    return op;
}

uint32_t decompress(
    const uint8_t* in_data,
    uint32_t in_len,
    uint8_t* out_data,
    uint32_t out_cap
) {
    uint32_t ip = 0;
    uint32_t op = 0;

    while (ip < in_len) {
        uint32_t ctrl = in_data[ip++];

        if (ctrl < (1u << 5)) {
            // Literal run of (ctrl + 1) bytes
            uint32_t lit_len = ctrl + 1u;
            if (ip + lit_len > in_len || op + lit_len > out_cap) {
                return 0;
            }
            for (uint32_t i = 0; i < lit_len; ++i) {
                out_data[op++] = in_data[ip++];
            }
        } else {
            // Backreference match
            uint32_t len = ctrl >> 5;
            uint32_t off = (ctrl & 0x1Fu) << 8;

            if (len == 7u) {
                if (ip >= in_len) return 0;
                len += static_cast<uint32_t>(in_data[ip++]);
            }
            if (ip >= in_len) return 0;
            off |= static_cast<uint32_t>(in_data[ip++]);
            uint32_t dist = off + 1u;
            uint32_t copy_len = len + 2u;

            if (dist > op || op + copy_len > out_cap) {
                return 0;
            }
            uint32_t ref = op - dist;
            for (uint32_t i = 0; i < copy_len; ++i) {
                out_data[op++] = out_data[ref + i];
            }
        }
    }
    return op;
}

} // namespace lzf
