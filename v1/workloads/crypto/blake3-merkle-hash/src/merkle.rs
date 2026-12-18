pub const BLOCK_LEN: usize = 64;
pub const CHUNK_LEN: usize = 1024;
pub const MAX_CHUNKS: usize = 64;
pub const MAX_DEPTH: usize = 8;

pub const CHUNK_START: u32 = 1 << 0;
pub const CHUNK_END: u32 = 1 << 1;
pub const PARENT: u32 = 1 << 2;
pub const ROOT: u32 = 1 << 3;
pub const KEYED_HASH: u32 = 1 << 4;

pub const IV: [u32; 8] = [
    0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
    0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
];

const MSG_PERMUTATION: [usize; 16] = [2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8];

#[inline(always)]
fn g(state: &mut [u32; 16], a: usize, b: usize, c: usize, d: usize, mx: u32, my: u32) {
    state[a] = state[a].wrapping_add(state[b]).wrapping_add(mx);
    state[d] = (state[d] ^ state[a]).rotate_right(16);
    state[c] = state[c].wrapping_add(state[d]);
    state[b] = (state[b] ^ state[c]).rotate_right(12);
    state[a] = state[a].wrapping_add(state[b]).wrapping_add(my);
    state[d] = (state[d] ^ state[a]).rotate_right(8);
    state[c] = state[c].wrapping_add(state[d]);
    state[b] = (state[b] ^ state[c]).rotate_right(7);
}

#[inline(always)]
fn round(state: &mut [u32; 16], m: &[u32; 16]) {
    // Column steps
    g(state, 0, 4, 8, 12, m[0], m[1]);
    g(state, 1, 5, 9, 13, m[2], m[3]);
    g(state, 2, 6, 10, 14, m[4], m[5]);
    g(state, 3, 7, 11, 15, m[6], m[7]);
    // Diagonal steps
    g(state, 0, 5, 10, 15, m[8], m[9]);
    g(state, 1, 6, 11, 12, m[10], m[11]);
    g(state, 2, 7, 8, 13, m[12], m[13]);
    g(state, 3, 4, 9, 14, m[14], m[15]);
}

#[inline(always)]
fn permute(m: &mut [u32; 16]) {
    let mut next = [0u32; 16];
    let mut i = 0usize;
    while i < 16 {
        next[i] = m[MSG_PERMUTATION[i]];
        i += 1;
    }
    *m = next;
}

#[inline(always)]
pub fn words_from_le_bytes_64(bytes: &[u8; 64]) -> [u32; 16] {
    let mut out = [0u32; 16];
    let mut i = 0usize;
    while i < 16 {
        let o = i * 4;
        out[i] = u32::from_le_bytes([bytes[o], bytes[o + 1], bytes[o + 2], bytes[o + 3]]);
        i += 1;
    }
    out
}

#[inline(always)]
pub fn words_from_le_bytes_32(bytes: &[u8; 32]) -> [u32; 8] {
    let mut out = [0u32; 8];
    let mut i = 0usize;
    while i < 8 {
        let o = i * 4;
        out[i] = u32::from_le_bytes([bytes[o], bytes[o + 1], bytes[o + 2], bytes[o + 3]]);
        i += 1;
    }
    out
}

#[inline(always)]
pub fn le_bytes_from_words_32(words: &[u32; 8]) -> [u8; 32] {
    let mut out = [0u8; 32];
    let mut i = 0usize;
    while i < 8 {
        let b = words[i].to_le_bytes();
        let o = i * 4;
        out[o] = b[0];
        out[o + 1] = b[1];
        out[o + 2] = b[2];
        out[o + 3] = b[3];
        i += 1;
    }
    out
}

