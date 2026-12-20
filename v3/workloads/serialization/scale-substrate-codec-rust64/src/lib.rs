#![no_std]

mod bitvec;
mod compact;
mod extrinsic;

use bitvec::BitVecLsb0;
use compact::{
    decode_compact_u128, decode_option_bool, encode_compact_u128, encode_option_bool, Reader,
    Writer,
};
use core::panic::PanicInfo;
use extrinsic::{substrate_storage_key, Era, ExtrinsicSignature, MultiAddress, RuntimeCall, UncheckedExtrinsic};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[inline(always)]
fn fnv1a64(mut h: u64, data: &[u8]) -> u64 {
    let mut i = 0;
    while i < data.len() {
        h ^= data[i] as u64;
        h = h.wrapping_mul(0x1000_0000_01b3);
        i += 1;
    }
    h
}

fn check_compact_vec(val: u128, expected: &[u8]) -> bool {
    let mut buf = [0u8; 32];
    let mut w = Writer::new(&mut buf);
    encode_compact_u128(&mut w, val);
    if w.is_err() || w.as_bytes() != expected {
        return false;
    }
    let mut r = Reader::new(w.as_bytes());
    match decode_compact_u128(&mut r) {
        Some(v) => v == val && r.remaining() == 0,
        None => false,
    }
}

