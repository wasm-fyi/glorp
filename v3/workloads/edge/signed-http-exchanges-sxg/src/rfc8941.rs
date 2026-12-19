use base64::engine::general_purpose::STANDARD as B64_STD;
use base64::Engine as _;

#[derive(Clone, Debug)]
pub struct ComponentId {
    pub name: String,
    pub param_sf: bool,
    pub param_bs: bool,
    pub param_req: bool,
    pub query_param_name: Option<String>,
}

#[derive(Clone, Debug)]
pub struct SigInputParams {
    pub label: String,
    pub components: Vec<ComponentId>,
    pub raw_inner_list_and_params: String,
    pub created: Option<u64>,
    pub expires: Option<u64>,
    pub keyid: Option<String>,
    pub alg: Option<String>,
}

pub fn parse_sf_byte_sequence(val: &str, expected_label: &str) -> Option<Vec<u8>> {
    // Format: sig1=:<base64>: (possibly comma-separated dictionary members)
    for member in val.split(',') {
        let m = member.trim();
        let (lbl, rest) = m.split_once('=')?;
        if lbl.trim() == expected_label {
            let r = rest.trim();
            if r.starts_with(':') && r.ends_with(':') && r.len() >= 2 {
                let b64 = &r[1..r.len() - 1];
                return B64_STD.decode(b64.as_bytes()).ok();
            }
        }
    }
    None
}

pub fn encode_sf_byte_sequence(label: &str, bytes: &[u8]) -> String {
    let b64 = B64_STD.encode(bytes);
    format!("{}=:{}:", label, b64)
}

pub fn parse_signature_input(header_val: &str, target_label: &str) -> Option<SigInputParams> {
    let trimmed = header_val.trim();
    let eq_pos = trimmed.find('=')?;
    let label = trimmed[..eq_pos].trim().to_string();
    if label != target_label {
        return None;
    }
    let after_eq = trimmed[eq_pos + 1..].trim();
    if !after_eq.starts_with('(') {
        return None;
    }
    let close_paren = after_eq.find(')')?;
    let inner = &after_eq[1..close_paren];
    let params_str = &after_eq[close_paren + 1..];

    let mut components = Vec::new();
    let mut rest = inner.trim();
    while !rest.is_empty() {
        if !rest.starts_with('"') {
            return None;
        }
        let end_q = rest[1..].find('"')?;
        let name = rest[1..1 + end_q].to_string();
        rest = &rest[1 + end_q + 1..];

        let mut param_sf = false;
        let mut param_bs = false;
        let mut param_req = false;
        let mut query_param_name = None;

        while rest.starts_with(';') {
            rest = &rest[1..];
            let next_delim = rest.find(|c: char| c == ' ' || c == '\t' || c == ';').unwrap_or(rest.len());
            let tok = &rest[..next_delim];
            if tok == "sf" {
                param_sf = true;
                rest = &rest[next_delim..];
            } else if tok == "bs" {
                param_bs = true;
                rest = &rest[next_delim..];
            } else if tok == "req" {
                param_req = true;
                rest = &rest[next_delim..];
            } else if let Some(after_name) = tok.strip_prefix("name=\"") {
                let qend = after_name.find('"')?;
                query_param_name = Some(after_name[..qend].to_string());
                let consumed = "name=\"".len() + qend + 1;
                rest = &rest[consumed..];
            } else {
                rest = &rest[next_delim..];
            }
        }
        rest = rest.trim_start();
        components.push(ComponentId {
            name,
            param_sf,
            param_bs,
            param_req,
            query_param_name,
        });
    }

    let mut created = None;
    let mut expires = None;
    let mut keyid = None;
    let mut alg = None;

    for part in params_str.split(';') {
        let p = part.trim();
        if p.is_empty() {
            continue;
        }
        if let Some((k, v)) = p.split_once('=') {
            let k = k.trim();
            let v = v.trim();
            let unquoted = if v.starts_with('"') && v.ends_with('"') && v.len() >= 2 {
                &v[1..v.len() - 1]
            } else {
                v
            };
            match k {
                "created" => created = unquoted.parse::<u64>().ok(),
                "expires" => expires = unquoted.parse::<u64>().ok(),
                "keyid" => keyid = Some(unquoted.to_string()),
                "alg" => alg = Some(unquoted.to_string()),
                _ => {}
            }
        }
    }

    Some(SigInputParams {
        label,
        components,
        raw_inner_list_and_params: after_eq.to_string(),
        created,
        expires,
        keyid,
        alg,
    })
}
