// ============================================================================
// RFC 4456 / RFC 7432 / RFC 9136 BGP EVPN Route Reflector Engine
// ============================================================================

struct RouteReflector {
  local_bgp_id : UInt
  local_cluster_id : UInt
  peers : Array[PeerConfig]
  interner : AttrInterner
  adj_rib_in : @hashmap.HashMap[String, Array[RibPath]]
  loc_rib : @hashmap.HashMap[String, RibPath]
  adj_rib_out : Array[@hashmap.HashMap[String, RibPath]]
  tx_queue : @deque.Deque[ReflectedUpdate]
  mut loop_drops_originator : Int
  mut loop_drops_cluster : Int
  mut rt_filter_drops : Int
  mut reflected_updates : Int
  mut reflected_withdraws : Int
}

fn RouteReflector::new(
  local_bgp_id : UInt,
  local_cluster_id : UInt,
  peers : Array[PeerConfig]
) -> RouteReflector {
  let out_ribs : Array[@hashmap.HashMap[String, RibPath]] = []
  for _i = 0; _i < peers.length(); _i = _i + 1 {
    out_ribs.push(@hashmap.new())
  }
  {
    local_bgp_id,
    local_cluster_id,
    peers,
    interner: AttrInterner::new(),
    adj_rib_in: @hashmap.new(),
    loc_rib: @hashmap.new(),
    adj_rib_out: out_ribs,
    tx_queue: @deque.new(),
    loop_drops_originator: 0,
    loop_drops_cluster: 0,
    rt_filter_drops: 0,
    reflected_updates: 0,
    reflected_withdraws: 0,
  }
}

fn has_matching_rt(comms : Array[ExtCommunity], peer_rts : Array[(UInt, UInt)]) -> Bool {
  for i = 0; i < comms.length(); i = i + 1 {
    match comms[i] {
      RouteTarget(asn, val) => {
        for j = 0; j < peer_rts.length(); j = j + 1 {
          if peer_rts[j].0 == asn && peer_rts[j].1 == val {
            return true
          }
        }
      }
      _ => ()
    }
  }
  false
}

/// Returns true if candidate `a` is strictly preferred over `b`
fn is_better_path(a : RibPath, b : RibPath) -> Bool {
  // 1. EVPN Type-2 MAC Mobility (RFC 7432 Section 15)
  if a.attrs.mac_sticky != b.attrs.mac_sticky {
    return a.attrs.mac_sticky
  }
  if a.attrs.mac_mob_seq != b.attrs.mac_mob_seq {
    return a.attrs.mac_mob_seq > b.attrs.mac_mob_seq
  }
  // 2. Highest LOCAL_PREF
  if a.attrs.local_pref != b.attrs.local_pref {
    return a.attrs.local_pref > b.attrs.local_pref
  }
  // 3. Shortest AS_PATH
  if a.attrs.as_path.length() != b.attrs.as_path.length() {
    return a.attrs.as_path.length() < b.attrs.as_path.length()
  }
  // 4. Lowest ORIGIN
  let oa = origin_rank(a.attrs.origin)
  let ob = origin_rank(b.attrs.origin)
  if oa != ob {
    return oa < ob
  }
  // 5. Lowest MED
  if a.attrs.med != b.attrs.med {
    return a.attrs.med < b.attrs.med
  }
  // 6. eBGP over iBGP
  let ea = role_is_ebgp(a.from_role)
  let eb = role_is_ebgp(b.from_role)
  if ea != eb {
    return ea
  }
  // 7. Lowest IGP cost to NEXT_HOP
  if a.igp_cost != b.igp_cost {
    return a.igp_cost < b.igp_cost
  }
  // 8. Shortest CLUSTER_LIST (RFC 4456)
  if a.attrs.cluster_list.length() != b.attrs.cluster_list.length() {
    return a.attrs.cluster_list.length() < b.attrs.cluster_list.length()
  }
  // 9. Lowest ORIGINATOR_ID then peer_id tie-break
  if a.attrs.originator_id != b.attrs.originator_id {
    return a.attrs.originator_id < b.attrs.originator_id
  }
  a.from_peer < b.from_peer
}

fn should_reflect(src_role : PeerRole, dst_role : PeerRole) -> Bool {
  match (src_role, dst_role) {
    (NonClient, NonClient) => false // RFC 4456 split horizon
    _ => true
  }
}

