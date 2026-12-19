module argon2_core;

import blake2b;

@nogc nothrow:

enum uint ARGON2_D = 0;
enum uint ARGON2_I = 1;
enum uint ARGON2_VERSION = 0x13;
enum size_t BLOCK_QWORDS = 128;
enum size_t BLOCK_BYTES = 1024;
enum uint SYNC_POINTS = 4;
// 2048 x 1 KiB blocks = 2 MiB memory64 arena with 64-bit segment-stride pointer arithmetic
enum size_t ARENA_BLOCKS = 2048;

__gshared align(16) ulong[ARENA_BLOCKS * BLOCK_QWORDS] g_arena;

struct Argon2Context {
    uint lanes;
    uint m_cost;
    uint t_cost;
    uint lane_length;
    uint segment_length;
    uint type;
}

__gshared Argon2Context g_ctx;

pragma(inline, true)
private ulong rotr64(ulong x, uint n) {
    return (x >> n) | (x << (64 - n));
}

pragma(inline, true)
private ulong fBlaMka(ulong x, ulong y) {
    ulong xy = cast(ulong)(cast(uint)x) * cast(ulong)(cast(uint)y);
    return x + y + 2UL * xy;
}

private void gRound(ulong* v, size_t a, size_t b, size_t c, size_t d) {
    v[a] = fBlaMka(v[a], v[b]);
    v[d] = rotr64(v[d] ^ v[a], 32);
    v[c] = fBlaMka(v[c], v[d]);
    v[b] = rotr64(v[b] ^ v[c], 24);
    v[a] = fBlaMka(v[a], v[b]);
    v[d] = rotr64(v[d] ^ v[a], 16);
    v[c] = fBlaMka(v[c], v[d]);
    v[b] = rotr64(v[b] ^ v[c], 63);
}

private void permuteP(ulong* S) {
    // 8 row rounds (each 16 qwords)
    for (size_t i = 0; i < 8; i++) {
        ulong* row = S + i * 16;
        gRound(row, 0, 4, 8,  12);
        gRound(row, 1, 5, 9,  13);
        gRound(row, 2, 6, 10, 14);
        gRound(row, 3, 7, 11, 15);
        gRound(row, 0, 5, 10, 15);
        gRound(row, 1, 6, 11, 12);
        gRound(row, 2, 7, 8,  13);
        gRound(row, 3, 4, 9,  14);
    }
    // 8 column rounds (2 qwords per row across 8 rows)
    for (size_t i = 0; i < 8; i++) {
        size_t c = i * 2;
        gRound(S, c,      32 + c,      64 + c,      96 + c);
        gRound(S, c + 1,  32 + c + 1,  64 + c + 1,  96 + c + 1);
        gRound(S, 16 + c, 48 + c,      80 + c,      112 + c);
        gRound(S, 16 + c + 1, 48 + c + 1, 80 + c + 1, 112 + c + 1);
        gRound(S, c,      32 + c + 1,  80 + c,      112 + c + 1);
        gRound(S, c + 1,  48 + c,      80 + c + 1,  96 + c);
        gRound(S, 16 + c, 48 + c + 1,  64 + c,      96 + c + 1);
        gRound(S, 16 + c + 1, 32 + c,  64 + c + 1,  112 + c);
    }
}

void fillBlock(const(ulong)* prev_block, const(ulong)* ref_block, ulong* next_block, bool with_xor) {
    ulong[BLOCK_QWORDS] blockR;
    ulong[BLOCK_QWORDS] blockTmp;

    foreach (i; 0 .. BLOCK_QWORDS) {
        blockR[i] = ref_block[i] ^ prev_block[i];
        blockTmp[i] = blockR[i];
    }
    if (with_xor) {
        foreach (i; 0 .. BLOCK_QWORDS) {
            blockTmp[i] ^= next_block[i];
        }
    }

    permuteP(blockR.ptr);

    foreach (i; 0 .. BLOCK_QWORDS) {
        next_block[i] = blockTmp[i] ^ blockR[i];
    }
}

