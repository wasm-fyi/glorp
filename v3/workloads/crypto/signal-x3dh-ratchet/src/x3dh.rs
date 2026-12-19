use curve25519_dalek::montgomery::MontgomeryPoint;
use ed25519_dalek::{Signature, Signer, SigningKey};
use hmac::{Hmac, Mac};
use sha2::{Digest, Sha256};
use zeroize::Zeroize;

use crate::keybank;

type HmacSha256 = Hmac<Sha256>;

pub fn hkdf_sha256(salt: &[u8], ikm: &[u8], info: &[u8], out: &mut [u8]) {
    let mut prk_mac = HmacSha256::new_from_slice(salt).expect("hmac key");
    prk_mac.update(ikm);
    let mut prk = [0u8; 32];
    prk.copy_from_slice(&prk_mac.finalize().into_bytes());

    let mut t = [0u8; 32];
    let mut t_len = 0usize;
    let mut counter = 1u8;
    let mut pos = 0usize;
    while pos < out.len() {
        let mut mac = HmacSha256::new_from_slice(&prk).expect("hmac prk");
        if t_len > 0 {
            mac.update(&t[..t_len]);
        }
        mac.update(info);
        mac.update(&[counter]);
        let block = mac.finalize().into_bytes();
        t.copy_from_slice(&block);
        t_len = 32;
        let take = core::cmp::min(32, out.len() - pos);
        out[pos..pos + take].copy_from_slice(&t[..take]);
        pos += take;
        counter = counter.wrapping_add(1);
    }
    prk.zeroize();
    t.zeroize();
}

pub fn derive_seed_32(tag: &[u8], round: u32) -> [u8; 32] {
    let mut h = Sha256::new();
    h.update(b"GlorpSignalSeed:");
    h.update(tag);
    h.update(&round.to_le_bytes());
    let digest = h.finalize();
    let mut out = [0u8; 32];
    out.copy_from_slice(&digest);
    out
}

pub fn x25519_pub(priv_key: &[u8; 32]) -> [u8; 32] {
    MontgomeryPoint::mul_base_clamped(*priv_key).to_bytes()
}

pub fn x25519_dh(priv_key: &[u8; 32], pub_key: &[u8; 32]) -> [u8; 32] {
    MontgomeryPoint(*pub_key).mul_clamped(*priv_key).to_bytes()
}

pub struct BobPreKeyBundle {
    pub ik_pub: [u8; 32],
    pub spk_pub: [u8; 32],
    pub opk_pub: [u8; 32],
    pub spk_sig: [u8; 64],
    pub ed_verify_pub: [u8; 32],
}

pub struct X3dhInitMessage {
    pub alice_ik_pub: [u8; 32],
    pub alice_ek_pub: [u8; 32],
    pub ad: [u8; 64],
}

