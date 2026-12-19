pub struct KexInit {
  cookie : Array[Byte]
  kex_algorithms : Array[Array[Byte]]
  host_key_algorithms : Array[Array[Byte]]
  enc_c2s : Array[Array[Byte]]
  enc_s2c : Array[Array[Byte]]
  mac_c2s : Array[Array[Byte]]
  mac_s2c : Array[Array[Byte]]
  comp_c2s : Array[Array[Byte]]
  comp_s2c : Array[Array[Byte]]
  lang_c2s : Array[Array[Byte]]
  lang_s2c : Array[Array[Byte]]
  first_kex_packet_follows : Bool
  reserved : UInt
}

pub struct NegotiatedSuite {
  kex : Array[Byte]
  host_key : Array[Byte]
  enc_c2s : Array[Byte]
  enc_s2c : Array[Byte]
  mac_c2s : Array[Byte]
  mac_s2c : Array[Byte]
  comp_c2s : Array[Byte]
  comp_s2c : Array[Byte]
  ext_info_requested : Bool
  kex_strict : Bool
  guess_valid : Bool
}

fn split_name_list(raw : Array[Byte]) -> Array[Array[Byte]] {
  let out : Array[Array[Byte]] = []
  let n = raw.length()
  if n == 0 {
    return out
  }
  let mut start = 0
  for i = 0; i <= n; i = i + 1 {
    if i == n || raw[i] == b',' {
      if i > start {
        let item : Array[Byte] = Array(capacity=i - start)
        for j = start; j < i; j = j + 1 {
          item.push(raw[j])
        }
        out.push(item)
      }
      start = i + 1
    }
  }
  out
}

fn bytes_eq(a : Array[Byte], b : Array[Byte]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

fn bytes_eq_ascii(a : Array[Byte], s : String) -> Bool {
  if a.length() != s.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i].to_int() != s[i].to_int() {
      return false
    }
  }
  true
}

fn list_contains_ascii(list : Array[Array[Byte]], s : String) -> Bool {
  for i = 0; i < list.length(); i = i + 1 {
    if bytes_eq_ascii(list[i], s) {
      return true
    }
  }
  false
}

fn intersect_first(client : Array[Array[Byte]], server : Array[Array[Byte]]) -> Array[Byte]? {
  for i = 0; i < client.length(); i = i + 1 {
    let c = client[i]
    for j = 0; j < server.length(); j = j + 1 {
      if bytes_eq(c, server[j]) {
        return Some(c)
      }
    }
  }
  None
}

pub fn parse_kexinit(buf : Array[Byte], start : Int, end : Int) -> KexInit? {
  let cur = ByteCursor::new(buf, start, end)
  match cur.read_u8() {
    Some(20) => ()
    _ => return None
  }
  let cookie = match cur.read_bytes(16) {
    Some(c) => c
    None => return None
  }
  let lists : Array[Array[Array[Byte]]] = Array(capacity=10)
  for _i = 0; _i < 10; _i = _i + 1 {
    match cur.read_ssh_string() {
      Some(raw) => lists.push(split_name_list(raw))
      None => return None
    }
  }
  let first_follows = match cur.read_u8() {
    Some(v) => v != 0
    None => return None
  }
  let reserved = match cur.read_u32() {
    Some(r) => r
    None => return None
  }
  Some({
    cookie,
    kex_algorithms: lists[0],
    host_key_algorithms: lists[1],
    enc_c2s: lists[2],
    enc_s2c: lists[3],
    mac_c2s: lists[4],
    mac_s2c: lists[5],
    comp_c2s: lists[6],
    comp_s2c: lists[7],
    lang_c2s: lists[8],
    lang_s2c: lists[9],
    first_kex_packet_follows: first_follows,
    reserved,
  })
}

pub fn negotiate_kexinit(client : KexInit, server : KexInit) -> NegotiatedSuite? {
  let kex = match intersect_first(client.kex_algorithms, server.kex_algorithms) {
    Some(v) => v
    None => return None
  }
  let host_key = match intersect_first(client.host_key_algorithms, server.host_key_algorithms) {
    Some(v) => v
    None => return None
  }
  let enc_c2s = match intersect_first(client.enc_c2s, server.enc_c2s) {
    Some(v) => v
    None => return None
  }
  let enc_s2c = match intersect_first(client.enc_s2c, server.enc_s2c) {
    Some(v) => v
    None => return None
  }
  let mac_c2s = match intersect_first(client.mac_c2s, server.mac_c2s) {
    Some(v) => v
    None => return None
  }
  let mac_s2c = match intersect_first(client.mac_s2c, server.mac_s2c) {
    Some(v) => v
    None => return None
  }
  let comp_c2s = match intersect_first(client.comp_c2s, server.comp_c2s) {
    Some(v) => v
    None => return None
  }
  let comp_s2c = match intersect_first(client.comp_s2c, server.comp_s2c) {
    Some(v) => v
    None => return None
  }

  let ext_info_requested = list_contains_ascii(client.kex_algorithms, "ext-info-c")
  let kex_strict = list_contains_ascii(client.kex_algorithms, "kex-strict-c-v00@openssh.com") &&
                   list_contains_ascii(server.kex_algorithms, "kex-strict-s-v00@openssh.com")

  let mut guess_valid = true
  if client.first_kex_packet_follows {
    if client.kex_algorithms.length() == 0 || server.kex_algorithms.length() == 0 ||
       client.host_key_algorithms.length() == 0 || server.host_key_algorithms.length() == 0 {
      guess_valid = false
    } else {
      guess_valid = bytes_eq(client.kex_algorithms[0], server.kex_algorithms[0]) &&
                    bytes_eq(client.host_key_algorithms[0], server.host_key_algorithms[0])
    }
  }

  Some({
    kex,
    host_key,
    enc_c2s,
    enc_s2c,
    mac_c2s,
    mac_s2c,
    comp_c2s,
    comp_s2c,
    ext_info_requested,
    kex_strict,
    guess_valid,
  })
}

pub fn hash_bytes(h : UInt64, data : Array[Byte]) -> UInt64 {
  let mut x = (h ^ data.length().to_uint64()) * 1099511628211UL
  for i = 0; i < data.length(); i = i + 1 {
    x = (x ^ data[i].to_uint64()) * 1099511628211UL
  }
  x
}
