use crate::rfc8941::{encode_sf_byte_sequence, parse_sf_byte_sequence, parse_signature_input, ComponentId, SigInputParams};
use base64::engine::general_purpose::STANDARD as B64_STD;
use base64::Engine as _;
use hmac::{Hmac, Mac};
use sha2::{Digest, Sha256};

type HmacSha256 = Hmac<Sha256>;

#[link(wasm_import_module = "sxg_exn")]
extern "C" {
    pub fn sxg_reset();
    pub fn sxg_guard_status(code: i32) -> i32;
    pub fn sxg_exn_digest() -> u64;
}

pub const SXG_OK: i32 = 0;
pub const SXG_ERR_INVALID_COMP: i32 = 1;
pub const SXG_ERR_MISSING_HDR: i32 = 2;
pub const SXG_ERR_DIGEST_MISMATCH: i32 = 3;
pub const SXG_ERR_MAC_FAIL: i32 = 4;
pub const SXG_ERR_EXPIRED: i32 = 5;

pub struct ParsedHttpMsg<'a> {
    pub is_response: bool,
    pub method: &'a str,
    pub target: &'a str,
    pub status: u16,
    pub scheme: &'a str,
    pub headers: Vec<(&'a str, &'a str)>,
    pub body: &'a [u8],
}

pub fn parse_http_message<'a>(raw: &'a [u8], is_response: bool) -> Option<ParsedHttpMsg<'a>> {
    let mut hdr_buf = [httparse::EMPTY_HEADER; 32];
    if !is_response {
        let mut req = httparse::Request::new(&mut hdr_buf);
        let status = req.parse(raw).ok()?;
        let body_off = match status {
            httparse::Status::Complete(n) => n,
            httparse::Status::Partial => return None,
        };
        let method = req.method?;
        let target = req.path?;
        let mut headers = Vec::with_capacity(req.headers.len());
        for h in req.headers.iter() {
            let v = core::str::from_utf8(h.value).ok()?;
            headers.push((h.name, v));
        }
        Some(ParsedHttpMsg {
            is_response: false,
            method,
            target,
            status: 0,
            scheme: "https",
            headers,
            body: &raw[body_off..],
        })
    } else {
        let mut resp = httparse::Response::new(&mut hdr_buf);
        let status = resp.parse(raw).ok()?;
        let body_off = match status {
            httparse::Status::Complete(n) => n,
            httparse::Status::Partial => return None,
        };
        let code = resp.code?;
        let mut headers = Vec::with_capacity(resp.headers.len());
        for h in resp.headers.iter() {
            let v = core::str::from_utf8(h.value).ok()?;
            headers.push((h.name, v));
        }
        Some(ParsedHttpMsg {
            is_response: true,
            method: "",
            target: "",
            status: code,
            scheme: "https",
            headers,
            body: &raw[body_off..],
        })
    }
}

pub fn compute_content_digest_header(body: &[u8]) -> String {
    let hash = Sha256::digest(body);
    let b64 = B64_STD.encode(hash);
    format!("sha-256=:{}:", b64)
}

fn find_header_combined(msg: &ParsedHttpMsg<'_>, name_lower: &str) -> Option<String> {
    let mut vals: Vec<String> = Vec::new();
    for (k, v) in &msg.headers {
        if k.eq_ignore_ascii_case(name_lower) {
            vals.push(v.trim().to_string());
        }
    }
    if vals.is_empty() {
        None
    } else {
        Some(vals.join(", "))
    }
}

fn split_path_query(target: &str) -> (&str, &str) {
    match target.find('?') {
        Some(i) => (&target[..i], &target[i..]),
        None => (target, "?"),
    }
}

fn lookup_query_param<'a>(query: &'a str, name: &str) -> Option<&'a str> {
    let q = query.strip_prefix('?').unwrap_or(query);
    for pair in q.split('&') {
        if let Some((k, v)) = pair.split_once('=') {
            if k == name {
                return Some(v);
            }
        }
    }
    None
}