fn RouteReflector::select_and_reflect(
  self : RouteReflector,
  key : String,
  outbound_policy : (EvpnNlri, PathAttrSet, PeerConfig) -> PolicyAction
) -> Unit {
  let candidates = match self.adj_rib_in.get(key) {
    Some(list) => list
    None => []
  }

  let mut best_opt : RibPath? = None
  for i = 0; i < candidates.length(); i = i + 1 {
    let cand = candidates[i]
    match best_opt {
      None => best_opt = Some(cand)
      Some(cur) => {
        if is_better_path(cand, cur) {
          best_opt = Some(cand)
        }
      }
    }
  }

  match best_opt {
    None => {
      let _ = self.loc_rib.remove(key)
      for pi = 0; pi < self.peers.length(); pi = pi + 1 {
        let out_map = self.adj_rib_out[pi]
        match out_map.get(key) {
          Some(prev_sent) => {
            let _ = out_map.remove(key)
            self.tx_queue.push_back({
              to_peer: pi,
              nlri_key: key,
              nlri: prev_sent.nlri,
              attrs: None,
            })
            self.reflected_withdraws = self.reflected_withdraws + 1
          }
          None => ()
        }
      }
    }
    Some(best) => {
      self.loc_rib.set(key, best)
      let src_peer_cfg = self.peers[best.from_peer]

      for pi = 0; pi < self.peers.length(); pi = pi + 1 {
        if pi == best.from_peer {
          continue
        }
        let dst_peer = self.peers[pi]
        let out_map = self.adj_rib_out[pi]

        let allowed_reflect = should_reflect(best.from_role, dst_peer.role) &&
          has_matching_rt(best.attrs.ext_comms, dst_peer.export_rts)

        if !allowed_reflect {
          match out_map.get(key) {
            Some(_) => {
              let _ = out_map.remove(key)
              self.tx_queue.push_back({
                to_peer: pi,
                nlri_key: key,
                nlri: best.nlri,
                attrs: None,
              })
              self.reflected_withdraws = self.reflected_withdraws + 1
            }
            None => ()
          }
          continue
        }

        // Build reflected attributes (RFC 4456 ORIGINATOR_ID + CLUSTER_LIST)
        let orig_id = if best.attrs.originator_id == 0U {
          src_peer_cfg.bgp_id
        } else {
          best.attrs.originator_id
        }
        let new_cluster : Array[UInt] = [self.local_cluster_id]
        for ci = 0; ci < best.attrs.cluster_list.length(); ci = ci + 1 {
          new_cluster.push(best.attrs.cluster_list[ci])
        }

        let reflected_attrs = self.interner.intern(
          best.attrs.origin,
          best.attrs.as_path,
          best.attrs.next_hop,
          best.attrs.med,
          best.attrs.local_pref,
          orig_id,
          new_cluster,
          best.attrs.ext_comms,
        )

        match outbound_policy(best.nlri, reflected_attrs, dst_peer) {
          Deny => {
            match out_map.get(key) {
              Some(_) => {
                let _ = out_map.remove(key)
                self.tx_queue.push_back({
                  to_peer: pi,
                  nlri_key: key,
                  nlri: best.nlri,
                  attrs: None,
                })
                self.reflected_withdraws = self.reflected_withdraws + 1
              }
              None => ()
            }
          }
          Permit(final_attrs) => {
            let need_send = match out_map.get(key) {
              Some(prev) => prev.attrs.attr_id != final_attrs.attr_id
              None => true
            }
            if need_send {
              let sent_path : RibPath = {
                nlri: best.nlri,
                nlri_key: key,
                from_peer: best.from_peer,
                from_role: best.from_role,
                igp_cost: best.igp_cost,
                attrs: final_attrs,
              }
              out_map.set(key, sent_path)
              self.tx_queue.push_back({
                to_peer: pi,
                nlri_key: key,
                nlri: best.nlri,
                attrs: Some(final_attrs),
              })
              self.reflected_updates = self.reflected_updates + 1
            }
          }
        }
      }
    }
  }
}

fn RouteReflector::receive_update(
  self : RouteReflector,
  from_peer : Int,
  nlri : EvpnNlri,
  raw_attrs : PathAttrSet?,
  outbound_policy : (EvpnNlri, PathAttrSet, PeerConfig) -> PolicyAction
) -> Unit {
  let key = nlri_key(nlri)
  let peer_cfg = self.peers[from_peer]

  match raw_attrs {
    None => {
      // Route withdrawal from peer
      match self.adj_rib_in.get(key) {
        Some(list) => {
          let filtered : Array[RibPath] = []
          for i = 0; i < list.length(); i = i + 1 {
            if list[i].from_peer != from_peer {
              filtered.push(list[i])
            }
          }
          self.adj_rib_in.set(key, filtered)
          self.select_and_reflect(key, outbound_policy)
        }
        None => ()
      }
    }
    Some(attrs) => {
      // RFC 4456 Section 8 Loop Prevention checks
      if attrs.originator_id == self.local_bgp_id {
        self.loop_drops_originator = self.loop_drops_originator + 1
        return
      }
      for ci = 0; ci < attrs.cluster_list.length(); ci = ci + 1 {
        if attrs.cluster_list[ci] == self.local_cluster_id {
          self.loop_drops_cluster = self.loop_drops_cluster + 1
          return
        }
      }
      // RT Constraint import filtering
      if !has_matching_rt(attrs.ext_comms, peer_cfg.import_rts) {
        self.rt_filter_drops = self.rt_filter_drops + 1
        return
      }

      let path : RibPath = {
        nlri,
        nlri_key: key,
        from_peer,
        from_role: peer_cfg.role,
        igp_cost: peer_cfg.igp_cost,
        attrs,
      }

      let list = match self.adj_rib_in.get(key) {
        Some(existing) => existing
        None => {
          let empty : Array[RibPath] = []
          self.adj_rib_in.set(key, empty)
          empty
        }
      }
      let mut replaced = false
      for i = 0; i < list.length(); i = i + 1 {
        if list[i].from_peer == from_peer {
          list[i] = path
          replaced = true
          break
        }
      }
      if !replaced {
        list.push(path)
      }
      self.select_and_reflect(key, outbound_policy)
    }
  }
}
