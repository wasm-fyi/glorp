///|
/// Matroska/WebM EBML Schema Registry in WasmGC structs with typed-function-reference validators.
pub enum EbmlKind {
  Master
  UInt
  Int
  Float
  Utf8
  Binary
}

///|
pub struct EbmlSchemaEntry {
  id : UInt
  name : String
  kind : EbmlKind
  parent_id : UInt
  allow_unknown : Bool
}

///|
pub const ID_EBML : UInt = 0x1a45dfa3U
pub const ID_EBML_VERSION : UInt = 0x4286U
pub const ID_EBML_READ_VERSION : UInt = 0x42f7U
pub const ID_EBML_MAX_ID_LEN : UInt = 0x42f2U
pub const ID_EBML_MAX_SIZE_LEN : UInt = 0x42f3U
pub const ID_DOC_TYPE : UInt = 0x4282U
pub const ID_DOC_TYPE_VER : UInt = 0x4287U
pub const ID_DOC_TYPE_READ_VER : UInt = 0x4285U
pub const ID_CRC32 : UInt = 0xbfU
pub const ID_VOID : UInt = 0xecU

pub const ID_SEGMENT : UInt = 0x18538067U
pub const ID_SEEK_HEAD : UInt = 0x114d9b74U
pub const ID_SEEK : UInt = 0x4dbbU
pub const ID_SEEK_ID : UInt = 0x53abU
pub const ID_SEEK_POSITION : UInt = 0x53acU

pub const ID_INFO : UInt = 0x1549a966U
pub const ID_TIMECODE_SCALE : UInt = 0x2ad7b1U
pub const ID_MUXING_APP : UInt = 0x4d80U
pub const ID_WRITING_APP : UInt = 0x5741U
pub const ID_DURATION : UInt = 0x4489U

pub const ID_TRACKS : UInt = 0x1654ae6bU
pub const ID_TRACK_ENTRY : UInt = 0xaeU
pub const ID_TRACK_NUMBER : UInt = 0xd7U
pub const ID_TRACK_UID : UInt = 0x73c5U
pub const ID_TRACK_TYPE : UInt = 0x83U
pub const ID_FLAG_LACING : UInt = 0x9cU
pub const ID_CODEC_ID : UInt = 0x86U
pub const ID_VIDEO : UInt = 0xe0U
pub const ID_PIXEL_WIDTH : UInt = 0xb0U
pub const ID_PIXEL_HEIGHT : UInt = 0xbaU
pub const ID_AUDIO : UInt = 0xe1U
pub const ID_SAMPLING_FREQ : UInt = 0xb5U
pub const ID_CHANNELS : UInt = 0x9fU

pub const ID_CLUSTER : UInt = 0x1f43b675U
pub const ID_TIMESTAMP : UInt = 0xe7U
pub const ID_SIMPLE_BLOCK : UInt = 0xa3U
pub const ID_BLOCK_GROUP : UInt = 0xa0U
pub const ID_BLOCK : UInt = 0xa1U
pub const ID_BLOCK_DURATION : UInt = 0x9bU

pub const ID_CUES : UInt = 0x1c53bb6bU
pub const ID_CUE_POINT : UInt = 0xbbU
pub const ID_CUE_TIME : UInt = 0xb3U
pub const ID_CUE_TRACK_POS : UInt = 0xb7U
pub const ID_CUE_TRACK : UInt = 0xf7U
pub const ID_CUE_CLUSTER_POS : UInt = 0xf1U

///|
pub struct EbmlSchemaRegistry {
  entries : @hashmap.HashMap[UInt, EbmlSchemaEntry]
}

