///|
/// IEEE 802.1AB LLDPDU & Cisco Discovery Protocol (CDP v2) TLV wire decoder/encoder.

pub const LLDP_TLV_END : Int = 0
pub const LLDP_TLV_CHASSIS_ID : Int = 1
pub const LLDP_TLV_PORT_ID : Int = 2
pub const LLDP_TLV_TTL : Int = 3
pub const LLDP_TLV_PORT_DESC : Int = 4
pub const LLDP_TLV_SYS_NAME : Int = 5
pub const LLDP_TLV_SYS_DESC : Int = 6
pub const LLDP_TLV_SYS_CAPS : Int = 7
pub const LLDP_TLV_MGMT_ADDR : Int = 8
pub const LLDP_TLV_ORG_SPECIFIC : Int = 127

pub const CDP_TLV_DEVICE_ID : Int = 0x0001
pub const CDP_TLV_ADDRESSES : Int = 0x0002
pub const CDP_TLV_PORT_ID : Int = 0x0003
pub const CDP_TLV_CAPABILITIES : Int = 0x0004
pub const CDP_TLV_VERSION : Int = 0x0005
pub const CDP_TLV_PLATFORM : Int = 0x0006
pub const CDP_TLV_NATIVE_VLAN : Int = 0x000a
pub const CDP_TLV_DUPLEX : Int = 0x000b
pub const CDP_TLV_POWER_CONSUMP : Int = 0x0010
pub const CDP_TLV_MGMT_ADDR : Int = 0x0016

///|
pub enum DiscoveryProto {
  ProtoLldp
  ProtoCdp
}

///|
pub struct NeighborRecord {
  proto : DiscoveryProto
  chassis_id : String
  chassis_subtype : Int
  port_id : String
  port_subtype : Int
  ttl : Int
  sys_name : String
  port_desc : String
  sys_caps : Int
  enabled_caps : Int
  mgmt_ip : String
  native_vlan : Int
  vlan_name : String
  duplex_full : Bool
  poe_mw : Int
  valid_checksum : Bool
}

///|
pub fn fnv1a_init() -> UInt64 {
  14695981039346656037UL
}

///|
pub fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
pub fn fnv1a_int(h : UInt64, v : Int) -> UInt64 {
  (h ^ v.to_uint64()) * 1099511628211UL
}

///|
pub fn fnv1a_string(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for i = 0; i < s.length(); i = i + 1 {
    acc = (acc ^ s[i].to_int().to_uint64()) * 1099511628211UL
  }
  acc
}

///|
fn read_u16_be(data : Array[Byte], off : Int) -> Int {
  (data[off].to_int() << 8) | data[off + 1].to_int()
}

///|
fn read_u32_be(data : Array[Byte], off : Int) -> Int {
  (data[off].to_int() << 24) |
  (data[off + 1].to_int() << 16) |
  (data[off + 2].to_int() << 8) |
  data[off + 3].to_int()
}

///|
fn format_mac(data : Array[Byte], off : Int, len : Int) -> String {
  let hex = "0123456789abcdef"
  let sb = StringBuilder(capacity=18)
  for i = 0; i < len; i = i + 1 {
    if i > 0 {
      sb.write_char(':')
    }
    let b = data[off + i].to_int()
    sb.write_char(Int::unsafe_to_char(hex[(b >> 4) & 0x0f].to_int()))
    sb.write_char(Int::unsafe_to_char(hex[b & 0x0f].to_int()))
  }
  sb.to_string()
}

///|
fn format_ipv4(data : Array[Byte], off : Int) -> String {
  data[off].to_int().to_string() +
  "." +
  data[off + 1].to_int().to_string() +
  "." +
  data[off + 2].to_int().to_string() +
  "." +
  data[off + 3].to_int().to_string()
}

///|
fn bytes_slice_ascii(data : Array[Byte], off : Int, len : Int) -> String {
  let sb = StringBuilder(capacity=len)
  for i = 0; i < len; i = i + 1 {
    let b = data[off + i].to_int() & 0x7f
    if b >= 32 && b < 127 {
      sb.write_char(Int::unsafe_to_char(b))
    }
  }
  sb.to_string()
}

