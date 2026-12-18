use crate::twofish::Twofish256;

pub fn cbc_encrypt(cipher: &Twofish256, iv: &[u8; 16], pt: &[u8], ct: &mut [u8]) {
    let mut chain = *iv;
    let mut blk = [0u8; 16];
    let mut out = [0u8; 16];
    let mut off = 0usize;
    while off + 16 <= pt.len() {
        let mut j = 0usize;
        while j < 16 {
            blk[j] = pt[off + j] ^ chain[j];
            j += 1;
        }
        cipher.encrypt_block(&blk, &mut out);
        ct[off..off + 16].copy_from_slice(&out);
        chain = out;
        off += 16;
    }
}

pub fn cbc_decrypt(cipher: &Twofish256, iv: &[u8; 16], ct: &[u8], pt: &mut [u8]) {
    let mut chain = *iv;
    let mut blk = [0u8; 16];
    let mut dec = [0u8; 16];
    let mut off = 0usize;
    while off + 16 <= ct.len() {
        blk.copy_from_slice(&ct[off..off + 16]);
        cipher.decrypt_block(&blk, &mut dec);
        let mut j = 0usize;
        while j < 16 {
            pt[off + j] = dec[j] ^ chain[j];
            j += 1;
        }
        chain = blk;
        off += 16;
    }
}

pub fn ctr_xor(cipher: &Twofish256, nonce_ctr: &[u8; 16], src: &[u8], dst: &mut [u8]) {
    let mut ctr = *nonce_ctr;
    let mut stream = [0u8; 16];
    let mut off = 0usize;
    while off < src.len() {
        cipher.encrypt_block(&ctr, &mut stream);
        let take = (src.len() - off).min(16);
        let mut j = 0usize;
        while j < take {
            dst[off + j] = src[off + j] ^ stream[j];
            j += 1;
        }
        off += take;
        let mut k = 16usize;
        while k > 0 {
            k -= 1;
            ctr[k] = ctr[k].wrapping_add(1);
            if ctr[k] != 0 {
                break;
            }
        }
    }
}

pub fn cbc_mac(cipher: &Twofish256, data: &[u8], tag: &mut [u8; 16]) {
    let mut state = [0u8; 16];
    let mut next = [0u8; 16];
    let mut off = 0usize;
    while off < data.len() {
        let take = (data.len() - off).min(16);
        let mut j = 0usize;
        while j < take {
            state[j] ^= data[off + j];
            j += 1;
        }
        if take < 16 {
            state[take] ^= 0x80;
        }
        cipher.encrypt_block(&state, &mut next);
        state = next;
        off += take;
    }
    *tag = state;
}