fn format_component_id(c: &ComponentId) -> String {
    let mut s = format!("\"{}\"", c.name);
    if c.param_sf {
        s.push_str(";sf");
    }
    if c.param_bs {
        s.push_str(";bs");
    }
    if c.param_req {
        s.push_str(";req");
    }
    if let Some(qp) = &c.query_param_name {
        s.push_str(&format!(";name=\"{}\"", qp));
    }
    s
}

pub fn build_signature_base(
    msg: &ParsedHttpMsg<'_>,
    assoc_req: Option<&ParsedHttpMsg<'_>>,
    sig_input: &SigInputParams,
) -> Result<String, i32> {
    let mut lines: Vec<String> = Vec::with_capacity(sig_input.components.len() + 1);

    for comp in &sig_input.components {
        let src_msg = if comp.param_req {
            assoc_req.ok_or(SXG_ERR_INVALID_COMP)?
        } else {
            msg
        };
        let id_str = format_component_id(comp);

        let val = if comp.name.starts_with('@') {
            match comp.name.as_str() {
                "@method" => {
                    if src_msg.is_response {
                        return Err(SXG_ERR_INVALID_COMP);
                    }
                    src_msg.method.to_string()
                }
                "@scheme" => src_msg.scheme.to_string(),
                "@authority" => find_header_combined(src_msg, "host")
                    .ok_or(SXG_ERR_MISSING_HDR)?
                    .to_ascii_lowercase(),
                "@request-target" => {
                    if src_msg.is_response {
                        return Err(SXG_ERR_INVALID_COMP);
                    }
                    src_msg.target.to_string()
                }
                "@path" => {
                    if src_msg.is_response {
                        return Err(SXG_ERR_INVALID_COMP);
                    }
                    split_path_query(src_msg.target).0.to_string()
                }
                "@query" => {
                    if src_msg.is_response {
                        return Err(SXG_ERR_INVALID_COMP);
                    }
                    split_path_query(src_msg.target).1.to_string()
                }
                "@query-param" => {
                    if src_msg.is_response {
                        return Err(SXG_ERR_INVALID_COMP);
                    }
                    let qname = comp.query_param_name.as_deref().ok_or(SXG_ERR_INVALID_COMP)?;
                    let (_, q) = split_path_query(src_msg.target);
                    lookup_query_param(q, qname)
                        .ok_or(SXG_ERR_MISSING_HDR)?
                        .to_string()
                }
                "@target-uri" => {
                    if src_msg.is_response {
                        return Err(SXG_ERR_INVALID_COMP);
                    }
                    let auth = find_header_combined(src_msg, "host")
                        .ok_or(SXG_ERR_MISSING_HDR)?
                        .to_ascii_lowercase();
                    format!("{}://{}{}", src_msg.scheme, auth, src_msg.target)
                }
                "@status" => {
                    if !src_msg.is_response {
                        return Err(SXG_ERR_INVALID_COMP);
                    }
                    src_msg.status.to_string()
                }
                _ => return Err(SXG_ERR_INVALID_COMP),
            }
        } else {
            let lower = comp.name.to_ascii_lowercase();
            find_header_combined(src_msg, &lower).ok_or(SXG_ERR_MISSING_HDR)?
        };

        lines.push(format!("{}: {}", id_str, val));
    }

    lines.push(format!(
        "\"@signature-params\": {}",
        sig_input.raw_inner_list_and_params
    ));
    Ok(lines.join("\n"))
}