///|
/// Decode an IEEE 802.1AB LLDPDU payload (after EtherType 0x88CC).
pub fn decode_lldp_frame(frame : Array[Byte]) -> NeighborRecord? {
  let mut pos = 0
  let n = frame.length()
  let mut chassis_id = ""
  let mut chassis_subtype = 0
  let mut port_id = ""
  let mut port_subtype = 0
  let mut ttl = -1
  let mut sys_name = ""
  let mut port_desc = ""
  let mut sys_caps = 0
  let mut enabled_caps = 0
  let mut mgmt_ip = ""
  let mut native_vlan = 1
  let mut vlan_name = ""
  let mut duplex_full = true
  let mut poe_mw = 0
  let mut saw_end = false

  while pos + 2 <= n {
    let hdr = read_u16_be(frame, pos)
    pos = pos + 2
    let tlv_type = (hdr >> 9) & 0x7f
    let tlv_len = hdr & 0x1ff
    if pos + tlv_len > n {
      return None
    }
    let voff = pos
    pos = pos + tlv_len

    match tlv_type {
      LLDP_TLV_END => {
        saw_end = true
        break
      }
      LLDP_TLV_CHASSIS_ID => {
        if tlv_len < 2 {
          return None
        }
        chassis_subtype = frame[voff].to_int()
        if chassis_subtype == 4 && tlv_len == 7 {
          chassis_id = format_mac(frame, voff + 1, 6)
        } else if chassis_subtype == 5 && tlv_len >= 6 && frame[voff + 1].to_int() == 1 {
          chassis_id = format_ipv4(frame, voff + 2)
        } else {
          chassis_id = bytes_slice_ascii(frame, voff + 1, tlv_len - 1)
        }
      }
      LLDP_TLV_PORT_ID => {
        if tlv_len < 2 {
          return None
        }
        port_subtype = frame[voff].to_int()
        if port_subtype == 3 && tlv_len == 7 {
          port_id = format_mac(frame, voff + 1, 6)
        } else {
          port_id = bytes_slice_ascii(frame, voff + 1, tlv_len - 1)
        }
      }
      LLDP_TLV_TTL => {
        if tlv_len != 2 {
          return None
        }
        ttl = read_u16_be(frame, voff)
      }
      LLDP_TLV_PORT_DESC => port_desc = bytes_slice_ascii(frame, voff, tlv_len)
      LLDP_TLV_SYS_NAME => sys_name = bytes_slice_ascii(frame, voff, tlv_len)
      LLDP_TLV_SYS_CAPS =>
        if tlv_len >= 4 {
          sys_caps = read_u16_be(frame, voff)
          enabled_caps = read_u16_be(frame, voff + 2)
        }
      LLDP_TLV_MGMT_ADDR =>
        if tlv_len >= 7 {
          let addr_len = frame[voff].to_int()
          let afi = frame[voff + 1].to_int()
          if afi == 1 && addr_len == 5 && voff + 6 <= voff + tlv_len {
            mgmt_ip = format_ipv4(frame, voff + 2)
          }
        }
      LLDP_TLV_ORG_SPECIFIC =>
        if tlv_len >= 4 {
          let oui = (frame[voff].to_int() << 16) |
            (frame[voff + 1].to_int() << 8) |
            frame[voff + 2].to_int()
          let org_sub = frame[voff + 3].to_int()
          if oui == 0x0080c2 {
            // IEEE 802.1
            if org_sub == 1 && tlv_len >= 6 {
              native_vlan = read_u16_be(frame, voff + 4)
            } else if org_sub == 3 && tlv_len >= 8 {
              let vname_len = frame[voff + 6].to_int()
              if 7 + vname_len <= tlv_len {
                vlan_name = bytes_slice_ascii(frame, voff + 7, vname_len)
              }
            }
          } else if oui == 0x00120f {
            // IEEE 802.3
            if org_sub == 1 && tlv_len >= 9 {
              let pmd_hi = frame[voff + 5].to_int()
              duplex_full = (pmd_hi & 0x01) != 0 || (frame[voff + 6].to_int() & 0x80) != 0
            } else if org_sub == 2 && tlv_len >= 7 {
              let power_class = frame[voff + 6].to_int()
              poe_mw = match power_class {
                1 => 4000
                2 => 7000
                3 => 15400
                4 => 30000
                _ => 0
              }
            }
          }
        }
      _ => ()
    }
  }

  if !saw_end || chassis_id == "" || port_id == "" || ttl < 0 {
    return None
  }
  Some({
    proto: ProtoLldp,
    chassis_id,
    chassis_subtype,
    port_id,
    port_subtype,
    ttl,
    sys_name,
    port_desc,
    sys_caps,
    enabled_caps,
    mgmt_ip,
    native_vlan,
    vlan_name,
    duplex_full,
    poe_mw,
    valid_checksum: true,
  })
}