pub fn setup_x3dh(round: u32) -> Option<(X3dhInitMessage, BobPreKeyBundle)> {
    // Bob identity X25519 + Ed25519 signing key for SPK
    let mut bob_ik_priv = derive_seed_32(b"bob-ik", round);
    let bob_ik_pub = x25519_pub(&bob_ik_priv);
    let bob_ed_seed = derive_seed_32(b"bob-ed", round);
    let bob_ed = SigningKey::from_bytes(&bob_ed_seed);
    let bob_ed_pub = bob_ed.verifying_key().to_bytes();

    let mut bob_spk_priv = derive_seed_32(b"bob-spk", round);
    let bob_spk_pub = x25519_pub(&bob_spk_priv);
    let spk_sig = bob_ed.sign(&bob_spk_pub).to_bytes();

    let mut bob_opk_priv = derive_seed_32(b"bob-opk", round);
    let bob_opk_pub = x25519_pub(&bob_opk_priv);

    // Confine Bob secrets inside multi-memory segment 1
    keybank::store_secret(keybank::SLOT_B_IK_PRIV, &mut bob_ik_priv, 1, round as i32);
    keybank::store_secret(keybank::SLOT_B_SPK_PRIV, &mut bob_spk_priv, 2, round as i32);
    keybank::store_secret(keybank::SLOT_B_OPK_PRIV, &mut bob_opk_priv, 3, round as i32);

    let bundle = BobPreKeyBundle {
        ik_pub: bob_ik_pub,
        spk_pub: bob_spk_pub,
        opk_pub: bob_opk_pub,
        spk_sig,
        ed_verify_pub: bob_ed_pub,
    };

    // Alice verifies Bob's SPK Ed25519 signature strictly
    let vk = ed25519_dalek::VerifyingKey::from_bytes(&bundle.ed_verify_pub).ok()?;
    let sig = Signature::from_bytes(&bundle.spk_sig);
    let sig_ok = vk.verify_strict(&bundle.spk_pub, &sig).is_ok();
    if keybank::guard_auth(sig_ok, 11) <= 0 {
        return None;
    }

    // Alice generates IK_A and EK_A, confines them in keybank
    let mut alice_ik_priv = derive_seed_32(b"alice-ik", round);
    let alice_ik_pub = x25519_pub(&alice_ik_priv);
    let mut alice_ek_priv = derive_seed_32(b"alice-ek", round);
    let alice_ek_pub = x25519_pub(&alice_ek_priv);

    keybank::store_secret(keybank::SLOT_A_IK_PRIV, &mut alice_ik_priv, 4, round as i32);
    keybank::store_secret(keybank::SLOT_A_EK_PRIV, &mut alice_ek_priv, 5, round as i32);

    // Alice computes X3DH shared secret using keys retrieved transiently from keybank
    let (mut a_ik, _) = keybank::load_secret(keybank::SLOT_A_IK_PRIV)?;
    let (mut a_ek, _) = keybank::load_secret(keybank::SLOT_A_EK_PRIV)?;

    let mut dh1 = x25519_dh(&a_ik, &bundle.spk_pub);
    let mut dh2 = x25519_dh(&a_ek, &bundle.ik_pub);
    let mut dh3 = x25519_dh(&a_ek, &bundle.spk_pub);
    let mut dh4 = x25519_dh(&a_ek, &bundle.opk_pub);
    a_ik.zeroize();
    a_ek.zeroize();
    keybank::wipe_slot(keybank::SLOT_A_EK_PRIV);

    let mut ikm_a = [0xffu8; 32 + 128];
    ikm_a[32..64].copy_from_slice(&dh1);
    ikm_a[64..96].copy_from_slice(&dh2);
    ikm_a[96..128].copy_from_slice(&dh3);
    ikm_a[128..160].copy_from_slice(&dh4);
    dh1.zeroize();
    dh2.zeroize();
    dh3.zeroize();
    dh4.zeroize();

    let salt = [0u8; 32];
    let mut sk_a = [0u8; 32];
    hkdf_sha256(&salt, &ikm_a, b"GlorpSignalX3DH_v3", &mut sk_a);
    ikm_a.zeroize();

    // Bob computes X3DH shared secret from his confined keys
    let (mut b_ik, _) = keybank::load_secret(keybank::SLOT_B_IK_PRIV)?;
    let (mut b_spk, _) = keybank::load_secret(keybank::SLOT_B_SPK_PRIV)?;
    let (mut b_opk, _) = keybank::load_secret(keybank::SLOT_B_OPK_PRIV)?;

    let mut b_dh1 = x25519_dh(&b_spk, &alice_ik_pub);
    let mut b_dh2 = x25519_dh(&b_ik, &alice_ek_pub);
    let mut b_dh3 = x25519_dh(&b_spk, &alice_ek_pub);
    let mut b_dh4 = x25519_dh(&b_opk, &alice_ek_pub);
    b_ik.zeroize();
    b_spk.zeroize();
    b_opk.zeroize();
    keybank::wipe_slot(keybank::SLOT_B_OPK_PRIV);

    let mut ikm_b = [0xffu8; 32 + 128];
    ikm_b[32..64].copy_from_slice(&b_dh1);
    ikm_b[64..96].copy_from_slice(&b_dh2);
    ikm_b[96..128].copy_from_slice(&b_dh3);
    ikm_b[128..160].copy_from_slice(&b_dh4);
    b_dh1.zeroize();
    b_dh2.zeroize();
    b_dh3.zeroize();
    b_dh4.zeroize();

    let mut sk_b = [0u8; 32];
    hkdf_sha256(&salt, &ikm_b, b"GlorpSignalX3DH_v3", &mut sk_b);
    ikm_b.zeroize();

    if keybank::guard_auth(sk_a == sk_b, 12) <= 0 {
        sk_a.zeroize();
        sk_b.zeroize();
        return None;
    }

    // Store initial root keys in isolated keybank
    keybank::store_secret(keybank::SLOT_A_RK, &mut sk_a, 10, 0);
    keybank::store_secret(keybank::SLOT_B_RK, &mut sk_b, 20, 0);

    let mut ad = [0u8; 64];
    ad[0..32].copy_from_slice(&alice_ik_pub);
    ad[32..64].copy_from_slice(&bundle.ik_pub);

    Some((
        X3dhInitMessage {
            alice_ik_pub,
            alice_ek_pub,
            ad,
        },
        bundle,
    ))
}
