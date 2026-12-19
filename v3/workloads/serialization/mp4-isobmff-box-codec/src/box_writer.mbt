///| Recursive ISOBMFF box serializer (supports 32-bit size and 64-bit largesize==1 boxes)
fn write_u32_be(buf : Buffer, v : UInt) -> Unit {
  buf.write_byte(((v >> 24) & 0xFFU).to_byte())
  buf.write_byte(((v >> 16) & 0xFFU).to_byte())
  buf.write_byte(((v >> 8) & 0xFFU).to_byte())
  buf.write_byte((v & 0xFFU).to_byte())
}

fn write_u64_be(buf : Buffer, v : UInt64) -> Unit {
  write_u32_be(buf, (v >> 32).to_uint())
  write_u32_be(buf, (v & 0xFFFFFFFFUL).to_uint())
}

fn write_fullbox_hdr(buf : Buffer, version : Int, flags : UInt) -> Unit {
  buf.write_byte((version & 0xFF).to_byte())
  buf.write_byte(((flags >> 16) & 0xFFU).to_byte())
  buf.write_byte(((flags >> 8) & 0xFFU).to_byte())
  buf.write_byte((flags & 0xFFU).to_byte())
}

fn encode_payload(b : Mp4Box) -> Bytes {
  let buf = Buffer(capacity=64)
  match b.payload {
    Ftyp(major, minor, compat) => {
      write_u32_be(buf, major)
      write_u32_be(buf, minor)
      for brand in compat {
        write_u32_be(buf, brand)
      }
    }
    Mvhd(ver, flags, ctime, mtime, ts, dur) => {
      write_fullbox_hdr(buf, ver, flags)
      if ver == 1 {
        write_u64_be(buf, ctime)
        write_u64_be(buf, mtime)
        write_u32_be(buf, ts)
        write_u64_be(buf, dur)
      } else {
        write_u32_be(buf, ctime.to_uint())
        write_u32_be(buf, mtime.to_uint())
        write_u32_be(buf, ts)
        write_u32_be(buf, dur.to_uint())
      }
      write_u32_be(buf, 0x00010000U) // rate 1.0
      buf.write_uint16_be((0x0100U).to_uint16()) // volume 1.0 BE (0x0100)
      for _i = 0; _i < 10; _i = _i + 1 {
        buf.write_byte(b'\x00')
      }
      // Unity 3x3 matrix (9 x 32-bit)
      write_u32_be(buf, 0x00010000U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0x00010000U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0x40000000U)
      for _i = 0; _i < 6; _i = _i + 1 {
        write_u32_be(buf, 0U)
      }
      write_u32_be(buf, 3U) // next_track_id
    }
    Tkhd(ver, flags, tid, dur, w, h) => {
      write_fullbox_hdr(buf, ver, flags)
      if ver == 1 {
        write_u64_be(buf, 0UL)
        write_u64_be(buf, 0UL)
        write_u32_be(buf, tid)
        write_u32_be(buf, 0U)
        write_u64_be(buf, dur)
      } else {
        write_u32_be(buf, 0U)
        write_u32_be(buf, 0U)
        write_u32_be(buf, tid)
        write_u32_be(buf, 0U)
        write_u32_be(buf, dur.to_uint())
      }
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0x00010000U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0x00010000U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0x40000000U)
      write_u32_be(buf, w)
      write_u32_be(buf, h)
    }
    Mdhd(ver, flags, ts, dur) => {
      write_fullbox_hdr(buf, ver, flags)
      if ver == 1 {
        write_u64_be(buf, 0UL)
        write_u64_be(buf, 0UL)
        write_u32_be(buf, ts)
        write_u64_be(buf, dur)
      } else {
        write_u32_be(buf, 0U)
        write_u32_be(buf, 0U)
        write_u32_be(buf, ts)
        write_u32_be(buf, dur.to_uint())
      }
      write_u32_be(buf, 0x55C40000U) // 'und' language + pre_defined
    }
    Hdlr(htype, name) => {
      write_fullbox_hdr(buf, 0, 0U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, htype)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0U)
      write_u32_be(buf, 0U)
      buf.write_bytesview(name[:])
      buf.write_byte(b'\x00')
    }
    Stsd(codecs) => {
      write_fullbox_hdr(buf, 0, 0U)
      write_u32_be(buf, codecs.length().reinterpret_as_uint())
      for c in codecs {
        write_u32_be(buf, 16U) // minimal SampleEntry box
        write_u32_be(buf, c)
        write_u32_be(buf, 0U)
        write_u32_be(buf, 1U) // data_reference_index = 1
      }
    }
    Stts(entries) => {
      write_fullbox_hdr(buf, 0, 0U)
      write_u32_be(buf, entries.length().reinterpret_as_uint())
      for e in entries {
        write_u32_be(buf, e.sample_count)
        write_u32_be(buf, e.sample_delta)
      }
    }
    Stsz(def_sz, sizes) => {
      write_fullbox_hdr(buf, 0, 0U)
      write_u32_be(buf, def_sz)
      write_u32_be(buf, sizes.length().reinterpret_as_uint())
      if def_sz == 0U {
        for s in sizes {
          write_u32_be(buf, s)
        }
      }
    }
    Trex(tid, desc_idx, def_dur, def_sz, def_flags) => {
      write_fullbox_hdr(buf, 0, 0U)
      write_u32_be(buf, tid)
      write_u32_be(buf, desc_idx)
      write_u32_be(buf, def_dur)
      write_u32_be(buf, def_sz)
      write_u32_be(buf, def_flags)
    }
    Mfhd(seq) => {
      write_fullbox_hdr(buf, 0, 0U)
      write_u32_be(buf, seq)
    }
    Tfhd(flags, tid, base_off, def_dur, def_sz, def_flags) => {
      write_fullbox_hdr(buf, 0, flags)
      write_u32_be(buf, tid)
      if (flags & 0x01U) != 0U {
        write_u64_be(buf, base_off)
      }
      if (flags & 0x08U) != 0U {
        write_u32_be(buf, def_dur)
      }
      if (flags & 0x10U) != 0U {
        write_u32_be(buf, def_sz)
      }
      if (flags & 0x20U) != 0U {
        write_u32_be(buf, def_flags)
      }
    }
    Tfdt(ver, decode_time) => {
      write_fullbox_hdr(buf, ver, 0U)
      if ver == 1 {
        write_u64_be(buf, decode_time)
      } else {
        write_u32_be(buf, decode_time.to_uint())
      }
    }
    Trun(flags, data_off, samples) => {
      write_fullbox_hdr(buf, 1, flags)
      write_u32_be(buf, samples.length().reinterpret_as_uint())
      if (flags & 0x0001U) != 0U {
        write_u32_be(buf, data_off.reinterpret_as_uint())
      }
      for s in samples {
        if (flags & 0x0100U) != 0U {
          write_u32_be(buf, s.duration)
        }
        if (flags & 0x0200U) != 0U {
          write_u32_be(buf, s.size)
        }
        if (flags & 0x0400U) != 0U {
          write_u32_be(buf, s.flags)
        }
        if (flags & 0x0800U) != 0U {
          write_u32_be(buf, s.cts_offset.reinterpret_as_uint())
        }
      }
    }
    Mdat(data) => buf.write_bytesview(data[:])
    Container(children) =>
      for ch in children {
        let ch_bytes = serialize_box(ch)
        buf.write_bytesview(ch_bytes[:])
      }
    Opaque(raw) => buf.write_bytesview(raw[:])
  }
  buf.to_bytes()
}

pub fn serialize_box(b : Mp4Box) -> Bytes {
  let body = encode_payload(b)
  let out = Buffer(capacity=16 + body.length())
  if b.use_largesize {
    let total64 = 16UL + body.length().to_uint64()
    write_u32_be(out, 1U)
    write_u32_be(out, b.fourcc)
    write_u64_be(out, total64)
  } else {
    let total32 = (8 + body.length()).reinterpret_as_uint()
    write_u32_be(out, total32)
    write_u32_be(out, b.fourcc)
  }
  out.write_bytesview(body[:])
  out.to_bytes()
}

pub fn serialize_boxes(boxes : Array[Mp4Box]) -> Bytes {
  let out = Buffer(capacity=4096)
  for b in boxes {
    let raw = serialize_box(b)
    out.write_bytesview(raw[:])
  }
  out.to_bytes()
}
