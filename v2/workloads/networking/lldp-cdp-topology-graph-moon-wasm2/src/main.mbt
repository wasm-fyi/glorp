///|
/// IEEE 802.1AB LLDP + CDP v2 L2 Switch Topology Graph Benchmark

fn make_mac(idx : Int) -> Array[Byte] {
  [
    b'\x02',
    b'\x1a',
    b'\x2b',
    ((idx >> 8) & 0xff).to_byte(),
    (idx & 0xff).to_byte(),
    ((idx * 17 + 3) & 0xff).to_byte(),
  ]
}

///|
fn mac_str(idx : Int) -> String {
  let m = make_mac(idx)
  let hex = "0123456789abcdef"
  let sb = StringBuilder(capacity=18)
  for i = 0; i < 6; i = i + 1 {
    if i > 0 {
      sb.write_char(':')
    }
    let b = m[i].to_int()
    sb.write_char(Int::unsafe_to_char(hex[(b >> 4) & 0x0f].to_int()))
    sb.write_char(Int::unsafe_to_char(hex[b & 0x0f].to_int()))
  }
  sb.to_string()
}

///|
fn make_ip(idx : Int) -> Array[Byte] {
  [b'\x0a', b'\x64', ((idx / 200) & 0xff).to_byte(), ((idx % 200) + 1).to_byte()]
}

