use base64::engine::general_purpose::STANDARD_NO_PAD;
use base64::Engine;
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{ChaCha20Poly1305, Key, Nonce};
use curve25519_dalek::constants::X25519_BASEPOINT;
use curve25519_dalek::montgomery::MontgomeryPoint;
use curve25519_dalek::scalar::clamp_integer;
use hmac::{Hmac, Mac};
use sha2::Sha256;
use subtle::ConstantTimeEq;
use xxhash_rust::xxh64::xxh64;

type HmacSha256 = Hmac<Sha256>;

#[link(wasm_import_module = "stanza_exn")]
extern "C" {
    fn age_exn_reset();
    fn age_exn_guard(kind: i32, arg0: i32, arg1: i32) -> i32;
    fn age_exn_fault_digest() -> i32;
}

const STREAM_CHUNK_SIZE: usize = 64 * 1024;
const AGE_VERSION_LINE: &[u8] = b"age-encryption.org/v1\n";
const AGE_X25519_LABEL: &[u8] = b"age-encryption.org/v1/X25519";

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn fill_deterministic(dst: &mut [u8], rng: &mut u64) {
    let mut i = 0;
    while i < dst.len() {
        let v = splitmix64(rng);
        let bytes = v.to_le_bytes();
        let take = core::cmp::min(8, dst.len() - i);
        dst[i..i + take].copy_from_slice(&bytes[..take]);
        i += take;
    }
}

fn x25519_public(secret: [u8; 32]) -> [u8; 32] {
    let clamped = clamp_integer(secret);
    X25519_BASEPOINT.mul_clamped(clamped).to_bytes()
}

fn x25519_dh(secret: [u8; 32], peer_public: [u8; 32]) -> [u8; 32] {
    let clamped = clamp_integer(secret);
    MontgomeryPoint(peer_public).mul_clamped(clamped).to_bytes()
}

// RFC 5869 HKDF-SHA256 (single 32-byte block output)
fn hkdf_sha256_32(salt: &[u8], ikm: &[u8], info: &[u8]) -> [u8; 32] {
    let salt_key = if salt.is_empty() { &[0u8; 32][..] } else { salt };
    let mut prk_mac = <HmacSha256 as Mac>::new_from_slice(salt_key).unwrap();
    prk_mac.update(ikm);
    let prk = prk_mac.finalize().into_bytes();

    let mut t_mac = <HmacSha256 as Mac>::new_from_slice(&prk).unwrap();
    t_mac.update(info);
    t_mac.update(&[1u8]);
    let okm = t_mac.finalize().into_bytes();
    let mut out = [0u8; 32];
    out.copy_from_slice(&okm[..32]);
    out
}

fn make_stream_nonce(chunk_counter: u64, is_last: bool) -> [u8; 12] {
    let mut n = [0u8; 12];
    n[3..11].copy_from_slice(&chunk_counter.to_be_bytes());
    n[11] = if is_last { 1 } else { 0 };
    n
}

fn encode_age_file(
    recipient_pk: [u8; 32],
    eph_sk: [u8; 32],
    file_key: [u8; 16],
    stream_nonce16: [u8; 16],
    plaintext: &[u8],
) -> Vec<u8> {
    let eph_pk = x25519_public(eph_sk);
    let shared = x25519_dh(eph_sk, recipient_pk);

    let mut salt = [0u8; 64];
    salt[..32].copy_from_slice(&eph_pk);
    salt[32..].copy_from_slice(&recipient_pk);
    let wrap_key = hkdf_sha256_32(&salt, &shared, AGE_X25519_LABEL);

    let wrap_aead = ChaCha20Poly1305::new(Key::from_slice(&wrap_key));
    let wrapped_fk = wrap_aead
        .encrypt(Nonce::from_slice(&[0u8; 12]), &file_key[..])
        .unwrap();

    let mut header = Vec::new();
    header.extend_from_slice(AGE_VERSION_LINE);
    header.extend_from_slice(b"-> X25519 ");
    header.extend_from_slice(STANDARD_NO_PAD.encode(eph_pk).as_bytes());
    header.push(b'\n');
    header.extend_from_slice(STANDARD_NO_PAD.encode(&wrapped_fk).as_bytes());
    header.push(b'\n');
    header.extend_from_slice(b"---");

    let hmac_key = hkdf_sha256_32(&[], &file_key, b"header");
    let mut mac = <HmacSha256 as Mac>::new_from_slice(&hmac_key).unwrap();
    mac.update(&header);
    let tag = mac.finalize().into_bytes();

    header.push(b' ');
    header.extend_from_slice(STANDARD_NO_PAD.encode(&tag).as_bytes());
    header.push(b'\n');

    let payload_key = hkdf_sha256_32(&stream_nonce16, &file_key, b"payload");
    let payload_aead = ChaCha20Poly1305::new(Key::from_slice(&payload_key));

    let mut out = header;
    out.extend_from_slice(&stream_nonce16);

    let num_chunks = core::cmp::max(1, (plaintext.len() + STREAM_CHUNK_SIZE - 1) / STREAM_CHUNK_SIZE);
    for c_idx in 0..num_chunks {
        let start = c_idx * STREAM_CHUNK_SIZE;
        let end = core::cmp::min(start + STREAM_CHUNK_SIZE, plaintext.len());
        let is_last = c_idx + 1 == num_chunks;
        let nonce = make_stream_nonce(c_idx as u64, is_last);
        let ct = payload_aead
            .encrypt(
                Nonce::from_slice(&nonce),
                Payload {
                    msg: &plaintext[start..end],
                    aad: &[],
                },
            )
            .unwrap();
        out.extend_from_slice(&ct);
    }

    out
}

