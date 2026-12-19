// Embedded JWKS & JWT rotation test corpus

pub fn get_jwks_epoch1() -> String {
  let s =
    #|{
    #|  "keys": [
    #|    {
    #|      "kty": "EC",
    #|      "crv": "P-256",
    #|      "alg": "ES256",
    #|      "use": "sig",
    #|      "kid": "edge-ec-2026-01",
    #|      "nbf": 1700000000,
    #|      "exp": 1700003600,
    #|      "x": "f83OJ3D2xF1Bg8vub9tLe1gHMzV76e8Tus9uPHvRVEU",
    #|      "y": "x_FEzRu9m36HLN_tue659LNpXW6pCyStikYjKIWI5a0"
    #|    },
    #|    {
    #|      "kty": "EC",
    #|      "crv": "P-384",
    #|      "alg": "ES384",
    #|      "use": "sig",
    #|      "kid": "edge-ec384-2026-01",
    #|      "nbf": 1700000000,
    #|      "exp": 1700003600,
    #|      "x": "MKBCTNIcKUSDii11ySs3526iDZ8AiTo7Tu6KPAqv7D4g2hU6J8kL2mN3pQ4rS5tU",
    #|      "y": "4Etl6SRW2YiLUrN5vfvVHuhp7x8PxltmWWlbbM4IFyM0a1b2c3d4e5f6g7h8i9j0"
    #|    },
    #|    {
    #|      "kty": "OKP",
    #|      "crv": "Ed25519",
    #|      "alg": "EdDSA",
    #|      "use": "sig",
    #|      "kid": "edge-ed-2026-01",
    #|      "nbf": 1700000000,
    #|      "exp": 1700003600,
    #|      "x": "11qYAYKxCrfVS_7TyWQHOg7hcvPapiMlrwIaaPcHURo"
    #|    },
    #|    {
    #|      "kty": "RSA",
    #|      "alg": "RS256",
    #|      "use": "sig",
    #|      "kid": "edge-rsa-2026-01",
    #|      "nbf": 1700000000,
    #|      "exp": 1700003600,
    #|      "n": "ofgWCuLjybRlzo0tZWJjNiuSfb4p4fAkd_wWJcyQoTbji9k0l8W26mPddxHmfHQp-Vaw-4qPCJrcS2mJPMEzP1Pt0Bm4d4QlL-yRT-SFd2lZS-pCgNMsD1W_YpRPEwOWvG6b32690r2jZ47soM09wABCDE1234567890abcd",
    #|      "e": "AQAB"
    #|    },
    #|    {
    #|      "kty": "EC",
    #|      "crv": "P-256",
    #|      "alg": "RS256",
    #|      "kid": "bad-alg-mismatch",
    #|      "x": "f83OJ3D2xF1Bg8vub9tLe1gHMzV76e8Tus9uPHvRVEU",
    #|      "y": "x_FEzRu9m36HLN_tue659LNpXW6pCyStikYjKIWI5a0"
    #|    }
    #|  ]
    #|}
  s
}

pub fn get_jwks_epoch2() -> String {
  let s =
    #|{
    #|  "keys": [
    #|    {
    #|      "kty": "EC",
    #|      "crv": "P-256",
    #|      "alg": "ES256",
    #|      "use": "sig",
    #|      "kid": "edge-ec-2026-02",
    #|      "rotated_from": "edge-ec-2026-01",
    #|      "nbf": 1700003300,
    #|      "exp": 1700007200,
    #|      "x": "Wnj7XE-3r2d2v_u3gS2Z_X1f0k9l8m7n6o5p4q3r2s1",
    #|      "y": "A1B2C3D4E5F6G7H8I9J0K1L2M3N4O5P6Q7R8S9T0U1V"
    #|    },
    #|    {
    #|      "kty": "OKP",
    #|      "crv": "Ed25519",
    #|      "alg": "EdDSA",
    #|      "use": "sig",
    #|      "kid": "edge-ed-2026-02",
    #|      "rotated_from": "edge-ed-2026-01",
    #|      "nbf": 1700003300,
    #|      "exp": 1700007200,
    #|      "x": "z9y8x7w6v5u4t3s2r1q0p9o8n7m6l5k4j3i2h1g0f9e"
    #|    },
    #|    {
    #|      "kty": "RSA",
    #|      "alg": "PS256",
    #|      "use": "sig",
    #|      "kid": "edge-rsa-2026-02",
    #|      "rotated_from": "edge-rsa-2026-01",
    #|      "nbf": 1700003300,
    #|      "exp": 1700007200,
    #|      "n": "xjlCRBqk4V5b6c7d8e9f0g1h2i3j4k5l6m7n8o9p0q1r2s3t4u5v6w7x8y9z0a1b2c3d4e5f6g7h8i9j0KLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_ABCDEFGHIJKLMNOPQRSTUVWX",
    #|      "e": "AQAB"
    #|    },
    #|    {
    #|      "kty": "EC",
    #|      "crv": "P-256",
    #|      "alg": "ES256",
    #|      "kid": "expired-key-old",
    #|      "nbf": 1699990000,
    #|      "exp": 1699995000,
    #|      "x": "f83OJ3D2xF1Bg8vub9tLe1gHMzV76e8Tus9uPHvRVEU",
    #|      "y": "x_FEzRu9m36HLN_tue659LNpXW6pCyStikYjKIWI5a0"
    #|    },
    #|    {
    #|      "kty": "oct",
    #|      "alg": "HS256",
    #|      "kid": "unsupported-symmetric"
    #|    }
    #|  ]
    #|}
  s
}

pub fn encode_base64url(s : String) -> String {
  let alpha = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
  let n = s.length()
  let sb = StringBuilder(capacity=(n * 4) / 3 + 4)
  let mut i = 0
  while i + 3 <= n {
    let b0 = s[i].to_int() & 0xff
    let b1 = s[i + 1].to_int() & 0xff
    let b2 = s[i + 2].to_int() & 0xff
    let v = (b0 << 16) | (b1 << 8) | b2
    sb.write_char(Int::unsafe_to_char(alpha[(v >> 18) & 63].to_int()))
    sb.write_char(Int::unsafe_to_char(alpha[(v >> 12) & 63].to_int()))
    sb.write_char(Int::unsafe_to_char(alpha[(v >> 6) & 63].to_int()))
    sb.write_char(Int::unsafe_to_char(alpha[v & 63].to_int()))
    i = i + 3
  }
  let rem = n - i
  if rem == 1 {
    let b0 = s[i].to_int() & 0xff
    sb.write_char(Int::unsafe_to_char(alpha[(b0 >> 2) & 63].to_int()))
    sb.write_char(Int::unsafe_to_char(alpha[(b0 << 4) & 63].to_int()))
  } else if rem == 2 {
    let b0 = s[i].to_int() & 0xff
    let b1 = s[i + 1].to_int() & 0xff
    let v = (b0 << 8) | b1
    sb.write_char(Int::unsafe_to_char(alpha[(v >> 10) & 63].to_int()))
    sb.write_char(Int::unsafe_to_char(alpha[(v >> 4) & 63].to_int()))
    sb.write_char(Int::unsafe_to_char(alpha[(v << 2) & 63].to_int()))
  }
  sb.to_string()
}
