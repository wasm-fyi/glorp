// WasmGC JWK Set (kid/kty/alg) Key-Ring Parser, Grace-Period LRU Cache & Rotator

pub suberror JwkError {
  InvalidJson(String)
  MissingField(String)
  InvalidKty(String)
  BadBase64Url(String)
  AlgMismatch(String)
  WindowExpired(String)
  UnknownKid(String)
}

pub enum JwkMaterial {
  EcP256(Bytes, Bytes)
  EcP384(Bytes, Bytes)
  OkpEd25519(Bytes)
  RsaModExp(Bytes, Bytes)
}

pub struct JwkEntry {
  kid : String
  kty : String
  alg : String
  use_tag : String
  not_before : Int64
  expires_at : Int64
  rotated_from : String
  material : JwkMaterial
  fingerprint : UInt64
  mut last_used_seq : Int64
  mut hits : Int
}

pub struct KeyRingCache {
  capacity : Int
  grace_window : Int64
  entries : Map[String, JwkEntry]
  lru_kids : Array[String]
  mut seq : Int64
  mut evictions : Int
  mut grace_hits : Int
  mut rejected : Int
}

fn mix64(x : UInt64) -> UInt64 {
  let mut z = x
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn hash_bytes(bs : Bytes) -> UInt64 {
  let mut h = 0xcbf29ce484222325UL
  for i = 0; i < bs.length(); i = i + 1 {
    h = (h ^ bs[i].to_uint64()) * 0x100000001b3UL
  }
  h
}

fn hash_str(s : String) -> UInt64 {
  let mut h = 0xcbf29ce484222325UL
  for i = 0; i < s.length(); i = i + 1 {
    h = (h ^ s[i].to_int().to_uint64()) * 0x100000001b3UL
  }
  h
}

fn b64url_val(c : Int) -> Int {
  if c >= 65 && c <= 90 { // 'A'..'Z'
    c - 65
  } else if c >= 97 && c <= 122 { // 'a'..'z'
    c - 97 + 26
  } else if c >= 48 && c <= 57 { // '0'..'9'
    c - 48 + 52
  } else if c == 45 { // '-'
    62
  } else if c == 95 { // '_'
    63
  } else {
    -1
  }
}

pub fn decode_base64url(s : String) -> Bytes raise JwkError {
  let n = s.length()
  let rem = n % 4
  if n == 0 || rem == 1 {
    raise BadBase64Url("invalid base64url length")
  }
  let buf = Buffer(capacity=(n * 3) / 4 + 2)
  let mut i = 0
  while i + 4 <= n {
    let a = b64url_val(s[i].to_int())
    let b = b64url_val(s[i + 1].to_int())
    let c = b64url_val(s[i + 2].to_int())
    let d = b64url_val(s[i + 3].to_int())
    if a < 0 || b < 0 || c < 0 || d < 0 {
      raise BadBase64Url("invalid base64url char")
    }
    let v = (a << 18) | (b << 12) | (c << 6) | d
    buf.write_byte(((v >> 16) & 0xff).to_byte())
    buf.write_byte(((v >> 8) & 0xff).to_byte())
    buf.write_byte((v & 0xff).to_byte())
    i = i + 4
  }
  if rem == 2 {
    let a = b64url_val(s[i].to_int())
    let b = b64url_val(s[i + 1].to_int())
    if a < 0 || b < 0 {
      raise BadBase64Url("invalid base64url tail")
    }
    let v = (a << 6) | b
    buf.write_byte(((v >> 4) & 0xff).to_byte())
  } else if rem == 3 {
    let a = b64url_val(s[i].to_int())
    let b = b64url_val(s[i + 1].to_int())
    let c = b64url_val(s[i + 2].to_int())
    if a < 0 || b < 0 || c < 0 {
      raise BadBase64Url("invalid base64url tail")
    }
    let v = (a << 12) | (b << 6) | c
    buf.write_byte(((v >> 10) & 0xff).to_byte())
    buf.write_byte(((v >> 2) & 0xff).to_byte())
  }
  buf.to_bytes()
}

fn get_req_str(obj : Map[String, Json], key : String) -> String raise JwkError {
  match obj.get(key) {
    Some(String(v)) => v
    _ => raise MissingField(key)
  }
}

fn get_opt_str(obj : Map[String, Json], key : String, def : String) -> String {
  match obj.get(key) {
    Some(String(v)) => v
    _ => def
  }
}

fn get_opt_i64(obj : Map[String, Json], key : String, def : Int64) -> Int64 {
  match obj.get(key) {
    Some(Number(v, ..)) => v.to_int64()
    _ => def
  }
}

fn parse_jwk_obj(obj : Map[String, Json]) -> JwkEntry raise JwkError {
  let kid = get_req_str(obj, "kid")
  let kty = get_req_str(obj, "kty")
  let alg = get_req_str(obj, "alg")
  let use_tag = get_opt_str(obj, "use", "sig")
  let nbf = get_opt_i64(obj, "nbf", 0L)
  let exp = get_opt_i64(obj, "exp", 9999999999L)
  let rotated_from = get_opt_str(obj, "rotated_from", "")

  let material = match kty {
    "EC" => {
      let crv = get_req_str(obj, "crv")
      let x = decode_base64url(get_req_str(obj, "x"))
      let y = decode_base64url(get_req_str(obj, "y"))
      match crv {
        "P-256" => {
          if alg != "ES256" || x.length() != 32 || y.length() != 32 {
            raise AlgMismatch(kid)
          }
          EcP256(x, y)
        }
        "P-384" => {
          if alg != "ES384" || x.length() != 48 || y.length() != 48 {
            raise AlgMismatch(kid)
          }
          EcP384(x, y)
        }
        _ => raise InvalidKty(crv)
      }
    }
    "OKP" => {
      let crv = get_req_str(obj, "crv")
      let x = decode_base64url(get_req_str(obj, "x"))
      if crv != "Ed25519" || alg != "EdDSA" || x.length() != 32 {
        raise AlgMismatch(kid)
      }
      OkpEd25519(x)
    }
    "RSA" => {
      let n = decode_base64url(get_req_str(obj, "n"))
      let e = decode_base64url(get_req_str(obj, "e"))
      if (alg != "RS256" && alg != "PS256") || n.length() < 16 || e.length() < 1 {
        raise AlgMismatch(kid)
      }
      RsaModExp(n, e)
    }
    _ => raise InvalidKty(kty)
  }

  let mat_hash = match material {
    EcP256(x, y) => mix64(hash_bytes(x) ^ hash_bytes(y))
    EcP384(x, y) => mix64(hash_bytes(x) ^ (hash_bytes(y) * 0x9e3779b97f4a7c15UL))
    OkpEd25519(x) => mix64(hash_bytes(x) ^ 0x517cc1b727220a95UL)
    RsaModExp(n, e) => mix64(hash_bytes(n) ^ hash_bytes(e))
  }
  let fp = mix64(hash_str(kid) ^ hash_str(alg) ^ mat_hash)

  {
    kid,
    kty,
    alg,
    use_tag,
    not_before: nbf,
    expires_at: exp,
    rotated_from,
    material,
    fingerprint: fp,
    last_used_seq: 0L,
    hits: 0,
  }
}

pub fn KeyRingCache::new(capacity : Int, grace_window : Int64) -> KeyRingCache {
  {
    capacity,
    grace_window,
    entries: {},
    lru_kids: Array(capacity=capacity + 2),
    seq: 0L,
    evictions: 0,
    grace_hits: 0,
    rejected: 0,
  }
}

fn touch_lru(cache : KeyRingCache, kid : String) -> Unit {
  let mut idx = -1
  for i = 0; i < cache.lru_kids.length(); i = i + 1 {
    if cache.lru_kids[i] == kid {
      idx = i
      break
    }
  }
  if idx >= 0 {
    for i = idx; i + 1 < cache.lru_kids.length(); i = i + 1 {
      cache.lru_kids[i] = cache.lru_kids[i + 1]
    }
    cache.lru_kids[cache.lru_kids.length() - 1] = kid
  } else {
    cache.lru_kids.push(kid)
  }
}

fn evict_one(cache : KeyRingCache, now : Int64) -> Unit {
  if cache.lru_kids.length() == 0 {
    return
  }
  // Prefer evicting an expired-past-grace entry from oldest LRU slot first
  let mut victim_idx = 0
  for i = 0; i < cache.lru_kids.length(); i = i + 1 {
    let k = cache.lru_kids[i]
    match cache.entries.get(k) {
      Some(ent) => {
        if now > ent.expires_at + cache.grace_window {
          victim_idx = i
          break
        }
      }
      None => {
        victim_idx = i
        break
      }
    }
  }
  let victim_kid = cache.lru_kids[victim_idx]
  for i = victim_idx; i + 1 < cache.lru_kids.length(); i = i + 1 {
    cache.lru_kids[i] = cache.lru_kids[i + 1]
  }
  let _ = cache.lru_kids.pop()
  cache.entries.remove(victim_kid)
  cache.evictions = cache.evictions + 1
}

pub fn KeyRingCache::ingest_jwks(
  self : KeyRingCache,
  raw_json : String,
  now : Int64,
) -> Int {
  let parsed = try @json.parse(raw_json) catch {
    _ => {
      self.rejected = self.rejected + 1
      return 0
    }
  }
  let keys_arr = match parsed {
    Object(root) => {
      match root.get("keys") {
        Some(Array(arr)) => arr
        _ => {
          self.rejected = self.rejected + 1
          return 0
        }
      }
    }
    _ => {
      self.rejected = self.rejected + 1
      return 0
    }
  }

  let mut loaded = 0
  for i = 0; i < keys_arr.length(); i = i + 1 {
    match keys_arr[i] {
      Object(obj) => {
        try {
          let entry = parse_jwk_obj(obj)
          if now > entry.expires_at + self.grace_window {
            raise WindowExpired(entry.kid)
          }
          self.seq = self.seq + 1L
          entry.last_used_seq = self.seq
          if !self.entries.contains(entry.kid) && self.entries.length() >= self.capacity {
            evict_one(self, now)
          }
          self.entries.set(entry.kid, entry)
          touch_lru(self, entry.kid)
          loaded = loaded + 1
        } catch {
          _ => self.rejected = self.rejected + 1
        }
      }
      _ => self.rejected = self.rejected + 1
    }
  }
  loaded
}

pub fn KeyRingCache::verify_jwt_header(
  self : KeyRingCache,
  hdr_b64 : String,
  now : Int64,
) -> UInt64 raise JwkError {
  let hdr_bytes = decode_base64url(hdr_b64)
  let sb = StringBuilder(capacity=hdr_bytes.length())
  for i = 0; i < hdr_bytes.length(); i = i + 1 {
    sb.write_char(Int::unsafe_to_char(hdr_bytes[i].to_int()))
  }
  let hdr_str = sb.to_string()
  let parsed = try @json.parse(hdr_str) catch {
    _ => raise InvalidJson("bad jwt header json")
  }
  let obj = match parsed {
    Object(m) => m
    _ => raise InvalidJson("jwt header not object")
  }
  let kid = get_req_str(obj, "kid")
  let alg = get_req_str(obj, "alg")
  let entry = match self.entries.get(kid) {
    Some(e) => e
    None => raise UnknownKid(kid)
  }
  if entry.alg != alg {
    raise AlgMismatch(kid)
  }
  if now < entry.not_before {
    raise WindowExpired(kid)
  }
  if now > entry.expires_at {
    if now <= entry.expires_at + self.grace_window {
      self.grace_hits = self.grace_hits + 1
    } else {
      raise WindowExpired(kid)
    }
  }
  self.seq = self.seq + 1L
  entry.last_used_seq = self.seq
  entry.hits = entry.hits + 1
  touch_lru(self, kid)
  mix64(entry.fingerprint ^ now.reinterpret_as_uint64())
}
