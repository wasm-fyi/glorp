// ============================================================================
// BGP EVPN Type-2/5 NLRI, Extended Communities, and Path Attribute Types
// ============================================================================

enum Origin {
  Igp
  Egp
  Incomplete
}

fn origin_rank(o : Origin) -> Int {
  match o {
    Igp => 0
    Egp => 1
    Incomplete => 2
  }
}

enum PeerRole {
  RRClient
  NonClient
  EBGPPeer
}

fn role_is_ebgp(r : PeerRole) -> Bool {
  match r {
    EBGPPeer => true
    _ => false
  }
}

enum ExtCommunity {
  RouteTarget(UInt, UInt)   // (asn, value)
  MacMobility(Bool, UInt)   // (sticky, sequence)
  EncapType(Int)            // 8=VXLAN, 10=MPLSoGRE
  RouterMac(UInt64)
  DefaultGateway
}

fn ext_comm_code(c : ExtCommunity) -> String {
  let buf = StringBuilder::new()
  match c {
    RouteTarget(asn, val) => {
      buf.write_string("RT:")
      buf.write_string(asn.to_string())
      buf.write_string(":")
      buf.write_string(val.to_string())
    }
    MacMobility(sticky, seq) => {
      buf.write_string("MM:")
      buf.write_string(if sticky { "1:" } else { "0:" })
      buf.write_string(seq.to_string())
    }
    EncapType(t) => {
      buf.write_string("EN:")
      buf.write_string(t.to_string())
    }
    RouterMac(mac) => {
      buf.write_string("RM:")
      buf.write_string(mac.to_string())
    }
    DefaultGateway => buf.write_string("DG")
  }
  buf.to_string()
}

enum EvpnNlri {
  Type2MacIp(UInt64, UInt64, UInt, UInt64, UInt?) // rd, esi, eth_tag, mac, ip_opt
  Type5IpPrefix(UInt64, UInt, UInt, Int, UInt, UInt) // rd, eth_tag, ip, plen, gw_ip, vni
}

fn nlri_key(n : EvpnNlri) -> String {
  let buf = StringBuilder::new()
  match n {
    Type2MacIp(rd, _esi, eth_tag, mac, ip_opt) => {
      buf.write_string("T2:")
      buf.write_string(rd.to_string())
      buf.write_string(":")
      buf.write_string(eth_tag.to_string())
      buf.write_string(":")
      buf.write_string(mac.to_string())
      match ip_opt {
        Some(ip) => {
          buf.write_string(":")
          buf.write_string(ip.to_string())
        }
        None => buf.write_string(":-")
      }
    }
    Type5IpPrefix(rd, eth_tag, ip, plen, _gw, vni) => {
      buf.write_string("T5:")
      buf.write_string(rd.to_string())
      buf.write_string(":")
      buf.write_string(eth_tag.to_string())
      buf.write_string(":")
      buf.write_string(ip.to_string())
      buf.write_string("/")
      buf.write_string(plen.to_string())
      buf.write_string(":")
      buf.write_string(vni.to_string())
    }
  }
  buf.to_string()
}

struct PathAttrSet {
  attr_id : Int
  origin : Origin
  as_path : Array[Int]
  next_hop : UInt
  med : UInt
  local_pref : UInt
  originator_id : UInt
  cluster_list : Array[UInt]
  ext_comms : Array[ExtCommunity]
  mac_sticky : Bool
  mac_mob_seq : UInt
  key : String
  fp64 : UInt64
}

struct PeerConfig {
  peer_id : Int
  bgp_id : UInt
  asn : Int
  role : PeerRole
  igp_cost : UInt
  import_rts : Array[(UInt, UInt)]
  export_rts : Array[(UInt, UInt)]
}

struct RibPath {
  nlri : EvpnNlri
  nlri_key : String
  from_peer : Int
  from_role : PeerRole
  igp_cost : UInt
  attrs : PathAttrSet
}

struct ReflectedUpdate {
  to_peer : Int
  nlri_key : String
  nlri : EvpnNlri
  attrs : PathAttrSet? // None => withdraw
}

enum PolicyAction {
  Permit(PathAttrSet)
  Deny
}