fn unwrap_and_decrypt_age(age_bytes: &[u8], identity_sk: [u8; 32]) -> Result<Vec<u8>, i32> {
    if !age_bytes.starts_with(AGE_VERSION_LINE) {
        let rc = unsafe { age_exn_guard(1, 0, 0) };
        return Err(rc);
    }
    let mut pos = AGE_VERSION_LINE.len();
    let identity_pk = x25519_public(identity_sk);

    let mut file_key_opt: Option<[u8; 16]> = None;
    let mut header_end_mac_prefix: Option<usize> = None;
    let mut header_mac_b64: Option<&[u8]> = None;
    let mut body_start = 0usize;
    let mut stanza_idx = 0i32;

    while pos < age_bytes.len() {
        let nl = match age_bytes[pos..].iter().position(|&b| b == b'\n') {
            Some(off) => pos + off,
            None => {
                let rc = unsafe { age_exn_guard(1, pos as i32, 1) };
                return Err(rc);
            }
        };
        let line = &age_bytes[pos..nl];
        if line.starts_with(b"--- ") {
            header_end_mac_prefix = Some(pos + 3);
            header_mac_b64 = Some(&line[4..]);
            body_start = nl + 1;
            break;
        }
        if !line.starts_with(b"-> ") {
            let rc = unsafe { age_exn_guard(2, stanza_idx, 1) };
            return Err(rc);
        }
        let args_slice = &line[3..];
        let mut parts = args_slice.split(|&b| b == b' ');
        let kind = parts.next().unwrap_or(&[]);
        let arg1 = parts.next().unwrap_or(&[]);
        if parts.next().is_some() {
            let rc = unsafe { age_exn_guard(2, stanza_idx, 2) };
            return Err(rc);
        }

        // Read single body line of stanza
        let body_nl = match age_bytes[nl + 1..].iter().position(|&b| b == b'\n') {
            Some(off) => nl + 1 + off,
            None => {
                let rc = unsafe { age_exn_guard(2, stanza_idx, 3) };
                return Err(rc);
            }
        };
        let body_line = &age_bytes[nl + 1..body_nl];

        if kind == b"X25519" {
            let eph_vec = match STANDARD_NO_PAD.decode(arg1) {
                Ok(v) if v.len() == 32 => v,
                _ => {
                    let rc = unsafe { age_exn_guard(2, stanza_idx, 4) };
                    return Err(rc);
                }
            };
            let wrapped = match STANDARD_NO_PAD.decode(body_line) {
                Ok(v) if v.len() == 32 => v,
                _ => {
                    let rc = unsafe { age_exn_guard(2, stanza_idx, 5) };
                    return Err(rc);
                }
            };
            let mut eph_pk = [0u8; 32];
            eph_pk.copy_from_slice(&eph_vec);

            let shared = x25519_dh(identity_sk, eph_pk);
            let is_zero: u8 = shared.iter().fold(0u8, |acc, &x| acc | x);
            if is_zero == 0 {
                let rc = unsafe { age_exn_guard(2, stanza_idx, 6) };
                return Err(rc);
            }

            let mut salt = [0u8; 64];
            salt[..32].copy_from_slice(&eph_pk);
            salt[32..].copy_from_slice(&identity_pk);
            let wrap_key = hkdf_sha256_32(&salt, &shared, AGE_X25519_LABEL);

            let wrap_aead = ChaCha20Poly1305::new(Key::from_slice(&wrap_key));
            if let Ok(fk_vec) = wrap_aead.decrypt(Nonce::from_slice(&[0u8; 12]), &wrapped[..]) {
                if fk_vec.len() == 16 {
                    let mut fk = [0u8; 16];
                    fk.copy_from_slice(&fk_vec);
                    file_key_opt = Some(fk);
                }
            } else {
                let _ = unsafe { age_exn_guard(2, stanza_idx, 7) };
            }
        }
        stanza_idx += 1;
        pos = body_nl + 1;
    }

    let file_key = match file_key_opt {
        Some(fk) => fk,
        None => {
            let rc = unsafe { age_exn_guard(2, stanza_idx, 8) };
            return Err(rc);
        }
    };

    let mac_prefix_end = match header_end_mac_prefix {
        Some(v) => v,
        None => {
            let rc = unsafe { age_exn_guard(1, pos as i32, 2) };
            return Err(rc);
        }
    };
    let mac_b64 = header_mac_b64.unwrap();
    let expected_mac = match STANDARD_NO_PAD.decode(mac_b64) {
        Ok(v) if v.len() == 32 => v,
        _ => {
            let rc = unsafe { age_exn_guard(3, 0, 0) };
            return Err(rc);
        }
    };

    let hmac_key = hkdf_sha256_32(&[], &file_key, b"header");
    let mut mac = <HmacSha256 as Mac>::new_from_slice(&hmac_key).unwrap();
    mac.update(&age_bytes[..mac_prefix_end]);
    let actual_mac = mac.finalize().into_bytes();
    if !bool::from(actual_mac[..].ct_eq(&expected_mac[..])) {
        let rc = unsafe { age_exn_guard(3, 1, 0) };
        return Err(rc);
    }

    if body_start + 16 > age_bytes.len() {
        let rc = unsafe { age_exn_guard(4, 0, 0) };
        return Err(rc);
    }
    let mut stream_nonce16 = [0u8; 16];
    stream_nonce16.copy_from_slice(&age_bytes[body_start..body_start + 16]);
    let payload_key = hkdf_sha256_32(&stream_nonce16, &file_key, b"payload");
    let payload_aead = ChaCha20Poly1305::new(Key::from_slice(&payload_key));

    let enc_chunks = &age_bytes[body_start + 16..];
    let chunk_wire_max = STREAM_CHUNK_SIZE + 16;
    let total_chunks = core::cmp::max(1, (enc_chunks.len() + chunk_wire_max - 1) / chunk_wire_max);
    let _ = unsafe { age_exn_guard(0, 0, total_chunks as i32) };

    let mut plaintext = Vec::with_capacity(enc_chunks.len());
    let mut c_idx = 0usize;
    let mut off = 0usize;
    while off < enc_chunks.len() || (enc_chunks.is_empty() && c_idx == 0) {
        let take = core::cmp::min(chunk_wire_max, enc_chunks.len() - off);
        let is_last = off + take == enc_chunks.len();
        let nonce = make_stream_nonce(c_idx as u64, is_last);
        match payload_aead.decrypt(Nonce::from_slice(&nonce), &enc_chunks[off..off + take]) {
            Ok(pt) => plaintext.extend_from_slice(&pt),
            Err(_) => {
                let rc = unsafe { age_exn_guard(4, c_idx as i32, 0) };
                return Err(rc);
            }
        }
        off += take;
        c_idx += 1;
        if enc_chunks.is_empty() {
            break;
        }
    }

    Ok(plaintext)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { age_exn_reset() };

    let mut rng = 0x6167_655F_7832_3535u64;
    let mut digest = 0xcbf2_9ce4_8422_2325u64;

    let sizes = [777usize, 65536usize, 131500usize];
    for (round, &pt_len) in sizes.iter().enumerate() {
        let mut id_sk = [0u8; 32];
        let mut eph_sk = [0u8; 32];
        let mut file_key = [0u8; 16];
        let mut stream_nonce = [0u8; 16];
        fill_deterministic(&mut id_sk, &mut rng);
        fill_deterministic(&mut eph_sk, &mut rng);
        fill_deterministic(&mut file_key, &mut rng);
        fill_deterministic(&mut stream_nonce, &mut rng);

        let id_pk = x25519_public(id_sk);
        let mut plaintext = vec![0u8; pt_len];
        fill_deterministic(&mut plaintext, &mut rng);

        let mut age_file = encode_age_file(id_pk, eph_sk, file_key, stream_nonce, &plaintext);
        let recovered = unwrap_and_decrypt_age(&age_file, id_sk).expect("valid age unwrap");
        if recovered != plaintext {
            panic!("plaintext mismatch");
        }
        digest = xxh64(&recovered, digest ^ (round as u64));

        // Corrupt header version, stanza MAC, header MAC, and STREAM chunk to exercise Wasm exceptions
        let mut bad_hdr = age_file.clone();
        bad_hdr[0] = b'X';
        assert_eq!(unwrap_and_decrypt_age(&bad_hdr, id_sk), Err(-1));

        let mut bad_stanza = age_file.clone();
        if let Some(p) = bad_stanza.windows(4).position(|w| w == b"--- ") {
            bad_stanza[p - 5] ^= 0x01;
        }
        let _ = unwrap_and_decrypt_age(&bad_stanza, id_sk);

        let mut bad_mac = age_file.clone();
        if let Some(p) = bad_mac.windows(4).position(|w| w == b"--- ") {
            bad_mac[p + 6] ^= 0x01;
        }
        assert_eq!(unwrap_and_decrypt_age(&bad_mac, id_sk), Err(-3));

        let last = age_file.len() - 1;
        age_file[last] ^= 0x01;
        assert_eq!(unwrap_and_decrypt_age(&age_file, id_sk), Err(-4));
    }

    let exn_digest = unsafe { age_exn_fault_digest() } as u32 as u64;
    digest ^ (exn_digest.wrapping_mul(0x9e37_79b9_7f4a_7c15))
}