pub fn compress(
    cv: &[u32; 8],
    block: &[u8; BLOCK_LEN],
    block_len: u32,
    counter: u64,
    flags: u32,
) -> [u32; 16] {
    let mut m = words_from_le_bytes_64(block);
    let mut state = [
        cv[0],
        cv[1],
        cv[2],
        cv[3],
        cv[4],
        cv[5],
        cv[6],
        cv[7],
        IV[0],
        IV[1],
        IV[2],
        IV[3],
        counter as u32,
        (counter >> 32) as u32,
        block_len,
        flags,
    ];

    round(&mut state, &m);
    permute(&mut m);
    round(&mut state, &m);
    permute(&mut m);
    round(&mut state, &m);
    permute(&mut m);
    round(&mut state, &m);
    permute(&mut m);
    round(&mut state, &m);
    permute(&mut m);
    round(&mut state, &m);
    permute(&mut m);
    round(&mut state, &m);

    let mut i = 0usize;
    while i < 8 {
        state[i] ^= state[i + 8];
        state[i + 8] ^= cv[i];
        i += 1;
    }
    state
}

#[inline(always)]
fn first_8_words(state: &[u32; 16]) -> [u32; 8] {
    [
        state[0], state[1], state[2], state[3],
        state[4], state[5], state[6], state[7],
    ]
}

/// Output node of a BLAKE3 compression capable of generating arbitrary-length XOF bytes.
#[derive(Clone, Copy)]
pub struct OutputNode {
    pub input_cv: [u32; 8],
    pub block: [u8; BLOCK_LEN],
    pub counter: u64,
    pub block_len: u32,
    pub flags: u32,
}

impl OutputNode {
    pub fn chaining_value(&self) -> [u32; 8] {
        first_8_words(&compress(
            &self.input_cv,
            &self.block,
            self.block_len,
            self.counter,
            self.flags,
        ))
    }

    pub fn root_hash_bytes(&self) -> [u8; 32] {
        let words = first_8_words(&compress(
            &self.input_cv,
            &self.block,
            self.block_len,
            0,
            self.flags | ROOT,
        ));
        le_bytes_from_words_32(&words)
    }

    pub fn xof_fill(&self, start_block: u64, out: &mut [u8]) {
        let mut off = 0usize;
        let mut blk_idx = start_block;
        while off < out.len() {
            let words = compress(
                &self.input_cv,
                &self.block,
                self.block_len,
                blk_idx,
                self.flags | ROOT,
            );
            let mut w_idx = 0usize;
            while w_idx < 16 && off < out.len() {
                let bytes = words[w_idx].to_le_bytes();
                let mut b = 0usize;
                while b < 4 && off < out.len() {
                    out[off] = bytes[b];
                    off += 1;
                    b += 1;
                }
                w_idx += 1;
            }
            blk_idx += 1;
        }
    }
}

pub fn hash_chunk_output(
    key_words: &[u32; 8],
    chunk_counter: u64,
    chunk_data: &[u8],
    base_flags: u32,
) -> OutputNode {
    let mut cv = *key_words;
    let mut pos = 0usize;
    let mut blocks_compressed = 0u32;

    while chunk_data.len().saturating_sub(pos) > BLOCK_LEN {
        let mut block = [0u8; BLOCK_LEN];
        block.copy_from_slice(&chunk_data[pos..pos + BLOCK_LEN]);
        let start_flag = if blocks_compressed == 0 { CHUNK_START } else { 0 };
        cv = first_8_words(&compress(
            &cv,
            &block,
            BLOCK_LEN as u32,
            chunk_counter,
            base_flags | start_flag,
        ));
        pos += BLOCK_LEN;
        blocks_compressed += 1;
    }

    let rem = chunk_data.len() - pos;
    let mut last_block = [0u8; BLOCK_LEN];
    if rem > 0 {
        last_block[..rem].copy_from_slice(&chunk_data[pos..]);
    }
    let start_flag = if blocks_compressed == 0 { CHUNK_START } else { 0 };
    OutputNode {
        input_cv: cv,
        block: last_block,
        counter: chunk_counter,
        block_len: rem as u32,
        flags: base_flags | start_flag | CHUNK_END,
    }
}

