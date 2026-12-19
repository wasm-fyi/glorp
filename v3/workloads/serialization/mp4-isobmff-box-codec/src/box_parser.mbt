///| Wasm 3.0 exception-guarded ISOBMFF box parser
extern "wasm" fn mp4_exn_check_box_header(
  fourcc : UInt,
  size32 : UInt,
  largesize64 : UInt64,
  parent_rem : UInt64,
) -> Int = "mp4_exn" "mp4_exn_check_box_header"

pub fn check_box_header_guarded(
  fourcc : UInt,
  size32 : UInt,
  largesize64 : UInt64,
  parent_rem : UInt64,
) -> Int {
  mp4_exn_check_box_header(fourcc, size32, largesize64, parent_rem)
}

fn read_u32_be(data : Bytes, pos : Int) -> UInt {
  (data[pos].to_uint() << 24) |
  (data[pos + 1].to_uint() << 16) |
  (data[pos + 2].to_uint() << 8) |
  data[pos + 3].to_uint()
}

fn read_u64_be(data : Bytes, pos : Int) -> UInt64 {
  (read_u32_be(data, pos).to_uint64() << 32) |
  read_u32_be(data, pos + 4).to_uint64()
}

fn is_container_fourcc(t : UInt) -> Bool {
  t == fcc_moov ||
  t == fcc_trak ||
  t == fcc_mdia ||
  t == fcc_minf ||
  t == fcc_stbl ||
  t == fcc_mvex ||
  t == fcc_moof ||
  t == fcc_traf
}