///|
/// Compute RFC 1071 16-bit one's complement checksum for CDP frames.
pub fn cdp_checksum(data : Array[Byte]) -> Int {
  let mut sum = 0
  let n = data.length()
  let mut i = 0
  while i + 1 < n {
    sum = sum + read_u16_be(data, i)
    i = i + 2
  }
  if i < n {
    sum = sum + (data[i].to_int() << 8)
  }
  while (sum >> 16) != 0 {
    sum = (sum & 0xffff) + (sum >> 16)
  }
  sum ^ 0xffff
}

///|
/// Decode Cisco Discovery Protocol v2 frame (ver + ttl + csum + TLVs).
pub fn decode_cdp_frame(frame : Array[Byte]) -> NeighborRecord? {
  if frame.length() < 4 {
    return None
  }
  let ver = frame[0].to_int()
  if ver != 1 && ver != 2 {
    return None
  }
  let ttl = frame[1].to_int()
  let valid_checksum = cdp_checksum(frame) == 0
  if !valid_checksum {
    return None
  }
  let mut pos = 4
  let n = frame.length()
  let mut device_id = ""
  let mut port_id = ""
  let mut caps = 0
  let mut mgmt_ip = ""
  let mut native_vlan = 1
  let mut duplex_full = true
  let mut poe_mw = 0
  let mut platform = ""

  while pos + 4 <= n {
    let tlv_type = read_u16_be(frame, pos)
    let tlv_len = read_u16_be(frame, pos + 2)
    if tlv_len < 4 || pos + tlv_len > n {
      return None
    }
    let voff = pos + 4
    let vlen = tlv_len - 4
    pos = pos + tlv_len

    match tlv_type {
      CDP_TLV_DEVICE_ID => device_id = bytes_slice_ascii(frame, voff, vlen)
      CDP_TLV_PORT_ID => port_id = bytes_slice_ascii(frame, voff, vlen)
      CDP_TLV_CAPABILITIES =>
        if vlen >= 4 {
          caps = read_u32_be(frame, voff)
        }
      CDP_TLV_PLATFORM => platform = bytes_slice_ascii(frame, voff, vlen)
      CDP_TLV_NATIVE_VLAN =>
        if vlen >= 2 {
          native_vlan = read_u16_be(frame, voff)
        }
      CDP_TLV_DUPLEX =>
        if vlen >= 1 {
          duplex_full = frame[voff].to_int() != 0
        }
      CDP_TLV_POWER_CONSUMP =>
        if vlen >= 2 {
          poe_mw = read_u16_be(frame, voff)
        }
      CDP_TLV_ADDRESSES | CDP_TLV_MGMT_ADDR =>
        if vlen >= 13 && mgmt_ip == "" {
          // count(4) + proto_type(1) + proto_len(1) + proto(1) + addr_len(2) + ipv4(4)
          let alen = read_u16_be(frame, voff + 7)
          if alen == 4 && vlen >= 13 {
            mgmt_ip = format_ipv4(frame, voff + 9)
          }
        }
      _ => ()
    }
  }
  if device_id == "" || port_id == "" {
    return None
  }
  // Map CDP capability bits (0x01=Router, 0x02/0x08=Switch/Bridge, 0x10=Host, 0x20=Phone)
  let mut lldp_caps = 0
  if (caps & 0x01) != 0 {
    lldp_caps = lldp_caps | 0x10
  }
  if (caps & 0x0a) != 0 {
    lldp_caps = lldp_caps | 0x04
  }
  if (caps & 0x20) != 0 {
    lldp_caps = lldp_caps | 0x20
  }
  Some({
    proto: ProtoCdp,
    chassis_id: device_id,
    chassis_subtype: 7,
    port_id,
    port_subtype: 5,
    ttl,
    sys_name: device_id,
    port_desc: platform,
    sys_caps: lldp_caps,
    enabled_caps: lldp_caps,
    mgmt_ip,
    native_vlan,
    vlan_name: "VLAN" + native_vlan.to_string(),
    duplex_full,
    poe_mw,
    valid_checksum,
  })
}

