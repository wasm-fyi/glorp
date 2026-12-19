module octree_codec;

import arena;

struct OctreeStream {
    ubyte[] occupancy;
    ubyte[] contexts;
    size_t count;
    uint depth;
}

private struct NodeRange {
    size_t start;
    size_t end;
    ulong prefix;
    ubyte ctx_hint;
}

pragma(inline, true)
private ubyte popcnt8(ubyte m) @nogc nothrow {
    ubyte c = 0;
    for (uint i = 0; i < 8; i++) {
        if ((m & (1 << i)) != 0) c++;
    }
    return c;
}

/// Level-order (BFS) 12-level octree occupancy extractor over sorted 36-bit Morton codes.
/// Produces 8-bit child occupancy masks and local parent-child prediction contexts (0..63).
OctreeStream encodeOctreeOccupancy(Arena* a, const ulong[] sorted_morton, uint max_depth) @nogc nothrow {
    size_t n = sorted_morton.length;
    size_t max_nodes = n * 12 + 64;
    auto occ = a.allocSlice!ubyte(max_nodes);
    auto ctx = a.allocSlice!ubyte(max_nodes);

    auto cur_level = a.allocSlice!NodeRange(n + 16);
    auto nxt_level = a.allocSlice!NodeRange(n + 16);

    size_t cur_len = 1;
    cur_level[0] = NodeRange(0, n, 0, 0);
    size_t out_len = 0;

    for (uint d = 0; d < max_depth; d++) {
        uint shift = (max_depth - 1 - d) * 3;
        size_t nxt_len = 0;

        for (size_t ni = 0; ni < cur_len; ni++) {
            auto nr = cur_level[ni];
            size_t pos = nr.start;
            ubyte mask = 0;

            size_t[8] child_start;
            size_t[8] child_end;
            ubyte[8] child_oct;
            size_t nc = 0;

            while (pos < nr.end) {
                uint oct = cast(uint)((sorted_morton[pos] >> shift) & 7uL);
                mask |= cast(ubyte)(1u << oct);
                size_t c_start = pos;
                pos++;
                while (pos < nr.end && ((sorted_morton[pos] >> shift) & 7uL) == oct) {
                    pos++;
                }
                child_start[nc] = c_start;
                child_end[nc] = pos;
                child_oct[nc] = cast(ubyte)oct;
                nc++;
            }

            occ[out_len] = mask;
            ctx[out_len] = nr.ctx_hint;
            out_len++;

            ubyte sib_class = cast(ubyte)(popcnt8(mask) - 1); // 0..7
            for (size_t c = 0; c < nc; c++) {
                // Context combines parent sibling density (0..7) and child octant (0..7) -> 64 contexts
                ubyte hint = cast(ubyte)((sib_class << 3) | child_oct[c]);
                nxt_level[nxt_len++] = NodeRange(
                    child_start[c],
                    child_end[c],
                    (nr.prefix << 3) | child_oct[c],
                    hint
                );
            }
        }

        auto tmp = cur_level;
        cur_level = nxt_level;
        nxt_level = tmp;
        cur_len = nxt_len;
    }

    return OctreeStream(occ[0 .. out_len], ctx[0 .. out_len], out_len, max_depth);
}

/// Reconstructs exact sorted 36-bit Morton codes from decoded octree occupancy stream (BFS).
ulong[] decodeOctreeMorton(Arena* a, const ubyte[] occ, uint max_depth, size_t expected_points) @nogc nothrow {
    auto cur_pfx = a.allocSlice!ulong(expected_points + 16);
    auto nxt_pfx = a.allocSlice!ulong(expected_points + 16);
    auto cur_ctx = a.allocSlice!ubyte(expected_points + 16);
    auto nxt_ctx = a.allocSlice!ubyte(expected_points + 16);

    size_t cur_len = 1;
    cur_pfx[0] = 0;
    cur_ctx[0] = 0;
    size_t idx = 0;

    for (uint d = 0; d < max_depth; d++) {
        size_t nxt_len = 0;
        for (size_t i = 0; i < cur_len; i++) {
            ubyte mask = occ[idx++];
            ulong pfx = cur_pfx[i];
            ubyte sib_class = cast(ubyte)(popcnt8(mask) - 1);
            for (uint oct = 0; oct < 8; oct++) {
                if ((mask & (1u << oct)) != 0) {
                    nxt_pfx[nxt_len] = (pfx << 3) | oct;
                    nxt_ctx[nxt_len] = cast(ubyte)((sib_class << 3) | oct);
                    nxt_len++;
                }
            }
        }
        auto tp = cur_pfx; cur_pfx = nxt_pfx; nxt_pfx = tp;
        auto tc = cur_ctx; cur_ctx = nxt_ctx; nxt_ctx = tc;
        cur_len = nxt_len;
    }

    return cur_pfx[0 .. cur_len];
}

/// Recomputes decoder-side contexts in lockstep with decoding so contexts never need to be stored!
void decodeContextsLockstep(Arena* a, const ubyte[] occ, ubyte[] out_ctx, uint max_depth, size_t expected_points) @nogc nothrow {
    auto cur_ctx = a.allocSlice!ubyte(expected_points + 16);
    auto nxt_ctx = a.allocSlice!ubyte(expected_points + 16);
    size_t cur_len = 1;
    cur_ctx[0] = 0;
    size_t idx = 0;

    for (uint d = 0; d < max_depth; d++) {
        size_t nxt_len = 0;
        for (size_t i = 0; i < cur_len; i++) {
            ubyte mask = occ[idx];
            out_ctx[idx] = cur_ctx[i];
            idx++;
            ubyte sib_class = cast(ubyte)(popcnt8(mask) - 1);
            for (uint oct = 0; oct < 8; oct++) {
                if ((mask & (1u << oct)) != 0) {
                    nxt_ctx[nxt_len++] = cast(ubyte)((sib_class << 3) | oct);
                }
            }
        }
        auto tc = cur_ctx; cur_ctx = nxt_ctx; nxt_ctx = tc;
        cur_len = nxt_len;
    }
}
