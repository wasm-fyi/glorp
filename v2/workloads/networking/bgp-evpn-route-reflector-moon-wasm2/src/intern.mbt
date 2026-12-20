// ============================================================================
// WasmGC Canonicalized Path-Attribute Interning Map
// ============================================================================

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut z = h ^ v
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn sort_dedup_ext_comms(raw : Array[ExtCommunity]) -> (Array[ExtCommunity], Array[String]) {
  let tagged : Array[(String, ExtCommunity)] = []
  for i = 0; i < raw.length(); i = i + 1 {
    tagged.push((ext_comm_code(raw[i]), raw[i]))
  }
  // Insertion sort (small arrays: 2..8 communities)
  for i = 1; i < tagged.length(); i = i + 1 {
    let cur = tagged[i]
    let mut j = i - 1
    while j >= 0 && tagged[j].0 > cur.0 {
      tagged[j + 1] = tagged[j]
      j = j - 1
    }
    tagged[j + 1] = cur
  }
  let out : Array[ExtCommunity] = []
  let codes : Array[String] = []
  for i = 0; i < tagged.length(); i = i + 1 {
    if i == 0 || tagged[i].0 != tagged[i - 1].0 {
      out.push(tagged[i].1)
      codes.push(tagged[i].0)
    }
  }
  (out, codes)
}

struct AttrInterner {
  map : @hashmap.HashMap[String, PathAttrSet]
  mut next_id : Int
  mut intern_requests : Int
  mut intern_hits : Int
}

fn AttrInterner::new() -> AttrInterner {
  {
    map: @hashmap.new(),
    next_id: 1,
    intern_requests: 0,
    intern_hits: 0,
  }
}

fn AttrInterner::intern(
  self : AttrInterner,
  origin : Origin,
  as_path : Array[Int],
  next_hop : UInt,
  med : UInt,
  local_pref : UInt,
  originator_id : UInt,
  cluster_list : Array[UInt],
  raw_comms : Array[ExtCommunity]
) -> PathAttrSet {
  self.intern_requests = self.intern_requests + 1
  let (ext_comms, comm_codes) = sort_dedup_ext_comms(raw_comms)

  let buf = StringBuilder::new()
  buf.write_string(origin_rank(origin).to_string())
  buf.write_string("|LP:")
  buf.write_string(local_pref.to_string())
  buf.write_string("|M:")
  buf.write_string(med.to_string())
  buf.write_string("|NH:")
  buf.write_string(next_hop.to_string())
  buf.write_string("|OG:")
  buf.write_string(originator_id.to_string())
  buf.write_string("|AS:")
  for i = 0; i < as_path.length(); i = i + 1 {
    if i > 0 {
      buf.write_string(",")
    }
    buf.write_string(as_path[i].to_string())
  }
  buf.write_string("|CL:")
  for i = 0; i < cluster_list.length(); i = i + 1 {
    if i > 0 {
      buf.write_string(",")
    }
    buf.write_string(cluster_list[i].to_string())
  }
  buf.write_string("|EC:")
  for i = 0; i < comm_codes.length(); i = i + 1 {
    if i > 0 {
      buf.write_string(",")
    }
    buf.write_string(comm_codes[i])
  }
  let key = buf.to_string()

  match self.map.get(key) {
    Some(existing) => {
      self.intern_hits = self.intern_hits + 1
      existing
    }
    None => {
      let mut mac_sticky = false
      let mut mac_mob_seq = 0U
      for i = 0; i < ext_comms.length(); i = i + 1 {
        match ext_comms[i] {
          MacMobility(st, seq) => {
            if st {
              mac_sticky = true
            }
            if seq > mac_mob_seq {
              mac_mob_seq = seq
            }
          }
          _ => ()
        }
      }
      let mut fp = 0xCBF29CE484222325UL
      fp = mix64(fp, origin_rank(origin).to_uint64())
      fp = mix64(fp, local_pref.to_uint64())
      fp = mix64(fp, med.to_uint64())
      fp = mix64(fp, next_hop.to_uint64())
      fp = mix64(fp, originator_id.to_uint64())
      fp = mix64(fp, as_path.length().to_uint64())
      fp = mix64(fp, cluster_list.length().to_uint64())
      fp = mix64(fp, ext_comms.length().to_uint64())

      let id = self.next_id
      self.next_id = self.next_id + 1
      let set : PathAttrSet = {
        attr_id: id,
        origin,
        as_path: as_path.copy(),
        next_hop,
        med,
        local_pref,
        originator_id,
        cluster_list: cluster_list.copy(),
        ext_comms,
        mac_sticky,
        mac_mob_seq,
        key,
        fp64: fp,
      }
      self.map.set(key, set)
      set
    }
  }
}