///|
fn write_lldp_tlv(buf : @buffer.Buffer, t : Int, body : Array[Byte]) -> Unit {
  let len = body.length() & 0x1ff
  let hdr = ((t & 0x7f) << 9) | len
  buf.write_byte(((hdr >> 8) & 0xff).to_byte())
  buf.write_byte((hdr & 0xff).to_byte())
  for i = 0; i < len; i = i + 1 {
    buf.write_byte(body[i])
  }
}

///|
fn ascii_bytes(s : String) -> Array[Byte] {
  let out : Array[Byte] = Array::make(s.length(), b'\x00')
  for i = 0; i < s.length(); i = i + 1 {
    out[i] = (s[i].to_int() & 0xff).to_byte()
  }
  out
}

///|
pub fn encode_lldp_frame(
  mac : Array[Byte],
  port_name : String,
  ttl : Int,
  sys_name : String,
  sys_caps : Int,
  mgmt_ipv4 : Array[Byte],
  pvid : Int,
  vlan_name : String,
  poe_class : Int,
) -> Array[Byte] {
  let buf = @buffer.Buffer(capacity=160)
  // Chassis ID (subtype 4 = MAC)
  let ch : Array[Byte] = [b'\x04']
  for i = 0; i < 6; i = i + 1 {
    ch.push(mac[i])
  }
  write_lldp_tlv(buf, LLDP_TLV_CHASSIS_ID, ch)
  // Port ID (subtype 5 = Interface Name)
  let pt : Array[Byte] = [b'\x05']
  let pb = ascii_bytes(port_name)
  for i = 0; i < pb.length(); i = i + 1 {
    pt.push(pb[i])
  }
  write_lldp_tlv(buf, LLDP_TLV_PORT_ID, pt)
  // TTL
  write_lldp_tlv(
    buf,
    LLDP_TLV_TTL,
    [((ttl >> 8) & 0xff).to_byte(), (ttl & 0xff).to_byte()],
  )
  // SysName
  write_lldp_tlv(buf, LLDP_TLV_SYS_NAME, ascii_bytes(sys_name))
  // SysCaps
  write_lldp_tlv(
    buf,
    LLDP_TLV_SYS_CAPS,
    [
      ((sys_caps >> 8) & 0xff).to_byte(),
      (sys_caps & 0xff).to_byte(),
      ((sys_caps >> 8) & 0xff).to_byte(),
      (sys_caps & 0xff).to_byte(),
    ],
  )
  // MgmtAddr (IPv4)
  let mgmt : Array[Byte] = [
    b'\x05', b'\x01', mgmt_ipv4[0], mgmt_ipv4[1], mgmt_ipv4[2], mgmt_ipv4[3],
    b'\x02', b'\x00', b'\x00', b'\x00', b'\x01', b'\x00',
  ]
  write_lldp_tlv(buf, LLDP_TLV_MGMT_ADDR, mgmt)
  // 802.1 PVID
  write_lldp_tlv(
    buf,
    LLDP_TLV_ORG_SPECIFIC,
    [
      b'\x00', b'\x80', b'\xc2', b'\x01',
      ((pvid >> 8) & 0xff).to_byte(), (pvid & 0xff).to_byte(),
    ],
  )
  // 802.1 VLAN Name
  let vnb = ascii_bytes(vlan_name)
  let vn_tlv : Array[Byte] = [
    b'\x00', b'\x80', b'\xc2', b'\x03',
    ((pvid >> 8) & 0xff).to_byte(), (pvid & 0xff).to_byte(),
    vnb.length().to_byte(),
  ]
  for i = 0; i < vnb.length(); i = i + 1 {
    vn_tlv.push(vnb[i])
  }
  write_lldp_tlv(buf, LLDP_TLV_ORG_SPECIFIC, vn_tlv)
  // 802.3 Power via MDI
  if poe_class > 0 {
    write_lldp_tlv(
      buf,
      LLDP_TLV_ORG_SPECIFIC,
      [b'\x00', b'\x12', b'\x0f', b'\x02', b'\x07', b'\x01', poe_class.to_byte()],
    )
  }
  // End of LLDPDU
  write_lldp_tlv(buf, LLDP_TLV_END, [])
  buf.to_bytes().to_array()
}