pub fn parse_boxes(
  data : Bytes,
  start : Int,
  end : Int,
  depth : Int,
) -> Array[Mp4Box] raise Mp4Error {
  if depth > 16 {
    raise UnmatchedContainer(0U)
  }
  let res : Array[Mp4Box] = []
  let mut pos = start
  while pos < end {
    let rem = end - pos
    if rem < 8 {
      raise TruncatedBox(0U, rem)
    }
    let size32 = read_u32_be(data, pos)
    let fourcc = read_u32_be(data, pos + 4)
    let mut large64 = 0UL
    if size32 == 1U {
      if rem < 16 {
        raise TruncatedBox(fourcc, rem)
      }
      large64 = read_u64_be(data, pos + 8)
    }

    // Invoke Wasm 3.0 try_table/throw exception guard for box framing validation
    let hdr_len = mp4_exn_check_box_header(
      fourcc,
      size32,
      large64,
      rem.to_uint64(),
    )
    if hdr_len < 0 {
      raise CorruptBoxSize(fourcc, if size32 == 1U { large64 } else { size32.to_uint64() })
    }

    let box_len64 : UInt64 = if size32 == 1U {
      large64
    } else if size32 == 0U {
      rem.to_uint64()
    } else {
      size32.to_uint64()
    }
    let box_len = box_len64.to_int()
    let body_start = pos + hdr_len
    let body_end = pos + box_len
    let body_len = body_end - body_start

    let payload : Mp4BoxPayload = if is_container_fourcc(fourcc) {
      Container(parse_boxes(data, body_start, body_end, depth + 1))
    } else if fourcc == fcc_ftyp {
      if body_len < 8 {
        raise TruncatedBox(fourcc, body_len)
      }
      let major = read_u32_be(data, body_start)
      let minor = read_u32_be(data, body_start + 4)
      let brands : Array[UInt] = []
      let mut p = body_start + 8
      while p + 4 <= body_end {
        brands.push(read_u32_be(data, p))
        p = p + 4
      }
      Ftyp(major, minor, brands)
    } else if fourcc == fcc_mvhd {
      if body_len < 24 {
        raise InvalidFullBox(fourcc, body_len)
      }
      let ver = data[body_start].to_int()
      let flags = read_u32_be(data, body_start) & 0x00FFFFFFU
      if ver == 1 && body_len >= 32 {
        let ct = read_u64_be(data, body_start + 4)
        let mt = read_u64_be(data, body_start + 12)
        let ts = read_u32_be(data, body_start + 20)
        let dur = read_u64_be(data, body_start + 24)
        Mvhd(ver, flags, ct, mt, ts, dur)
      } else {
        let ct = read_u32_be(data, body_start + 4).to_uint64()
        let mt = read_u32_be(data, body_start + 8).to_uint64()
        let ts = read_u32_be(data, body_start + 12)
        let dur = read_u32_be(data, body_start + 16).to_uint64()
        Mvhd(ver, flags, ct, mt, ts, dur)
      }
    } else if fourcc == fcc_tkhd {
      if body_len < 24 {
        raise InvalidFullBox(fourcc, body_len)
      }
      let ver = data[body_start].to_int()
      let flags = read_u32_be(data, body_start) & 0x00FFFFFFU
      if ver == 1 && body_len >= 36 {
        let tid = read_u32_be(data, body_start + 20)
        let dur = read_u64_be(data, body_start + 28)
        let w = if body_len >= 96 { read_u32_be(data, body_start + 88) } else { 0U }
        let h = if body_len >= 96 { read_u32_be(data, body_start + 92) } else { 0U }
        Tkhd(ver, flags, tid, dur, w, h)
      } else {
        let tid = read_u32_be(data, body_start + 12)
        let dur = read_u32_be(data, body_start + 20).to_uint64()
        let w = if body_len >= 84 { read_u32_be(data, body_start + 76) } else { 0U }
        let h = if body_len >= 84 { read_u32_be(data, body_start + 80) } else { 0U }
        Tkhd(ver, flags, tid, dur, w, h)
      }
    } else if fourcc == fcc_mdhd {
      if body_len < 20 {
        raise InvalidFullBox(fourcc, body_len)
      }
      let ver = data[body_start].to_int()
      let flags = read_u32_be(data, body_start) & 0x00FFFFFFU
      if ver == 1 && body_len >= 32 {
        Mdhd(ver, flags, read_u32_be(data, body_start + 20), read_u64_be(data, body_start + 24))
      } else {
        Mdhd(ver, flags, read_u32_be(data, body_start + 12), read_u32_be(data, body_start + 16).to_uint64())
      }
    } else if fourcc == fcc_hdlr {
      if body_len < 24 {
        raise InvalidFullBox(fourcc, body_len)
      }
      let htype = read_u32_be(data, body_start + 8)
      let name = data[body_start + 24:body_end].to_owned()
      Hdlr(htype, name)
    } else if fourcc == fcc_stsd {
      if body_len < 8 {
        raise InvalidFullBox(fourcc, body_len)
      }
      let cnt = read_u32_be(data, body_start + 4).reinterpret_as_int()
      let codecs : Array[UInt] = []
      let mut p = body_start + 8
      for _i = 0; _i < cnt; _i = _i + 1 {
        if p + 8 > body_end {
          raise TruncatedBox(fourcc, body_end - p)
        }
        let esz = read_u32_be(data, p).reinterpret_as_int()
        let efcc = read_u32_be(data, p + 4)
        codecs.push(efcc)
        if esz < 8 || p + esz > body_end {
          raise CorruptBoxSize(efcc, esz.to_uint64())
        }
        p = p + esz
      }
      Stsd(codecs)
    } else if fourcc == fcc_stts {
      if body_len < 8 {
        raise InvalidFullBox(fourcc, body_len)
      }
      let cnt = read_u32_be(data, body_start + 4).reinterpret_as_int()
      let entries : Array[SttsEntry] = []
      let mut p = body_start + 8
      for _i = 0; _i < cnt; _i = _i + 1 {
        if p + 8 > body_end {
          raise TruncatedBox(fourcc, body_end - p)
        }
        entries.push({
          sample_count: read_u32_be(data, p),
          sample_delta: read_u32_be(data, p + 4),
        })
        p = p + 8
      }
      Stts(entries)
    } else if fourcc == fcc_stsz {
      if body_len < 12 {
        raise InvalidFullBox(fourcc, body_len)
      }
      let def_sz = read_u32_be(data, body_start + 4)
      let cnt = read_u32_be(data, body_start + 8).reinterpret_as_int()
      let sizes : Array[UInt] = []
      if def_sz == 0U {
        let mut p = body_start + 12
        for _i = 0; _i < cnt; _i = _i + 1 {
          if p + 4 > body_end {
            raise TruncatedBox(fourcc, body_end - p)
          }
          sizes.push(read_u32_be(data, p))
          p = p + 4
        }
      }
      Stsz(def_sz, sizes)
    } else if fourcc == fcc_trex {
      if body_len < 24 {
        raise InvalidFullBox(fourcc, body_len)
      }
      Trex(
        read_u32_be(data, body_start + 4),
        read_u32_be(data, body_start + 8),
        read_u32_be(data, body_start + 12),
        read_u32_be(data, body_start + 16),
        read_u32_be(data, body_start + 20),
      )
    } else if fourcc == fcc_mfhd {
      if body_len < 8 {
        raise InvalidFullBox(fourcc, body_len)
      }
      Mfhd(read_u32_be(data, body_start + 4))
    } else if fourcc == fcc_tfhd {
      if body_len < 8 {
        raise InvalidFullBox(fourcc, body_len)
      }
      let flags = read_u32_be(data, body_start) & 0x00FFFFFFU
      let tid = read_u32_be(data, body_start + 4)
      let mut p = body_start + 8
      let mut base_off = 0UL
      let mut def_dur = 0U
      let mut def_sz = 0U
      let mut def_flags = 0U
      if (flags & 0x01U) != 0U && p + 8 <= body_end {
        base_off = read_u64_be(data, p)
        p = p + 8
      }
      if (flags & 0x08U) != 0U && p + 4 <= body_end {
        def_dur = read_u32_be(data, p)
        p = p + 4
      }
      if (flags & 0x10U) != 0U && p + 4 <= body_end {
        def_sz = read_u32_be(data, p)
        p = p + 4
      }
      if (flags & 0x20U) != 0U && p + 4 <= body_end {
        def_flags = read_u32_be(data, p)
      }
      Tfhd(flags, tid, base_off, def_dur, def_sz, def_flags)
    } else if fourcc == fcc_tfdt {
      if body_len < 8 {
        raise InvalidFullBox(fourcc, body_len)
      }
      let ver = data[body_start].to_int()
      let dt = if ver == 1 && body_len >= 12 {
        read_u64_be(data, body_start + 4)
      } else {
        read_u32_be(data, body_start + 4).to_uint64()
      }
      Tfdt(ver, dt)
    } else if fourcc == fcc_trun {
      if body_len < 8 {
        raise InvalidFullBox(fourcc, body_len)
      }
      let flags = read_u32_be(data, body_start) & 0x00FFFFFFU
      let cnt = read_u32_be(data, body_start + 4).reinterpret_as_int()
      let mut p = body_start + 8
      let mut doff = 0
      if (flags & 0x0001U) != 0U {
        if p + 4 > body_end {
          raise TruncatedBox(fourcc, body_end - p)
        }
        doff = read_u32_be(data, p).reinterpret_as_int()
        p = p + 4
      }
      let samples : Array[TrunSample] = []
      for _i = 0; _i < cnt; _i = _i + 1 {
        let mut sd = 0U
        let mut ss = 0U
        let mut sf = 0U
        let mut sc = 0
        if (flags & 0x0100U) != 0U {
          if p + 4 > body_end { raise TruncatedBox(fourcc, body_end - p) }
          sd = read_u32_be(data, p)
          p = p + 4
        }
        if (flags & 0x0200U) != 0U {
          if p + 4 > body_end { raise TruncatedBox(fourcc, body_end - p) }
          ss = read_u32_be(data, p)
          p = p + 4
        }
        if (flags & 0x0400U) != 0U {
          if p + 4 > body_end { raise TruncatedBox(fourcc, body_end - p) }
          sf = read_u32_be(data, p)
          p = p + 4
        }
        if (flags & 0x0800U) != 0U {
          if p + 4 > body_end { raise TruncatedBox(fourcc, body_end - p) }
          sc = read_u32_be(data, p).reinterpret_as_int()
          p = p + 4
        }
        samples.push({ duration: sd, size: ss, flags: sf, cts_offset: sc })
      }
      Trun(flags, doff, samples)
    } else if fourcc == fcc_mdat {
      Mdat(data[body_start:body_end].to_owned())
    } else {
      Opaque(data[body_start:body_end].to_owned())
    }

    res.push({
      fourcc,
      use_largesize: size32 == 1U,
      wire_size: box_len64,
      payload,
    })
    pos = body_end
  }
  res
}