#[inline(always)]
pub fn parent_output(
    left_cv: &[u32; 8],
    right_cv: &[u32; 8],
    key_words: &[u32; 8],
    base_flags: u32,
) -> OutputNode {
    let mut block = [0u8; BLOCK_LEN];
    let left_bytes = le_bytes_from_words_32(left_cv);
    let right_bytes = le_bytes_from_words_32(right_cv);
    block[..32].copy_from_slice(&left_bytes);
    block[32..].copy_from_slice(&right_bytes);
    OutputNode {
        input_cv: *key_words,
        block,
        counter: 0,
        block_len: BLOCK_LEN as u32,
        flags: base_flags | PARENT,
    }
}

/// 64-byte chaining-value stack (up to 54 entries in general BLAKE3, MAX_DEPTH here)
/// implementing BLAKE3's left-complete binary Merkle tree reduction.
pub struct MerkleBuilder {
    key_words: [u32; 8],
    base_flags: u32,
    cv_stack: [[u32; 8]; MAX_DEPTH],
    stack_len: usize,
    chunk_count: usize,
    leaf_cvs: [[u32; 8]; MAX_CHUNKS],
    // Tree level snapshots for generating inclusion proofs:
    // Each chunk merges with stack entries; we record sibling hashes during proof extraction.
}

#[derive(Clone, Copy)]
pub struct MerkleProof {
    pub siblings: [[u32; 8]; MAX_DEPTH],
    pub is_left_sibling: [bool; MAX_DEPTH],
    pub len: usize,
}

impl MerkleBuilder {
    pub fn new(key_words: [u32; 8], base_flags: u32) -> Self {
        Self {
            key_words,
            base_flags,
            cv_stack: [[0u32; 8]; MAX_DEPTH],
            stack_len: 0,
            chunk_count: 0,
            leaf_cvs: [[0u32; 8]; MAX_CHUNKS],
        }
    }

    pub fn push_non_final_chunk(&mut self, chunk_data: &[u8]) {
        let idx = self.chunk_count;
        let out = hash_chunk_output(&self.key_words, idx as u64, chunk_data, self.base_flags);
        let mut new_cv = out.chaining_value();
        self.leaf_cvs[idx] = new_cv;
        self.chunk_count += 1;

        let mut total_chunks = self.chunk_count;
        while (total_chunks & 1) == 0 {
            self.stack_len -= 1;
            let left_cv = self.cv_stack[self.stack_len];
            let p = parent_output(&left_cv, &new_cv, &self.key_words, self.base_flags);
            new_cv = p.chaining_value();
            total_chunks >>= 1;
        }
        self.cv_stack[self.stack_len] = new_cv;
        self.stack_len += 1;
    }

    pub fn root_from_stream(&self, data: &[u8]) -> ([u8; 32], OutputNode) {
        if data.len() <= CHUNK_LEN {
            let out = hash_chunk_output(&self.key_words, 0, data, self.base_flags);
            return (out.root_hash_bytes(), out);
        }
        let mut builder = Self::new(self.key_words, self.base_flags);
        let mut off = 0usize;
        let mut chunk_idx = 0u64;
        while data.len() - off > CHUNK_LEN {
            builder.push_non_final_chunk(&data[off..off + CHUNK_LEN]);
            off += CHUNK_LEN;
            chunk_idx += 1;
        }
        let last_out = hash_chunk_output(&self.key_words, chunk_idx, &data[off..], self.base_flags);
        builder.finalize_multi(last_out)
    }

    fn finalize_multi(&self, last_chunk_out: OutputNode) -> ([u8; 32], OutputNode) {
        let mut output = last_chunk_out;
        let mut sp = self.stack_len;
        while sp > 0 {
            sp -= 1;
            let parent_right = output.chaining_value();
            output = parent_output(
                &self.cv_stack[sp],
                &parent_right,
                &self.key_words,
                self.base_flags,
            );
        }
        (output.root_hash_bytes(), output)
    }

