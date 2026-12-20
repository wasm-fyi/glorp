///|
/// WasmGC L2 Switch Chassis/Port Adjacency Topology Graph Builder

pub struct PortAdjacency {
  local_port : String
  remote_chassis : String
  remote_port : String
  proto : DiscoveryProto
  expires_at : Int
  local_vlan : Int
  remote_vlan : Int
  poe_mw : Int
  duplex_full : Bool
  mut bidirectional : Bool
}

///|
pub struct SwitchNode {
  chassis_id : String
  mut sys_name : String
  mut mgmt_ip : String
  mut sys_caps : Int
  mut total_poe_mw : Int
  ports : @hashmap.HashMap[String, PortAdjacency]
  port_order : Array[String]
}

///|
pub fn SwitchNode::new(chassis_id : String) -> SwitchNode {
  {
    chassis_id,
    sys_name: chassis_id,
    mgmt_ip: "",
    sys_caps: 0,
    total_poe_mw: 0,
    ports: @hashmap.HashMap([], capacity=16),
    port_order: [],
  }
}

///|
pub struct TopologyGraph {
  nodes : @hashmap.HashMap[String, SwitchNode]
  node_order : Array[String]
  mut frames_decoded : Int
  mut frames_rejected : Int
  mut expirations : Int
}

///|
pub fn TopologyGraph::new() -> TopologyGraph {
  {
    nodes: @hashmap.HashMap([], capacity=32),
    node_order: [],
    frames_decoded: 0,
    frames_rejected: 0,
    expirations: 0,
  }
}

///|
fn TopologyGraph::ensure_node(self : TopologyGraph, chassis_id : String) -> SwitchNode {
  match self.nodes.get(chassis_id) {
    Some(n) => n
    None => {
      let n = SwitchNode::new(chassis_id)
      self.nodes.set(chassis_id, n)
      self.node_order.push(chassis_id)
      n
    }
  }
}

///|
pub fn TopologyGraph::register_local_switch(
  self : TopologyGraph,
  chassis_id : String,
  sys_name : String,
  mgmt_ip : String,
  sys_caps : Int,
) -> Unit {
  let n = self.ensure_node(chassis_id)
  n.sys_name = sys_name
  n.mgmt_ip = mgmt_ip
  n.sys_caps = sys_caps
}

///|
pub fn TopologyGraph::ingest_frame(
  self : TopologyGraph,
  local_chassis : String,
  local_port : String,
  local_vlan : Int,
  is_cdp : Bool,
  frame : Array[Byte],
  now_sec : Int,
) -> Bool {
  let rec_opt = if is_cdp {
    decode_cdp_frame(frame)
  } else {
    decode_lldp_frame(frame)
  }
  match rec_opt {
    None => {
      self.frames_rejected = self.frames_rejected + 1
      false
    }
    Some(rec) => {
      self.frames_decoded = self.frames_decoded + 1
      let lnode = self.ensure_node(local_chassis)
      if rec.ttl == 0 {
        if lnode.ports.contains(local_port) {
          lnode.ports.remove(local_port)
          self.expirations = self.expirations + 1
        }
        return true
      }
      let rnode = self.ensure_node(rec.chassis_id)
      if rec.sys_name != "" {
        rnode.sys_name = rec.sys_name
      }
      if rec.mgmt_ip != "" {
        rnode.mgmt_ip = rec.mgmt_ip
      }
      if rec.sys_caps != 0 {
        rnode.sys_caps = rec.sys_caps
      }
      let adj : PortAdjacency = {
        local_port,
        remote_chassis: rec.chassis_id,
        remote_port: rec.port_id,
        proto: rec.proto,
        expires_at: now_sec + rec.ttl,
        local_vlan,
        remote_vlan: rec.native_vlan,
        poe_mw: rec.poe_mw,
        duplex_full: rec.duplex_full,
        bidirectional: false,
      }
      if !lnode.ports.contains(local_port) {
        lnode.port_order.push(local_port)
      }
      lnode.ports.set(local_port, adj)
      true
    }
  }
}

///|
pub fn TopologyGraph::expire_stale(self : TopologyGraph, now_sec : Int) -> Int {
  let mut removed = 0
  for i = 0; i < self.node_order.length(); i = i + 1 {
    let cid = self.node_order[i]
    match self.nodes.get(cid) {
      Some(node) => {
        let to_del : Array[String] = []
        for p = 0; p < node.port_order.length(); p = p + 1 {
          let pname = node.port_order[p]
          match node.ports.get(pname) {
            Some(adj) =>
              if adj.expires_at <= now_sec {
                to_del.push(pname)
              }
            None => ()
          }
        }
        for d = 0; d < to_del.length(); d = d + 1 {
          node.ports.remove(to_del[d])
          removed = removed + 1
        }
      }
      None => ()
    }
  }
  self.expirations = self.expirations + removed
  removed
}

