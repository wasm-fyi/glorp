// Bosch CAN-FD (ISO 11898-1:2015) Controller & Wired-AND Bus Simulator
// Implements:
// - 11-bit standard & 29-bit extended arbitration IDs (CSMA/CR dominant-0 wins)
// - DLC 0..15 -> 0..64 byte CAN-FD payload mapping
// - Dynamic bit-stuffing (arb/ctrl/data) + ISO fixed stuff bits & Gray-coded stuff count
// - CRC-17 (<=16B payload, poly 0x1685B) and CRC-21 (>16B payload, poly 0x102899)
// - Multi-ECU TX/RX mailboxes, acceptance masks, and TEC/REC error state machine

let dlc_to_len_table : FixedArray[Int] = [
  0, 1, 2, 3, 4, 5, 6, 7, 8, 12, 16, 20, 24, 32, 48, 64,
]

fn dlc_to_len(dlc : Int) -> Int {
  dlc_to_len_table[dlc & 15]
}

priv struct CanFdFrame {
  id : UInt       // 11-bit or 29-bit identifier
  ide : Bool      // Extended ID flag
  brs : Bool      // Bit Rate Switch (high-speed data phase)
  esi : Bool      // Error State Indicator
  dlc : Int       // 0..15
  data : FixedArray[Byte] // Up to 64 bytes
  inject_crc_err : Bool
}

fn CanFdFrame::new(
  id : UInt,
  ide : Bool,
  brs : Bool,
  dlc : Int,
  seed : UInt,
  inject_crc_err : Bool
) -> CanFdFrame {
  let len = dlc_to_len(dlc)
  let data = FixedArray::make(64, b'\x00')
  let mut s = seed ^ id
  for i = 0; i < len; i = i + 1 {
    s = s * 1664525U + 1013904223U
    data[i] = ((s >> 16) & 0xFFU).to_byte()
  }
  { id, ide, brs, esi: false, dlc: dlc & 15, data, inject_crc_err }
}

fn crc17_step(crc : UInt, bit : Int) -> UInt {
  let msb = ((crc >> 16) & 1U).reinterpret_as_int()
  let next = (crc << 1) | bit.reinterpret_as_uint()
  let poly_applied = if (msb ^ bit) != 0 { next ^ 0x1685BU } else { next }
  poly_applied & 0x1FFFFU
}

fn crc21_step(crc : UInt, bit : Int) -> UInt {
  let msb = ((crc >> 20) & 1U).reinterpret_as_int()
  let next = (crc << 1) | bit.reinterpret_as_uint()
  let poly_applied = if (msb ^ bit) != 0 { next ^ 0x102899U } else { next }
  poly_applied & 0x1FFFFFU
}

// ISO 11898-1:2015: 3-bit Gray code for (stuff_count % 8) + even parity bit
fn encode_stuff_count(count : Int) -> Int {
  let mod8 = count & 7
  let gray = mod8 ^ (mod8 >> 1)
  let p = ((gray >> 2) ^ (gray >> 1) ^ gray) & 1
  (gray << 1) | p
}

priv struct BitEncoder {
  bits : FixedArray[Int]
  mut len : Int
  mut last_bit : Int
  mut run_len : Int
  mut stuff_count : Int
  mut crc : UInt
  use_crc21 : Bool
}

fn BitEncoder::new(use_crc21 : Bool) -> BitEncoder {
  {
    bits: FixedArray::make(1024, 1),
    len: 0,
    last_bit: 1,
    run_len: 0,
    stuff_count: 0,
    crc: if use_crc21 { 1U << 20 } else { 1U << 16 },
    use_crc21,
  }
}

fn BitEncoder::push_raw(self : BitEncoder, bit : Int, update_crc : Bool) -> Unit {
  self.bits[self.len] = bit & 1
  self.len = self.len + 1
  if update_crc {
    self.crc = if self.use_crc21 {
      crc21_step(self.crc, bit & 1)
    } else {
      crc17_step(self.crc, bit & 1)
    }
  }
}

fn BitEncoder::push_stuffed(self : BitEncoder, bit : Int) -> Unit {
  let b = bit & 1
  self.push_raw(b, true)
  if self.len == 1 {
    self.last_bit = b
    self.run_len = 1
  } else if b == self.last_bit {
    self.run_len = self.run_len + 1
    if self.run_len == 5 {
      // Dynamic stuff bit: complement of the 5 consecutive identical bits
      let stuff = b ^ 1
      self.push_raw(stuff, true)
      self.last_bit = stuff
      self.run_len = 1
      self.stuff_count = self.stuff_count + 1
    }
  } else {
    self.last_bit = b
    self.run_len = 1
  }
}

