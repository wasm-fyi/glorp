use crate::bitvec::BitVecLsb0;
use crate::compact::{
    decode_compact_u128, decode_compact_u32, decode_compact_u64, decode_option_bool,
    encode_compact_u128, encode_compact_u32, encode_compact_u64, encode_option_bool, Reader,
    Writer,
};
use xxhash_rust::xxh64::xxh64;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum MultiAddress {
    Id([u8; 32]),
    Index(u32),
    Raw([u8; 16], u8),
    Address20([u8; 20]),
}

impl MultiAddress {
    pub fn encode(&self, w: &mut Writer) {
        match self {
            MultiAddress::Id(id) => {
                w.write_u8(0);
                w.write_bytes(id);
            }
            MultiAddress::Index(idx) => {
                w.write_u8(1);
                encode_compact_u32(w, *idx);
            }
            MultiAddress::Raw(buf, len) => {
                w.write_u8(2);
                let n = (*len as usize).min(16);
                encode_compact_u32(w, n as u32);
                w.write_bytes(&buf[..n]);
            }
            MultiAddress::Address20(addr) => {
                w.write_u8(4);
                w.write_bytes(addr);
            }
        }
    }

    pub fn decode(r: &mut Reader) -> Option<Self> {
        match r.read_u8()? {
            0 => {
                let s = r.read_bytes(32)?;
                let mut id = [0u8; 32];
                let mut i = 0;
                while i < 32 {
                    id[i] = s[i];
                    i += 1;
                }
                Some(MultiAddress::Id(id))
            }
            1 => Some(MultiAddress::Index(decode_compact_u32(r)?)),
            2 => {
                let n = decode_compact_u32(r)? as usize;
                if n > 16 {
                    return None;
                }
                let s = r.read_bytes(n)?;
                let mut buf = [0u8; 16];
                let mut i = 0;
                while i < n {
                    buf[i] = s[i];
                    i += 1;
                }
                Some(MultiAddress::Raw(buf, n as u8))
            }
            4 => {
                let s = r.read_bytes(20)?;
                let mut addr = [0u8; 20];
                let mut i = 0;
                while i < 20 {
                    addr[i] = s[i];
                    i += 1;
                }
                Some(MultiAddress::Address20(addr))
            }
            _ => None,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Era {
    Immortal,
    Mortal(u8, u8),
}

impl Era {
    pub fn encode(&self, w: &mut Writer) {
        match self {
            Era::Immortal => w.write_u8(0x00),
            Era::Mortal(lo, hi) => {
                let b0 = if *lo == 0 { 1 } else { *lo };
                w.write_u8(b0);
                w.write_u8(*hi);
            }
        }
    }

    pub fn decode(r: &mut Reader) -> Option<Self> {
        let b0 = r.read_u8()?;
        if b0 == 0x00 {
            Some(Era::Immortal)
        } else {
            let b1 = r.read_u8()?;
            Some(Era::Mortal(b0, b1))
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum RuntimeCall {
    BalancesTransferKeepAlive {
        dest: MultiAddress,
        value: u128,
    },
    StakingNominate {
        target_count: u8,
        targets: [[u8; 32]; 4],
    },
    GovernanceConvictionVote {
        poll_index: u32,
        aye: Option<bool>,
        balance: u128,
        conviction: u8,
    },
    SystemSetStorage {
        key_len: u8,
        key: [u8; 32],
        flags: BitVecLsb0,
    },
}

impl RuntimeCall {
    pub fn encode(&self, w: &mut Writer) {
        match self {
            RuntimeCall::BalancesTransferKeepAlive { dest, value } => {
                w.write_u8(5); // pallet index
                w.write_u8(3); // call index
                dest.encode(w);
                encode_compact_u128(w, *value);
            }
            RuntimeCall::StakingNominate { target_count, targets } => {
                w.write_u8(7);
                w.write_u8(5);
                let n = (*target_count as usize).min(4);
                encode_compact_u32(w, n as u32);
                let mut i = 0;
                while i < n {
                    MultiAddress::Id(targets[i]).encode(w);
                    i += 1;
                }
            }
            RuntimeCall::GovernanceConvictionVote {
                poll_index,
                aye,
                balance,
                conviction,
            } => {
                w.write_u8(20);
                w.write_u8(0);
                encode_compact_u32(w, *poll_index);
                encode_option_bool(w, *aye);
                w.write_u64_le(*balance as u64);
                w.write_u8(*conviction);
            }
            RuntimeCall::SystemSetStorage {
                key_len,
                key,
                flags,
            } => {
                w.write_u8(0);
                w.write_u8(4);
                let n = (*key_len as usize).min(32);
                encode_compact_u32(w, n as u32);
                w.write_bytes(&key[..n]);
                flags.encode(w);
            }
        }
    }

    pub fn decode(r: &mut Reader) -> Option<Self> {
        let pallet = r.read_u8()?;
        let call = r.read_u8()?;
        match (pallet, call) {
            (5, 3) => {
                let dest = MultiAddress::decode(r)?;
                let value = decode_compact_u128(r)?;
                Some(RuntimeCall::BalancesTransferKeepAlive { dest, value })
            }
            (7, 5) => {
                let n = decode_compact_u32(r)? as usize;
                if n > 4 {
                    return None;
                }
                let mut targets = [[0u8; 32]; 4];
                let mut i = 0;
                while i < n {
                    match MultiAddress::decode(r)? {
                        MultiAddress::Id(id) => targets[i] = id,
                        _ => return None,
                    }
                    i += 1;
                }
                Some(RuntimeCall::StakingNominate {
                    target_count: n as u8,
                    targets,
                })
            }
            (20, 0) => {
                let poll_index = decode_compact_u32(r)?;
                let aye = decode_option_bool(r)?;
                let balance = r.read_u64_le()? as u128;
                let conviction = r.read_u8()?;
                Some(RuntimeCall::GovernanceConvictionVote {
                    poll_index,
                    aye,
                    balance,
                    conviction,
                })
            }
            (0, 4) => {
                let n = decode_compact_u32(r)? as usize;
                if n > 32 {
                    return None;
                }
                let ks = r.read_bytes(n)?;
                let mut key = [0u8; 32];
                let mut i = 0;
                while i < n {
                    key[i] = ks[i];
                    i += 1;
                }
                let flags = BitVecLsb0::decode(r)?;
                Some(RuntimeCall::SystemSetStorage {
                    key_len: n as u8,
                    key,
                    flags,
                })
            }
            _ => None,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub struct ExtrinsicSignature {
    pub signer: MultiAddress,
    pub sig_variant: u8,
    pub sig_bytes: [u8; 64],
    pub era: Era,
    pub nonce: u32,
    pub tip: u128,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub struct UncheckedExtrinsic {
    pub signature: Option<ExtrinsicSignature>,
    pub call: RuntimeCall,
}

impl UncheckedExtrinsic {
    pub fn encode(&self, out: &mut [u8]) -> Option<usize> {
        let mut inner_buf = [0u8; 768];
        let mut iw = Writer::new(&mut inner_buf);

        match &self.signature {
            None => {
                iw.write_u8(0x04);
            }
            Some(sig) => {
                iw.write_u8(0x84);
                sig.signer.encode(&mut iw);
                iw.write_u8(sig.sig_variant);
                iw.write_bytes(&sig.sig_bytes);
                sig.era.encode(&mut iw);
                encode_compact_u32(&mut iw, sig.nonce);
                encode_compact_u128(&mut iw, sig.tip);
            }
        }
        self.call.encode(&mut iw);
        if iw.is_err() {
            return None;
        }
        let body_len = iw.len();

        let mut ow = Writer::new(out);
        encode_compact_u32(&mut ow, body_len as u32);
        ow.write_bytes(&inner_buf[..body_len]);
        if ow.is_err() {
            return None;
        }
        Some(ow.len())
    }

    pub fn decode(src: &[u8]) -> Option<Self> {
        let mut r = Reader::new(src);
        let body_len = decode_compact_u32(&mut r)? as usize;
        if r.remaining() != body_len {
            return None;
        }
        let ver = r.read_u8()?;
        let signed = (ver & 0x80) != 0;
        if (ver & 0x7f) != 0x04 {
            return None;
        }
        let signature = if signed {
            let signer = MultiAddress::decode(&mut r)?;
            let sig_variant = r.read_u8()?;
            if sig_variant > 1 {
                return None;
            }
            let sig_s = r.read_bytes(64)?;
            let mut sig_bytes = [0u8; 64];
            let mut i = 0;
            while i < 64 {
                sig_bytes[i] = sig_s[i];
                i += 1;
            }
            let era = Era::decode(&mut r)?;
            let nonce = decode_compact_u32(&mut r)?;
            let tip = decode_compact_u128(&mut r)?;
            Some(ExtrinsicSignature {
                signer,
                sig_variant,
                sig_bytes,
                era,
                nonce,
                tip,
            })
        } else {
            None
        };
        let call = RuntimeCall::decode(&mut r)?;
        if r.remaining() != 0 {
            return None;
        }
        Some(Self { signature, call })
    }
}

/// Computes Substrate `twox_128(pallet) || twox_128(storage) || twox_64_concat(scale_key)`
pub fn substrate_storage_key(pallet: &[u8], storage: &[u8], scale_key: &[u8], out: &mut [u8; 40]) -> usize {
    let p0 = xxh64(pallet, 0).to_le_bytes();
    let p1 = xxh64(pallet, 1).to_le_bytes();
    let s0 = xxh64(storage, 0).to_le_bytes();
    let s1 = xxh64(storage, 1).to_le_bytes();
    let k0 = xxh64(scale_key, 0).to_le_bytes();

    let mut i = 0;
    while i < 8 {
        out[i] = p0[i];
        out[8 + i] = p1[i];
        out[16 + i] = s0[i];
        out[24 + i] = s1[i];
        out[32 + i] = k0[i];
        i += 1;
    }
    let _ = encode_compact_u64;
    let _ = decode_compact_u64;
    40
}
