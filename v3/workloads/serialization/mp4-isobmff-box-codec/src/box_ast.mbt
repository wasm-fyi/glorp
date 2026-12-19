///| ISOBMFF (ISO/IEC 14496-12) WasmGC AST types & error definitions
pub suberror Mp4Error {
  CorruptBoxSize(UInt, UInt64)
  TruncatedBox(UInt, Int)
  InvalidFullBox(UInt, Int)
  UnmatchedContainer(UInt)
}

pub fn fcc(a : Byte, b : Byte, c : Byte, d : Byte) -> UInt {
  (a.to_uint() << 24) |
  (b.to_uint() << 16) |
  (c.to_uint() << 8) |
  d.to_uint()
}

pub let fcc_ftyp : UInt = fcc(b'f', b't', b'y', b'p')
pub let fcc_moov : UInt = fcc(b'm', b'o', b'o', b'v')
pub let fcc_mvhd : UInt = fcc(b'm', b'v', b'h', b'd')
pub let fcc_trak : UInt = fcc(b't', b'r', b'a', b'k')
pub let fcc_tkhd : UInt = fcc(b't', b'k', b'h', b'd')
pub let fcc_mdia : UInt = fcc(b'm', b'd', b'i', b'a')
pub let fcc_mdhd : UInt = fcc(b'm', b'd', b'h', b'd')
pub let fcc_hdlr : UInt = fcc(b'h', b'd', b'l', b'r')
pub let fcc_minf : UInt = fcc(b'm', b'i', b'n', b'f')
pub let fcc_stbl : UInt = fcc(b's', b't', b'b', b'l')
pub let fcc_stsd : UInt = fcc(b's', b't', b's', b'd')
pub let fcc_stts : UInt = fcc(b's', b't', b't', b's')
pub let fcc_stsz : UInt = fcc(b's', b't', b's', b'z')
pub let fcc_mvex : UInt = fcc(b'm', b'v', b'e', b'x')
pub let fcc_trex : UInt = fcc(b't', b'r', b'e', b'x')
pub let fcc_moof : UInt = fcc(b'm', b'o', b'o', b'f')
pub let fcc_mfhd : UInt = fcc(b'm', b'f', b'h', b'd')
pub let fcc_traf : UInt = fcc(b't', b'r', b'a', b'f')
pub let fcc_tfhd : UInt = fcc(b't', b'f', b'h', b'd')
pub let fcc_tfdt : UInt = fcc(b't', b'f', b'd', b't')
pub let fcc_trun : UInt = fcc(b't', b'r', b'u', b'n')
pub let fcc_mdat : UInt = fcc(b'm', b'd', b'a', b't')
pub let fcc_free : UInt = fcc(b'f', b'r', b'e', b'e')

pub struct TrunSample {
  duration : UInt
  size : UInt
  flags : UInt
  cts_offset : Int
}

pub struct SttsEntry {
  sample_count : UInt
  sample_delta : UInt
}

pub enum Mp4BoxPayload {
  Ftyp(UInt, UInt, Array[UInt]) // major_brand, minor_version, compat_brands
  Mvhd(Int, UInt, UInt64, UInt64, UInt, UInt64) // version, flags, ctime, mtime, timescale, duration
  Tkhd(Int, UInt, UInt, UInt64, UInt, UInt) // version, flags, track_id, duration, width_16_16, height_16_16
  Mdhd(Int, UInt, UInt, UInt64) // version, flags, timescale, duration
  Hdlr(UInt, Bytes) // handler_type, name
  Stsd(Array[UInt]) // sample_entry_fourccs
  Stts(Array[SttsEntry])
  Stsz(UInt, Array[UInt]) // default_size, sample_sizes
  Trex(UInt, UInt, UInt, UInt, UInt) // track_id, def_desc_idx, def_dur, def_size, def_flags
  Mfhd(UInt) // sequence_number
  Tfhd(UInt, UInt, UInt64, UInt, UInt, UInt) // flags, track_id, base_data_off, def_dur, def_size, def_flags
  Tfdt(Int, UInt64) // version, base_media_decode_time
  Trun(UInt, Int, Array[TrunSample]) // flags, data_offset, samples
  Mdat(Bytes)
  Container(Array[Mp4Box])
  Opaque(Bytes)
}

pub struct Mp4Box {
  fourcc : UInt
  use_largesize : Bool
  wire_size : UInt64
  payload : Mp4BoxPayload
}
