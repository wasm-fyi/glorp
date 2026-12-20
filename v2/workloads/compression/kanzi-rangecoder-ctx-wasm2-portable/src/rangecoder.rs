// 32-bit Binary Range Encoder & Decoder calling Wasm 3.0 branch-hinted + tail-call renormalization

use crate::ctx_tree::{BitContextModel, PROB_BITS};

#[repr(C)]
pub struct RenormState {
    pub low: u32,
    pub high: u32,
    pub code: u32,
    pub cursor: u32,
}

#[link(wasm_import_module = "env")]
extern "C" {
    fn rc_renorm_enc_hinted(st: *mut RenormState, buf: *mut u8, low: u32, high: u32, pos: u32) -> u32;
    fn rc_renorm_dec_hinted(
        st: *mut RenormState,
        buf: *const u8,
        len: u32,
        low: u32,
        high: u32,
        code: u32,
        pos: u32,
    ) -> u32;
}

pub fn encode_bytes(input: &[u8]) -> Vec<u8> {
    let mut out = vec![0u8; input.len() + 64];
    let mut st = RenormState {
        low: 0,
        high: 0xFFFF_FFFF,
        code: 0,
        cursor: 0,
    };
    let mut model = BitContextModel::new();

    for &b in input {
        for bit_idx in (0..8).rev() {
            let bit = ((b >> bit_idx) & 1) as u32;
            let prob = model.predict_prob12();
            let span = (st.high - st.low) as u64;
            let mid = st.low + (((span * prob as u64) >> PROB_BITS) as u32);
            if bit != 0 {
                st.high = mid;
            } else {
                st.low = mid + 1;
            }
            model.update_bit(bit, prob);

            if ((st.low ^ st.high) & 0xFF00_0000) == 0 {
                let pos = st.cursor;
                unsafe {
                    rc_renorm_enc_hinted(&mut st, out.as_mut_ptr(), st.low, st.high, pos);
                }
            }
        }
    }

    // Flush final 4 bytes of range state
    let mut pos = st.cursor as usize;
    if pos + 4 > out.len() {
        out.resize(pos + 4, 0);
    }
    let mut rem = st.low;
    for _ in 0..4 {
        out[pos] = (rem >> 24) as u8;
        rem <<= 8;
        pos += 1;
    }
    out.truncate(pos);
    out
}

pub fn decode_bytes(compressed: &[u8], orig_len: usize) -> Vec<u8> {
    let mut out = Vec::with_capacity(orig_len);
    let mut init_code: u32 = 0;
    let mut pos: u32 = 0;
    for _ in 0..4 {
        let b = if (pos as usize) < compressed.len() {
            compressed[pos as usize] as u32
        } else {
            0
        };
        init_code = (init_code << 8) | b;
        pos += 1;
    }

    let mut st = RenormState {
        low: 0,
        high: 0xFFFF_FFFF,
        code: init_code,
        cursor: pos,
    };
    let mut model = BitContextModel::new();
    let clen = compressed.len() as u32;

    for _ in 0..orig_len {
        let mut byte_val: u32 = 0;
        for _ in 0..8 {
            let prob = model.predict_prob12();
            let span = (st.high - st.low) as u64;
            let mid = st.low + (((span * prob as u64) >> PROB_BITS) as u32);
            let bit = if st.code <= mid {
                st.high = mid;
                1
            } else {
                st.low = mid + 1;
                0
            };
            byte_val = (byte_val << 1) | bit;
            model.update_bit(bit, prob);

            if ((st.low ^ st.high) & 0xFF00_0000) == 0 {
                let cpos = st.cursor;
                unsafe {
                    rc_renorm_dec_hinted(
                        &mut st,
                        compressed.as_ptr(),
                        clen,
                        st.low,
                        st.high,
                        st.code,
                        cpos,
                    );
                }
            }
        }
        out.push(byte_val as u8);
    }
    out
}