fn BitEncoder::push_bits_stuffed(self : BitEncoder, val : UInt, nbits : Int) -> Unit {
  for i = nbits - 1; i >= 0; i = i - 1 {
    self.push_stuffed(((val >> i) & 1U).reinterpret_as_int())
  }
}

// Encode a full CAN-FD frame onto wire bitstream; returns arbitration bit count
fn encode_canfd_frame(frame : CanFdFrame, esi_override : Bool) -> (BitEncoder, Int) {
  let payload_len = dlc_to_len(frame.dlc)
  let use_crc21 = payload_len > 16
  let enc = BitEncoder::new(use_crc21)

  // SOF (dominant 0)
  enc.push_stuffed(0)

  // Arbitration field
  if !frame.ide {
    // 11-bit base ID + RRS (0) + IDE (0)
    enc.push_bits_stuffed(frame.id & 0x7FFU, 11)
    enc.push_stuffed(0) // RRS
    enc.push_stuffed(0) // IDE = 0 (standard)
  } else {
    // 11-bit Base ID + SRR (1) + IDE (1) + 18-bit Ext ID + RRS (0)
    enc.push_bits_stuffed((frame.id >> 18) & 0x7FFU, 11)
    enc.push_stuffed(1) // SRR
    enc.push_stuffed(1) // IDE = 1 (extended)
    enc.push_bits_stuffed(frame.id & 0x3FFFFU, 18)
    enc.push_stuffed(0) // RRS
  }
  let arb_end_len = enc.len

  // Control field: FDF (1), res (0), BRS, ESI, DLC (4 bits)
  enc.push_stuffed(1) // FDF = 1 (CAN-FD)
  enc.push_stuffed(0) // reserved bit
  enc.push_stuffed(if frame.brs { 1 } else { 0 })
  enc.push_stuffed(if frame.esi || esi_override { 1 } else { 0 })
  enc.push_bits_stuffed(frame.dlc.reinterpret_as_uint(), 4)

  // Data field
  for i = 0; i < payload_len; i = i + 1 {
    enc.push_bits_stuffed(frame.data[i].to_int().reinterpret_as_uint(), 8)
  }

  // CRC field with fixed stuff bits (ISO 11898-1:2015):
  // First fixed stuff bit is complement of last data bit, then every 4 bits
  let crc_bits_len = if use_crc21 { 21 } else { 17 }
  let sc4 = encode_stuff_count(enc.stuff_count)
  let mut crc_val = enc.crc
  if frame.inject_crc_err {
    crc_val = crc_val ^ 0x05U
  }

  // Emit 4-bit stuff-count + crc_bits_len with fixed stuff bit before bit 0 and every 4 bits
  let total_crc_payload = 4 + crc_bits_len
  let mut prev_wire_bit = enc.last_bit
  for idx = 0; idx < total_crc_payload; idx = idx + 1 {
    if (idx % 4) == 0 {
      let fixed_stuff = prev_wire_bit ^ 1
      enc.push_raw(fixed_stuff, false)
    }
    let bit = if idx < 4 {
      (sc4 >> (3 - idx)) & 1
    } else {
      let cidx = idx - 4
      ((crc_val >> (crc_bits_len - 1 - cidx)) & 1U).reinterpret_as_int()
    }
    enc.push_raw(bit, false)
    prev_wire_bit = bit
  }
  // Trailing fixed stuff bit + CRC delimiter (1) + ACK slot (1 -> dominant driven by RX) + ACK delim (1) + EOF (7x1)
  enc.push_raw(prev_wire_bit ^ 1, false)
  enc.push_raw(1, false) // CRC delimiter
  enc.push_raw(1, false) // ACK slot (recessive from TX)
  enc.push_raw(1, false) // ACK delim
  for _e = 0; _e < 7; _e = _e + 1 {
    enc.push_raw(1, false)
  }

  (enc, arb_end_len)
}

priv struct DecodedResult {
  valid : Bool
  id : UInt
  ide : Bool
  brs : Bool
  esi : Bool
  dlc : Int
  data : FixedArray[Byte]
}

