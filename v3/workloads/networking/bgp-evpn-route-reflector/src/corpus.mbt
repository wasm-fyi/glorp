// ============================================================================
// EVPN Multi-Cluster Fabric Topology & Deterministic Update Generator
// ============================================================================

fn build_fabric_peers() -> Array[PeerConfig] {
  let peers : Array[PeerConfig] = []
  for i = 0; i < 16; i = i + 1 {
    let role = if i < 8 {
      RRClient
    } else if i < 12 {
      NonClient
    } else {
      EBGPPeer
    }
    let asn = if i < 12 { 65000 } else { 65100 + (i - 12) }
    let vrf_a = (65000U, 1001U)
    let vrf_b = (65000U, 1002U)
    let vrf_c = (65000U, 1003U)
    let rts = if i % 3 == 0 {
      [vrf_a, vrf_b]
    } else if i % 3 == 1 {
      [vrf_b, vrf_c]
    } else {
      [vrf_a, vrf_c]
    }
    peers.push({
      peer_id: i,
      bgp_id: 0x0A00_0101U + i.reinterpret_as_uint(),
      asn,
      role,
      igp_cost: 10U + ((i * 7) % 50).reinterpret_as_uint(),
      import_rts: rts,
      export_rts: rts,
    })
  }
  peers
}

fn evpn_outbound_policy(
  nlri : EvpnNlri,
  attrs : PathAttrSet,
  dst_peer : PeerConfig
) -> PolicyAction {
  match (nlri, dst_peer.role) {
    (Type5IpPrefix(_rd, _etag, _ip, plen, _gw, _vni), EBGPPeer) => {
      if plen > 28 {
        Deny // filter /29../32 host routes toward eBGP peers
      } else {
        Permit(attrs)
      }
    }
    _ => Permit(attrs)
  }
}

fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn run_evpn_workload() -> UInt64 {
  let peers = build_fabric_peers()
  let rr_bgp_id = 0x0A00_0001U
  let rr_cluster_id = 0xC0A8_0101U
  let rr = RouteReflector::new(rr_bgp_id, rr_cluster_id, peers)

  let rng : Ref[UInt64] = { val: 0xE742_B690_2026_0001UL }

  // Pre-build 24 canonical path-attribute templates (so thousands of routes intern heavily)
  let templates : Array[PathAttrSet] = []
  for t = 0; t < 24; t = t + 1 {
    let as_path = if t % 3 == 0 {
      [65001, 65010 + (t % 4)]
    } else if t % 3 == 1 {
      [65002]
    } else {
      []
    }
    let comms : Array[ExtCommunity] = [
      RouteTarget(65000U, 1001U + (t % 3).reinterpret_as_uint()),
      EncapType(8),
      RouterMac(0x001C_7300_0000UL + t.to_uint64()),
    ]
    if t % 4 == 0 {
      comms.push(DefaultGateway)
    }
    let attr = rr.interner.intern(
      if t % 5 == 0 { Incomplete } else { Igp },
      as_path,
      0xAC10_0001U + (t % 8).reinterpret_as_uint(),
      (100 + t * 5).reinterpret_as_uint(),
      (100 + (t % 4) * 50).reinterpret_as_uint(),
      0U,
      [],
      comms,
    )
    templates.push(attr)
  }

  // Feed 2,200 EVPN Type-2/5 updates, mobility moves, loop injections, and withdrawals
  for step = 0; step < 2200; step = step + 1 {
    let r = splitmix64(rng)
    let from_peer = (r % 16UL).to_int()
    let route_slot = (step % 450)
    let rd = 0x0001_0A00_0000UL + (route_slot % 12).to_uint64()
    let eth_tag = (route_slot % 4).reinterpret_as_uint()

    let nlri = if route_slot % 2 == 0 {
      let mac = 0x0200_5E00_0000UL + route_slot.to_uint64()
      let ip_opt : UInt? = if route_slot % 4 == 0 {
        Some(0x0A0A_0000U + route_slot.reinterpret_as_uint())
      } else {
        None
      }
      Type2MacIp(rd, 0x1122_3344_0000UL + (from_peer % 4).to_uint64(), eth_tag, mac, ip_opt)
    } else {
      let plen = if route_slot % 5 == 0 { 32 } else { 24 }
      let ip = 0x0A20_0000U + (route_slot.reinterpret_as_uint() << 8)
      Type5IpPrefix(rd, eth_tag, ip, plen, 0x0A20_0001U, 10000U + eth_tag)
    }

    // Periodic withdrawal
    if step > 600 && step % 17 == 0 {
      rr.receive_update(from_peer, nlri, None, evpn_outbound_policy)
      continue
    }

    let base_tmpl = templates[step % templates.length()]

    // Inject periodic RFC 4456 Originator-ID and Cluster-List loop test updates
    let attrs = if step % 37 == 0 {
      rr.interner.intern(
        base_tmpl.origin,
        base_tmpl.as_path,
        base_tmpl.next_hop,
        base_tmpl.med,
        base_tmpl.local_pref,
        rr_bgp_id, // Loop: Originator-ID == local RR BGP ID
        [0xC0A8_0202U],
        base_tmpl.ext_comms,
      )
    } else if step % 41 == 0 {
      rr.interner.intern(
        base_tmpl.origin,
        base_tmpl.as_path,
        base_tmpl.next_hop,
        base_tmpl.med,
        base_tmpl.local_pref,
        0x0A00_0999U,
        [0xC0A8_0202U, rr_cluster_id], // Loop: Cluster-List contains local Cluster ID
        base_tmpl.ext_comms,
      )
    } else if route_slot % 2 == 0 && step >= 450 {
      // MAC Mobility move event with incremented sequence number
      let seq = (step / 450).reinterpret_as_uint()
      let comms_mob = base_tmpl.ext_comms.copy()
      comms_mob.push(MacMobility(step % 19 == 0, seq))
      rr.interner.intern(
        base_tmpl.origin,
        base_tmpl.as_path,
        base_tmpl.next_hop,
        base_tmpl.med,
        base_tmpl.local_pref,
        base_tmpl.originator_id,
        base_tmpl.cluster_list,
        comms_mob,
      )
    } else {
      // Reuse canonical template (or RT mismatch on step % 29 == 0)
      if step % 29 == 0 {
        rr.interner.intern(
          base_tmpl.origin,
          base_tmpl.as_path,
          base_tmpl.next_hop,
          base_tmpl.med,
          base_tmpl.local_pref,
          0U,
          [],
          [RouteTarget(65000U, 9999U)],
        )
      } else {
        base_tmpl
      }
    }

    rr.receive_update(from_peer, nlri, Some(attrs), evpn_outbound_policy)
  }

  let mut h = 0xCBF29CE484222325UL
  h = mix64(h, rr.interner.intern_requests.to_uint64())
  h = mix64(h, rr.interner.intern_hits.to_uint64())
  h = mix64(h, rr.interner.map.length().to_uint64())
  h = mix64(h, rr.loc_rib.length().to_uint64())
  h = mix64(h, rr.loop_drops_originator.to_uint64())
  h = mix64(h, rr.loop_drops_cluster.to_uint64())
  h = mix64(h, rr.rt_filter_drops.to_uint64())
  h = mix64(h, rr.reflected_updates.to_uint64())
  h = mix64(h, rr.reflected_withdraws.to_uint64())

  // Drain reflected TX queue and hash deterministic updates
  while !rr.tx_queue.is_empty() {
    match rr.tx_queue.pop_front() {
      Some(upd) => {
        h = mix64(h, upd.to_peer.to_uint64())
        match upd.attrs {
          Some(a) => {
            h = mix64(h, a.attr_id.to_uint64())
            h = mix64(h, a.fp64)
          }
          None => h = mix64(h, 0xFFFFFFFFUL)
        }
      }
      None => break
    }
  }
  h
}