///|
pub fn EbmlSchemaRegistry::matroska_v4() -> EbmlSchemaRegistry {
  let m : @hashmap.HashMap[UInt, EbmlSchemaEntry] = @hashmap.HashMap::new()
  let add = fn(id : UInt, name : String, kind : EbmlKind, parent_id : UInt, allow_unknown : Bool) {
    m.set(id, { id, name, kind, parent_id, allow_unknown })
  }
  add(ID_EBML, "EBML", Master, 0U, false)
  add(ID_EBML_VERSION, "EBMLVersion", UInt, ID_EBML, false)
  add(ID_EBML_READ_VERSION, "EBMLReadVersion", UInt, ID_EBML, false)
  add(ID_EBML_MAX_ID_LEN, "EBMLMaxIDLength", UInt, ID_EBML, false)
  add(ID_EBML_MAX_SIZE_LEN, "EBMLMaxSizeLength", UInt, ID_EBML, false)
  add(ID_DOC_TYPE, "DocType", Utf8, ID_EBML, false)
  add(ID_DOC_TYPE_VER, "DocTypeVersion", UInt, ID_EBML, false)
  add(ID_DOC_TYPE_READ_VER, "DocTypeReadVersion", UInt, ID_EBML, false)
  add(ID_CRC32, "CRC-32", Binary, 0U, false)
  add(ID_VOID, "Void", Binary, 0U, false)

  add(ID_SEGMENT, "Segment", Master, 0U, true)
  add(ID_SEEK_HEAD, "SeekHead", Master, ID_SEGMENT, false)
  add(ID_SEEK, "Seek", Master, ID_SEEK_HEAD, false)
  add(ID_SEEK_ID, "SeekID", Binary, ID_SEEK, false)
  add(ID_SEEK_POSITION, "SeekPosition", UInt, ID_SEEK, false)

  add(ID_INFO, "Info", Master, ID_SEGMENT, false)
  add(ID_TIMECODE_SCALE, "TimestampScale", UInt, ID_INFO, false)
  add(ID_MUXING_APP, "MuxingApp", Utf8, ID_INFO, false)
  add(ID_WRITING_APP, "WritingApp", Utf8, ID_INFO, false)
  add(ID_DURATION, "Duration", Float, ID_INFO, false)

  add(ID_TRACKS, "Tracks", Master, ID_SEGMENT, false)
  add(ID_TRACK_ENTRY, "TrackEntry", Master, ID_TRACKS, false)
  add(ID_TRACK_NUMBER, "TrackNumber", UInt, ID_TRACK_ENTRY, false)
  add(ID_TRACK_UID, "TrackUID", UInt, ID_TRACK_ENTRY, false)
  add(ID_TRACK_TYPE, "TrackType", UInt, ID_TRACK_ENTRY, false)
  add(ID_FLAG_LACING, "FlagLacing", UInt, ID_TRACK_ENTRY, false)
  add(ID_CODEC_ID, "CodecID", Utf8, ID_TRACK_ENTRY, false)
  add(ID_VIDEO, "Video", Master, ID_TRACK_ENTRY, false)
  add(ID_PIXEL_WIDTH, "PixelWidth", UInt, ID_VIDEO, false)
  add(ID_PIXEL_HEIGHT, "PixelHeight", UInt, ID_VIDEO, false)
  add(ID_AUDIO, "Audio", Master, ID_TRACK_ENTRY, false)
  add(ID_SAMPLING_FREQ, "SamplingFrequency", Float, ID_AUDIO, false)
  add(ID_CHANNELS, "Channels", UInt, ID_AUDIO, false)

  add(ID_CLUSTER, "Cluster", Master, ID_SEGMENT, true)
  add(ID_TIMESTAMP, "Timestamp", UInt, ID_CLUSTER, false)
  add(ID_SIMPLE_BLOCK, "SimpleBlock", Binary, ID_CLUSTER, false)
  add(ID_BLOCK_GROUP, "BlockGroup", Master, ID_CLUSTER, false)
  add(ID_BLOCK, "Block", Binary, ID_BLOCK_GROUP, false)
  add(ID_BLOCK_DURATION, "BlockDuration", UInt, ID_BLOCK_GROUP, false)

  add(ID_CUES, "Cues", Master, ID_SEGMENT, false)
  add(ID_CUE_POINT, "CuePoint", Master, ID_CUES, false)
  add(ID_CUE_TIME, "CueTime", UInt, ID_CUE_POINT, false)
  add(ID_CUE_TRACK_POS, "CueTrackPositions", Master, ID_CUE_POINT, false)
  add(ID_CUE_TRACK, "CueTrack", UInt, ID_CUE_TRACK_POS, false)
  add(ID_CUE_CLUSTER_POS, "CueClusterPosition", UInt, ID_CUE_TRACK_POS, false)

  { entries: m }
}

///|
pub fn EbmlSchemaRegistry::is_child_of(
  self : EbmlSchemaRegistry,
  child_id : UInt,
  parent_id : UInt,
) -> Bool {
  if child_id == ID_CRC32 || child_id == ID_VOID {
    return true
  }
  match self.entries.get(child_id) {
    Some(e) => e.parent_id == parent_id
    None => false
  }
}

///|
pub fn EbmlSchemaRegistry::kind_of(self : EbmlSchemaRegistry, id : UInt) -> EbmlKind {
  match self.entries.get(id) {
    Some(e) => e.kind
    None => Binary
  }
}