fn decode_and_verify_wire(wire : FixedArray[Int], wire_len : Int) -> DecodedResult {
  let empty_data = FixedArray::make(64, b'\x00')
  let fail : DecodedResult = {
    valid: false,
    id: 0U,
    ide: false,
    brs: false,
    esi: false,
    dlc: 0,
    data: empty_data,
  }
  if wire_len < 30 || wire[0] != 0 {
    return fail
  }

  // Destuff header & payload sequentially
  let mut pos = 0
  let mut last_b = 1
  let mut run = 0
  let mut stuff_seen = 0
  let mut crc17 = 1U << 16
  let mut crc21 = 1U << 20

  fn read_destuffed() -> Int {
    if pos >= wire_len {
      return -1
    }
    let b = wire[pos]
    pos = pos + 1
    crc17 = crc17_step(crc17, b)
    crc21 = crc21_step(crc21, b)
    if pos == 1 {
      last_b = b
      run = 1
    } else if b == last_b {
      run = run + 1
      if run == 5 {
        if pos >= wire_len {
          return -1
        }
        let sb = wire[pos]
        pos = pos + 1
        if sb == b {
          return -2 // stuff error!
        }
        crc17 = crc17_step(crc17, sb)
        crc21 = crc21_step(crc21, sb)
        last_b = sb
        run = 1
        stuff_seen = stuff_seen + 1
      }
    } else {
      last_b = b
      run = 1
    }
    b
  }

  fn read_bits(n : Int) -> Int {
    let mut acc = 0
    for _i = 0; _i < n; _i = _i + 1 {
      let b = read_destuffed()
      if b < 0 {
        return -1
      }
      acc = (acc << 1) | b
    }
    acc
  }

  let sof = read_destuffed()
  if sof != 0 {
    return fail
  }
  let base_id = read_bits(11)
  if base_id < 0 {
    return fail
  }
  let srr_or_rrs = read_destuffed()
  let ide_bit = read_destuffed()
  if srr_or_rrs < 0 || ide_bit < 0 {
    return fail
  }
  let ide = ide_bit == 1
  let full_id = if ide {
    let ext = read_bits(18)
    let rrs = read_destuffed()
    if ext < 0 || rrs < 0 {
      return fail
    }
    (base_id.reinterpret_as_uint() << 18) | ext.reinterpret_as_uint()
  } else {
    base_id.reinterpret_as_uint()
  }

  let fdf = read_destuffed()
  let res = read_destuffed()
  let brs_b = read_destuffed()
  let esi_b = read_destuffed()
  let dlc = read_bits(4)
  if fdf != 1 || res < 0 || brs_b < 0 || esi_b < 0 || dlc < 0 {
    return fail
  }

  let payload_len = dlc_to_len(dlc)
  let out_data = FixedArray::make(64, b'\x00')
  for i = 0; i < payload_len; i = i + 1 {
    let byte_val = read_bits(8)
    if byte_val < 0 {
      return fail
    }
    out_data[i] = byte_val.to_byte()
  }

  let use_crc21 = payload_len > 16
  let expected_crc = if use_crc21 { crc21 } else { crc17 }
  let crc_bits_len = if use_crc21 { 21 } else { 17 }
  let total_crc_payload = 4 + crc_bits_len

  let mut rx_sc4 = 0
  let mut rx_crc = 0U
  let mut prev_wire = last_b
  for idx = 0; idx < total_crc_payload; idx = idx + 1 {
    if (idx % 4) == 0 {
      if pos >= wire_len {
        return fail
      }
      let fs = wire[pos]
      pos = pos + 1
      if fs != (prev_wire ^ 1) {
        return fail // fixed stuff error
      }
    }
    if pos >= wire_len {
      return fail
    }
    let b = wire[pos]
    pos = pos + 1
    prev_wire = b
    if idx < 4 {
      rx_sc4 = (rx_sc4 << 1) | b
    } else {
      rx_crc = (rx_crc << 1) | b.reinterpret_as_uint()
    }
  }

  if rx_sc4 != encode_stuff_count(stuff_seen) {
    return fail
  }
  if rx_crc != expected_crc {
    return fail
  }

  {
    valid: true,
    id: full_id,
    ide,
    brs: brs_b == 1,
    esi: esi_b == 1,
    dlc,
    data: out_data,
  }
}

priv struct EcuNode {
  node_id : Int
  filter_id : UInt
  filter_mask : UInt
  tx_queue : Array[CanFdFrame]
  rx_mailbox : Array[DecodedResult]
  mut tec : Int
  mut rec : Int
  mut tx_ok : UInt64
  mut rx_ok : UInt64
  mut arb_losses : UInt64
  mut crc_errors : UInt64
}

fn EcuNode::new(node_id : Int, filter_id : UInt, filter_mask : UInt) -> EcuNode {
  {
    node_id,
    filter_id,
    filter_mask,
    tx_queue: [],
    rx_mailbox: [],
    tec: 0,
    rec: 0,
    tx_ok: 0UL,
    rx_ok: 0UL,
    arb_losses: 0UL,
    crc_errors: 0UL,
  }
}

fn EcuNode::is_bus_off(self : EcuNode) -> Bool {
  self.tec >= 256
}

fn EcuNode::is_error_passive(self : EcuNode) -> Bool {
  self.tec >= 128 || self.rec >= 128
}

