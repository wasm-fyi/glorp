fn fnv1a_bytes(h_in : UInt64, data : Bytes) -> UInt64 {
  let mut h = h_in
  for i = 0; i < data.length(); i = i + 1 {
    h = (h ^ data[i].to_uint64()) * 1099511628211UL
  }
  h
}

fn fnv1a_u64(h_in : UInt64, v_in : UInt64) -> UInt64 {
  let mut h = h_in
  let mut v = v_in
  for _i = 0; _i < 8; _i = _i + 1 {
    h = (h ^ (v & 0xFFUL)) * 1099511628211UL
    v = v >> 8
  }
  h
}

pub fn benchmark() -> UInt64 {
  let mut acc = 0x59454E5F4B535032UL // "YEN_KSP2"
  let buf = @buffer.new(size_hint=512)

  // 4 grid corridor networks with K = 16 shortest loopless paths
  for i = 0; i < 4; i = i + 1 {
    let rows = 10 + i * 2
    let cols = 12 + i * 2
    let g = gen_grid_corridor(rows, cols, 0x1122334455667788UL + i.to_uint64() * 0x9e3779b97f4a7c15UL)
    let res = yen_k_shortest(g, 0, g.num_v - 1, 16)
    if !res.all_valid {
      return 0UL
    }
    buf.reset()
    for p_idx = 0; p_idx < res.paths.length(); p_idx = p_idx + 1 {
      let p = res.paths[p_idx]
      buf.write_int_le(p.cost)
      buf.write_int_le(p.nodes.length())
      for n_idx = 0; n_idx < p.nodes.length(); n_idx = n_idx + 1 {
        buf.write_int_le(p.nodes[n_idx])
      }
    }
    acc = fnv1a_bytes(acc, buf.to_bytes())
    acc = fnv1a_u64(acc, (res.spurs_evaluated.to_uint64() << 32) | res.candidates_pushed.to_uint64())
  }

  // 3 layered transit networks with K = 20 shortest loopless paths
  for i = 0; i < 3; i = i + 1 {
    let g = gen_layered_transit(10 + i * 2, 8 + i * 2, 0xCAFEBABE12345678UL + i.to_uint64() * 0x517cc1b727220a95UL)
    let res = yen_k_shortest(g, 0, g.num_v - 1, 20)
    if !res.all_valid {
      return 0UL
    }
    buf.reset()
    for p_idx = 0; p_idx < res.paths.length(); p_idx = p_idx + 1 {
      let p = res.paths[p_idx]
      buf.write_int_le(p.cost)
      for n_idx = 0; n_idx < p.nodes.length(); n_idx = n_idx + 1 {
        buf.write_int_le(p.nodes[n_idx])
      }
    }
    acc = fnv1a_bytes(acc, buf.to_bytes())
    acc = fnv1a_u64(acc, (res.paths.length().to_uint64() << 32) | res.spurs_evaluated.to_uint64())
  }

  acc
}
