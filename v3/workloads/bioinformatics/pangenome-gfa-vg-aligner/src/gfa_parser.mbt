// ============================================================================
// GFA v1.1 Text Parser (H / S / L / P Records + Optional Tags)
// ============================================================================

struct GfaSegment {
  id : Int
  name : String
  seq : Bytes
  rc_seq : Bytes
  tag_ln : Int
  tag_so : Int
}

struct GfaLink {
  from_seg : Int
  from_rev : Bool
  to_seg : Int
  to_rev : Bool
  overlap_len : Int
}

struct GfaPathStep {
  seg_idx : Int
  is_rev : Bool
}

struct GfaPath {
  name : String
  steps : Array[GfaPathStep]
}

struct GfaDocument {
  version : String
  segments : Array[GfaSegment]
  links : Array[GfaLink]
  paths : Array[GfaPath]
  name_to_idx : @hashmap.HashMap[String, Int]
}

fn rc_dna_byte(b : Byte) -> Byte {
  match b {
    b'A' => b'T'
    b'T' => b'A'
    b'C' => b'G'
    b'G' => b'C'
    _ => b'N'
  }
}

fn make_revcomp_bytes(seq : Bytes) -> Bytes {
  let n = seq.length()
  let buf = @buffer.Buffer(capacity=n)
  for i = n - 1; i >= 0; i = i - 1 {
    buf.write_byte(rc_dna_byte(seq[i]))
  }
  buf.to_bytes()
}

fn slice_to_string(data : Bytes, start : Int, end : Int) -> String {
  let sb = StringBuilder::new(size_hint=end - start)
  for i = start; i < end; i = i + 1 {
    sb.write_char(data[i].to_int().unsafe_to_char())
  }
  sb.to_string()
}

fn slice_to_bytes(data : Bytes, start : Int, end : Int) -> Bytes {
  let buf = @buffer.Buffer(capacity=end - start)
  for i = start; i < end; i = i + 1 {
    buf.write_byte(data[i])
  }
  buf.to_bytes()
}

fn parse_uint_slice(data : Bytes, start : Int, end : Int) -> Int {
  let mut acc = 0
  for i = start; i < end; i = i + 1 {
    let c = data[i].to_int()
    if c >= 48 && c <= 57 {
      acc = acc * 10 + (c - 48)
    }
  }
  acc
}

fn split_tab_ranges(data : Bytes, line_start : Int, line_end : Int) -> Array[(Int, Int)] {
  let fields : Array[(Int, Int)] = Array::new(capacity=8)
  let mut fstart = line_start
  for i = line_start; i < line_end; i = i + 1 {
    if data[i] == b'\t' {
      fields.push((fstart, i))
      fstart = i + 1
    }
  }
  fields.push((fstart, line_end))
  fields
}

