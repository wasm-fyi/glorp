mod b64url_simd;
mod jwt;

use b64url_simd::{decode_base64url_simd, encode_base64url, B64Error};
use jwt::{sign_jwt_hs256, verify_jwt_hs256, AudClaim, JwtClaims, JwtError, JwtHeader, VerifyPolicy};

#[inline]
fn fnv64_bytes(mut h: u64, data: &[u8]) -> u64 {
    for &b in data {
        h ^= b as u64;
        h = h.wrapping_mul(1099511628211);
    }
    h
}

#[inline]
fn fnv64_u64(mut h: u64, mut v: u64) -> u64 {
    for _ in 0..8 {
        h ^= v & 0xFF;
        h = h.wrapping_mul(1099511628211);
        v >>= 8;
    }
    h
}

fn run_jwt_suite() -> u64 {
    let mut h: u64 = 14695981039346656037;

    let key_v1 = b"glorp-edge-hmac-secret-2026-rotation-v1-32bytes!";
    let key_v2 = b"glorp-edge-hmac-secret-2026-rotation-v2-32bytes!";
    let key_attacker = b"attacker-forged-hmac-secret-key-0000000000000000";
    let keyring: [(&str, &[u8]); 2] = [("edge-k1", key_v1), ("edge-k2", key_v2)];

    let now: i64 = 1_770_000_000;
    let policy = VerifyPolicy {
        now_unix: now,
        leeway_sec: 15,
        expected_iss: "https://auth.glorp.edge",
        expected_aud: "edge-api-gateway",
        require_exp: true,
    };

    // Sanity check SIMD Base64URL round-trip on multi-block payloads (exercises 16-byte SIMD loop + all tail modulos)
    for len in [0usize, 1, 2, 3, 11, 12, 13, 16, 23, 24, 31, 47, 64, 95] {
        let raw: Vec<u8> = (0..len).map(|i| ((i * 73 + 19) & 0xFF) as u8).collect();
        let enc = encode_base64url(&raw);
        let dec = match decode_base64url_simd(enc.as_bytes()) {
            Ok(d) => d,
            Err(_) => return 0xDEAD0001,
        };
        if dec != raw {
            return 0xDEAD0002;
        }
        h = fnv64_bytes(h, &dec);
    }

    // Build 12 valid tokens across key rotations, multi-audiences, and long scopes (SIMD128 multi-block)
    for i in 0..12i64 {
        let kid = if i % 2 == 0 { "edge-k1" } else { "edge-k2" };
        let key = if i % 2 == 0 { key_v1 } else { key_v2 };
        let aud = if i % 3 == 0 {
            AudClaim::Multiple(vec![
                "billing-svc".to_string(),
                "edge-api-gateway".to_string(),
                "telemetry-ingest".to_string(),
            ])
        } else {
            AudClaim::Single("edge-api-gateway".to_string())
        };
        // Long scope string ensures Base64URL payload exceeds 128+ bytes for SIMD128 chunking
        let scope = format!(
            "edge:read edge:write cdn:purge kv:namespace:{}:read workers:invoke route:/api/v2/tenant/{}",
            i,
            1000 + i
        );
        let hdr = JwtHeader {
            alg: "HS256".to_string(),
            typ: Some("JWT".to_string()),
            kid: Some(kid.to_string()),
        };
        let clm = JwtClaims {
            iss: Some("https://auth.glorp.edge".to_string()),
            sub: Some(format!("user-service-account-{:04}", i)),
            aud: Some(aud),
            // Include clock-skew boundary test (now - 10 with leeway 15)
            exp: Some(if i == 11 { now - 10 } else { now + 300 + i * 60 }),
            nbf: Some(if i == 10 { now + 10 } else { now - 60 }),
            iat: Some(now - 60),
            jti: Some(format!("jti-9981-{}-{}", kid, i)),
            scope: Some(scope),
        };
        let tok = sign_jwt_hs256(&hdr, &clm, key);
        match verify_jwt_hs256(&tok, &keyring, &policy) {
            Ok(verified) => {
                h = fnv64_bytes(h, verified.header.alg.as_bytes());
                h = fnv64_bytes(h, verified.claims.sub.as_deref().unwrap_or("").as_bytes());
                h = fnv64_bytes(h, verified.claims.jti.as_deref().unwrap_or("").as_bytes());
                h = fnv64_u64(h, verified.claims.exp.unwrap_or(0) as u64);
            }
            Err(_) => return 0xDEAD0010 + i as u64,
        }
    }

    // Adversarial rejection suite: every single tampered/policy-violating token MUST fail with exact error
    let base_hdr = JwtHeader {
        alg: "HS256".to_string(),
        typ: Some("JWT".to_string()),
        kid: Some("edge-k1".to_string()),
    };
    let base_clm = JwtClaims {
        iss: Some("https://auth.glorp.edge".to_string()),
        sub: Some("admin-01".to_string()),
        aud: Some(AudClaim::Single("edge-api-gateway".to_string())),
        exp: Some(now + 600),
        nbf: Some(now - 30),
        iat: Some(now - 30),
        jti: Some("jti-adv-1".to_string()),
        scope: Some("admin:all".to_string()),
    };

    // 1. Tampered payload character
    let valid_tok = sign_jwt_hs256(&base_hdr, &base_clm, key_v1);
    let mut tampered = valid_tok.as_bytes().to_vec();
    let mid = tampered.len() / 2;
    tampered[mid] = if tampered[mid] == b'A' { b'B' } else { b'A' };
    let tampered_str = String::from_utf8(tampered).unwrap();
    if verify_jwt_hs256(&tampered_str, &keyring, &policy).is_ok() {
        return 0xDEAD0020;
    }
    h = fnv64_u64(h, 0xA1);

    // 2. Forged with wrong secret
    let forged = sign_jwt_hs256(&base_hdr, &base_clm, key_attacker);
    if verify_jwt_hs256(&forged, &keyring, &policy) != Err(JwtError::SignatureMismatch) {
        return 0xDEAD0021;
    }
    h = fnv64_u64(h, 0xA2);

    // 3. alg: "none" downgrade attack
    let none_hdr = JwtHeader {
        alg: "none".to_string(),
        typ: Some("JWT".to_string()),
        kid: None,
    };
    let none_tok = sign_jwt_hs256(&none_hdr, &base_clm, key_v1);
    if verify_jwt_hs256(&none_tok, &keyring, &policy) != Err(JwtError::UnsupportedAlg) {
        return 0xDEAD0022;
    }
    h = fnv64_u64(h, 0xA3);

    // 4. Expired token beyond leeway
    let exp_clm = JwtClaims { exp: Some(now - 20), ..JwtClaims {
        iss: base_clm.iss.clone(),
        sub: base_clm.sub.clone(),
        aud: Some(AudClaim::Single("edge-api-gateway".to_string())),
        exp: Some(now - 20),
        nbf: base_clm.nbf,
        iat: base_clm.iat,
        jti: base_clm.jti.clone(),
        scope: base_clm.scope.clone(),
    }};
    let exp_tok = sign_jwt_hs256(&base_hdr, &exp_clm, key_v1);
    if verify_jwt_hs256(&exp_tok, &keyring, &policy) != Err(JwtError::TokenExpired) {
        return 0xDEAD0023;
    }
    h = fnv64_u64(h, 0xA4);

    // 5. Not-yet-valid (nbf) beyond leeway
    let nbf_clm = JwtClaims {
        iss: base_clm.iss.clone(),
        sub: base_clm.sub.clone(),
        aud: Some(AudClaim::Single("edge-api-gateway".to_string())),
        exp: Some(now + 600),
        nbf: Some(now + 30),
        iat: base_clm.iat,
        jti: base_clm.jti.clone(),
        scope: base_clm.scope.clone(),
    };
    let nbf_tok = sign_jwt_hs256(&base_hdr, &nbf_clm, key_v1);
    if verify_jwt_hs256(&nbf_tok, &keyring, &policy) != Err(JwtError::TokenNotYetValid) {
        return 0xDEAD0024;
    }
    h = fnv64_u64(h, 0xA5);

    // 6. Wrong issuer & wrong audience
    let bad_iss_clm = JwtClaims {
        iss: Some("https://evil.example".to_string()),
        sub: base_clm.sub.clone(),
        aud: Some(AudClaim::Single("edge-api-gateway".to_string())),
        exp: Some(now + 600),
        nbf: None,
        iat: None,
        jti: None,
        scope: None,
    };
    let bad_iss_tok = sign_jwt_hs256(&base_hdr, &bad_iss_clm, key_v1);
    if verify_jwt_hs256(&bad_iss_tok, &keyring, &policy) != Err(JwtError::IssuerMismatch) {
        return 0xDEAD0025;
    }
    let bad_aud_clm = JwtClaims {
        iss: base_clm.iss.clone(),
        sub: base_clm.sub.clone(),
        aud: Some(AudClaim::Multiple(vec!["other-svc".to_string()])),
        exp: Some(now + 600),
        nbf: None,
        iat: None,
        jti: None,
        scope: None,
    };
    let bad_aud_tok = sign_jwt_hs256(&base_hdr, &bad_aud_clm, key_v1);
    if verify_jwt_hs256(&bad_aud_tok, &keyring, &policy) != Err(JwtError::AudienceMismatch) {
        return 0xDEAD0026;
    }
    h = fnv64_u64(h, 0xA6);

    // 7. Invalid Base64URL character ('+' or '=') rejected by SIMD decoder
    if decode_base64url_simd(b"eyJhbGciOiJIUzI1NiJ9++==").err() != Some(B64Error::InvalidChar) {
        return 0xDEAD0027;
    }
    h = fnv64_u64(h, 0xA7);

    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    run_jwt_suite()
}
