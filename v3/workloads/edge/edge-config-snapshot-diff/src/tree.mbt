// WasmGC hierarchical KV config tree, canonicalization, hashing, and PoP schema validator

pub enum CfgNode {
  CfgNull
  CfgBool(Bool)
  CfgNum(Double)
  CfgStr(String)
  CfgArr(Array[CfgNode])
  CfgObj(Array[(String, CfgNode)]) // sorted by key
}

pub fn from_json(v : Json) -> CfgNode {
  match v {
    Null => CfgNull
    True => CfgBool(true)
    False => CfgBool(false)
    Number(n, ..) => CfgNum(n)
    String(s) => CfgStr(s)
    Array(xs) => {
      let out : Array[CfgNode] = []
      for i = 0; i < xs.length(); i = i + 1 {
        out.push(from_json(xs[i]))
      }
      CfgArr(out)
    }
    Object(m) => {
      let keys : Array[String] = []
      m.each(fn(k, _v) { keys.push(k) })
      keys.sort()
      let entries : Array[(String, CfgNode)] = []
      for i = 0; i < keys.length(); i = i + 1 {
        let k = keys[i]
        match m.get(k) {
          Some(val) => entries.push((k, from_json(val)))
          None => ()
        }
      }
      CfgObj(entries)
    }
  }
}

pub fn parse_config_json(src : String) -> CfgNode {
  let parsed = try @json.parse(src) catch {
    _ => abort("invalid PoP config JSON")
  }
  from_json(parsed)
}

pub fn CfgNode::clone_node(self : CfgNode) -> CfgNode {
  match self {
    CfgNull => CfgNull
    CfgBool(b) => CfgBool(b)
    CfgNum(n) => CfgNum(n)
    CfgStr(s) => CfgStr(s)
    CfgArr(xs) => {
      let out : Array[CfgNode] = []
      for i = 0; i < xs.length(); i = i + 1 {
        out.push(xs[i].clone_node())
      }
      CfgArr(out)
    }
    CfgObj(entries) => {
      let out : Array[(String, CfgNode)] = []
      for i = 0; i < entries.length(); i = i + 1 {
        let (k, v) = entries[i]
        out.push((k, v.clone_node()))
      }
      CfgObj(out)
    }
  }
}

