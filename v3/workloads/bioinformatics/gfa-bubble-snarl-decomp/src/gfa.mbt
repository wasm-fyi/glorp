// ============================================================================
// GFA v1.1 Bidirected Pangenome Graph Generator & Parser (WasmGC)
// ============================================================================

struct GfaSegment {
  id : Int
  name : String
  seq_len : Int
}

struct GfaLink {
  from_seg : Int
  from_rev : Bool
  to_seg : Int
  to_rev : Bool
}

struct GfaPath {
  name : String
  steps : Array[Int] // encoded side-to-side traversal: seg_id * 2 + (is_rev ? 1 : 0)
}

struct GfaGraph {
  segments : Array[GfaSegment]
  links : Array[GfaLink]
  paths : Array[GfaPath]
  // Bidirected graph sides: 2 * seg_id (left / '-' exit) and 2 * seg_id + 1 (right / '+' exit)
  side_adj : Array[Array[Int]]
  name_to_id : @hashmap.HashMap[String, Int]
}

fn prng_next(state : Ref[UInt64]) -> UInt64 {
  let mut z = state.val + 0x9E3779B97F4A7C15UL
  state.val = z
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 0x100000001B3UL
  x ^ (x >> 32)
}

fn write_ascii(buf : @buffer.Buffer, s : String) -> Unit {
  for i = 0; i < s.length(); i = i + 1 {
    buf.write_byte(s[i].to_int().to_byte())
  }
}

fn write_uint(buf : @buffer.Buffer, v : Int) -> Unit {
  if v == 0 {
    buf.write_byte(b'0')
    return
  }
  let digits : Array[Byte] = Array::new(capacity=12)
  let mut x = v
  while x > 0 {
    digits.push((48 + (x % 10)).to_byte())
    x = x / 10
  }
  for i = digits.length() - 1; i >= 0; i = i - 1 {
    buf.write_byte(digits[i])
  }
}

fn write_dna(buf : @buffer.Buffer, len : Int, rng : Ref[UInt64]) -> Unit {
  let bases = [b'A', b'C', b'G', b'T']
  for i = 0; i < len; i = i + 1 {
    let idx = (prng_next(rng) & 3UL).to_int()
    buf.write_byte(bases[idx])
  }
}

fn emit_seg(
  buf : @buffer.Buffer,
  id : Int,
  len : Int,
  rng : Ref[UInt64],
) -> Unit {
  write_ascii(buf, "S\ts")
  write_uint(buf, id)
  buf.write_byte(b'\t')
  write_dna(buf, len, rng)
  buf.write_byte(b'\n')
}

fn emit_link(
  buf : @buffer.Buffer,
  u : Int,
  u_rev : Bool,
  v : Int,
  v_rev : Bool,
) -> Unit {
  write_ascii(buf, "L\ts")
  write_uint(buf, u)
  buf.write_byte(b'\t')
  buf.write_byte(if u_rev { b'-' } else { b'+' })
  write_ascii(buf, "\ts")
  write_uint(buf, v)
  buf.write_byte(b'\t')
  buf.write_byte(if v_rev { b'-' } else { b'+' })
  write_ascii(buf, "\t0M\n")
}

