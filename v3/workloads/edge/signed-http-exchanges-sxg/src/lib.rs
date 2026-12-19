mod rfc8941;
mod rfc9421;

use rfc9421::{
    compute_content_digest_header, parse_http_message, sign_http_message, sxg_exn_digest,
    sxg_reset, verify_http_message, SXG_ERR_DIGEST_MISMATCH, SXG_ERR_EXPIRED,
    SXG_ERR_INVALID_COMP, SXG_ERR_MAC_FAIL, SXG_ERR_MISSING_HDR, SXG_OK,
};

fn fnv1a64(mut h: u64, data: &[u8]) -> u64 {
    for &b in data {
        h ^= b as u64;
        h = h.wrapping_mul(1099511628211);
    }
    h
}

fn mix64(h: u64, v: u64) -> u64 {
    let mut z = h ^ v;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { sxg_reset() };

    let hmac_key = b"glorp-edge-rfc9421-shared-signing-key-2026";
    let now_ts: u64 = 1734560100;
    let mut acc: u64 = 14695981039346656037;

    let mut ok_cnt: u32 = 0;
    let mut digest_err: u32 = 0;
    let mut mac_err: u32 = 0;
    let mut exp_err: u32 = 0;
    let mut hdr_err: u32 = 0;
    let mut comp_err: u32 = 0;

    for round in 0..16u32 {
        // 1. Signed HTTP POST request with multi-value Cache-Control folding & query-param
        let req_body = format!(
            "{{\"exchange\":\"sxg-edge\",\"round\":{},\"region\":\"iad-01\"}}",
            round
        );
        let cd_req = compute_content_digest_header(req_body.as_bytes());
        let sig_in_req = format!(
            "sig1=(\"@method\" \"@target-uri\" \"@authority\" \"@query-param\";name=\"v\" \"content-digest\" \"cache-control\");created={};expires={};keyid=\"edge-hmac-2026\";alg=\"hmac-sha256\"",
            now_ts - 20,
            now_ts + 300
        );
        let unsigned_req = format!(
            "POST /v3/exchange/publish?v=3&pop=iad HTTP/1.1\r\nHost: CDN.EXAMPLE.ORG\r\nCache-Control: max-age=60\r\nCache-Control: public\r\nContent-Digest: {}\r\nSignature-Input: {}\r\n\r\n{}",
            cd_req, sig_in_req, req_body
        );
        let (req_base, sig_hdr_req) = sign_http_message(
            unsigned_req.as_bytes(),
            false,
            None,
            &sig_in_req,
            hmac_key,
        )
        .expect("sign req");
        let sig_hdr_str = core::str::from_utf8(&sig_hdr_req).unwrap();

        let signed_req = format!(
            "POST /v3/exchange/publish?v=3&pop=iad HTTP/1.1\r\nHost: CDN.EXAMPLE.ORG\r\nCache-Control: max-age=60\r\nCache-Control: public\r\nContent-Digest: {}\r\nSignature-Input: {}\r\nSignature: {}\r\n\r\n{}",
            cd_req, sig_in_req, sig_hdr_str, req_body
        );
        let (rc1, verified_base1) = verify_http_message(signed_req.as_bytes(), false, None, hmac_key, now_ts);
        if rc1 == SXG_OK {
            ok_cnt += 1;
            acc = fnv1a64(acc, &verified_base1);
        } else {
            panic!("valid request verification failed");
        }
        acc = fnv1a64(acc, req_base.as_bytes());

        // 2. Signed HTTP 200 response bound to the associated request via `;req` derived components
        let parsed_req = parse_http_message(signed_req.as_bytes(), false).unwrap();
        let resp_body = format!("<html><body>SXG Bundle #{}</body></html>", round);
        let cd_resp = compute_content_digest_header(resp_body.as_bytes());
        let sig_in_resp = format!(
            "sig1=(\"@status\" \"@method\";req \"@authority\";req \"content-digest\" \"content-type\");created={};expires={};keyid=\"edge-hmac-2026\";alg=\"hmac-sha256\"",
            now_ts - 10,
            now_ts + 180
        );
        let unsigned_resp = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: application/signed-exchange;v=b3\r\nContent-Digest: {}\r\nSignature-Input: {}\r\n\r\n{}",
            cd_resp, sig_in_resp, resp_body
        );
        let (_, sig_hdr_resp) = sign_http_message(
            unsigned_resp.as_bytes(),
            true,
            Some(&parsed_req),
            &sig_in_resp,
            hmac_key,
        )
        .expect("sign resp");
        let signed_resp = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: application/signed-exchange;v=b3\r\nContent-Digest: {}\r\nSignature-Input: {}\r\nSignature: {}\r\n\r\n{}",
            cd_resp,
            sig_in_resp,
            core::str::from_utf8(&sig_hdr_resp).unwrap(),
            resp_body
        );
        let (rc2, verified_base2) =
            verify_http_message(signed_resp.as_bytes(), true, Some(&parsed_req), hmac_key, now_ts);
        if rc2 == SXG_OK {
            ok_cnt += 1;
            acc = fnv1a64(acc, &verified_base2);
        } else {
            panic!("valid response verification failed");
        }

        // 3. Adversarial negative tests caught via Wasm 3.0 exception tags
        let tampered_body_req = format!("{}X", signed_req);
        let (rc_dig, _) = verify_http_message(tampered_body_req.as_bytes(), false, None, hmac_key, now_ts);
        if rc_dig == SXG_ERR_DIGEST_MISMATCH {
            digest_err += 1;
        }

        let (rc_mac, _) = verify_http_message(
            signed_req.as_bytes(),
            false,
            None,
            b"wrong-edge-signing-key",
            now_ts,
        );
        if rc_mac == SXG_ERR_MAC_FAIL {
            mac_err += 1;
        }

        let (rc_exp, _) = verify_http_message(signed_req.as_bytes(), false, None, hmac_key, now_ts + 900);
        if rc_exp == SXG_ERR_EXPIRED {
            exp_err += 1;
        }

        if round % 2 == 0 {
            let missing_hdr_resp = format!(
                "HTTP/1.1 200 OK\r\nContent-Digest: {}\r\nSignature-Input: {}\r\nSignature: {}\r\n\r\n{}",
                cd_resp,
                sig_in_resp,
                core::str::from_utf8(&sig_hdr_resp).unwrap(),
                resp_body
            );
            let (rc_hdr, _) = verify_http_message(
                missing_hdr_resp.as_bytes(),
                true,
                Some(&parsed_req),
                hmac_key,
                now_ts,
            );
            if rc_hdr == SXG_ERR_MISSING_HDR {
                hdr_err += 1;
            }
        } else {
            let (rc_comp, _) = verify_http_message(signed_resp.as_bytes(), true, None, hmac_key, now_ts);
            if rc_comp == SXG_ERR_INVALID_COMP {
                comp_err += 1;
            }
        }
    }

    if ok_cnt != 32 || digest_err != 16 || mac_err != 16 || exp_err != 16 || hdr_err != 8 || comp_err != 8 {
        panic!("unexpected RFC 9421 verification statistics");
    }

    acc = mix64(acc, ok_cnt as u64);
    acc = mix64(acc, digest_err as u64);
    acc = mix64(acc, mac_err as u64);
    acc = mix64(acc, exp_err as u64);
    acc = mix64(acc, hdr_err as u64);
    acc = mix64(acc, comp_err as u64);
    acc = mix64(acc, unsafe { sxg_exn_digest() });
    acc
}
