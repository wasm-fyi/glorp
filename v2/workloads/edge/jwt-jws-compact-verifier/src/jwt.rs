use crate::b64url_simd::{decode_base64url_simd, encode_base64url, B64Error};
use hmac::{Hmac, Mac};
use serde::{Deserialize, Serialize};
use sha2::Sha256;
use subtle::ConstantTimeEq;

type HmacSha256 = Hmac<Sha256>;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum JwtError {
    MalformedCompact,
    InvalidBase64(B64Error),
    InvalidHeaderJson,
    UnsupportedAlg,
    UnknownKeyId,
    InvalidSignatureLen,
    SignatureMismatch,
    InvalidClaimsJson,
    MissingExp,
    TokenExpired,
    TokenNotYetValid,
    IssuerMismatch,
    AudienceMismatch,
}

#[derive(Debug, PartialEq, Eq, Deserialize, Serialize)]
pub struct JwtHeader {
    pub alg: String,
    #[serde(default)]
    pub typ: Option<String>,
    #[serde(default)]
    pub kid: Option<String>,
}

#[derive(Debug, PartialEq, Eq, Deserialize, Serialize)]
#[serde(untagged)]
pub enum AudClaim {
    Single(String),
    Multiple(Vec<String>),
}

impl AudClaim {
    pub fn contains(&self, target: &str) -> bool {
        match self {
            AudClaim::Single(s) => s == target,
            AudClaim::Multiple(list) => list.iter().any(|s| s == target),
        }
    }
}

#[derive(Debug, PartialEq, Eq, Deserialize, Serialize)]
pub struct JwtClaims {
    #[serde(default)]
    pub iss: Option<String>,
    #[serde(default)]
    pub sub: Option<String>,
    #[serde(default)]
    pub aud: Option<AudClaim>,
    #[serde(default)]
    pub exp: Option<i64>,
    #[serde(default)]
    pub nbf: Option<i64>,
    #[serde(default)]
    pub iat: Option<i64>,
    #[serde(default)]
    pub jti: Option<String>,
    #[serde(default)]
    pub scope: Option<String>,
}

pub struct VerifyPolicy<'a> {
    pub now_unix: i64,
    pub leeway_sec: i64,
    pub expected_iss: &'a str,
    pub expected_aud: &'a str,
    pub require_exp: bool,
}

#[derive(Debug, PartialEq, Eq)]
pub struct VerifiedJwt {
    pub header: JwtHeader,
    pub claims: JwtClaims,
}

pub fn sign_jwt_hs256(header: &JwtHeader, claims: &JwtClaims, secret: &[u8]) -> String {
    let hdr_json = serde_json::to_vec(header).unwrap();
    let clm_json = serde_json::to_vec(claims).unwrap();
    let hdr_b64 = encode_base64url(&hdr_json);
    let clm_b64 = encode_base64url(&clm_json);
    let signing_input = format!("{}.{}", hdr_b64, clm_b64);

    let mut mac = HmacSha256::new_from_slice(secret).unwrap();
    mac.update(signing_input.as_bytes());
    let tag = mac.finalize().into_bytes();
    let sig_b64 = encode_base64url(&tag);
    format!("{}.{}", signing_input, sig_b64)
}

pub fn verify_jwt_hs256(
    token: &str,
    keyring: &[(&str, &[u8])],
    policy: &VerifyPolicy<'_>,
) -> Result<VerifiedJwt, JwtError> {
    let mut parts = token.split('.');
    let hdr_b64 = parts.next().ok_or(JwtError::MalformedCompact)?;
    let clm_b64 = parts.next().ok_or(JwtError::MalformedCompact)?;
    let sig_b64 = parts.next().ok_or(JwtError::MalformedCompact)?;
    if parts.next().is_some() || hdr_b64.is_empty() || clm_b64.is_empty() || sig_b64.is_empty() {
        return Err(JwtError::MalformedCompact);
    }

    let hdr_bytes = decode_base64url_simd(hdr_b64.as_bytes()).map_err(JwtError::InvalidBase64)?;
    let sig_bytes = decode_base64url_simd(sig_b64.as_bytes()).map_err(JwtError::InvalidBase64)?;
    let clm_bytes = decode_base64url_simd(clm_b64.as_bytes()).map_err(JwtError::InvalidBase64)?;

    let header: JwtHeader =
        serde_json::from_slice(&hdr_bytes).map_err(|_| JwtError::InvalidHeaderJson)?;
    if header.alg != "HS256" {
        return Err(JwtError::UnsupportedAlg);
    }
    if sig_bytes.len() != 32 {
        return Err(JwtError::InvalidSignatureLen);
    }

    let secret = match header.kid.as_deref() {
        Some(kid) => keyring
            .iter()
            .find(|(k, _)| *k == kid)
            .map(|(_, s)| *s)
            .ok_or(JwtError::UnknownKeyId)?,
        None => keyring.first().map(|(_, s)| *s).ok_or(JwtError::UnknownKeyId)?,
    };

    let signing_input_len = hdr_b64.len() + 1 + clm_b64.len();
    let mut mac = HmacSha256::new_from_slice(secret).map_err(|_| JwtError::UnknownKeyId)?;
    mac.update(&token.as_bytes()[..signing_input_len]);
    let expected_tag = mac.finalize().into_bytes();

    if expected_tag.as_slice().ct_eq(&sig_bytes).unwrap_u8() != 1 {
        return Err(JwtError::SignatureMismatch);
    }

    let claims: JwtClaims =
        serde_json::from_slice(&clm_bytes).map_err(|_| JwtError::InvalidClaimsJson)?;

    match claims.exp {
        Some(exp) => {
            if policy.now_unix >= exp + policy.leeway_sec {
                return Err(JwtError::TokenExpired);
            }
        }
        None => {
            if policy.require_exp {
                return Err(JwtError::MissingExp);
            }
        }
    }

    if let Some(nbf) = claims.nbf {
        if policy.now_unix + policy.leeway_sec < nbf {
            return Err(JwtError::TokenNotYetValid);
        }
    }

    match claims.iss.as_deref() {
        Some(iss) if iss == policy.expected_iss => {}
        _ => return Err(JwtError::IssuerMismatch),
    }

    match &claims.aud {
        Some(aud) if aud.contains(policy.expected_aud) => {}
        _ => return Err(JwtError::AudienceMismatch),
    }

    Ok(VerifiedJwt { header, claims })
}