/// Generate a realistic bidirected pangenome GFA v1.1 document containing:
/// - Simple SNP/indel ultrabubbles
/// - Multi-allelic complex ultrabubbles
/// - Nested ultrabubbles (bubbles nested inside alternate alleles)
/// - Bidirected inversions (creating inverted snarls / ultrabubbles)
/// - Tandem repeat back-edges (cyclic snarls)
/// - Dead-end tip alleles (tipped snarls)
fn generate_pangenome_gfa(locus_idx : Int, rng : Ref[UInt64]) -> Bytes {
  let buf = @buffer.Buffer(capacity=16384)
  write_ascii(buf, "H\tVN:Z:1.1\n")

  let mut next_id = 1
  let num_blocks = 12 + (locus_idx % 3) * 3
  let anchors : Array[Int] = Array::new(capacity=num_blocks + 2)
  let hap1 : Array[(Int, Bool)] = Array::new(capacity=128)
  let hap2 : Array[(Int, Bool)] = Array::new(capacity=128)

  // Initial anchor segment
  let a0 = next_id
  next_id = next_id + 1
  emit_seg(buf, a0, 48, rng)
  anchors.push(a0)
  hap1.push((a0, false))
  hap2.push((a0, false))

  for b = 0; b < num_blocks; b = b + 1 {
    let prev = anchors[anchors.length() - 1]
    let next_a = next_id
    next_id = next_id + 1
    let kind = (b + locus_idx) % 6

    if kind == 0 {
      // Simple biallelic SNP/indel ultrabubble
      let alt1 = next_id
      let alt2 = next_id + 1
      next_id = next_id + 2
      emit_seg(buf, alt1, 18, rng)
      emit_seg(buf, alt2, 24, rng)
      emit_seg(buf, next_a, 44, rng)
      emit_link(buf, prev, false, alt1, false)
      emit_link(buf, prev, false, alt2, false)
      emit_link(buf, alt1, false, next_a, false)
      emit_link(buf, alt2, false, next_a, false)
      hap1.push((alt1, false))
      hap2.push((alt2, false))
    } else if kind == 1 {
      // Nested ultrabubble: outer bubble with an inner biallelic bubble on upper arm
      let up_in = next_id
      let in1 = next_id + 1
      let in2 = next_id + 2
      let up_out = next_id + 3
      let low_arm = next_id + 4
      next_id = next_id + 5
      emit_seg(buf, up_in, 16, rng)
      emit_seg(buf, in1, 12, rng)
      emit_seg(buf, in2, 15, rng)
      emit_seg(buf, up_out, 16, rng)
      emit_seg(buf, low_arm, 38, rng)
      emit_seg(buf, next_a, 46, rng)

      emit_link(buf, prev, false, up_in, false)
      emit_link(buf, up_in, false, in1, false)
      emit_link(buf, up_in, false, in2, false)
      emit_link(buf, in1, false, up_out, false)
      emit_link(buf, in2, false, up_out, false)
      emit_link(buf, up_out, false, next_a, false)

      emit_link(buf, prev, false, low_arm, false)
      emit_link(buf, low_arm, false, next_a, false)

      hap1.push((up_in, false))
      hap1.push((in1, false))
      hap1.push((up_out, false))
      hap2.push((low_arm, false))
    } else if kind == 2 {
      // Bidirected inversion ultrabubble: alt1 forward, alt2 inverted ('-')
      let inv_fwd = next_id
      let inv_rev = next_id + 1
      next_id = next_id + 2
      emit_seg(buf, inv_fwd, 30, rng)
      emit_seg(buf, inv_rev, 30, rng)
      emit_seg(buf, next_a, 42, rng)

      emit_link(buf, prev, false, inv_fwd, false)
      emit_link(buf, inv_fwd, false, next_a, false)
      // Inverted orientation path: prev+ -> inv_rev- -> next_a+
      emit_link(buf, prev, false, inv_rev, true)
      emit_link(buf, inv_rev, true, next_a, false)

      hap1.push((inv_fwd, false))
      hap2.push((inv_rev, true))
    } else if kind == 3 {
      // Multi-allelic 3-way bubble with nested sub-bubble and deletion shortcut
      let br1 = next_id
      let br2a = next_id + 1
      let br2b = next_id + 2
      let br2c = next_id + 3
      next_id = next_id + 4
      emit_seg(buf, br1, 22, rng)
      emit_seg(buf, br2a, 14, rng)
      emit_seg(buf, br2b, 14, rng)
      emit_seg(buf, br2c, 14, rng)
      emit_seg(buf, next_a, 40, rng)

      emit_link(buf, prev, false, br1, false)
      emit_link(buf, br1, false, next_a, false)
      emit_link(buf, prev, false, br2a, false)
      emit_link(buf, br2a, false, br2b, false)
      emit_link(buf, br2a, false, br2c, false)
      emit_link(buf, br2b, false, next_a, false)
      emit_link(buf, br2c, false, next_a, false)
      // Deletion edge directly from prev to next_a
      emit_link(buf, prev, false, next_a, false)

      hap1.push((br1, false))
      hap2.push((br2a, false))
      hap2.push((br2b, false))
    } else if kind == 4 {
      // Tandem repeat cyclic snarl (back-edge inside bubble creates cycle)
      let rep_core = next_id
      let rep_loop = next_id + 1
      let alt_skip = next_id + 2
      next_id = next_id + 3
      emit_seg(buf, rep_core, 26, rng)
      emit_seg(buf, rep_loop, 18, rng)
      emit_seg(buf, alt_skip, 28, rng)
      emit_seg(buf, next_a, 44, rng)

      emit_link(buf, prev, false, rep_core, false)
      emit_link(buf, rep_core, false, rep_loop, false)
      emit_link(buf, rep_loop, false, rep_core, false) // cycle!
      emit_link(buf, rep_core, false, next_a, false)
      emit_link(buf, prev, false, alt_skip, false)
      emit_link(buf, alt_skip, false, next_a, false)

      hap1.push((rep_core, false))
      hap1.push((rep_loop, false))
      hap1.push((rep_core, false))
      hap2.push((alt_skip, false))
    } else {
      // Tipped snarl: dead-end assembly spur branching off an internal segment
      let main_arm = next_id
      let tip_node = next_id + 1
      let alt_arm = next_id + 2
      next_id = next_id + 3
      emit_seg(buf, main_arm, 20, rng)
      emit_seg(buf, tip_node, 16, rng)
      emit_seg(buf, alt_arm, 24, rng)
      emit_seg(buf, next_a, 48, rng)

      emit_link(buf, prev, false, main_arm, false)
      emit_link(buf, main_arm, false, tip_node, false) // dead-end tip
      emit_link(buf, main_arm, false, next_a, false)
      emit_link(buf, prev, false, alt_arm, false)
      emit_link(buf, alt_arm, false, next_a, false)

      hap1.push((main_arm, false))
      hap2.push((alt_arm, false))
    }

    anchors.push(next_a)
    hap1.push((next_a, false))
    hap2.push((next_a, false))
  }

  // Emit P haplotype paths
  write_ascii(buf, "P\thap1\t")
  for i = 0; i < hap1.length(); i = i + 1 {
    if i > 0 {
      buf.write_byte(b',')
    }
    let (sid, rev) = hap1[i]
    buf.write_byte(b's')
    write_uint(buf, sid)
    buf.write_byte(if rev { b'-' } else { b'+' })
  }
  write_ascii(buf, "\t*\n")

  write_ascii(buf, "P\thap2\t")
  for i = 0; i < hap2.length(); i = i + 1 {
    if i > 0 {
      buf.write_byte(b',')
    }
    let (sid, rev) = hap2[i]
    buf.write_byte(b's')
    write_uint(buf, sid)
    buf.write_byte(if rev { b'-' } else { b'+' })
  }
  write_ascii(buf, "\t*\n")

  buf.to_bytes()
}