private void generateAddresses(ulong* addr_block, ulong* input_block, ulong* zero_block) {
    input_block[6]++;
    ulong[BLOCK_QWORDS] tmp;
    fillBlock(zero_block, input_block, tmp.ptr, false);
    fillBlock(zero_block, tmp.ptr, addr_block, false);
}

private uint indexAlpha(uint pass, uint lane, uint slice, uint index,
                        uint pseudo_rand, bool same_lane) {
    uint ref_area_size;
    if (pass == 0) {
        if (slice == 0) {
            ref_area_size = index - 1;
        } else {
            if (same_lane) {
                ref_area_size = slice * g_ctx.segment_length + index - 1;
            } else {
                ref_area_size = slice * g_ctx.segment_length - (index == 0 ? 1 : 0);
            }
        }
    } else {
        if (same_lane) {
            ref_area_size = g_ctx.lane_length - g_ctx.segment_length + index - 1;
        } else {
            ref_area_size = g_ctx.lane_length - g_ctx.segment_length - (index == 0 ? 1 : 0);
        }
    }

    ulong rel_pos = cast(ulong)pseudo_rand;
    rel_pos = (rel_pos * rel_pos) >> 32;
    rel_pos = ref_area_size - 1 - ((ref_area_size * rel_pos) >> 32);

    uint start_pos = 0;
    if (pass != 0) {
        start_pos = (slice == SYNC_POINTS - 1) ? 0 : (slice + 1) * g_ctx.segment_length;
    }
    return cast(uint)((start_pos + rel_pos) % g_ctx.lane_length);
}

extern(C) void argon2_run_segment(uint type, uint pass, uint lane, uint slice) {
    ulong[BLOCK_QWORDS] zero_block;
    ulong[BLOCK_QWORDS] input_block;
    ulong[BLOCK_QWORDS] addr_block;

    bool data_independent = (type == ARGON2_I);
    if (data_independent) {
        foreach (i; 0 .. BLOCK_QWORDS) zero_block[i] = 0;
        foreach (i; 0 .. BLOCK_QWORDS) input_block[i] = 0;
        input_block[0] = pass;
        input_block[1] = lane;
        input_block[2] = slice;
        input_block[3] = g_ctx.m_cost;
        input_block[4] = g_ctx.t_cost;
        input_block[5] = type;
    }

    uint starting_index = 0;
    if (pass == 0 && slice == 0) {
        starting_index = 2;
        if (data_independent) {
            generateAddresses(addr_block.ptr, input_block.ptr, zero_block.ptr);
        }
    }

    size_t curr_offset = cast(size_t)lane * g_ctx.lane_length + cast(size_t)slice * g_ctx.segment_length + starting_index;
    size_t prev_offset = (curr_offset % g_ctx.lane_length == 0)
        ? curr_offset + g_ctx.lane_length - 1
        : curr_offset - 1;

    for (uint i = starting_index; i < g_ctx.segment_length; i++, curr_offset++, prev_offset++) {
        if (curr_offset % g_ctx.lane_length == 1) {
            prev_offset = curr_offset - 1;
        }

        ulong pseudo_rand;
        if (data_independent) {
            uint addr_idx = i % cast(uint)BLOCK_QWORDS;
            if (addr_idx == 0) {
                generateAddresses(addr_block.ptr, input_block.ptr, zero_block.ptr);
            }
            pseudo_rand = addr_block[addr_idx];
        } else {
            pseudo_rand = g_arena[prev_offset * BLOCK_QWORDS];
        }

        uint ref_lane = cast(uint)((pseudo_rand >> 32) % g_ctx.lanes);
        if (pass == 0 && slice == 0) {
            ref_lane = lane;
        }

        uint ref_index = indexAlpha(pass, lane, slice, i, cast(uint)pseudo_rand, ref_lane == lane);
        size_t ref_offset = cast(size_t)ref_lane * g_ctx.lane_length + ref_index;

        ulong* prev_ptr = g_arena.ptr + prev_offset * BLOCK_QWORDS;
        ulong* ref_ptr  = g_arena.ptr + ref_offset  * BLOCK_QWORDS;
        ulong* curr_ptr = g_arena.ptr + curr_offset * BLOCK_QWORDS;

        fillBlock(prev_ptr, ref_ptr, curr_ptr, pass != 0);
    }
}

