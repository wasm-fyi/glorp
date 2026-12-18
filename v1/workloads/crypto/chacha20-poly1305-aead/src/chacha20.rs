#![allow(clippy::many_single_char_names)]

const CONSTANTS: [u32; 4] = [0x6170_7865, 0x3320_646e, 0x7962_2d32, 0x6b20_6574];

#[inline(always)]
fn load_u32_le(bytes: &[u8], offset: usize) -> u32 {
    (bytes[offset] as u32)
        | ((bytes[offset + 1] as u32) << 8)
        | ((bytes[offset + 2] as u32) << 16)
        | ((bytes[offset + 3] as u32) << 24)
}

#[inline(always)]
fn store_u32_le(out: &mut [u8], offset: usize, val: u32) {
    out[offset] = (val & 0xff) as u8;
    out[offset + 1] = ((val >> 8) & 0xff) as u8;
    out[offset + 2] = ((val >> 16) & 0xff) as u8;
    out[offset + 3] = ((val >> 24) & 0xff) as u8;
}

#[inline(always)]
fn quarter_round(state: &mut [u32; 16], a: usize, b: usize, c: usize, d: usize) {
    state[a] = state[a].wrapping_add(state[b]);
    state[d] = (state[d] ^ state[a]).rotate_left(16);

    state[c] = state[c].wrapping_add(state[d]);
    state[b] = (state[b] ^ state[c]).rotate_left(12);

    state[a] = state[a].wrapping_add(state[b]);
    state[d] = (state[d] ^ state[a]).rotate_left(8);

    state[c] = state[c].wrapping_add(state[d]);
    state[b] = (state[b] ^ state[c]).rotate_left(7);
}

/// Computes a single 64-byte RFC 8439 ChaCha20 keystream block.
pub fn chacha20_block(key: &[u8; 32], counter: u32, nonce: &[u8; 12], out: &mut [u8; 64]) {
    let mut initial = [0u32; 16];
    initial[0] = CONSTANTS[0];
    initial[1] = CONSTANTS[1];
    initial[2] = CONSTANTS[2];
    initial[3] = CONSTANTS[3];

    let mut i = 0usize;
    while i < 8 {
        initial[4 + i] = load_u32_le(key, i * 4);
        i += 1;
    }

    initial[12] = counter;
    initial[13] = load_u32_le(nonce, 0);
    initial[14] = load_u32_le(nonce, 4);
    initial[15] = load_u32_le(nonce, 8);

    let mut working = initial;

    let mut round = 0usize;
    while round < 10 {
        // Column rounds
        quarter_round(&mut working, 0, 4, 8, 12);
        quarter_round(&mut working, 1, 5, 9, 13);
        quarter_round(&mut working, 2, 6, 10, 14);
        quarter_round(&mut working, 3, 7, 11, 15);
        // Diagonal rounds
        quarter_round(&mut working, 0, 5, 10, 15);
        quarter_round(&mut working, 1, 6, 11, 12);
        quarter_round(&mut working, 2, 7, 8, 13);
        quarter_round(&mut working, 3, 4, 9, 14);
        round += 1;
    }

    let mut j = 0usize;
    while j < 16 {
        let word = working[j].wrapping_add(initial[j]);
        store_u32_le(out, j * 4, word);
        j += 1;
    }
}

/// XORs `input` with ChaCha20 keystream starting at `initial_counter` into `output`.
pub fn chacha20_xor(
    key: &[u8; 32],
    initial_counter: u32,
    nonce: &[u8; 12],
    input: &[u8],
    output: &mut [u8],
) {
    let len = input.len();
    let mut block = [0u8; 64];
    let mut counter = initial_counter;
    let mut offset = 0usize;

    while offset < len {
        chacha20_block(key, counter, nonce, &mut block);
        counter = counter.wrapping_add(1);

        let rem = len - offset;
        let chunk = if rem < 64 { rem } else { 64 };
        let mut i = 0usize;
        while i < chunk {
            output[offset + i] = input[offset + i] ^ block[i];
            i += 1;
        }
        offset += chunk;
    }
}

/// Derives the 32-byte Poly1305 one-time key per RFC 8439 Section 2.6 (counter = 0).
pub fn poly1305_key_gen(key: &[u8; 32], nonce: &[u8; 12]) -> [u8; 32] {
    let mut block = [0u8; 64];
    chacha20_block(key, 0, nonce, &mut block);
    let mut otk = [0u8; 32];
    let mut i = 0usize;
    while i < 32 {
        otk[i] = block[i];
        i += 1;
    }
    otk
}