fn slice_to_string(data : Bytes, start : Int, end : Int) -> String {
  let sb = StringBuilder::new(size_hint=end - start)
  for i = start; i < end; i = i + 1 {
    sb.write_char(data[i].to_int().unsafe_to_char())
  }
  sb.to_string()
}

fn add_unique_adj(adj : Array[Array[Int]], a : Int, b : Int) -> Unit {
  let list_a = adj[a]
  for i = 0; i < list_a.length(); i = i + 1 {
    if list_a[i] == b {
      return
    }
  }
  list_a.push(b)
}

fn parse_gfa_graph(raw : Bytes) -> GfaGraph {
  let segments : Array[GfaSegment] = Array::new(capacity=128)
  let raw_links : Array[(String, Bool, String, Bool)] = Array::new(capacity=256)
  let raw_paths : Array[(String, Array[(String, Bool)])] = Array::new(capacity=4)
  let name_to_id : @hashmap.HashMap[String, Int] = @hashmap.new()

  let n = raw.length()
  let mut line_start = 0
  while line_start < n {
    let mut line_end = line_start
    while line_end < n && raw[line_end] != b'\n' {
      line_end = line_end + 1
    }
    if line_end > line_start {
      let tag = raw[line_start]
      if tag == b'S' {
        // S <tab> name <tab> seq
        let mut p = line_start + 2
        let name_s = p
        while p < line_end && raw[p] != b'\t' {
          p = p + 1
        }
        let name = slice_to_string(raw, name_s, p)
        p = p + 1
        let seq_s = p
        while p < line_end && raw[p] != b'\t' {
          p = p + 1
        }
        let seq_len = p - seq_s
        let id = segments.length()
        name_to_id.set(name, id)
        segments.push({ id, name, seq_len })
      } else if tag == b'L' {
        // L <tab> u <tab> +/- <tab> v <tab> +/- <tab> cigar
        let mut p = line_start + 2
        let u_s = p
        while p < line_end && raw[p] != b'\t' {
          p = p + 1
        }
        let u_name = slice_to_string(raw, u_s, p)
        p = p + 1
        let u_rev = raw[p] == b'-'
        p = p + 2
        let v_s = p
        while p < line_end && raw[p] != b'\t' {
          p = p + 1
        }
        let v_name = slice_to_string(raw, v_s, p)
        p = p + 1
        let v_rev = raw[p] == b'-'
        raw_links.push((u_name, u_rev, v_name, v_rev))
      } else if tag == b'P' {
        // P <tab> name <tab> s1+,s2-,...
        let mut p = line_start + 2
        let pn_s = p
        while p < line_end && raw[p] != b'\t' {
          p = p + 1
        }
        let pname = slice_to_string(raw, pn_s, p)
        p = p + 1
        let steps_s = p
        while p < line_end && raw[p] != b'\t' {
          p = p + 1
        }
        let steps_e = p
        let steps : Array[(String, Bool)] = Array::new(capacity=64)
        let mut cur = steps_s
        while cur < steps_e {
          let mut nxt = cur
          while nxt < steps_e && raw[nxt] != b',' {
            nxt = nxt + 1
          }
          if nxt > cur + 1 {
            let sname = slice_to_string(raw, cur, nxt - 1)
            let is_rev = raw[nxt - 1] == b'-'
            steps.push((sname, is_rev))
          }
          cur = nxt + 1
        }
        raw_paths.push((pname, steps))
      }
    }
    line_start = line_end + 1
  }

  let num_sides = segments.length() * 2
  let side_adj : Array[Array[Int]] = Array::new(capacity=num_sides)
  for i = 0; i < num_sides; i = i + 1 {
    side_adj.push(Array::new(capacity=4))
  }

  let links : Array[GfaLink] = Array::new(capacity=raw_links.length())
  for i = 0; i < raw_links.length(); i = i + 1 {
    let (un, ur, vn, vr) = raw_links[i]
    match (name_to_id.get(un), name_to_id.get(vn)) {
      (Some(u), Some(v)) => {
        links.push({ from_seg: u, from_rev: ur, to_seg: v, to_rev: vr })
        let u_exit = if ur { 2 * u } else { 2 * u + 1 }
        let v_entry = if vr { 2 * v + 1 } else { 2 * v }
        add_unique_adj(side_adj, u_exit, v_entry)
        add_unique_adj(side_adj, v_entry, u_exit)
      }
      _ => ()
    }
  }

  let paths : Array[GfaPath] = Array::new(capacity=raw_paths.length())
  for i = 0; i < raw_paths.length(); i = i + 1 {
    let (pname, raw_steps) = raw_paths[i]
    let steps : Array[Int] = Array::new(capacity=raw_steps.length())
    for j = 0; j < raw_steps.length(); j = j + 1 {
      let (sname, is_rev) = raw_steps[j]
      match name_to_id.get(sname) {
        Some(sid) => steps.push(sid * 2 + (if is_rev { 1 } else { 0 }))
        None => ()
      }
    }
    paths.push({ name: pname, steps })
  }

  { segments, links, paths, side_adj, name_to_id }
}
