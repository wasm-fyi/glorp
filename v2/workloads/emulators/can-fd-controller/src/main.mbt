fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

pub fn benchmark() -> UInt64 {
  let bus = CanFdBus::new()

  // Enqueue 48 CAN-FD frames across 6 ECUs (11-bit & 29-bit IDs, DLC 0..15 up to 64 bytes)
  // Simultaneous enqueueing forces CSMA/CR arbitration contests on every burst!
  for burst = 0; burst < 8; burst = burst + 1 {
    // Powertrain high-priority standard 11-bit frames (0x100..0x17F) -> CRC-17 (<=16B) and CRC-21 (>16B)
    bus.nodes[0].tx_queue.push(
      CanFdFrame::new(
        (0x110 + burst * 3).reinterpret_as_uint(),
        false,
        true,
        8 + (burst % 8),
        (burst * 97 + 11).reinterpret_as_uint(),
        burst == 3, // Inject 1 transient CRC error in burst 3 -> verify error frame + retransmit!
      ),
    )
    // ABS/ESC brake telemetry (0x180..0x1FF)
    bus.nodes[1].tx_queue.push(
      CanFdFrame::new(
        (0x188 + burst * 2).reinterpret_as_uint(),
        false,
        true,
        10 + (burst % 6), // DLC 10..15 (16..64 bytes)
        (burst * 131 + 29).reinterpret_as_uint(),
        false,
      ),
    )
    // ADAS Radar extended 29-bit 64-byte point-cloud frames
    bus.nodes[2].tx_queue.push(
      CanFdFrame::new(
        (0x18DA0100 + burst * 17).reinterpret_as_uint(),
        true,
        true,
        15, // 64 bytes -> CRC-21
        (burst * 251 + 7).reinterpret_as_uint(),
        false,
      ),
    )
    // BMS battery pack monitoring
    bus.nodes[3].tx_queue.push(
      CanFdFrame::new(
        (0x320 + burst * 5).reinterpret_as_uint(),
        false,
        false,
        9 + (burst % 4),
        (burst * 73 + 53).reinterpret_as_uint(),
        false,
      ),
    )
    // Steering EPS
    bus.nodes[4].tx_queue.push(
      CanFdFrame::new(
        (0x410 + burst).reinterpret_as_uint(),
        false,
        true,
        6 + (burst % 5),
        (burst * 193 + 3).reinterpret_as_uint(),
        false,
      ),
    )
    // Gateway diagnostic extended frame
    bus.nodes[5].tx_queue.push(
      CanFdFrame::new(
        (0x1FFFFFF0 - burst * 9).reinterpret_as_uint(),
        true,
        true,
        12, // 24 bytes
        (burst * 313 + 41).reinterpret_as_uint(),
        false,
      ),
    )

    bus.run_until_idle(32)
  }

  let mut h = 14695981039346656037UL
  h = fnv1a_u64(h, bus.total_frames)
  h = fnv1a_u64(h, bus.total_arb_contests)
  h = fnv1a_u64(h, bus.total_error_frames)

  for i = 0; i < bus.nodes.length(); i = i + 1 {
    let n = bus.nodes[i]
    h = fnv1a_u64(h, n.node_id.to_uint64())
    h = fnv1a_u64(h, n.tx_ok)
    h = fnv1a_u64(h, n.rx_ok)
    h = fnv1a_u64(h, n.arb_losses)
    h = fnv1a_u64(h, n.crc_errors)
    h = fnv1a_u64(h, n.tec.to_uint64())
    h = fnv1a_u64(h, n.rec.to_uint64())
    for m = 0; m < n.rx_mailbox.length(); m = m + 1 {
      let frame = n.rx_mailbox[m]
      let flags = (if frame.ide { 1UL } else { 0UL }) |
        (if frame.brs { 2UL } else { 0UL }) |
        (if frame.esi { 4UL } else { 0UL })
      h = fnv1a_u64(h, frame.id.to_uint64() | (flags << 32))
      h = fnv1a_u64(h, frame.dlc.to_uint64())
      let plen = dlc_to_len(frame.dlc)
      for b = 0; b < plen; b = b + 1 {
        h = (h ^ frame.data[b].to_int().to_uint64()) * 1099511628211UL
      }
    }
  }
  h
}
