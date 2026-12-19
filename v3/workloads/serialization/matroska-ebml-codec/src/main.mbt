///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn hash_bytes(h : UInt64, b : Bytes) -> UInt64 {
  let mut acc = h
  for i = 0; i < b.length(); i = i + 1 {
    acc = fnv_mix(acc, b[i].to_int().to_uint64())
  }
  acc
}

///|
fn make_synthetic_frame(seed : Int, len : Int) -> Bytes {
  let buf = @buffer.Buffer(capacity=len)
  let mut x = seed.reinterpret_as_uint() * 2654435761U + 0x9e3779b9U
  for i = 0; i < len; i = i + 1 {
    x = x ^ (x << 13)
    x = x ^ (x >> 17)
    x = x ^ (x << 5)
    buf.write_byte(((x + i.reinterpret_as_uint()) & 0xffU).to_byte())
  }
  buf.to_bytes()
}

///|
fn digest_ebml_tree(
  elems : Array[EbmlElement],
  depth : Int,
  frame_count : Ref[Int],
  acc : Ref[UInt64],
  validator : (EbmlElement) -> Bool,
) -> Bool {
  for i = 0; i < elems.length(); i = i + 1 {
    let e = elems[i]
    if !validator(e) {
      return false
    }
    acc.val = ebml_tail_mix(acc.val.reinterpret_as_int64(), e.id.reinterpret_as_int(), depth + 2).reinterpret_as_uint64()
    match e.val {
      Master(ch, unk) => {
        acc.val = fnv_mix(acc.val, if unk { 1UL } else { 0UL })
        if !digest_ebml_tree(ch, depth + 1, frame_count, acc, validator) {
          return false
        }
      }
      UIntVal(u) => acc.val = fnv_mix(acc.val, u)
      FloatVal(d) => acc.val = fnv_mix(acc.val, d.reinterpret_as_uint64())
      Utf8Val(s) => acc.val = hash_bytes(acc.val, ascii_bytes(s))
      BinaryVal(b) => {
        acc.val = hash_bytes(acc.val, b)
        if e.id == ID_SIMPLE_BLOCK || e.id == ID_BLOCK {
          match decode_simple_block_frames(b) {
            Some((trk, rts, _kf, frames)) => {
              frame_count.val = frame_count.val + frames.length()
              acc.val = fnv_mix(acc.val, trk.to_uint64())
              acc.val = fnv_mix(acc.val, rts.to_uint64())
              for fi = 0; fi < frames.length(); fi = fi + 1 {
                acc.val = hash_bytes(acc.val, frames[fi])
              }
            }
            None => return false
          }
        }
      }
    }
  }
  true
}

