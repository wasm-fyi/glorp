///| Fragmented MP4 (fMP4) ISOBMFF corpus builder, AST digest walker, & exception validator
fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_bytes(h0 : UInt64, b : Bytes) -> UInt64 {
  let mut h = h0
  for i = 0; i < b.length(); i = i + 1 {
    h = (h ^ b[i].to_uint64()) * 1099511628211UL
  }
  h
}

fn mk_box(fourcc : UInt, payload : Mp4BoxPayload, use_largesize? : Bool = false) -> Mp4Box {
  { fourcc, use_largesize, wire_size: 0UL, payload }
}

fn build_init_segment() -> Array[Mp4Box] {
  let ftyp = mk_box(
    fcc_ftyp,
    Ftyp(
      fcc(b'i', b's', b'o', b'm'),
      0x200U,
      [
        fcc(b'i', b's', b'o', b'm'),
        fcc(b'i', b's', b'o', b'6'),
        fcc(b'm', b'p', b'4', b'1'),
        fcc(b'd', b'a', b's', b'h'),
      ],
    ),
  )

  let mvhd = mk_box(fcc_mvhd, Mvhd(1, 0U, 3800000000UL, 3800000000UL, 90000U, 0UL))

  // Video track
  let v_tkhd = mk_box(fcc_tkhd, Tkhd(0, 3U, 1U, 0UL, 1920U << 16, 1080U << 16))
  let v_mdhd = mk_box(fcc_mdhd, Mdhd(0, 0U, 90000U, 0UL))
  let v_hdlr = mk_box(fcc_hdlr, Hdlr(fcc(b'v', b'i', b'd', b'e'), b"VideoHandler"))
  let v_stbl = mk_box(
    fcc_stbl,
    Container([
      mk_box(fcc_stsd, Stsd([fcc(b'a', b'v', b'c', b'1')])),
      mk_box(fcc_stts, Stts([])),
      mk_box(fcc_stsz, Stsz(0U, [])),
    ]),
  )
  let v_minf = mk_box(fcc_minf, Container([v_stbl]))
  let v_mdia = mk_box(fcc_mdia, Container([v_mdhd, v_hdlr, v_minf]))
  let v_trak = mk_box(fcc_trak, Container([v_tkhd, v_mdia]))

  // Audio track
  let a_tkhd = mk_box(fcc_tkhd, Tkhd(0, 3U, 2U, 0UL, 0U, 0U))
  let a_mdhd = mk_box(fcc_mdhd, Mdhd(0, 0U, 48000U, 0UL))
  let a_hdlr = mk_box(fcc_hdlr, Hdlr(fcc(b's', b'o', b'u', b'n'), b"SoundHandler"))
  let a_stbl = mk_box(
    fcc_stbl,
    Container([
      mk_box(fcc_stsd, Stsd([fcc(b'm', b'p', b'4', b'a')])),
      mk_box(fcc_stts, Stts([])),
      mk_box(fcc_stsz, Stsz(0U, [])),
    ]),
  )
  let a_minf = mk_box(fcc_minf, Container([a_stbl]))
  let a_mdia = mk_box(fcc_mdia, Container([a_mdhd, a_hdlr, a_minf]))
  let a_trak = mk_box(fcc_trak, Container([a_tkhd, a_mdia]))

  let mvex = mk_box(
    fcc_mvex,
    Container([
      mk_box(fcc_trex, Trex(1U, 1U, 3000U, 0U, 0x01010000U)),
      mk_box(fcc_trex, Trex(2U, 1U, 1024U, 0U, 0x02000000U)),
    ]),
  )

  let moov = mk_box(fcc_moov, Container([mvhd, v_trak, a_trak, mvex]))
  [ftyp, moov]
}

fn build_media_fragment(seq : UInt) -> (Mp4Box, Mp4Box) {
  let samples : Array[TrunSample] = []
  let mdat_buf = Buffer(capacity=1024)
  let mut rng = 0x517CC1B727220A95UL ^ seq.to_uint64()
  for i = 0; i < 16; i = i + 1 {
    let sz = 64U + ((seq * 13U + i.reinterpret_as_uint() * 7U) % 48U)
    let is_sync = (i % 4) == 0
    let flags = if is_sync { 0x02000000U } else { 0x01010000U }
    let cts = if is_sync { 0 } else { 1500 * ((i % 3) - 1) }
    samples.push({ duration: 3000U, size: sz, flags, cts_offset: cts })
    for k = 0; k < sz.reinterpret_as_int(); k = k + 1 {
      rng = rng ^ (rng << 13)
      rng = rng ^ (rng >> 7)
      rng = rng ^ (rng << 17)
      mdat_buf.write_byte(((rng ^ k.to_uint64()) & 0xFFUL).to_byte())
    }
  }

  let mfhd = mk_box(fcc_mfhd, Mfhd(seq))
  let tfhd = mk_box(fcc_tfhd, Tfhd(0x020028U, 1U, 0UL, 3000U, 0U, 0x01010000U))
  let tfdt = mk_box(fcc_tfdt, Tfdt(1, (seq.to_uint64() - 1UL) * 48000UL))
  let trun = mk_box(fcc_trun, Trun(0x000F01U, 96, samples))
  let traf = mk_box(fcc_traf, Container([tfhd, tfdt, trun]))
  let moof = mk_box(fcc_moof, Container([mfhd, traf]))

  // Alternate 64-bit largesize==1 boxes on mdat fragments
  let mdat = mk_box(fcc_mdat, Mdat(mdat_buf.to_bytes()), use_largesize=(seq % 2U) == 0U)
  (moof, mdat)
}