priv struct CanFdBus {
  nodes : FixedArray[EcuNode]
  mut total_frames : UInt64
  mut total_arb_contests : UInt64
  mut total_error_frames : UInt64
}

fn CanFdBus::new() -> CanFdBus {
  let nodes = FixedArray::makei(6, fn(i) {
    // Each ECU accepts specific ID ranges via hardware acceptance mask
    let f_id = match i {
      0 => 0x100U
      1 => 0x180U
      2 => 0x200U
      3 => 0x300U
      4 => 0x400U
      _ => 0x000U // Gateway accepts all frames
    }
    let f_mask = if i == 5 { 0x000U } else { 0x700U }
    EcuNode::new(i, f_id, f_mask)
  })
  { nodes, total_frames: 0UL, total_arb_contests: 0UL, total_error_frames: 0UL }
}

fn CanFdBus::run_until_idle(self : CanFdBus, max_slots : Int) -> Unit {
  let mut slots = 0
  while slots < max_slots {
    slots = slots + 1
    // Collect active contenders with pending TX frames
    let contenders : Array[Int] = []
    for i = 0; i < self.nodes.length(); i = i + 1 {
      if !self.nodes[i].is_bus_off() && self.nodes[i].tx_queue.length() > 0 {
        contenders.push(i)
      }
    }
    if contenders.length() == 0 {
      break
    }

    // Encode each contender's head frame and run bitwise wired-AND CSMA/CR arbitration
    let encs : Array[BitEncoder] = []
    let arb_lens : Array[Int] = []
    let active : Array[Bool] = []
    let mut max_arb = 0
    for c = 0; c < contenders.length(); c = c + 1 {
      let n = self.nodes[contenders[c]]
      let (enc, alen) = encode_canfd_frame(n.tx_queue[0], n.is_error_passive())
      encs.push(enc)
      arb_lens.push(alen)
      active.push(true)
      if alen > max_arb {
        max_arb = alen
      }
    }

    if contenders.length() > 1 {
      self.total_arb_contests = self.total_arb_contests + 1UL
    }

    let mut winner_idx = 0
    for bit_pos = 0; bit_pos < max_arb; bit_pos = bit_pos + 1 {
      // Wired-AND: 0 (dominant) if ANY active node drives 0
      let mut bus_bit = 1
      for c = 0; c < contenders.length(); c = c + 1 {
        if active[c] && bit_pos < encs[c].len {
          if encs[c].bits[bit_pos] == 0 {
            bus_bit = 0
          }
        }
      }
      for c = 0; c < contenders.length(); c = c + 1 {
        if active[c] && bit_pos < arb_lens[c] {
          if encs[c].bits[bit_pos] != bus_bit {
            active[c] = false
            self.nodes[contenders[c]].arb_losses = self.nodes[contenders[c]].arb_losses + 1UL
          }
        }
      }
    }
    for c = 0; c < contenders.length(); c = c + 1 {
      if active[c] {
        winner_idx = c
        break
      }
    }

    let win_node_idx = contenders[winner_idx]
    let win_node = self.nodes[win_node_idx]
    let win_enc = encs[winner_idx]
    let decoded = decode_and_verify_wire(win_enc.bits, win_enc.len)

    if decoded.valid {
      // Pop transmitted frame and update TEC
      let _sent = win_node.tx_queue.remove(0)
      win_node.tx_ok = win_node.tx_ok + 1UL
      if win_node.tec > 0 {
        win_node.tec = win_node.tec - 1
      }
      self.total_frames = self.total_frames + 1UL

      // Deliver to all non-sender nodes passing acceptance mask
      for r = 0; r < self.nodes.length(); r = r + 1 {
        if r == win_node_idx {
          continue
        }
        let rx = self.nodes[r]
        if rx.rec > 0 {
          rx.rec = rx.rec - 1
        }
        if ((decoded.id & rx.filter_mask) == (rx.filter_id & rx.filter_mask)) {
          rx.rx_ok = rx.rx_ok + 1UL
          rx.rx_mailbox.push(decoded)
        }
      }
    } else {
      // CRC/Stuff error -> Active Error Frame! Clear error injection for retransmission
      self.total_error_frames = self.total_error_frames + 1UL
      win_node.tec = win_node.tec + 8
      let old = win_node.tx_queue[0]
      win_node.tx_queue[0] = {
        id: old.id,
        ide: old.ide,
        brs: old.brs,
        esi: old.esi,
        dlc: old.dlc,
        data: old.data,
        inject_crc_err: false,
      }
      for r = 0; r < self.nodes.length(); r = r + 1 {
        if r != win_node_idx {
          self.nodes[r].rec = self.nodes[r].rec + 1
          self.nodes[r].crc_errors = self.nodes[r].crc_errors + 1UL
        }
      }
    }
  }
}
