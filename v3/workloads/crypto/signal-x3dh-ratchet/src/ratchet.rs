use chacha20poly1305::{
    aead::{Aead, KeyInit, Payload},
    ChaCha20Poly1305, Nonce,
};
use hmac::{Hmac, Mac};
use sha2::Sha256;
use zeroize::Zeroize;

use crate::keybank;
use crate::x3dh::{derive_seed_32, hkdf_sha256, x25519_dh, x25519_pub};

type HmacSha256 = Hmac<Sha256>;

const MAX_SKIP: i32 = 8;

#[derive(Clone)]
pub struct RatchetHeader {
    pub dh_pub: [u8; 32],
    pub pn: u32,
    pub n: u32,
}

#[derive(Clone)]
pub struct RatchetMessage {
    pub header: RatchetHeader,
    pub ciphertext: Vec<u8>,
}

pub struct PartyState {
    pub is_alice: bool,
    pub rk_slot: i32,
    pub cks_slot: i32,
    pub ckr_slot: i32,
    pub dhs_slot: i32,
    pub has_cks: bool,
    pub has_ckr: bool,
    pub dhs_pub: [u8; 32],
    pub dhr_pub: Option<[u8; 32]>,
    pub ns: u32,
    pub nr: u32,
    pub pn: u32,
    pub ad: [u8; 64],
    pub dh_seq: u32,
}

fn kdf_rk(rk: &[u8; 32], dh_out: &[u8; 32]) -> ([u8; 32], [u8; 32]) {
    let mut okm = [0u8; 64];
    hkdf_sha256(rk, dh_out, b"GlorpDoubleRatchetRK", &mut okm);
    let mut next_rk = [0u8; 32];
    let mut next_ck = [0u8; 32];
    next_rk.copy_from_slice(&okm[..32]);
    next_ck.copy_from_slice(&okm[32..64]);
    okm.zeroize();
    (next_rk, next_ck)
}

fn kdf_ck(ck: &[u8; 32]) -> ([u8; 32], [u8; 32]) {
    let mut m1 = <HmacSha256 as Mac>::new_from_slice(ck).expect("ck");
    m1.update(&[0x01]);
    let mut mk = [0u8; 32];
    mk.copy_from_slice(&m1.finalize().into_bytes());

    let mut m2 = <HmacSha256 as Mac>::new_from_slice(ck).expect("ck");
    m2.update(&[0x02]);
    let mut next_ck = [0u8; 32];
    next_ck.copy_from_slice(&m2.finalize().into_bytes());
    (next_ck, mk)
}

fn dh_tag(pub_key: &[u8; 32]) -> i32 {
    let w = u32::from_le_bytes([pub_key[0], pub_key[1], pub_key[2], pub_key[3]]);
    (w ^ u32::from_le_bytes([pub_key[28], pub_key[29], pub_key[30], pub_key[31]])) as i32
}

fn encode_aad(ad: &[u8; 64], hdr: &RatchetHeader) -> [u8; 104] {
    let mut out = [0u8; 104];
    out[..64].copy_from_slice(ad);
    out[64..96].copy_from_slice(&hdr.dh_pub);
    out[96..100].copy_from_slice(&hdr.pn.to_le_bytes());
    out[100..104].copy_from_slice(&hdr.n.to_le_bytes());
    out
}

fn make_nonce(n: u32, hdr: &RatchetHeader) -> [u8; 12] {
    let mut nonce = [0u8; 12];
    nonce[..8].copy_from_slice(&hdr.dh_pub[..8]);
    nonce[8..12].copy_from_slice(&n.to_le_bytes());
    nonce
}

impl PartyState {
    pub fn init_alice(ad: [u8; 64], bob_spk_pub: [u8; 32], round: u32) -> Option<Self> {
        let mut dhs_priv = derive_seed_32(b"alice-ratchet-dh0", round);
        let dhs_pub = x25519_pub(&dhs_priv);
        let mut dh_out = x25519_dh(&dhs_priv, &bob_spk_pub);
        keybank::store_secret(keybank::SLOT_A_DHS_PRIV, &mut dhs_priv, 30, 0);

        let (mut rk0, _) = keybank::load_secret(keybank::SLOT_A_RK)?;
        let (mut next_rk, mut cks) = kdf_rk(&rk0, &dh_out);
        rk0.zeroize();
        dh_out.zeroize();

        keybank::store_secret(keybank::SLOT_A_RK, &mut next_rk, 10, 1);
        keybank::store_secret(keybank::SLOT_A_CKS, &mut cks, 11, 0);

        Some(Self {
            is_alice: true,
            rk_slot: keybank::SLOT_A_RK,
            cks_slot: keybank::SLOT_A_CKS,
            ckr_slot: keybank::SLOT_A_CKR,
            dhs_slot: keybank::SLOT_A_DHS_PRIV,
            has_cks: true,
            has_ckr: false,
            dhs_pub,
            dhr_pub: Some(bob_spk_pub),
            ns: 0,
            nr: 0,
            pn: 0,
            ad,
            dh_seq: round * 100 + 1,
        })
    }