pub fn sign_http_message(
    raw_msg: &[u8],
    is_response: bool,
    assoc_req: Option<&ParsedHttpMsg<'_>>,
    sig_input_hdr: &str,
    hmac_key: &[u8],
) -> Result<(String, Vec<u8>), i32> {
    let msg = parse_http_message(raw_msg, is_response).ok_or(SXG_ERR_INVALID_COMP)?;
    let sig_input = parse_signature_input(sig_input_hdr, "sig1").ok_or(SXG_ERR_INVALID_COMP)?;
    let sig_base = build_signature_base(&msg, assoc_req, &sig_input)?;

    let mut mac = HmacSha256::new_from_slice(hmac_key).map_err(|_| SXG_ERR_MAC_FAIL)?;
    mac.update(sig_base.as_bytes());
    let tag = mac.finalize().into_bytes().to_vec();
    let sig_hdr = encode_sf_byte_sequence("sig1", &tag);
    Ok((sig_base, sig_hdr.into_bytes()))
}

pub fn verify_http_message(
    raw_msg: &[u8],
    is_response: bool,
    assoc_req: Option<&ParsedHttpMsg<'_>>,
    hmac_key: &[u8],
    now_ts: u64,
) -> (i32, Vec<u8>) {
    let msg = match parse_http_message(raw_msg, is_response) {
        Some(m) => m,
        None => return (unsafe { sxg_guard_status(SXG_ERR_INVALID_COMP) }, Vec::new()),
    };

    // Verify RFC 9530 Content-Digest if present
    if let Some(cd_hdr) = find_header_combined(&msg, "content-digest") {
        let got_digest = match parse_sf_byte_sequence(&cd_hdr, "sha-256") {
            Some(d) => d,
            None => return (unsafe { sxg_guard_status(SXG_ERR_DIGEST_MISMATCH) }, Vec::new()),
        };
        let expected_digest = Sha256::digest(msg.body);
        if got_digest.as_slice() != expected_digest.as_slice() {
            return (unsafe { sxg_guard_status(SXG_ERR_DIGEST_MISMATCH) }, Vec::new());
        }
    }

    let sig_input_hdr = match find_header_combined(&msg, "signature-input") {
        Some(v) => v,
        None => return (unsafe { sxg_guard_status(SXG_ERR_MISSING_HDR) }, Vec::new()),
    };
    let sig_hdr = match find_header_combined(&msg, "signature") {
        Some(v) => v,
        None => return (unsafe { sxg_guard_status(SXG_ERR_MISSING_HDR) }, Vec::new()),
    };

    let sig_input = match parse_signature_input(&sig_input_hdr, "sig1") {
        Some(p) => p,
        None => return (unsafe { sxg_guard_status(SXG_ERR_INVALID_COMP) }, Vec::new()),
    };
    if sig_input.label != "sig1" || sig_input.alg.as_deref() != Some("hmac-sha256") || sig_input.keyid.is_none() {
        return (unsafe { sxg_guard_status(SXG_ERR_INVALID_COMP) }, Vec::new());
    }
    if let Some(created) = sig_input.created {
        if created > now_ts + 60 {
            return (unsafe { sxg_guard_status(SXG_ERR_EXPIRED) }, Vec::new());
        }
    }
    if let Some(exp) = sig_input.expires {
        if now_ts > exp {
            return (unsafe { sxg_guard_status(SXG_ERR_EXPIRED) }, Vec::new());
        }
    }

    let sig_base = match build_signature_base(&msg, assoc_req, &sig_input) {
        Ok(b) => b,
        Err(code) => return (unsafe { sxg_guard_status(code) }, Vec::new()),
    };

    let sig_bytes = match parse_sf_byte_sequence(&sig_hdr, "sig1") {
        Some(b) => b,
        None => return (unsafe { sxg_guard_status(SXG_ERR_MAC_FAIL) }, Vec::new()),
    };

    let mut mac = match HmacSha256::new_from_slice(hmac_key) {
        Ok(m) => m,
        Err(_) => return (unsafe { sxg_guard_status(SXG_ERR_MAC_FAIL) }, Vec::new()),
    };
    mac.update(sig_base.as_bytes());
    if mac.verify_slice(&sig_bytes).is_err() {
        return (unsafe { sxg_guard_status(SXG_ERR_MAC_FAIL) }, Vec::new());
    }

    (unsafe { sxg_guard_status(SXG_OK) }, sig_base.into_bytes())
}