///|
pub struct TopologyAudit {
  active_nodes : Int
  active_links : Int
  bidir_links : Int
  unidir_links : Int
  vlan_mismatches : Int
  duplex_mismatches : Int
  total_poe_mw : Int
  reachable_from_root : Int
  digest : UInt64
}

///|
pub fn TopologyGraph::audit_topology(self : TopologyGraph) -> TopologyAudit {
  let mut active_links = 0
  let mut bidir_links = 0
  let mut unidir_links = 0
  let mut vlan_mismatches = 0
  let mut duplex_mismatches = 0
  let mut total_poe_mw = 0
  let mut root_id = ""

  // Reconcile bidirectional adjacencies & choose lowest-MAC bridge root
  for i = 0; i < self.node_order.length(); i = i + 1 {
    let cid = self.node_order[i]
    match self.nodes.get(cid) {
      Some(node) => {
        if (node.sys_caps & 0x04) != 0 {
          if root_id == "" || cid < root_id {
            root_id = cid
          }
        }
        let mut node_poe = 0
        for p = 0; p < node.port_order.length(); p = p + 1 {
          let pname = node.port_order[p]
          match node.ports.get(pname) {
            Some(adj) => {
              active_links = active_links + 1
              node_poe = node_poe + adj.poe_mw
              if adj.local_vlan != adj.remote_vlan {
                vlan_mismatches = vlan_mismatches + 1
              }
              let mut is_bidir = false
              match self.nodes.get(adj.remote_chassis) {
                Some(rnode) =>
                  match rnode.ports.get(adj.remote_port) {
                    Some(radj) =>
                      if radj.remote_chassis == cid && radj.remote_port == pname {
                        is_bidir = true
                        if adj.duplex_full != radj.duplex_full {
                          duplex_mismatches = duplex_mismatches + 1
                        }
                      }
                    None => ()
                  }
                None => ()
              }
              adj.bidirectional = is_bidir
              if is_bidir {
                bidir_links = bidir_links + 1
              } else {
                unidir_links = unidir_links + 1
              }
            }
            None => ()
          }
        }
        node.total_poe_mw = node_poe
        total_poe_mw = total_poe_mw + node_poe
      }
      None => ()
    }
  }

  // BFS from root_id over active links
  let dist : @hashmap.HashMap[String, Int] = @hashmap.HashMap([], capacity=32)
  let q : @deque.Deque[String] = @deque.Deque([], capacity=32)
  if root_id != "" {
    dist.set(root_id, 0)
    q.push_back(root_id)
  }
  while !q.is_empty() {
    match q.pop_front() {
      Some(cur) => {
        let d = match dist.get(cur) {
          Some(v) => v
          None => 0
        }
        match self.nodes.get(cur) {
          Some(node) =>
            for p = 0; p < node.port_order.length(); p = p + 1 {
              match node.ports.get(node.port_order[p]) {
                Some(adj) =>
                  if !dist.contains(adj.remote_chassis) {
                    dist.set(adj.remote_chassis, d + 1)
                    q.push_back(adj.remote_chassis)
                  }
                None => ()
              }
            }
          None => ()
        }
      }
      None => break
    }
  }

  let mut h = fnv1a_init()
  h = fnv1a_string(h, root_id)
  h = fnv1a_int(h, self.frames_decoded)
  h = fnv1a_int(h, self.frames_rejected)
  h = fnv1a_int(h, self.expirations)
  for i = 0; i < self.node_order.length(); i = i + 1 {
    let cid = self.node_order[i]
    h = fnv1a_string(h, cid)
    match dist.get(cid) {
      Some(d) => h = fnv1a_int(h, d)
      None => h = fnv1a_int(h, -1)
    }
    match self.nodes.get(cid) {
      Some(node) =>
        for p = 0; p < node.port_order.length(); p = p + 1 {
          match node.ports.get(node.port_order[p]) {
            Some(adj) => {
              h = fnv1a_string(h, adj.local_port)
              h = fnv1a_string(h, adj.remote_chassis)
              h = fnv1a_int(h, adj.remote_vlan)
              h = fnv1a_int(h, if adj.bidirectional { 1 } else { 0 })
            }
            None => ()
          }
        }
      None => ()
    }
  }

  {
    active_nodes: self.node_order.length(),
    active_links,
    bidir_links,
    unidir_links,
    vlan_mismatches,
    duplex_mismatches,
    total_poe_mw,
    reachable_from_root: dist.length(),
    digest: h,
  }
}