    pub fn init_bob(ad: [u8; 64], round: u32) -> Option<Self> {
        let (mut spk_priv, _) = keybank::load_secret(keybank::SLOT_B_SPK_PRIV)?;
        let dhs_pub = x25519_pub(&spk_priv);
        keybank::store_secret(keybank::SLOT_B_DHS_PRIV, &mut spk_priv, 40, 0);
        keybank::wipe_slot(keybank::SLOT_B_SPK_PRIV);

        Some(Self {
            is_alice: false,
            rk_slot: keybank::SLOT_B_RK,
            cks_slot: keybank::SLOT_B_CKS,
            ckr_slot: keybank::SLOT_B_CKR,
            dhs_slot: keybank::SLOT_B_DHS_PRIV,
            has_cks: false,
            has_ckr: false,
            dhs_pub,
            dhr_pub: None,
            ns: 0,
            nr: 0,
            pn: 0,
            ad,
            dh_seq: round * 100 + 50,
        })
    }

    pub fn encrypt(&mut self, plaintext: &[u8]) -> Option<RatchetMessage> {
        if !self.has_cks {
            return None;
        }
        let (mut ck, ctr) = keybank::load_secret(self.cks_slot)?;
        let (mut next_ck, mut mk) = kdf_ck(&ck);
        ck.zeroize();
        keybank::store_secret(self.cks_slot, &mut next_ck, 12, ctr + 1);

        let header = RatchetHeader {
            dh_pub: self.dhs_pub,
            pn: self.pn,
            n: self.ns,
        };
        self.ns += 1;

        let aad = encode_aad(&self.ad, &header);
        let nonce_bytes = make_nonce(header.n, &header);
        let cipher = ChaCha20Poly1305::new((&mk).into());
        let ct = cipher
            .encrypt(
                Nonce::from_slice(&nonce_bytes),
                Payload {
                    msg: plaintext,
                    aad: &aad,
                },
            )
            .ok();
        mk.zeroize();
        ct.map(|ciphertext| RatchetMessage { header, ciphertext })
    }

    fn skip_message_keys(&mut self, until: u32) -> i32 {
        let delta = until.saturating_sub(self.nr) as i32;
        if delta > MAX_SKIP {
            // Trigger Wasm 3.0 try_table/throw_ref max-skip enforcement
            let mut dummy = [0u8; 32];
            return keybank::skip_put(0, until as i32, &mut dummy, delta, MAX_SKIP);
        }
        if !self.has_ckr {
            return 0;
        }
        let dhr = match self.dhr_pub {
            Some(p) => p,
            None => return -1,
        };
        let dtag = dh_tag(&dhr);
        while self.nr < until {
            let (mut ckr, ctr) = match keybank::load_secret(self.ckr_slot) {
                Some(v) => v,
                None => return -1,
            };
            let (mut next_ck, mut mk) = kdf_ck(&ckr);
            ckr.zeroize();
            keybank::store_secret(self.ckr_slot, &mut next_ck, 13, ctr + 1);
            let rc = keybank::skip_put(dtag, self.nr as i32, &mut mk, delta, MAX_SKIP);
            if rc < 0 {
                return rc;
            }
            self.nr += 1;
        }
        0
    }

    fn dh_ratchet(&mut self, new_dhr: [u8; 32]) -> Option<()> {
        self.pn = self.ns;
        self.ns = 0;
        self.nr = 0;
        self.dhr_pub = Some(new_dhr);

        let (mut rk, rk_ctr) = keybank::load_secret(self.rk_slot)?;
        let (mut dhs_priv, _) = keybank::load_secret(self.dhs_slot)?;
        let mut dh_recv = x25519_dh(&dhs_priv, &new_dhr);
        dhs_priv.zeroize();

        let (mut rk1, mut ckr) = kdf_rk(&rk, &dh_recv);
        rk.zeroize();
        dh_recv.zeroize();
        keybank::store_secret(self.ckr_slot, &mut ckr, 14, 0);
        self.has_ckr = true;

        self.dh_seq += 1;
        let tag: &[u8] = if self.is_alice {
            b"alice-ratchet-step"
        } else {
            b"bob-ratchet-step"
        };
        let mut new_dhs_priv = derive_seed_32(tag, self.dh_seq);
        self.dhs_pub = x25519_pub(&new_dhs_priv);
        let mut dh_send = x25519_dh(&new_dhs_priv, &new_dhr);
        keybank::store_secret(self.dhs_slot, &mut new_dhs_priv, 31, self.dh_seq as i32);

        let (mut rk2, mut cks) = kdf_rk(&rk1, &dh_send);
        rk1.zeroize();
        dh_send.zeroize();
        keybank::store_secret(self.rk_slot, &mut rk2, 10, rk_ctr + 1);
        keybank::store_secret(self.cks_slot, &mut cks, 15, 0);
        self.has_cks = true;
        Some(())
    }