/// Parse a complete GFA v1.1 document into WasmGC structures.
fn parse_gfa_v11(data : Bytes) -> GfaDocument {
  let mut version = "1.0"
  let segments : Array[GfaSegment] = Array::new(capacity=160)
  let links : Array[GfaLink] = Array::new(capacity=256)
  let paths : Array[GfaPath] = Array::new(capacity=8)
  let name_to_idx : @hashmap.HashMap[String, Int] = @hashmap.new(capacity=192)

  // Deferred L and P lines (in case L/P appear before S, though usually after)
  let raw_links : Array[(String, Bool, String, Bool, Int)] = Array::new(capacity=256)
  let raw_paths : Array[(String, Int, Int)] = Array::new(capacity=8)

  let n = data.length()
  let mut pos = 0
  while pos < n {
    let line_start = pos
    while pos < n && data[pos] != b'\n' {
      pos = pos + 1
    }
    let line_end = if pos > line_start && data[pos - 1] == b'\r' {
      pos - 1
    } else {
      pos
    }
    if pos < n {
      pos = pos + 1
    }
    if line_end <= line_start {
      continue
    }

    let rec_type = data[line_start]
    let fields = split_tab_ranges(data, line_start, line_end)

    if rec_type == b'H' {
      for fi = 1; fi < fields.length(); fi = fi + 1 {
        let (fs, fe) = fields[fi]
        if fe - fs >= 5 &&
          data[fs] == b'V' &&
          data[fs + 1] == b'N' &&
          data[fs + 2] == b':' {
          version = slice_to_string(data, fs + 5, fe)
        }
      }
    } else if rec_type == b'S' && fields.length() >= 3 {
      let (ns, ne) = fields[1]
      let (ss, se) = fields[2]
      let name = slice_to_string(data, ns, ne)
      let seq = slice_to_bytes(data, ss, se)
      let rc_seq = make_revcomp_bytes(seq)
      let mut tag_ln = seq.length()
      let mut tag_so = 0

      for fi = 3; fi < fields.length(); fi = fi + 1 {
        let (ts, te) = fields[fi]
        if te - ts >= 5 && data[ts + 2] == b':' && data[ts + 4] == b':' {
          if data[ts] == b'L' && data[ts + 1] == b'N' && data[ts + 3] == b'i' {
            tag_ln = parse_uint_slice(data, ts + 5, te)
          } else if data[ts] == b'S' && data[ts + 1] == b'O' && data[ts + 3] == b'i' {
            tag_so = parse_uint_slice(data, ts + 5, te)
          }
        }
      }

      let idx = segments.length()
      name_to_idx.set(name, idx)
      segments.push({ id: idx, name, seq, rc_seq, tag_ln, tag_so })
    } else if rec_type == b'L' && fields.length() >= 6 {
      let (f1s, f1e) = fields[1]
      let (o1s, _) = fields[2]
      let (f2s, f2e) = fields[3]
      let (o2s, _) = fields[4]
      let (cs, ce) = fields[5]
      let from_name = slice_to_string(data, f1s, f1e)
      let from_rev = data[o1s] == b'-'
      let to_name = slice_to_string(data, f2s, f2e)
      let to_rev = data[o2s] == b'-'
      let ovl = parse_uint_slice(data, cs, ce)
      raw_links.push((from_name, from_rev, to_name, to_rev, ovl))
    } else if rec_type == b'P' && fields.length() >= 3 {
      let (pns, pne) = fields[1]
      let (pss, pse) = fields[2]
      let pname = slice_to_string(data, pns, pne)
      raw_paths.push((pname, pss, pse))
    }
  }

  // Resolve links against segment name table
  for i = 0; i < raw_links.length(); i = i + 1 {
    let (fn1, fr1, fn2, fr2, ovl) = raw_links[i]
    match (name_to_idx.get(fn1), name_to_idx.get(fn2)) {
      (Some(u), Some(v)) =>
        links.push({
          from_seg: u,
          from_rev: fr1,
          to_seg: v,
          to_rev: fr2,
          overlap_len: ovl,
        })
      _ => ()
    }
  }

  // Resolve haplotype P paths (comma-separated `<seg_name><+|->`)
  for i = 0; i < raw_paths.length(); i = i + 1 {
    let (pname, pss, pse) = raw_paths[i]
    let steps : Array[GfaPathStep] = Array::new(capacity=96)
    let mut cur = pss
    while cur < pse {
      let mut tok_end = cur
      while tok_end < pse && data[tok_end] != b',' {
        tok_end = tok_end + 1
      }
      if tok_end - cur >= 2 {
        let orient_byte = data[tok_end - 1]
        let is_rev = orient_byte == b'-'
        let sname = slice_to_string(data, cur, tok_end - 1)
        match name_to_idx.get(sname) {
          Some(sidx) => steps.push({ seg_idx: sidx, is_rev })
          None => ()
        }
      }
      cur = tok_end + 1
    }
    paths.push({ name: pname, steps })
  }

  { version, segments, links, paths, name_to_idx }
}
