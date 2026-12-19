///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn hash_string(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for i = 0; i < s.length(); i = i + 1 {
    acc = fnv_mix(acc, s[i].to_int().to_uint64())
  }
  acc
}

///|
fn build_cyclic_service_graph() -> ServiceNode {
  let root_cfg : ConfigMap = {
    uid: 900,
    namespace: "global-defaults",
    keys: ["timeout_ms", "max_retries", "keepalive_sec"],
    vals: [250L, 3L, -1L],
    fallback: None,
  }
  // Self-referential fallback cycle in ConfigMap
  let edge_cfg : ConfigMap = {
    uid: 901,
    namespace: "edge-mesh",
    keys: ["burst_limit", "circuit_threshold"],
    vals: [1024L, -42L],
    fallback: Some(root_cfg),
  }
  root_cfg.fallback = Some(edge_cfg)

  let nodes : Array[ServiceNode] = []
  for i = 0; i < 20; i = i + 1 {
    let cfg = if i % 2 == 0 { Some(edge_cfg) } else { Some(root_cfg) }
    nodes.push({
      uid: 100 + i,
      name: "svc-mesh-node-" + i.to_string(),
      port: 8080 + i * 10,
      weight: ((i - 7) * 1031).to_int64(),
      config: cfg,
      edges: [],
    })
  }

  let mut edge_uid = 500
  for i = 0; i < 20; i = i + 1 {
    let next_idx = (i + 1) % 20 // Full cycle 0 -> 1 -> ... -> 19 -> 0
    let skip_idx = (i + 5) % 20 // Cross-mesh chord
    let back_idx = (i + 17) % 20 // Backward cycle edge
    nodes[i].edges.push({
      uid: edge_uid,
      label: "primary-rpc",
      latency_delta: (i * 3) - 12,
      target: Some(nodes[next_idx]),
    })
    edge_uid = edge_uid + 1
    nodes[i].edges.push({
      uid: edge_uid,
      label: "chord-replica",
      latency_delta: (i * 7) - 30,
      target: Some(nodes[skip_idx]),
    })
    edge_uid = edge_uid + 1
    if i % 3 == 0 {
      nodes[i].edges.push({
        uid: edge_uid,
        label: "feedback-cycle",
        latency_delta: -5,
        target: Some(nodes[back_idx]),
      })
      edge_uid = edge_uid + 1
    }
  }
  // Self-loop on node 0
  nodes[0].edges.push({
    uid: edge_uid,
    label: "self-healthcheck",
    latency_delta: 0,
    target: Some(nodes[0]),
  })

  nodes[0]
}

///|
fn digest_graph(
  node : ServiceNode,
  visited : @hashmap.HashMap[Int, Bool],
  acc : Ref[UInt64],
) -> Unit {
  if visited.contains(node.uid) {
    acc.val = fnv_mix(acc.val, node.uid.to_uint64() ^ 0xCAFEUL)
    return
  }
  visited.set(node.uid, true)
  acc.val = fnv_mix(acc.val, node.uid.to_uint64())
  acc.val = hash_string(acc.val, node.name)
  acc.val = fnv_mix(acc.val, node.port.to_uint64())
  acc.val = fnv_mix(acc.val, node.weight.reinterpret_as_uint64())

  match node.config {
    Some(c) => {
      acc.val = fnv_mix(acc.val, c.uid.to_uint64())
      acc.val = hash_string(acc.val, c.namespace)
      for i = 0; i < c.vals.length(); i = i + 1 {
        acc.val = fnv_mix(acc.val, c.vals[i].reinterpret_as_uint64())
      }
    }
    None => ()
  }

  for i = 0; i < node.edges.length(); i = i + 1 {
    let e = node.edges[i]
    acc.val = fnv_mix(acc.val, e.uid.to_uint64())
    acc.val = hash_string(acc.val, e.label)
    acc.val = fnv_mix(acc.val, e.latency_delta.to_uint64())
    match e.target {
      Some(t) => digest_graph(t, visited, acc)
      None => ()
    }
  }
}

///|
pub fn benchmark() -> UInt64 {
  let root = build_cyclic_service_graph()
  let enc = KryoEncoder::new()
  enc.write_object_or_null(Some(Node(root)))
  let wire = enc.out.to_bytes()

  let dec = KryoDecoder::new(wire)
  let decoded_root = match dec.read_object_or_null() {
    Some(Node(n)) => n
    _ => return 0xBAD10001UL
  }

  // Verify self-loop identity preservation on decoded root
  let last_edge = decoded_root.edges[decoded_root.edges.length() - 1]
  match last_edge.target {
    Some(t) => if !physical_equal(t, decoded_root) { return 0xBAD10002UL }
    None => return 0xBAD10003UL
  }

  // Verify shared ConfigMap cycle identity preservation
  match decoded_root.config {
    Some(c0) => match c0.fallback {
      Some(c1) => match c1.fallback {
        Some(c2) => if !physical_equal(c2, c0) { return 0xBAD10004UL }
        None => return 0xBAD10005UL
      }
      None => return 0xBAD10006UL
    }
    None => return 0xBAD10007UL
  }

  let orig_acc : Ref[UInt64] = { val: 14695981039346656037UL }
  let dec_acc : Ref[UInt64] = { val: 14695981039346656037UL }
  digest_graph(root, @hashmap.HashMap::new(), orig_acc)
  digest_graph(decoded_root, @hashmap.HashMap::new(), dec_acc)

  if orig_acc.val != dec_acc.val {
    return 0xBAD10008UL
  }

  let mut h = 14695981039346656037UL
  h = fnv_mix(h, wire.length().to_uint64())
  for i = 0; i < wire.length(); i = i + 1 {
    h = fnv_mix(h, wire[i].to_int().to_uint64())
  }
  h = fnv_mix(h, enc.backptr_hits.to_uint64())
  h = fnv_mix(h, dec_acc.val)
  h
}
