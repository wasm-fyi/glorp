fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn fnv1a_str(h : UInt64, s : String) -> UInt64 {
  let mut x = h
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_uint64()
    x = (x ^ (c & 0xFFUL)) * 1099511628211UL
    x = (x ^ ((c >> 8) & 0xFFUL)) * 1099511628211UL
  }
  x
}

fn hash_json_tree(h_in : UInt64, v : Json) -> UInt64 {
  let mut h = h_in
  match v {
    Null => fnv1a_u64(h, 0x11UL)
    True => fnv1a_u64(h, 0x22UL)
    False => fnv1a_u64(h, 0x33UL)
    Number(n, ..) => {
      h = fnv1a_u64(h, 0x44UL)
      fnv1a_u64(h, n.reinterpret_as_uint64())
    }
    String(s) => {
      h = fnv1a_u64(h, 0x55UL)
      fnv1a_str(h, s)
    }
    Array(arr) => {
      h = fnv1a_u64(h, 0x66UL)
      h = fnv1a_u64(h, arr.length().to_uint64())
      for i = 0; i < arr.length(); i = i + 1 {
        h = hash_json_tree(h, arr[i])
      }
      h
    }
    Object(obj) => {
      h = fnv1a_u64(h, 0x77UL)
      let keys : Array[String] = []
      obj.each(fn(k, _val) { keys.push(k) })
      keys.sort()
      h = fnv1a_u64(h, keys.length().to_uint64())
      for i = 0; i < keys.length(); i = i + 1 {
        let k = keys[i]
        h = fnv1a_str(h, k)
        match obj.get(k) {
          Some(val) => h = hash_json_tree(h, val)
          None => ()
        }
      }
      h
    }
  }
}

fn parse_doc(s : String) -> Json? {
  try Some(@json.parse(s)) catch { _ => None }
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  let initial_str =
    #|{
    #|  "cluster": "edge-prod-us",
    #|  "version": 12,
    #|  "features": { "http3": true, "early_hints": false, "brotli": true },
    #|  "routes": [
    #|    { "id": "api", "prefix": "/api/v1", "timeout_ms": 1500, "tags": ["auth", "ratelimit"] },
    #|    { "id": "static", "prefix": "/assets", "timeout_ms": 400, "tags": ["cdn", "immutable"] },
    #|    { "id": "legacy", "prefix": "/old", "timeout_ms": 5000, "tags": ["deprecated"] }
    #|  ],
    #|  "limits": { "rps": 10000, "burst": 2000, "a/b~c": "tilde-slash" }
    #|}

  // Valid transactional patch exercising test, replace, add (including /- append), remove, move, copy, and ~0/~1 RFC 6901 escapes
  let valid_patch_1 =
    #|{
    #|  "ops": [
    #|    { "op": "test", "path": "/version", "value": 12 },
    #|    { "op": "test", "path": "/limits/a~1b~0c", "value": "tilde-slash" },
    #|    { "op": "replace", "path": "/version", "value": 13 },
    #|    { "op": "replace", "path": "/features/early_hints", "value": true },
    #|    { "op": "add", "path": "/routes/0/tags/-", "value": "waf-v2" },
    #|    { "op": "add", "path": "/routes/1/cache_ttl", "value": 86400 },
    #|    { "op": "copy", "from": "/routes/0/tags", "path": "/routes/1/inherited_tags" },
    #|    { "op": "move", "from": "/routes/2", "path": "/archived_route" },
    #|    { "op": "remove", "path": "/limits/burst" },
    #|    { "op": "add", "path": "/limits/max_conn", "value": 65536 }
    #|  ]
    #|}

  // Failing atomic patch: first 4 mutations succeed, 5th fails `test` -> entire journal MUST roll back!
  let failing_patch =
    #|[
    #|  { "op": "replace", "path": "/version", "value": 999 },
    #|  { "op": "add", "path": "/routes/0/tags/0", "value": "poison" },
    #|  { "op": "remove", "path": "/features/http3" },
    #|  { "op": "add", "path": "/canary", "value": { "enabled": true } },
    #|  { "op": "test", "path": "/cluster", "value": "wrong-cluster" }
    #|]

  // Second failing patch: illegal move into own descendant (RFC 6902 Section 4.4)
  let self_descendant_patch =
    #|[
    #|  { "op": "replace", "path": "/version", "value": 777 },
    #|  { "op": "move", "from": "/limits", "path": "/limits/nested" }
    #|]

  // Second valid patch: array insertions, removals, root-level additions, and self-move
  let valid_patch_2 =
    #|[
    #|  { "op": "test", "path": "/version", "value": 13 },
    #|  { "op": "add", "path": "/routes/0", "value": { "id": "graphql", "prefix": "/gql", "timeout_ms": 900, "tags": ["schema"] } },
    #|  { "op": "move", "from": "/archived_route/tags/0", "path": "/routes/0/tags/-" },
    #|  { "op": "remove", "path": "/archived_route" },
    #|  { "op": "move", "from": "/limits/rps", "path": "/limits/rps" },
    #|  { "op": "replace", "path": "/routes/2/timeout_ms", "value": 350 }
    #|]

  let patch1_arr = match parse_doc(valid_patch_1) {
    Some(Object(m)) =>
      match m.get("ops") {
        Some(a) => a
        None => return 0xDEAD0001UL
      }
    _ => return 0xDEAD0002UL
  }
  let fail_arr = match parse_doc(failing_patch) {
    Some(a) => a
    None => return 0xDEAD0003UL
  }
  let desc_arr = match parse_doc(self_descendant_patch) {
    Some(a) => a
    None => return 0xDEAD0004UL
  }
  let patch2_arr = match parse_doc(valid_patch_2) {
    Some(a) => a
    None => return 0xDEAD0005UL
  }

  for round = 0; round < 16; round = round + 1 {
    let doc0 = match parse_doc(initial_str) {
      Some(d) => d
      None => return 0xDEAD0006UL
    }
    let res1 = apply_json_patch(doc0, patch1_arr)
    if !res1.ok || res1.ops_executed != 10 {
      return 0xDEAD0007UL
    }
    let pre_fail_hash = hash_json_tree(14695981039346656037UL, res1.doc)

    // Execute failing patch 1 and assert atomic rollback restores exact pre_fail_hash
    let res_fail = apply_json_patch(res1.doc, fail_arr)
    if res_fail.ok || res_fail.rollbacks == 0 {
      return 0xDEAD0008UL
    }
    let post_fail_hash = hash_json_tree(14695981039346656037UL, res_fail.doc)
    if post_fail_hash != pre_fail_hash {
      return 0xDEAD0009UL
    }

    // Execute failing patch 2 (move into descendant) and assert rollback
    let res_desc = apply_json_patch(res_fail.doc, desc_arr)
    if res_desc.ok || res_desc.rollbacks == 0 {
      return 0xDEAD000AUL
    }
    let post_desc_hash = hash_json_tree(14695981039346656037UL, res_desc.doc)
    if post_desc_hash != pre_fail_hash {
      return 0xDEAD000BUL
    }

    // Execute valid patch 2
    let res2 = apply_json_patch(res_desc.doc, patch2_arr)
    if !res2.ok || res2.ops_executed != 6 {
      return 0xDEAD000CUL
    }

    h = fnv1a_u64(h, res1.ops_executed.to_uint64())
    h = fnv1a_u64(h, res_fail.rollbacks.to_uint64())
    h = fnv1a_u64(h, res_desc.rollbacks.to_uint64())
    h = fnv1a_u64(h, res2.ops_executed.to_uint64())
    h = hash_json_tree(h, res2.doc)
  }

  h
}