///|
pub fn benchmark() -> UInt64 {
  let reg = EbmlSchemaRegistry::matroska_v4()

  // 1. EBML Header
  let ebml_hdr = EbmlElement::master(ID_EBML, [
    EbmlElement::uint(ID_EBML_VERSION, 1UL),
    EbmlElement::uint(ID_EBML_READ_VERSION, 1UL),
    EbmlElement::uint(ID_EBML_MAX_ID_LEN, 4UL),
    EbmlElement::uint(ID_EBML_MAX_SIZE_LEN, 8UL),
    EbmlElement::utf8(ID_DOC_TYPE, "webm"),
    EbmlElement::uint(ID_DOC_TYPE_VER, 4UL),
    EbmlElement::uint(ID_DOC_TYPE_READ_VER, 2UL),
  ])

  // 2. Segment Info (with CRC-32 element!)
  let seg_info = EbmlElement::master(ID_INFO, [
    EbmlElement::uint(ID_TIMECODE_SCALE, 1000000UL),
    EbmlElement::utf8(ID_MUXING_APP, "glorp-ebml-v3"),
    EbmlElement::utf8(ID_WRITING_APP, "matroska-ebml-codec"),
    EbmlElement::float(ID_DURATION, 4000.0),
  ])

  // 3. Tracks (VP9 Video + Opus Audio)
  let tracks = EbmlElement::master(ID_TRACKS, [
    EbmlElement::master(ID_TRACK_ENTRY, [
      EbmlElement::uint(ID_TRACK_NUMBER, 1UL),
      EbmlElement::uint(ID_TRACK_UID, 0x112233445566UL),
      EbmlElement::uint(ID_TRACK_TYPE, 1UL),
      EbmlElement::uint(ID_FLAG_LACING, 1UL),
      EbmlElement::utf8(ID_CODEC_ID, "V_VP9"),
      EbmlElement::master(ID_VIDEO, [
        EbmlElement::uint(ID_PIXEL_WIDTH, 1920UL),
        EbmlElement::uint(ID_PIXEL_HEIGHT, 1080UL),
      ]),
    ]),
    EbmlElement::master(ID_TRACK_ENTRY, [
      EbmlElement::uint(ID_TRACK_NUMBER, 2UL),
      EbmlElement::uint(ID_TRACK_UID, 0x665544332211UL),
      EbmlElement::uint(ID_TRACK_TYPE, 2UL),
      EbmlElement::uint(ID_FLAG_LACING, 1UL),
      EbmlElement::utf8(ID_CODEC_ID, "A_OPUS"),
      EbmlElement::master(ID_AUDIO, [
        EbmlElement::float(ID_SAMPLING_FREQ, 48000.0),
        EbmlElement::uint(ID_CHANNELS, 2UL),
      ]),
    ]),
  ])

  // 4. SeekHead
  let seek_head = EbmlElement::master(ID_SEEK_HEAD, [
    EbmlElement::master(ID_SEEK, [
      EbmlElement::bin(ID_SEEK_ID, b"\x15\x49\xa9\x66"),
      EbmlElement::uint(ID_SEEK_POSITION, 128UL),
    ]),
    EbmlElement::master(ID_SEEK, [
      EbmlElement::bin(ID_SEEK_ID, b"\x16\x54\xae\x6b"),
      EbmlElement::uint(ID_SEEK_POSITION, 256UL),
    ]),
  ])

  // 5. Clusters: alternating unknown-size streaming Clusters and definite-size CRC-32 Clusters
  //    with Xiph lacing (mode 1), Fixed lacing (mode 2), and EBML lacing (mode 3).
  let clusters : Array[EbmlElement] = []
  let cue_points : Array[EbmlElement] = []

  for c = 0; c < 4; c = c + 1 {
    let ts_ms = (c * 1000).to_uint64()
    let ch : Array[EbmlElement] = [EbmlElement::uint(ID_TIMESTAMP, ts_ms)]

    // Video keyframe (no lacing)
    let vf = make_synthetic_frame(c * 100 + 1, 320 + c * 24)
    ch.push(EbmlElement::bin(ID_SIMPLE_BLOCK, encode_simple_block(1, 0, true, 0, [vf])))

    // Xiph-laced audio frames (mode 1, including a frame >= 260 bytes to exercise 255-run!)
    let af_xiph = [
      make_synthetic_frame(c * 100 + 2, 268),
      make_synthetic_frame(c * 100 + 3, 144),
      make_synthetic_frame(c * 100 + 4, 192),
    ]
    ch.push(EbmlElement::bin(ID_SIMPLE_BLOCK, encode_simple_block(2, 20, false, 1, af_xiph)))

    // Fixed-size laced audio frames (mode 2)
    let af_fixed = [
      make_synthetic_frame(c * 100 + 5, 96),
      make_synthetic_frame(c * 100 + 6, 96),
      make_synthetic_frame(c * 100 + 7, 96),
      make_synthetic_frame(c * 100 + 8, 96),
    ]
    ch.push(EbmlElement::bin(ID_SIMPLE_BLOCK, encode_simple_block(2, 80, false, 2, af_fixed)))

    // EBML-laced audio frames (mode 3)
    let af_ebml = [
      make_synthetic_frame(c * 100 + 9, 120),
      make_synthetic_frame(c * 100 + 10, 185),
      make_synthetic_frame(c * 100 + 11, 104),
    ]
    ch.push(EbmlElement::bin(ID_SIMPLE_BLOCK, encode_simple_block(2, 160, false, 3, af_ebml)))

    // BlockGroup with BlockDuration
    let bg_frame = make_synthetic_frame(c * 100 + 12, 180)
    ch.push(EbmlElement::master(ID_BLOCK_GROUP, [
      EbmlElement::bin(ID_BLOCK, encode_simple_block(1, 200, false, 0, [bg_frame])),
      EbmlElement::uint(ID_BLOCK_DURATION, 33UL),
    ]))

    let is_unk = c % 2 == 0
    clusters.push(EbmlElement::master(ID_CLUSTER, ch, unknown_size=is_unk))
    cue_points.push(EbmlElement::master(ID_CUE_POINT, [
      EbmlElement::uint(ID_CUE_TIME, ts_ms),
      EbmlElement::master(ID_CUE_TRACK_POS, [
        EbmlElement::uint(ID_CUE_TRACK, 1UL),
        EbmlElement::uint(ID_CUE_CLUSTER_POS, (512 + c * 2048).to_uint64()),
      ]),
    ]))
  }

  let cues = EbmlElement::master(ID_CUES, cue_points)

  // Assemble streaming Segment (unknown size = 0x01FFFFFFFFFFFFFF!)
  let seg_children : Array[EbmlElement] = [seek_head, seg_info, tracks]
  for c = 0; c < clusters.length(); c = c + 1 {
    seg_children.push(clusters[c])
  }
  seg_children.push(cues)

  // Build wire stream manually for CRC-protected Info & Tracks + unknown-size Segment
  let wire_buf = @buffer.Buffer(capacity=8192)
  wire_buf.write_bytesview(encode_ebml_element(ebml_hdr, include_crc=true))
  write_ebml_id(wire_buf, ID_SEGMENT)
  write_vint_size(wire_buf, EBML_UNKNOWN_SIZE)
  wire_buf.write_bytesview(encode_ebml_element(seek_head, include_crc=true))
  wire_buf.write_bytesview(encode_ebml_element(seg_info, include_crc=true))
  wire_buf.write_bytesview(encode_ebml_element(tracks, include_crc=true))
  for c = 0; c < clusters.length(); c = c + 1 {
    let use_crc = c % 2 != 0
    wire_buf.write_bytesview(encode_ebml_element(clusters[c], include_crc=use_crc))
  }
  wire_buf.write_bytesview(encode_ebml_element(cues, include_crc=true))
  let wire = wire_buf.to_bytes()

  // Decode full EBML container from wire bytes using schema-guided unknown-size termination
  let pos_ref : Ref[Int] = { val: 0 }
  let crc_checks : Ref[Int] = { val: 0 }
  let decoded = match decode_ebml_children(reg, wire, pos_ref, wire.length(), 0U, false, crc_checks) {
    Some(tree) => tree
    None => return 0xBAD40001UL
  }
  if decoded.length() != 2 || crc_checks.val < 6 {
    return 0xBAD40002UL
  }

  let schema_validator : (EbmlElement) -> Bool = fn(el) {
    reg.entries.contains(el.id)
  }

  let frame_count : Ref[Int] = { val: 0 }
  let tree_acc : Ref[UInt64] = { val: 14695981039346656037UL }
  if !digest_ebml_tree(decoded, 0, frame_count, tree_acc, schema_validator) {
    return 0xBAD40003UL
  }

  let mut final_h = 14695981039346656037UL
  final_h = fnv_mix(final_h, wire.length().to_uint64())
  final_h = hash_bytes(final_h, wire)
  final_h = fnv_mix(final_h, crc_checks.val.to_uint64())
  final_h = fnv_mix(final_h, frame_count.val.to_uint64())
  final_h = fnv_mix(final_h, tree_acc.val)
  final_h
}
