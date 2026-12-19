fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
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

fn gen_dna(len : Int, seed_in : UInt64) -> FixedArray[Byte] {
  let arr = FixedArray::make(len, b'\x00')
  let mut s = seed_in
  for i = 0; i < len; i = i + 1 {
    s = splitmix64(s)
    arr[i] = (s & 3UL).to_byte()
  }
  arr
}

fn simulate_noisy_read(
  ref_seq : FixedArray[Byte],
  start : Int,
  span : Int,
  rev_comp : Bool,
  seed_in : UInt64,
) -> (FixedArray[Byte], Int) {
  let buf = FixedArray::make(span + 128, b'\x00')
  let mut s = seed_in
  let mut qlen = 0
  let mut rpos = start
  let end = start + span

  while rpos < end && qlen < span + 120 {
    s = splitmix64(s)
    let r = s % 100UL
    if r < 2UL {
      // 2% deletion
      rpos = rpos + 1
    } else if r < 4UL {
      // 2% insertion
      s = splitmix64(s)
      buf[qlen] = (s & 3UL).to_byte()
      qlen = qlen + 1
    } else {
      let mut base = ref_seq[rpos]
      if r < 8UL {
        // 4% substitution
        s = splitmix64(s)
        base = ((base.to_int() + 1 + (s % 3UL).to_int()) & 3).to_byte()
      }
      buf[qlen] = base
      qlen = qlen + 1
      rpos = rpos + 1
    }
  }

  if rev_comp {
    let rc = FixedArray::make(qlen, b'\x00')
    for i = 0; i < qlen; i = i + 1 {
      rc[i] = (buf[qlen - 1 - i].to_int() ^ 3).to_byte()
    }
    (rc, qlen)
  } else {
    (buf, qlen)
  }
}

pub fn benchmark() -> UInt64 {
  let contig_len = 3200
  let num_contigs = 4

  // Build 4 reference contigs with a shared 700-bp mobile repeat across contigs 0 and 2
  let repeat_elem = gen_dna(700, 0xABCD1234567890EFUL)
  let contigs : Array[FixedArray[Byte]] = []
  let ref_index : Array[MinimizerHit] = []

  for c = 0; c < num_contigs; c = c + 1 {
    let seq = gen_dna(contig_len, 0x4D4D320000000001UL + c.to_uint64() * 0x9E3779B97F4A7C15UL)
    if c == 0 {
      for i = 0; i < 700; i = i + 1 {
        seq[1100 + i] = repeat_elem[i]
      }
    } else if c == 2 {
      for i = 0; i < 700; i = i + 1 {
        // Slight 2% divergence in duplicate repeat on contig 2 -> secondary chains!
        let mut b = repeat_elem[i]
        if i % 47 == 0 {
          b = ((b.to_int() + 1) & 3).to_byte()
        }
        seq[1400 + i] = b
      }
    }
    contigs.push(seq)
    let hits = extract_minimizers(seq, contig_len, c)
    for hi = 0; hi < hits.length(); hi = hi + 1 {
      ref_index.push(hits[hi])
    }
  }
  sort_minimizer_hits(ref_index)

  let mut h = 14695981039346656037UL
  h = fnv1a_u64(h, ref_index.length().to_uint64())

  // Simulate 18 long reads (including forward, reverse-complement, repeat-spanning, and multi-contig)
  let mut rng = 0xCAFEBABE00112233UL
  for r = 0; r < 18; r = r + 1 {
    rng = splitmix64(rng)
    let cid = if r % 3 == 0 { 0 } else { (rng % num_contigs.to_uint64()).to_int() }
    let start = if r % 3 == 0 {
      950 + (r * 23) % 250
    } else {
      100 + (rng % 1200UL).to_int()
    }
    let span = 1400 + (rng % 450UL).to_int()
    let rev_comp = (r & 1) == 1
    rng = splitmix64(rng)
    let (read_seq, read_len) = simulate_noisy_read(contigs[cid], start, span, rev_comp, rng)

    let qhits = extract_minimizers(read_seq, read_len, r)
    let anchors = collect_anchors(ref_index, qhits, read_len)
    let chains = chain_anchors(anchors)

    h = fnv1a_u64(h, qhits.length().to_uint64())
    h = fnv1a_u64(h, anchors.length().to_uint64())
    h = fnv1a_u64(h, chains.length().to_uint64())

    for ci = 0; ci < chains.length(); ci = ci + 1 {
      let ch = chains[ci]
      let score_q = (ch.score * 100.0).to_int().to_uint64()
      h = fnv1a_u64(h, score_q)
      h = fnv1a_u64(
        h,
        (ch.rid.to_uint64() << 48) |
        (ch.is_rev.to_uint64() << 40) |
        ((if ch.is_primary { 1UL } else { 0UL }) << 32) |
        (ch.mapq.to_uint64() << 24) |
        ch.num_anchors.to_uint64(),
      )
      h = fnv1a_u64(
        h,
        (ch.ref_start.to_uint64() << 32) | ch.ref_end.to_uint64(),
      )
    }
  }
  h
}