///|
fn write_cdp_tlv(buf : @buffer.Buffer, t : Int, body : Array[Byte]) -> Unit {
  let len = 4 + body.length()
  buf.write_byte(((t >> 8) & 0xff).to_byte())
  buf.write_byte((t & 0xff).to_byte())
  buf.write_byte(((len >> 8) & 0xff).to_byte())
  buf.write_byte((len & 0xff).to_byte())
  for i = 0; i < body.length(); i = i + 1 {
    buf.write_byte(body[i])
  }
}

///|
pub fn encode_cdp_frame(
  device_id : String,
  port_id : String,
  ttl : Int,
  caps : Int,
  mgmt_ipv4 : Array[Byte],
  native_vlan : Int,
  poe_mw : Int,
) -> Array[Byte] {
  let buf = @buffer.Buffer(capacity=128)
  buf.write_byte(b'\x02')
  buf.write_byte((ttl & 0xff).to_byte())
  buf.write_byte(b'\x00')
  buf.write_byte(b'\x00')
  write_cdp_tlv(buf, CDP_TLV_DEVICE_ID, ascii_bytes(device_id))
  write_cdp_tlv(buf, CDP_TLV_PORT_ID, ascii_bytes(port_id))
  write_cdp_tlv(
    buf,
    CDP_TLV_CAPABILITIES,
    [
      ((caps >> 24) & 0xff).to_byte(),
      ((caps >> 16) & 0xff).to_byte(),
      ((caps >> 8) & 0xff).to_byte(),
      (caps & 0xff).to_byte(),
    ],
  )
  write_cdp_tlv(
    buf,
    CDP_TLV_ADDRESSES,
    [
      b'\x00', b'\x00', b'\x00', b'\x01',
      b'\x01', b'\x01', b'\xcc',
      b'\x00', b'\x04',
      mgmt_ipv4[0], mgmt_ipv4[1], mgmt_ipv4[2], mgmt_ipv4[3],
    ],
  )
  write_cdp_tlv(
    buf,
    CDP_TLV_NATIVE_VLAN,
    [((native_vlan >> 8) & 0xff).to_byte(), (native_vlan & 0xff).to_byte()],
  )
  write_cdp_tlv(buf, CDP_TLV_DUPLEX, [b'\x01'])
  if poe_mw > 0 {
    write_cdp_tlv(
      buf,
      CDP_TLV_POWER_CONSUMP,
      [((poe_mw >> 8) & 0xff).to_byte(), (poe_mw & 0xff).to_byte()],
    )
  }
  let raw = buf.to_bytes().to_array()
  let csum = cdp_checksum(raw)
  raw[2] = ((csum >> 8) & 0xff).to_byte()
  raw[3] = (csum & 0xff).to_byte()
  raw
}
