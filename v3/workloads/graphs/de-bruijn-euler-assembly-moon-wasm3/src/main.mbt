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

fn fnv1a_bytes(h_in : UInt64, b : Bytes) -> UInt64 {
  let mut h = h_in
  for i = 0; i < b.length(); i = i + 1 {
    h = (h ^ b[i].to_int().to_uint64()) * 1099511628211UL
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

fn compute_n50(contigs : Array[Bytes]) -> Int {
  let n = contigs.length()
  if n == 0 {
    return 0
  }
  let lens = FixedArray::make(n, 0)
  let mut total = 0
  for i = 0; i < n; i = i + 1 {
    lens[i] = contigs[i].length()
    total = total + lens[i]
  }
  // Insertion sort descending
  for i = 1; i < n; i = i + 1 {
    let key = lens[i]
    let mut j = i - 1
    while j >= 0 && lens[j] < key {
      lens[j + 1] = lens[j]
      j = j - 1
    }
    lens[j + 1] = key
  }
  let half = (total + 1) / 2
  let mut acc = 0
  for i = 0; i < n; i = i + 1 {
    acc = acc + lens[i]
    if acc >= half {
      return lens[i]
    }
  }
  lens[n - 1]
}

fn sort_contigs_lex(contigs : Array[Bytes]) -> Unit {
  let n = contigs.length()
  for i = 1; i < n; i = i + 1 {
    let key = contigs[i]
    let mut j = i - 1
    while j >= 0 && contigs[j] > key {
      contigs[j + 1] = contigs[j]
      j = j - 1
    }
    contigs[j + 1] = key
  }
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Circular plasmid Eulerian cycle assembly (L=600, k=15)
  {
    let plen = 600
    let plasmid = gen_dna(plen, 0x1122334455667788UL)
    let dbg = DeBruijnGraph::new(15)
    let read_len = 80
    let read_buf = FixedArray::make(read_len, b'\x00')
    for pos = 0; pos < plen; pos = pos + 10 {
      for j = 0; j < read_len; j = j + 1 {
        read_buf[j] = plasmid[(pos + j) % plen]
      }
      dbg.add_read(read_buf, read_len)
    }
    let tour = dbg.eulerian_walk(0)
    // Circular Eulerian tour length must be plen + (k - 1)
    if tour.length() != plen + 14 {
      return 0xDEAD0001UL
    }
    let contigs = dbg.extract_contigs()
    if contigs.length() != 1 || contigs[0].length() != plen + 14 {
      return 0xDEAD0002UL
    }
    h = fnv1a_u64(h, tour.length().to_uint64())
    h = fnv1a_bytes(h, tour)
  }

  // 2. Linear genome with interspersed 110-bp repeat & noisy tip reads (L=2400, k=17)
  {
    let glen = 2400
    let genome = gen_dna(glen, 0xCAFEBABEDEADBEEFUL)
    let repeat_seq = gen_dna(110, 0xABCDEF0123456789UL)
    for i = 0; i < 110; i = i + 1 {
      genome[500 + i] = repeat_seq[i]
      genome[1550 + i] = repeat_seq[i]
    }
    let dbg = DeBruijnGraph::new(17)
    let read_len = 120
    let read_buf = FixedArray::make(read_len, b'\x00')
    // High-coverage clean reads
    for pass = 0; pass < 3; pass = pass + 1 {
      for pos = 0; pos + read_len <= glen; pos = pos + 15 {
        for j = 0; j < read_len; j = j + 1 {
          read_buf[j] = genome[pos + j]
        }
        dbg.add_read(read_buf, read_len)
      }
    }
    // Also ensure tail is covered
    for j = 0; j < read_len; j = j + 1 {
      read_buf[j] = genome[glen - read_len + j]
    }
    dbg.add_read(read_buf, read_len)

    // Inject 12 low-coverage single-error tip reads at tail of reads
    let mut rng = 0x55AA33CC11229988UL
    for t = 0; t < 12; t = t + 1 {
      rng = splitmix64(rng)
      let pos = 100 + (rng % 1800UL).to_int()
      for j = 0; j < 22; j = j + 1 {
        read_buf[j] = genome[pos + j]
      }
      // Mutate last base to create a 1-edge coverage-1 tip
      read_buf[21] = ((read_buf[21].to_int() + 1) & 3).to_byte()
      dbg.add_read(read_buf, 22)
    }

    let pruned = dbg.prune_tips(1, 4)
    if pruned == 0 {
      return 0xDEAD0003UL
    }
    let contigs = dbg.extract_contigs()
    sort_contigs_lex(contigs)
    let n50 = compute_n50(contigs)
    h = fnv1a_u64(h, pruned.to_uint64())
    h = fnv1a_u64(h, contigs.length().to_uint64())
    h = fnv1a_u64(h, n50.to_uint64())
    for i = 0; i < contigs.length(); i = i + 1 {
      h = fnv1a_bytes(h, contigs[i])
    }
    let ewalk = dbg.eulerian_walk(0)
    h = fnv1a_u64(h, ewalk.length().to_uint64())
  }

  // 3. Multi-chromosome metagenome with shared horizontal transfer block (k=19)
  {
    let clen = 1200
    let shared = gen_dna(75, 0x0F1E2D3C4B5A6978UL)
    let dbg = DeBruijnGraph::new(19)
    let read_len = 100
    let read_buf = FixedArray::make(read_len, b'\x00')
    for c = 0; c < 3; c = c + 1 {
      let chr = gen_dna(clen, 0x7777000011110000UL + c.to_uint64() * 997UL)
      for i = 0; i < 75; i = i + 1 {
        chr[400 + c * 100 + i] = shared[i]
      }
      for pos = 0; pos + read_len <= clen; pos = pos + 18 {
        for j = 0; j < read_len; j = j + 1 {
          read_buf[j] = chr[pos + j]
        }
        dbg.add_read(read_buf, read_len)
      }
      for j = 0; j < read_len; j = j + 1 {
        read_buf[j] = chr[clen - read_len + j]
      }
      dbg.add_read(read_buf, read_len)
    }
    let contigs = dbg.extract_contigs()
    sort_contigs_lex(contigs)
    let n50 = compute_n50(contigs)
    h = fnv1a_u64(h, contigs.length().to_uint64())
    h = fnv1a_u64(h, n50.to_uint64())
    for i = 0; i < contigs.length(); i = i + 1 {
      h = fnv1a_bytes(h, contigs[i])
    }
  }

  h
}