fn verify_scale_vectors() -> bool {
    if !check_compact_vec(0, &[0x00]) { return false; }
    if !check_compact_vec(1, &[0x04]) { return false; }
    if !check_compact_vec(42, &[0xa8]) { return false; }
    if !check_compact_vec(63, &[0xfc]) { return false; }
    if !check_compact_vec(64, &[0x01, 0x01]) { return false; }
    if !check_compact_vec(16383, &[0xfd, 0xff]) { return false; }
    if !check_compact_vec(16384, &[0x02, 0x00, 0x01, 0x00]) { return false; }
    if !check_compact_vec(1_073_741_823, &[0xfe, 0xff, 0xff, 0xff]) { return false; }
    if !check_compact_vec(1_073_741_824, &[0x03, 0x00, 0x00, 0x00, 0x40]) { return false; }
    if !check_compact_vec(u128::MAX, &[0x33, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff]) { return false; }

    /* Non-canonical compact encodings must be rejected */
    let bad_c1 = [0x01u8, 0x00]; // 0 encoded as 2-byte
    if decode_compact_u128(&mut Reader::new(&bad_c1)).is_some() { return false; }
    let bad_c2 = [0x02u8, 0x00, 0x00, 0x00]; // 0 encoded as 4-byte
    if decode_compact_u128(&mut Reader::new(&bad_c2)).is_some() { return false; }
    let bad_c3 = [0x03u8, 0x01, 0x00, 0x00, 0x00]; // trailing zero in big-int mode
    if decode_compact_u128(&mut Reader::new(&bad_c3)).is_some() { return false; }

    /* Option<bool> special 1-byte SCALE encoding */
    let mut ob_buf = [0u8; 8];
    let mut ow = Writer::new(&mut ob_buf);
    encode_option_bool(&mut ow, None);
    encode_option_bool(&mut ow, Some(false));
    encode_option_bool(&mut ow, Some(true));
    if ow.as_bytes() != [0x00, 0x01, 0x02] { return false; }
    let mut or = Reader::new(ow.as_bytes());
    if decode_option_bool(&mut or) != Some(None) { return false; }
    if decode_option_bool(&mut or) != Some(Some(false)) { return false; }
    if decode_option_bool(&mut or) != Some(Some(true)) { return false; }
    if decode_option_bool(&mut Reader::new(&[0x03])).is_some() { return false; }

    /* BitVecLsb0 canonical encoding [0x14, 0x15] for 5 bits: 1,0,1,0,1 */
    let mut bv = BitVecLsb0::new();
    bv.push_bit(true);
    bv.push_bit(false);
    bv.push_bit(true);
    bv.push_bit(false);
    bv.push_bit(true);
    let mut bv_buf = [0u8; 16];
    let mut bw = Writer::new(&mut bv_buf);
    bv.encode(&mut bw);
    if bw.as_bytes() != [0x14, 0x15] { return false; }
    if BitVecLsb0::decode(&mut Reader::new(&[0x14, 0x35])).is_some() { return false; }

    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !verify_scale_vectors() {
        return 0;
    }

    let mut checksum: u64 = 0xcbf2_9ce4_8422_2325;
    let mut rng: u64 = 0x5343_414c_455f_5631;
    let mut wire_a = [0u8; 1024];
    let mut wire_b = [0u8; 1024];
    let mut skey = [0u8; 40];

    let mut round = 0usize;
    while round < 128 {
        let r0 = splitmix64(&mut rng);
        let r1 = splitmix64(&mut rng);

        let mut signer_id = [0u8; 32];
        let mut i = 0;
        while i < 32 {
            signer_id[i] = ((splitmix64(&mut rng) >> 16) & 0xff) as u8;
            i += 1;
        }
        let signer = match round % 4 {
            0 => MultiAddress::Id(signer_id),
            1 => MultiAddress::Index((r0 & 0x3ffff) as u32),
            2 => {
                let raw_len = 4 + (round % 13);
                let mut raw = [0u8; 16];
                let mut j = 0;
                while j < raw_len {
                    raw[j] = signer_id[j];
                    j += 1;
                }
                MultiAddress::Raw(raw, raw_len as u8)
            }
            _ => {
                let mut a20 = [0u8; 20];
                let mut j = 0;
                while j < 20 {
                    a20[j] = signer_id[j];
                    j += 1;
                }
                MultiAddress::Address20(a20)
            }
        };

        let call = match round % 4 {
            0 => {
                let val = ((r0 as u128) << 40) | (r1 as u128 & 0xff_ffff_ffff);
                RuntimeCall::BalancesTransferKeepAlive {
                    dest: MultiAddress::Id(signer_id),
                    value: val,
                }
            }
            1 => {
                let mut targets = [[0u8; 32]; 4];
                let cnt = 1 + (round % 4);
                let mut t = 0;
                while t < cnt {
                    let mut b = 0;
                    while b < 32 {
                        targets[t][b] = ((splitmix64(&mut rng) >> 8) & 0xff) as u8;
                        b += 1;
                    }
                    t += 1;
                }
                RuntimeCall::StakingNominate {
                    target_count: cnt as u8,
                    targets,
                }
            }
            2 => {
                let aye = match round % 3 {
                    0 => None,
                    1 => Some(false),
                    _ => Some(true),
                };
                RuntimeCall::GovernanceConvictionVote {
                    poll_index: (r0 & 0x0fff_ffff) as u32,
                    aye,
                    balance: (r1 & 0x00ff_ffff_ffff_ffff) as u128,
                    conviction: (round % 7) as u8,
                }
            }
            _ => {
                let mut bv = BitVecLsb0::new();
                let nbits = 7 + (round % 97);
                let mut b = 0;
                while b < nbits {
                    let bit = ((r0 >> (b & 63)) ^ (r1 >> ((b + 7) & 63))) & 1 != 0;
                    if !bv.push_bit(bit) {
                        return 0;
                    }
                    b += 1;
                }
                let key_len = 8 + (round % 24);
                let mut key = [0u8; 32];
                let mut k = 0;
                while k < key_len {
                    key[k] = signer_id[k];
                    k += 1;
                }
                RuntimeCall::SystemSetStorage {
                    key_len: key_len as u8,
                    key,
                    flags: bv,
                }
            }
        };

        let signature = if round % 5 == 0 {
            None
        } else {
            let mut sig_bytes = [0u8; 64];
            let mut b = 0;
            while b < 64 {
                sig_bytes[b] = ((splitmix64(&mut rng) >> 24) & 0xff) as u8;
                b += 1;
            }
            let era = if round % 2 == 0 {
                Era::Immortal
            } else {
                Era::Mortal(1 | ((r0 & 0xfe) as u8), ((r0 >> 8) & 0xff) as u8)
            };
            Some(ExtrinsicSignature {
                signer,
                sig_variant: (round & 1) as u8,
                sig_bytes,
                era,
                nonce: (r1 & 0x7fff_ffff) as u32,
                tip: if round % 3 == 0 { 0 } else { (r0 & 0xffff_ffff_ffff) as u128 },
            })
        };

        let ext = UncheckedExtrinsic { signature, call };
        let len_a = match ext.encode(&mut wire_a) {
            Some(n) => n,
            None => return 0,
        };
        let dec = match UncheckedExtrinsic::decode(&wire_a[..len_a]) {
            Some(d) => d,
            None => return 0,
        };
        if dec != ext {
            return 0;
        }
        let len_b = match dec.encode(&mut wire_b) {
            Some(n) => n,
            None => return 0,
        };
        if len_a != len_b || wire_a[..len_a] != wire_b[..len_b] {
            return 0;
        }

        let klen = substrate_storage_key(b"System", b"ExtrinsicData", &wire_a[..len_a], &mut skey);
        checksum = fnv1a64(checksum, &wire_a[..len_a]);
        checksum = fnv1a64(checksum, &skey[..klen]);

        round += 1;
    }

    checksum
}
