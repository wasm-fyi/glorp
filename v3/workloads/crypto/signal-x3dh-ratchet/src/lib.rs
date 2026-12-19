mod keybank;
mod ratchet;
mod x3dh;

use ratchet::PartyState;
use sha2::{Digest, Sha256};

fn hash_plaintext(acc: u64, data: &[u8]) -> u64 {
    let mut h = Sha256::new();
    h.update(&acc.to_le_bytes());
    h.update(data);
    let d = h.finalize();
    let lo = u64::from_le_bytes([d[0], d[1], d[2], d[3], d[4], d[5], d[6], d[7]]);
    acc.rotate_left(7) ^ lo
}

fn make_payload(session: u32, step: u32) -> [u8; 48] {
    let mut buf = [0u8; 48];
    for (i, b) in buf.iter_mut().enumerate() {
        *b = ((session.wrapping_mul(31) ^ step.wrapping_mul(17)).wrapping_add(i as u32 * 13)) as u8;
    }
    buf
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut acc: u64 = 0x517cc1b727220a95;

    for session in 0..3u32 {
        keybank::reset();

        let (init_msg, bundle) = match x3dh::setup_x3dh(session) {
            Some(v) => v,
            None => return 0,
        };
        acc = hash_plaintext(acc, &init_msg.alice_ik_pub);
        acc = hash_plaintext(acc, &init_msg.alice_ek_pub);

        let mut alice = match PartyState::init_alice(init_msg.ad, bundle.spk_pub, session) {
            Some(a) => a,
            None => return 0,
        };
        let mut bob = match PartyState::init_bob(init_msg.ad, session) {
            Some(b) => b,
            None => return 0,
        };

        // Out-of-order batch 1: Alice sends 5 messages, Bob receives [2, 4, 0, 3, 1]
        let mut a_batch = Vec::with_capacity(5);
        for i in 0..5u32 {
            let pt = make_payload(session, i);
            a_batch.push(alice.encrypt(&pt).expect("alice enc"));
        }
        for &idx in &[2usize, 4, 0, 3, 1] {
            let pt = bob.decrypt(&a_batch[idx]).expect("bob ooo dec");
            acc = hash_plaintext(acc, &pt);
        }

        // Security check 1: replay already-consumed skipped message #1 -> caught by $tag_replay_key
        if let Err(code) = bob.decrypt(&a_batch[1]) {
            acc ^= (code as i64 as u64).wrapping_mul(0x9e3779b97f4a7c15);
        }

        // Security check 2: tamper ciphertext -> caught by $tag_auth_fail
        let mut b_reply_0 = bob.encrypt(&make_payload(session, 100)).expect("bob enc 0");
        let b_reply_1 = bob.encrypt(&make_payload(session, 101)).expect("bob enc 1");
        let b_reply_2 = bob.encrypt(&make_payload(session, 102)).expect("bob enc 2");

        let mut tampered = b_reply_0.clone();
        tampered.ciphertext[0] ^= 0x80;
        if let Err(code) = alice.decrypt(&tampered) {
            acc ^= (code as i64 as u64).wrapping_mul(0xbf58476d1ce4e5b9);
        }

        // Deliver valid messages from Bob out of order [2, 0, 1]
        let pt2 = alice.decrypt(&b_reply_2).expect("alice dec 2");
        let pt0 = alice.decrypt(&b_reply_0).expect("alice dec 0");
        let pt1 = alice.decrypt(&b_reply_1).expect("alice dec 1");
        acc = hash_plaintext(acc, &pt2);
        acc = hash_plaintext(acc, &pt0);
        acc = hash_plaintext(acc, &pt1);
        b_reply_0.ciphertext[0] ^= 0;

        // Security check 3: oversized skip window DoS -> caught by $tag_max_skip & rethrown via throw_ref
        let mut dos_msg = alice.encrypt(&make_payload(session, 200)).expect("dos msg");
        dos_msg.header.n += 50;
        if let Err(code) = bob.decrypt(&dos_msg) {
            acc ^= (code as i64 as u64).wrapping_mul(0x94d049bb133111eb);
        }

        // Multi-round alternating Double Ratchet exchange (6 DH ratchet steps)
        for step in 0..6u32 {
            let m_a0 = alice.encrypt(&make_payload(session, 300 + step * 4)).expect("a0");
            let m_a1 = alice.encrypt(&make_payload(session, 301 + step * 4)).expect("a1");
            let d1 = bob.decrypt(&m_a1).expect("b dec a1");
            let d0 = bob.decrypt(&m_a0).expect("b dec a0");
            acc = hash_plaintext(acc, &d1);
            acc = hash_plaintext(acc, &d0);

            let m_b0 = bob.encrypt(&make_payload(session, 302 + step * 4)).expect("b0");
            let m_b1 = bob.encrypt(&make_payload(session, 303 + step * 4)).expect("b1");
            let e1 = alice.decrypt(&m_b1).expect("a dec b1");
            let e0 = alice.decrypt(&m_b0).expect("a dec b0");
            acc = hash_plaintext(acc, &e1);
            acc = hash_plaintext(acc, &e0);
        }

        // Invalid slot probe -> caught by $tag_slot_oob
        let oob_rc = keybank::load_secret(99);
        if oob_rc.is_none() {
            acc ^= 0x3141592653589793;
        }

        acc ^= keybank::digest();
        keybank::reset();
    }

    acc
}
