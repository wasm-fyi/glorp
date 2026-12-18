module argon2id;
import blake2b;
import blamka;

@nogc nothrow:

enum uint ARGON2_VERSION = 0x13;
enum uint ARGON2_TYPE_ID = 2;
enum uint ARGON2_SYNC_POINTS = 4;
enum size_t MAX_ARENA_BLOCKS = 512;

__gshared Block[MAX_ARENA_BLOCKS] g_arena;

struct Argon2idConfig {
    uint lanes;
    uint mem_kib;
    uint passes;
    uint tag_len;
}

private void compute_h0(
    ubyte* h0,
    const(Argon2idConfig)* cfg,
    const(ubyte)* pwd, size_t pwd_len,
    const(ubyte)* salt, size_t salt_len,
    const(ubyte)* secret, size_t secret_len,
    const(ubyte)* ad, size_t ad_len
) {
    Blake2bState st;
    blake2b_init(&st, 64);
    blake2b_update_u32(&st, cfg.lanes);
    blake2b_update_u32(&st, cfg.tag_len);
    blake2b_update_u32(&st, cfg.mem_kib);
    blake2b_update_u32(&st, cfg.passes);
    blake2b_update_u32(&st, ARGON2_VERSION);
    blake2b_update_u32(&st, ARGON2_TYPE_ID);

    blake2b_update_u32(&st, cast(uint)pwd_len);
    if (pwd_len > 0) blake2b_update(&st, pwd, pwd_len);

    blake2b_update_u32(&st, cast(uint)salt_len);
    if (salt_len > 0) blake2b_update(&st, salt, salt_len);

    blake2b_update_u32(&st, cast(uint)secret_len);
    if (secret_len > 0) blake2b_update(&st, secret, secret_len);

    blake2b_update_u32(&st, cast(uint)ad_len);
    if (ad_len > 0) blake2b_update(&st, ad, ad_len);

    blake2b_final(&st, h0);
}

private void load_block_from_bytes(Block* blk, const(ubyte)* bytes) {
    for (size_t i = 0; i < 128; i++) {
        blk.v[i] = load64_le(bytes + i * 8);
    }
}

private void store_block_to_bytes(ubyte* bytes, const(Block)* blk) {
    for (size_t i = 0; i < 128; i++) {
        store64_le(bytes + i * 8, blk.v[i]);
    }
}

private uint index_alpha(
    uint pass,
    uint slice,
    uint index,
    uint lane,
    uint ref_lane,
    uint lane_length,
    uint segment_length,
    uint pseudo_rand_j1
) {
    uint reference_area_size;
    if (pass == 0) {
        if (slice == 0) {
            reference_area_size = index - 1;
        } else {
            if (ref_lane == lane) {
                reference_area_size = slice * segment_length + index - 1;
            } else {
                reference_area_size = slice * segment_length - (index == 0 ? 1 : 0);
            }
        }
    } else {
        if (ref_lane == lane) {
            reference_area_size = lane_length - segment_length + index - 1;
        } else {
            reference_area_size = lane_length - segment_length - (index == 0 ? 1 : 0);
        }
    }

    ulong rel = cast(ulong)pseudo_rand_j1;
    rel = (rel * rel) >>> 32;
    rel = reference_area_size - 1 - ((cast(ulong)reference_area_size * rel) >>> 32);

    uint start_position = 0;
    if (pass != 0) {
        start_position = (slice == ARGON2_SYNC_POINTS - 1) ? 0 : (slice + 1) * segment_length;
    }

    return cast(uint)((cast(ulong)start_position + rel) % lane_length);
}