pub fn CfgNode::equals(self : CfgNode, other : CfgNode) -> Bool {
  match (self, other) {
    (CfgNull, CfgNull) => true
    (CfgBool(a), CfgBool(b)) => a == b
    (CfgNum(a), CfgNum(b)) => a == b
    (CfgStr(a), CfgStr(b)) => a == b
    (CfgArr(xs), CfgArr(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for i = 0; i < xs.length(); i = i + 1 {
        if !xs[i].equals(ys[i]) {
          return false
        }
      }
      true
    }
    (CfgObj(xs), CfgObj(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for i = 0; i < xs.length(); i = i + 1 {
        let (kx, vx) = xs[i]
        let (ky, vy) = ys[i]
        if kx != ky || !vx.equals(vy) {
          return false
        }
      }
      true
    }
    _ => false
  }
}

pub fn CfgNode::get_field(self : CfgNode, key : String) -> CfgNode? {
  match self {
    CfgObj(entries) => {
      // Binary search since entries are sorted by key
      let mut lo = 0
      let mut hi = entries.length()
      while lo < hi {
        let mid = lo + (hi - lo) / 2
        let (k, v) = entries[mid]
        if k == key {
          return Some(v)
        } else if k < key {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      None
    }
    _ => None
  }
}

pub fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 0x100000001b3UL
  x ^ (x >> 33)
}

pub fn hash_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for i = 0; i < s.length(); i = i + 1 {
    acc = mix64(acc, s[i].to_int().to_uint64())
  }
  acc
}

pub fn hash_tree(h : UInt64, node : CfgNode) -> UInt64 {
  match node {
    CfgNull => mix64(h, 0x11UL)
    CfgBool(b) => mix64(h, if b { 0x22UL } else { 0x23UL })
    CfgNum(n) => mix64(mix64(h, 0x33UL), n.reinterpret_as_uint64())
    CfgStr(s) => hash_str(mix64(h, 0x44UL), s)
    CfgArr(xs) => {
      let mut acc = mix64(mix64(h, 0x55UL), xs.length().to_uint64())
      for i = 0; i < xs.length(); i = i + 1 {
        acc = hash_tree(acc, xs[i])
      }
      acc
    }
    CfgObj(entries) => {
      let mut acc = mix64(mix64(h, 0x66UL), entries.length().to_uint64())
      for i = 0; i < entries.length(); i = i + 1 {
        let (k, v) = entries[i]
        acc = hash_str(acc, k)
        acc = hash_tree(acc, v)
      }
      acc
    }
  }
}

pub enum SchemaResult {
  Valid
  SchemaViolation(String)
}

pub fn validate_pop_schema(root : CfgNode) -> SchemaResult {
  match root.get_field("pop_id") {
    Some(CfgStr(s)) => if s == "" { return SchemaViolation("empty pop_id") }
    _ => return SchemaViolation("missing pop_id")
  }
  match root.get_field("version") {
    Some(CfgNum(v)) => if v < 1.0 { return SchemaViolation("version < 1") }
    _ => return SchemaViolation("missing version")
  }
  match root.get_field("bgp") {
    Some(bgp) =>
      match bgp.get_field("asn") {
        Some(CfgNum(asn)) => if asn <= 0.0 || asn > 4294967295.0 { return SchemaViolation("invalid bgp.asn") }
        _ => return SchemaViolation("missing bgp.asn")
      }
    _ => return SchemaViolation("missing bgp")
  }
  match root.get_field("tls") {
    Some(tls) =>
      match tls.get_field("min_version") {
        Some(CfgStr(v)) =>
          if v != "1.2" && v != "1.3" {
            return SchemaViolation("unsupported tls.min_version: " + v)
          }
        _ => return SchemaViolation("missing tls.min_version")
      }
    _ => return SchemaViolation("missing tls")
  }
  match root.get_field("cache") {
    Some(cache) =>
      match cache.get_field("default_ttl") {
        Some(CfgNum(ttl)) =>
          if ttl < 0.0 || ttl > 31536000.0 {
            return SchemaViolation("cache.default_ttl out of range")
          }
        _ => return SchemaViolation("missing cache.default_ttl")
      }
    _ => return SchemaViolation("missing cache")
  }
  match root.get_field("rate_limits") {
    Some(rl) => {
      let rps = match rl.get_field("rps") {
        Some(CfgNum(n)) => n
        _ => return SchemaViolation("missing rate_limits.rps")
      }
      let burst = match rl.get_field("burst") {
        Some(CfgNum(n)) => n
        _ => return SchemaViolation("missing rate_limits.burst")
      }
      if rps <= 0.0 || burst < rps {
        return SchemaViolation("rate_limits.burst < rps")
      }
    }
    _ => return SchemaViolation("missing rate_limits")
  }
  match root.get_field("routing") {
    Some(routing) =>
      match routing.get_field("upstreams") {
        Some(CfgArr(ups)) => {
          if ups.length() == 0 {
            return SchemaViolation("empty routing.upstreams")
          }
          for i = 0; i < ups.length(); i = i + 1 {
            let u = ups[i]
            match u.get_field("weight") {
              Some(CfgNum(w)) => if w <= 0.0 { return SchemaViolation("upstream weight <= 0") }
              _ => return SchemaViolation("missing upstream weight")
            }
            match u.get_field("port") {
              Some(CfgNum(p)) => if p < 1.0 || p > 65535.0 { return SchemaViolation("upstream port out of range") }
              _ => return SchemaViolation("missing upstream port")
            }
          }
        }
        _ => return SchemaViolation("missing routing.upstreams")
      }
    _ => return SchemaViolation("missing routing")
  }
  Valid
}
