module k12;

import keccak12;

const usz CHUNK_SIZE = 8192;

fn usz length_encode(usz n, char* out) {
    if (n == 0) {
        out[0] = 0;
        return 1;
    }
    char[8] tmp;
    usz len = 0;
    usz v = n;
    while (v > 0) {
        tmp[len++] = (char)(v & 0xff);
        v >>= 8;
    }
    for (usz i = 0; i < len; i++) {
        out[i] = tmp[len - 1 - i];
    }
    out[len] = (char)len;
    return len + 1;
}

struct K12Tree {
    keccak12::Sponge root;
    keccak12::Sponge leaf;
    char[16] len_enc_buf;
    usz total_bytes;
    usz chunk_pos;
    usz leaf_count;
}

fn void k12_hash(
    char* msg, usz msg_len,
    char* custom, usz custom_len,
    char* out, usz out_len,
    K12Tree* work
) {
    usz lenc_len = length_encode(custom_len, &work.len_enc_buf[0]);
    usz total = msg_len + custom_len + lenc_len;

    if (total <= CHUNK_SIZE) {
        keccak12::sponge_init(&work.root);
        keccak12::sponge_absorb(&work.root, msg, msg_len);
        keccak12::sponge_absorb(&work.root, custom, custom_len);
        keccak12::sponge_absorb(&work.root, &work.len_enc_buf[0], lenc_len);
        keccak12::sponge_finalize(&work.root, 0x07);
        keccak12::sponge_squeeze(&work.root, out, out_len);
        return;
    }

    // Stream msg || custom || length_encode(custom_len) across 8KB chunk boundaries
    keccak12::sponge_init(&work.root);
    keccak12::sponge_init(&work.leaf);
    work.chunk_pos = 0;
    work.leaf_count = 0;

    // Feed S in 3 segments
    char*[3] seg_ptrs = { msg, custom, &work.len_enc_buf[0] };
    usz[3] seg_lens = { msg_len, custom_len, lenc_len };

    char[32] cv;
    for (int s = 0; s < 3; s++) {
        char* p = seg_ptrs[s];
        usz rem = seg_lens[s];
        usz off = 0;
        while (rem > 0) {
            usz space = CHUNK_SIZE - work.chunk_pos;
            usz take = rem < space ? rem : space;
            if (work.leaf_count == 0 && work.chunk_pos < CHUNK_SIZE) {
                keccak12::sponge_absorb(&work.root, p + off, take);
            } else {
                keccak12::sponge_absorb(&work.leaf, p + off, take);
            }
            work.chunk_pos += take;
            off += take;
            rem -= take;

            if (work.chunk_pos == CHUNK_SIZE) {
                if (work.leaf_count == 0) {
                    // Emit 8-byte 110 separator after S_0
                    char[8] sep = { 0x03, 0, 0, 0, 0, 0, 0, 0 };
                    keccak12::sponge_absorb(&work.root, &sep[0], 8);
                    work.leaf_count = 1;
                } else {
                    keccak12::sponge_finalize(&work.leaf, 0x0b);
                    keccak12::sponge_squeeze(&work.leaf, &cv[0], 32);
                    keccak12::sponge_absorb(&work.root, &cv[0], 32);
                    keccak12::sponge_init(&work.leaf);
                    work.leaf_count++;
                }
                work.chunk_pos = 0;
            }
        }
    }

    // Flush final partial leaf chunk if present
    usz actual_leaves = work.leaf_count - 1;
    if (work.chunk_pos > 0) {
        keccak12::sponge_finalize(&work.leaf, 0x0b);
        keccak12::sponge_squeeze(&work.leaf, &cv[0], 32);
        keccak12::sponge_absorb(&work.root, &cv[0], 32);
        actual_leaves++;
    }

    char[16] leaf_enc;
    usz leaf_enc_len = length_encode(actual_leaves, &leaf_enc[0]);
    keccak12::sponge_absorb(&work.root, &leaf_enc[0], leaf_enc_len);
    char[2] tail = { 0xff, 0xff };
    keccak12::sponge_absorb(&work.root, &tail[0], 2);
    keccak12::sponge_finalize(&work.root, 0x06);
    keccak12::sponge_squeeze(&work.root, out, out_len);
}