fn digest_box_tree(h0 : UInt64, boxes : Array[Mp4Box]) -> UInt64 {
  let mut h = h0
  for b in boxes {
    h = fnv_u64(h, b.fourcc.to_uint64())
    h = fnv_u64(h, b.wire_size)
    h = fnv_u64(h, if b.use_largesize { 1UL } else { 0UL })
    match b.payload {
      Ftyp(maj, min, compat) => {
        h = fnv_u64(h, maj.to_uint64() ^ min.to_uint64())
        for c in compat {
          h = fnv_u64(h, c.to_uint64())
        }
      }
      Mvhd(ver, flags, ct, mt, ts, dur) => {
        h = fnv_u64(h, ver.to_uint64() ^ flags.to_uint64())
        h = fnv_u64(h, ct ^ mt ^ ts.to_uint64() ^ dur)
      }
      Tkhd(_, _, tid, dur, w, ht) => {
        h = fnv_u64(h, tid.to_uint64() ^ dur ^ w.to_uint64() ^ ht.to_uint64())
      }
      Mdhd(_, _, ts, dur) => h = fnv_u64(h, ts.to_uint64() ^ dur)
      Hdlr(ht, nm) => {
        h = fnv_u64(h, ht.to_uint64())
        h = fnv_bytes(h, nm)
      }
      Stsd(cs) =>
        for c in cs {
          h = fnv_u64(h, c.to_uint64())
        }
      Stts(es) =>
        for e in es {
          h = fnv_u64(h, e.sample_count.to_uint64() ^ e.sample_delta.to_uint64())
        }
      Stsz(ds, ss) => {
        h = fnv_u64(h, ds.to_uint64() ^ ss.length().to_uint64())
      }
      Trex(tid, di, dd, ds, df) => {
        h = fnv_u64(h, tid.to_uint64() ^ di.to_uint64() ^ dd.to_uint64() ^ ds.to_uint64() ^ df.to_uint64())
      }
      Mfhd(seq) => h = fnv_u64(h, seq.to_uint64())
      Tfhd(fl, tid, bo, dd, ds, df) => {
        h = fnv_u64(h, fl.to_uint64() ^ tid.to_uint64() ^ bo ^ dd.to_uint64() ^ ds.to_uint64() ^ df.to_uint64())
      }
      Tfdt(ver, dt) => h = fnv_u64(h, ver.to_uint64() ^ dt)
      Trun(fl, doff, samples) => {
        h = fnv_u64(h, fl.to_uint64() ^ doff.to_uint64())
        for s in samples {
          h = fnv_u64(
            h,
            s.duration.to_uint64() ^ s.size.to_uint64() ^ s.flags.to_uint64() ^ s.cts_offset.to_uint64(),
          )
        }
      }
      Mdat(raw) => h = fnv_bytes(h, raw)
      Container(ch) => h = digest_box_tree(h, ch)
      Opaque(raw) => h = fnv_bytes(h, raw)
    }
  }
  h
}

pub fn benchmark() -> UInt64 {
  let boxes = build_init_segment()
  for seq = 1U; seq <= 8U; seq = seq + 1U {
    let (moof, mdat) = build_media_fragment(seq)
    boxes.push(moof)
    boxes.push(mdat)
  }

  let wire = serialize_boxes(boxes)
  let parsed = try {
    parse_boxes(wire, 0, wire.length(), 0)
  } catch {
    _ => return 0xDEAD0001UL
  }

  if parsed.length() != boxes.length() {
    return 0xDEAD0002UL
  }

  let mut acc = 14695981039346656037UL
  acc = digest_box_tree(acc, parsed)
  acc = fnv_u64(acc, wire.length().to_uint64())

  // Exercise Wasm 3.0 exceptions on corrupt box sizes (size < 8, invalid largesize, container overrun)
  let e1 = check_box_header_guarded(fcc_mdat, 4U, 0UL, 100UL)
  let e2 = check_box_header_guarded(fcc_mdat, 1U, 10UL, 100UL)
  let e3 = check_box_header_guarded(fcc_moof, 512U, 0UL, 128UL)
  if e1 >= 0 || e2 >= 0 || e3 >= 0 {
    return 0xDEAD0003UL
  }
  acc = fnv_u64(acc, e1.to_uint64())
  acc = fnv_u64(acc, e2.to_uint64())
  acc = fnv_u64(acc, e3.to_uint64())

  // Also trigger MoonBit parser error handling on truncated wire slice
  let truncated_caught = try {
    let _ = parse_boxes(wire, 0, 24, 0)
    false
  } catch {
    CorruptBoxSize(_, _) | TruncatedBox(_, _) => true
    _ => false
  }
  if !truncated_caught {
    return 0xDEAD0004UL
  }
  fnv_u64(acc, 0x150B4FFUL)
}