    pub fn decrypt(&mut self, msg: &RatchetMessage) -> Result<Vec<u8>, i32> {
        // 1. Check skipped message keys in isolated multi-memory segment 1
        let htag = dh_tag(&msg.header.dh_pub);
        match keybank::skip_take(htag, msg.header.n as i32) {
            Ok(Some(mut mk)) => {
                let pt = self.aead_open(&mk, msg);
                mk.zeroize();
                return pt;
            }
            Ok(None) => {}
            Err(code) => return Err(code),
        }

        // Snapshot state & keybank slots for atomic Signal RatchetDecrypt rollback on AEAD failure
        let saved_has_cks = self.has_cks;
        let saved_has_ckr = self.has_ckr;
        let saved_dhs_pub = self.dhs_pub;
        let saved_dhr_pub = self.dhr_pub;
        let saved_ns = self.ns;
        let saved_nr = self.nr;
        let saved_pn = self.pn;
        let saved_dh_seq = self.dh_seq;
        let mut saved_rk = keybank::load_secret(self.rk_slot);
        let mut saved_cks = if self.has_cks { keybank::load_secret(self.cks_slot) } else { None };
        let mut saved_ckr = if self.has_ckr { keybank::load_secret(self.ckr_slot) } else { None };
        let mut saved_dhs = keybank::load_secret(self.dhs_slot);

        let restore = |this: &mut Self,
                       srk: &mut Option<([u8; 32], i32)>,
                       scks: &mut Option<([u8; 32], i32)>,
                       sckr: &mut Option<([u8; 32], i32)>,
                       sdhs: &mut Option<([u8; 32], i32)>| {
            this.has_cks = saved_has_cks;
            this.has_ckr = saved_has_ckr;
            this.dhs_pub = saved_dhs_pub;
            this.dhr_pub = saved_dhr_pub;
            this.ns = saved_ns;
            this.nr = saved_nr;
            this.pn = saved_pn;
            this.dh_seq = saved_dh_seq;
            if let Some((ref mut k, ctr)) = *srk {
                keybank::store_secret(this.rk_slot, k, 10, ctr);
            }
            if let Some((ref mut k, ctr)) = *scks {
                keybank::store_secret(this.cks_slot, k, 11, ctr);
            } else {
                keybank::wipe_slot(this.cks_slot);
            }
            if let Some((ref mut k, ctr)) = *sckr {
                keybank::store_secret(this.ckr_slot, k, 14, ctr);
            } else {
                keybank::wipe_slot(this.ckr_slot);
            }
            if let Some((ref mut k, ctr)) = *sdhs {
                keybank::store_secret(this.dhs_slot, k, 31, ctr);
            }
        };

        // 2. If new DH ratchet public key, advance receiving + sending chains
        if self.dhr_pub != Some(msg.header.dh_pub) {
            let skip_rc = self.skip_message_keys(msg.header.pn);
            if skip_rc < 0 {
                restore(self, &mut saved_rk, &mut saved_cks, &mut saved_ckr, &mut saved_dhs);
                return Err(skip_rc);
            }
            if self.dh_ratchet(msg.header.dh_pub).is_none() {
                restore(self, &mut saved_rk, &mut saved_cks, &mut saved_ckr, &mut saved_dhs);
                return Err(-10);
            }
        }

        // 3. Advance receiving chain to msg.header.n
        let skip_rc = self.skip_message_keys(msg.header.n);
        if skip_rc < 0 {
            restore(self, &mut saved_rk, &mut saved_cks, &mut saved_ckr, &mut saved_dhs);
            return Err(skip_rc);
        }

        let (mut ckr, ctr) = match keybank::load_secret(self.ckr_slot) {
            Some(v) => v,
            None => {
                restore(self, &mut saved_rk, &mut saved_cks, &mut saved_ckr, &mut saved_dhs);
                return Err(-11);
            }
        };
        let (mut next_ck, mut mk) = kdf_ck(&ckr);
        ckr.zeroize();

        let res = self.aead_open(&mk, msg);
        mk.zeroize();
        if res.is_err() {
            next_ck.zeroize();
            restore(self, &mut saved_rk, &mut saved_cks, &mut saved_ckr, &mut saved_dhs);
            return res;
        }

        keybank::store_secret(self.ckr_slot, &mut next_ck, 14, ctr + 1);
        self.nr += 1;
        if let Some((ref mut k, _)) = saved_rk { k.zeroize(); }
        if let Some((ref mut k, _)) = saved_cks { k.zeroize(); }
        if let Some((ref mut k, _)) = saved_ckr { k.zeroize(); }
        if let Some((ref mut k, _)) = saved_dhs { k.zeroize(); }
        res
    }

    fn aead_open(&self, mk: &[u8; 32], msg: &RatchetMessage) -> Result<Vec<u8>, i32> {
        let aad = encode_aad(&self.ad, &msg.header);
        let nonce_bytes = make_nonce(msg.header.n, &msg.header);
        let cipher = ChaCha20Poly1305::new(mk.into());
        let plain = cipher.decrypt(
            Nonce::from_slice(&nonce_bytes),
            Payload {
                msg: &msg.ciphertext,
                aad: &aad,
            },
        );
        let ok = plain.is_ok();
        if keybank::guard_auth(ok, 21) <= 0 {
            return Err(-21);
        }
        Ok(plain.expect("verified"))
    }
}