private void fill_segment(
    uint pass,
    uint slice,
    uint lane,
    uint lanes,
    uint passes,
    uint memory_blocks,
    uint lane_length,
    uint segment_length
) {
    bool data_independent = (pass == 0) && (slice < (ARGON2_SYNC_POINTS / 2));

    Block zero_block;
    Block input_block;
    Block address_block;
    Block tmp_block;
    for (size_t i = 0; i < 128; i++) {
        zero_block.v[i] = 0;
        input_block.v[i] = 0;
    }

    if (data_independent) {
        input_block.v[0] = pass;
        input_block.v[1] = lane;
        input_block.v[2] = slice;
        input_block.v[3] = memory_blocks;
        input_block.v[4] = passes;
        input_block.v[5] = ARGON2_TYPE_ID;
    }

    uint starting_index = 0;
    if (pass == 0 && slice == 0) {
        starting_index = 2;
        if (data_independent) {
            input_block.v[6] += 1;
            fill_block(&zero_block, &input_block, &tmp_block, false);
            fill_block(&zero_block, &tmp_block, &address_block, false);
        }
    }

    uint curr_offset = lane * lane_length + slice * segment_length + starting_index;
    uint prev_offset = (curr_offset % lane_length == 0)
        ? (curr_offset + lane_length - 1)
        : (curr_offset - 1);

    for (uint i = starting_index; i < segment_length; i++, curr_offset++, prev_offset++) {
        if (curr_offset % lane_length == 1) {
            prev_offset = curr_offset - 1;
        }

        ulong pseudo_rand;
        if (data_independent) {
            if (i % 128 == 0) {
                input_block.v[6] += 1;
                fill_block(&zero_block, &input_block, &tmp_block, false);
                fill_block(&zero_block, &tmp_block, &address_block, false);
            }
            pseudo_rand = address_block.v[i % 128];
        } else {
            pseudo_rand = g_arena[prev_offset].v[0];
        }

        uint j1 = cast(uint)(pseudo_rand & 0xffffffffUL);
        uint j2 = cast(uint)(pseudo_rand >>> 32);

        uint ref_lane = (pass == 0 && slice == 0) ? lane : (j2 % lanes);
        uint ref_index = index_alpha(pass, slice, i, lane, ref_lane, lane_length, segment_length, j1);
        uint ref_offset = ref_lane * lane_length + ref_index;

        fill_block(&g_arena[prev_offset], &g_arena[ref_offset], &g_arena[curr_offset], pass != 0);
    }
}

bool argon2id_derive(
    ubyte* tag_out,
    const(Argon2idConfig)* cfg,
    const(ubyte)* pwd, size_t pwd_len,
    const(ubyte)* salt, size_t salt_len,
    const(ubyte)* secret, size_t secret_len,
    const(ubyte)* ad, size_t ad_len
) {
    uint lanes = cfg.lanes;
    if (lanes == 0 || cfg.passes == 0 || cfg.tag_len < 4) return false;

    uint memory_blocks = cfg.mem_kib;
    if (memory_blocks < 2 * ARGON2_SYNC_POINTS * lanes) {
        memory_blocks = 2 * ARGON2_SYNC_POINTS * lanes;
    }
    uint segment_length = memory_blocks / (lanes * ARGON2_SYNC_POINTS);
    memory_blocks = segment_length * (lanes * ARGON2_SYNC_POINTS);
    uint lane_length = segment_length * ARGON2_SYNC_POINTS;
    if (memory_blocks > MAX_ARENA_BLOCKS) return false;

    ubyte[64] h0;
    compute_h0(&h0[0], cfg, pwd, pwd_len, salt, salt_len, secret, secret_len, ad, ad_len);

    ubyte[72] blockhash;
    for (size_t i = 0; i < 64; i++) blockhash[i] = h0[i];

    ubyte[1024] block_bytes;
    for (uint l = 0; l < lanes; l++) {
        store32_le(&blockhash[64], 0);
        store32_le(&blockhash[68], l);
        blake2b_long(&block_bytes[0], 1024, &blockhash[0], 72);
        load_block_from_bytes(&g_arena[l * lane_length], &block_bytes[0]);

        store32_le(&blockhash[64], 1);
        blake2b_long(&block_bytes[0], 1024, &blockhash[0], 72);
        load_block_from_bytes(&g_arena[l * lane_length + 1], &block_bytes[0]);
    }

    for (uint pass = 0; pass < cfg.passes; pass++) {
        for (uint slice = 0; slice < ARGON2_SYNC_POINTS; slice++) {
            for (uint lane = 0; lane < lanes; lane++) {
                fill_segment(pass, slice, lane, lanes, cfg.passes, memory_blocks, lane_length, segment_length);
            }
        }
    }

    Block final_block = g_arena[lane_length - 1];
    for (uint l = 1; l < lanes; l++) {
        uint last_idx = l * lane_length + lane_length - 1;
        for (size_t i = 0; i < 128; i++) {
            final_block.v[i] ^= g_arena[last_idx].v[i];
        }
    }

    store_block_to_bytes(&block_bytes[0], &final_block);
    blake2b_long(tag_out, cfg.tag_len, &block_bytes[0], 1024);

    // Zeroize work arena for deterministic hygiene
    for (uint b = 0; b < memory_blocks; b++) {
        for (size_t i = 0; i < 128; i++) {
            g_arena[b].v[i] = 0;
        }
    }
    return true;
}