extern(C) ulong argon2_drive_segments_tail(uint type, uint total_passes, uint lanes);

void argon2Hash(
    uint type, uint t_cost, uint m_cost, uint lanes,
    const(ubyte)* pwd, size_t pwdlen,
    const(ubyte)* salt, size_t saltlen,
    ubyte* tag, size_t taglen
) {
    uint segment_length = m_cost / (lanes * SYNC_POINTS);
    uint lane_length = segment_length * SYNC_POINTS;
    uint actual_blocks = lanes * lane_length;

    g_ctx.lanes = lanes;
    g_ctx.m_cost = actual_blocks;
    g_ctx.t_cost = t_cost;
    g_ctx.lane_length = lane_length;
    g_ctx.segment_length = segment_length;
    g_ctx.type = type;

    // Initial H0 = Blake2b-64(p, T, m, t, v, y, |P|, P, |S|, S, |K|, |X|)
    Blake2bState S;
    blake2bInit(&S, 64);
    blake2bUpdateU32(&S, lanes);
    blake2bUpdateU32(&S, cast(uint)taglen);
    blake2bUpdateU32(&S, actual_blocks);
    blake2bUpdateU32(&S, t_cost);
    blake2bUpdateU32(&S, ARGON2_VERSION);
    blake2bUpdateU32(&S, type);
    blake2bUpdateU32(&S, cast(uint)pwdlen);
    blake2bUpdate(&S, pwd, pwdlen);
    blake2bUpdateU32(&S, cast(uint)saltlen);
    blake2bUpdate(&S, salt, saltlen);
    blake2bUpdateU32(&S, 0); // secret len
    blake2bUpdateU32(&S, 0); // ad len

    ubyte[72] blockhash;
    blake2bFinal(&S, blockhash.ptr);

    // Initialize first 2 blocks of every lane using H'(H0 || 0 || lane) and H'(H0 || 1 || lane)
    for (uint l = 0; l < lanes; l++) {
        blockhash[68] = cast(ubyte)(l);
        blockhash[69] = cast(ubyte)(l >> 8);
        blockhash[70] = cast(ubyte)(l >> 16);
        blockhash[71] = cast(ubyte)(l >> 24);

        blockhash[64] = 0; blockhash[65] = 0; blockhash[66] = 0; blockhash[67] = 0;
        ubyte* b0 = cast(ubyte*)(g_arena.ptr + (cast(size_t)l * lane_length) * BLOCK_QWORDS);
        blake2bLong(b0, BLOCK_BYTES, blockhash.ptr, 72);

        blockhash[64] = 1; blockhash[65] = 0; blockhash[66] = 0; blockhash[67] = 0;
        ubyte* b1 = cast(ubyte*)(g_arena.ptr + (cast(size_t)l * lane_length + 1) * BLOCK_QWORDS);
        blake2bLong(b1, BLOCK_BYTES, blockhash.ptr, 72);
    }

    // Drive all passes/slices/lanes via tail-call segment driver in memory64
    argon2_drive_segments_tail(type, t_cost, lanes);

    // Finalize: XOR last blocks of all lanes
    ulong[BLOCK_QWORDS] final_block;
    foreach (i; 0 .. BLOCK_QWORDS) {
        final_block[i] = g_arena[(cast(size_t)(lane_length - 1)) * BLOCK_QWORDS + i];
    }
    for (uint l = 1; l < lanes; l++) {
        size_t off = (cast(size_t)l * lane_length + lane_length - 1) * BLOCK_QWORDS;
        foreach (i; 0 .. BLOCK_QWORDS) {
            final_block[i] ^= g_arena[off + i];
        }
    }

    ubyte[BLOCK_BYTES] final_bytes;
    for (size_t i = 0; i < BLOCK_QWORDS; i++) {
        ulong v = final_block[i];
        foreach (b; 0 .. 8) {
            final_bytes[i * 8 + b] = cast(ubyte)(v >> (b * 8));
        }
    }
    blake2bLong(tag, taglen, final_bytes.ptr, BLOCK_BYTES);
}