    /// Build a BLAKE3 Merkle inclusion proof for `target_chunk` by replaying the
    /// exact unbalanced BLAKE3 binary tree reduction and tracking the target path.
    pub fn build_proof_for_chunk(&self, data: &[u8], target_chunk: usize) -> Option<MerkleProof> {
        let n_chunks = if data.is_empty() {
            1
        } else {
            (data.len() + CHUNK_LEN - 1) / CHUNK_LEN
        };
        if target_chunk >= n_chunks || n_chunks <= 1 || n_chunks > MAX_CHUNKS {
            return None;
        }

        #[derive(Clone, Copy)]
        struct StackEntry {
            cv: [u32; 8],
            has_target: bool,
        }

        let mut stack = [StackEntry {
            cv: [0u32; 8],
            has_target: false,
        }; MAX_DEPTH];
        let mut sp = 0usize;

        let mut proof = MerkleProof {
            siblings: [[0u32; 8]; MAX_DEPTH],
            is_left_sibling: [false; MAX_DEPTH],
            len: 0,
        };

        let mut chunk_idx = 0usize;
        let mut off = 0usize;
        while chunk_idx < n_chunks {
            let end = (off + CHUNK_LEN).min(data.len());
            let out = hash_chunk_output(&self.key_words, chunk_idx as u64, &data[off..end], self.base_flags);
            let mut cur = StackEntry {
                cv: out.chaining_value(),
                has_target: chunk_idx == target_chunk,
            };

            // Only merge left subtrees when this is NOT the final chunk
            if chunk_idx + 1 < n_chunks {
                let mut total = chunk_idx + 1;
                while (total & 1) == 0 {
                    sp -= 1;
                    let left = stack[sp];
                    if left.has_target {
                        proof.siblings[proof.len] = cur.cv;
                        proof.is_left_sibling[proof.len] = false;
                        proof.len += 1;
                    } else if cur.has_target {
                        proof.siblings[proof.len] = left.cv;
                        proof.is_left_sibling[proof.len] = true;
                        proof.len += 1;
                    }
                    let p = parent_output(&left.cv, &cur.cv, &self.key_words, self.base_flags);
                    cur = StackEntry {
                        cv: p.chaining_value(),
                        has_target: left.has_target || cur.has_target,
                    };
                    total >>= 1;
                }
            }
            stack[sp] = cur;
            sp += 1;
            off = end;
            chunk_idx += 1;
        }

        // Collapse remaining unbalanced stack entries right-to-left
        while sp > 1 {
            sp -= 1;
            let right = stack[sp];
            let left = stack[sp - 1];
            if left.has_target {
                proof.siblings[proof.len] = right.cv;
                proof.is_left_sibling[proof.len] = false;
                proof.len += 1;
            } else if right.has_target {
                proof.siblings[proof.len] = left.cv;
                proof.is_left_sibling[proof.len] = true;
                proof.len += 1;
            }
            let p = parent_output(&left.cv, &right.cv, &self.key_words, self.base_flags);
            stack[sp - 1] = StackEntry {
                cv: p.chaining_value(),
                has_target: left.has_target || right.has_target,
            };
        }

        Some(proof)
    }

    pub fn verify_proof(
        &self,
        chunk_idx: usize,
        chunk_data: &[u8],
        proof: &MerkleProof,
        expected_root: &[u8; 32],
    ) -> bool {
        if proof.len == 0 {
            return false;
        }
        let leaf = hash_chunk_output(&self.key_words, chunk_idx as u64, chunk_data, self.base_flags);
        let mut cur_cv = leaf.chaining_value();

        let mut i = 0usize;
        while i + 1 < proof.len {
            let p = if proof.is_left_sibling[i] {
                parent_output(&proof.siblings[i], &cur_cv, &self.key_words, self.base_flags)
            } else {
                parent_output(&cur_cv, &proof.siblings[i], &self.key_words, self.base_flags)
            };
            cur_cv = p.chaining_value();
            i += 1;
        }

        let last = proof.len - 1;
        let root_node = if proof.is_left_sibling[last] {
            parent_output(&proof.siblings[last], &cur_cv, &self.key_words, self.base_flags)
        } else {
            parent_output(&cur_cv, &proof.siblings[last], &self.key_words, self.base_flags)
        };
        root_node.root_hash_bytes() == *expected_root
    }
}