///|
fn simulate_fabric(epoch : Int) -> UInt64 {
  let g = TopologyGraph::new()

  // Register 2 spines (0..1), 4 aggregation switches (2..5), 8 access switches (6..13)
  for i = 0; i < 14; i = i + 1 {
    let cid = mac_str(i + 1)
    let name = if i < 2 {
      "spine-" + i.to_string()
    } else if i < 6 {
      "agg-" + (i - 2).to_string()
    } else {
      "acc-" + (i - 6).to_string()
    }
    let ip = "10.100.0." + (i + 1).to_string()
    let caps = if i < 2 { 0x14 } else { 0x04 } // Router+Bridge or Bridge
    g.register_local_switch(cid, name, ip, caps)
  }

  let link_bidir = fn(
    a_idx : Int,
    a_port : String,
    a_vlan : Int,
    b_idx : Int,
    b_port : String,
    b_vlan : Int,
    ttl : Int,
    now_sec : Int,
  ) {
    let a_cid = mac_str(a_idx + 1)
    let b_cid = mac_str(b_idx + 1)
    let a_name = if a_idx < 2 { "spine-" + a_idx.to_string() } else if a_idx < 6 { "agg-" + (a_idx - 2).to_string() } else { "acc-" + (a_idx - 6).to_string() }
    let b_name = if b_idx < 2 { "spine-" + b_idx.to_string() } else if b_idx < 6 { "agg-" + (b_idx - 2).to_string() } else { "acc-" + (b_idx - 6).to_string() }
    let fa = encode_lldp_frame(make_mac(b_idx + 1), b_port, ttl, b_name, 0x14, make_ip(b_idx + 1), b_vlan, "CORE-" + b_vlan.to_string(), 0)
    let fb = encode_lldp_frame(make_mac(a_idx + 1), a_port, ttl, a_name, 0x14, make_ip(a_idx + 1), a_vlan, "CORE-" + a_vlan.to_string(), 0)
    ignore(g.ingest_frame(a_cid, a_port, a_vlan, false, fa, now_sec))
    ignore(g.ingest_frame(b_cid, b_port, b_vlan, false, fb, now_sec))
  }

  // Spine-to-Agg full mesh at t=0
  for s = 0; s < 2; s = s + 1 {
    for a = 2; a < 6; a = a + 1 {
      link_bidir(
        s,
        "et-0/0/" + (a - 2).to_string(),
        10,
        a,
        "et-0/1/" + s.to_string(),
        10,
        120,
        0,
      )
    }
  }

  // Agg-to-Access dual-homed uplinks (inject a VLAN mismatch on one uplink depending on epoch)
  for acc = 6; acc < 14; acc = acc + 1 {
    let agg_p = 2 + (acc - 6) / 2
    let agg_s = 2 + (((acc - 6) / 2 + 1) % 4)
    let mismatch = if (acc + epoch) % 7 == 0 { 20 } else { 10 }
    link_bidir(agg_p, "ge-0/0/" + acc.to_string(), 10, acc, "ge-0/1/0", mismatch, 120, 0)
    link_bidir(agg_s, "ge-0/0/" + (acc + 10).to_string(), 10, acc, "ge-0/1/1", 10, 90, 0)
  }

  // Edge PoE devices (APs via LLDP 802.3 PoE + IP phones via CDP v2)
  for acc = 6; acc < 14; acc = acc + 1 {
    let acc_cid = mac_str(acc + 1)
    let ap_frame = encode_lldp_frame(
      make_mac(100 + acc),
      "eth0",
      120,
      "ap-floor-" + acc.to_string(),
      0x02,
      make_ip(100 + acc),
      100,
      "WLAN",
      4,
    )
    ignore(g.ingest_frame(acc_cid, "ge-0/0/1", 100, false, ap_frame, 0))

    let cdp_frame = encode_cdp_frame(
      "SEP00112233" + acc.to_string(),
      "Port 1",
      180,
      0x20,
      make_ip(150 + acc),
      200,
      15400,
    )
    ignore(g.ingest_frame(acc_cid, "ge-0/0/2", 200, true, cdp_frame, 0))
  }

  // Inject corrupted CDP checksum and truncated LLDPDU to verify defensive rejection
  let bad_cdp = encode_cdp_frame("bad-dev", "eth0", 60, 0x08, make_ip(200), 10, 0)
  bad_cdp[bad_cdp.length() - 1] = (bad_cdp[bad_cdp.length() - 1].to_int() ^ 0x55).to_byte()
  ignore(g.ingest_frame(mac_str(7), "ge-0/0/9", 10, true, bad_cdp, 10))
  ignore(g.ingest_frame(mac_str(7), "ge-0/0/10", 10, false, [b'\x02', b'\x07', b'\x04'], 10))

  let audit_t0 = g.audit_topology()

  // Simulate t=30: one spine link sends LLDP TTL=0 shutdown PDU
  let shutdown_pdu = encode_lldp_frame(
    make_mac(3),
    "et-0/1/0",
    0,
    "agg-0",
    0x04,
    make_ip(3),
    10,
    "CORE-10",
    0,
  )
  ignore(g.ingest_frame(mac_str(1), "et-0/0/0", 10, false, shutdown_pdu, 30))

  // Simulate t=95: secondary uplinks with TTL=90 expire unless refreshed
  ignore(g.expire_stale(95))
  let audit_t95 = g.audit_topology()

  let mut h = fnv1a_init()
  h = fnv1a_int(h, audit_t0.active_nodes)
  h = fnv1a_int(h, audit_t0.active_links)
  h = fnv1a_int(h, audit_t0.bidir_links)
  h = fnv1a_int(h, audit_t0.unidir_links)
  h = fnv1a_int(h, audit_t0.vlan_mismatches)
  h = fnv1a_int(h, audit_t0.total_poe_mw)
  h = fnv1a_int(h, audit_t0.reachable_from_root)
  h = fnv1a_u64(h, audit_t0.digest)
  h = fnv1a_int(h, audit_t95.active_links)
  h = fnv1a_int(h, audit_t95.bidir_links)
  h = fnv1a_int(h, audit_t95.unidir_links)
  h = fnv1a_int(h, audit_t95.reachable_from_root)
  h = fnv1a_u64(h, audit_t95.digest)
  h
}

///|
pub fn benchmark() -> UInt64 {
  let mut acc = fnv1a_init()
  for epoch = 0; epoch < 6; epoch = epoch + 1 {
    acc = fnv1a_u64(acc, simulate_fabric(epoch))
  }
  acc
}
