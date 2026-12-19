#pragma once

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include "glorp_shim.h"
#include "xxhash.h"

namespace rtmp {

enum class MsgType : uint8_t {
    SetChunkSize      = 1,
    AbortMessage      = 2,
    Acknowledgement   = 3,
    UserControl       = 4,
    WindowAckSize     = 5,
    SetPeerBandwidth  = 6,
    Audio             = 8,
    Video             = 9,
    DataAmf0          = 18,
    CommandAmf0       = 20,
};

enum class Amf0Type : uint8_t {
    Number      = 0x00,
    Boolean     = 0x01,
    String      = 0x02,
    Object      = 0x03,
    MovieClip   = 0x04,
    Null        = 0x05,
    Undefined   = 0x06,
    Reference   = 0x07,
    EcmaArray   = 0x08,
    ObjectEnd   = 0x09,
    StrictArray = 0x0A,
    Date        = 0x0B,
    LongString  = 0x0C,
};

enum class ProtoErr : int32_t {
    TruncatedHeader  = -1001,
    BadChunkSize     = -1002,
    MsgTooLarge      = -1003,
    TruncatedAmf0    = -1004,
    BadAmf0Marker    = -1005,
    Amf0DepthLimit   = -1006,
    BadCsid          = -1007,
    SeqAckMismatch   = -1008,
};

struct Amf0Prop;

struct Amf0Val {
    Amf0Type type;
    bool bval;
    double dval;
    uint32_t str_len;
    const char *str;
    int16_t tz;
    uint16_t ref_idx;
    uint32_t count;
    Amf0Prop *props;
    Amf0Val *elems;
};

struct Amf0Prop {
    uint32_t key_len;
    const char *key;
    Amf0Val val;
};

static constexpr uint32_t MAX_CSIDS = 64;
static constexpr uint32_t MAX_MSG_BYTES = 16384;
static constexpr uint32_t MAX_AMF_DEPTH = 12;

struct ChunkStreamSlot {
    bool active;
    uint32_t csid;
    uint32_t timestamp;
    uint32_t timestamp_delta;
    uint32_t msg_len;
    uint8_t msg_type_id;
    uint32_t msg_stream_id;
    bool has_ext_ts;
    uint32_t bytes_read;
    uint8_t *buf;
};

struct RtmpSession {
    uint32_t chunk_size;
    uint32_t peer_chunk_size;
    uint32_t window_ack_size;
    uint32_t peer_bw;
    uint8_t  peer_bw_limit;
    uint32_t bytes_received;
    uint32_t last_ack_sent;
    uint32_t chunks_parsed;
    uint32_t msgs_completed;
    uint32_t amf_cmds_decoded;
    uint32_t amf_props_decoded;
    uint32_t av_bytes_processed;
    uint32_t recovered_errors;
    uint64_t digest;
    ChunkStreamSlot slots[MAX_CSIDS];
};

// AMF0 decoder
bool decode_amf0_value(const uint8_t *data, uint32_t len, uint32_t &pos,
                       uint32_t depth, Amf0Val *out);
uint64_t hash_amf0_value(const Amf0Val &v, uint64_t seed);
void decode_amf0_command(RtmpSession *sess, uint8_t msg_type,
                         const uint8_t *payload, uint32_t len);

// Session / chunk-stream parser
void session_init(RtmpSession *sess);
int32_t parse_rtmp_stream(RtmpSession *sess, const uint8_t *data, uint32_t len);

// Corpus generator
struct RtmpCorpus {
    const uint8_t *stream;
    uint32_t len;
    uint32_t *slice_offsets;
    uint32_t *slice_lens;
    uint32_t num_slices;
};
RtmpCorpus build_ingest_corpus(uint64_t seed);

} // namespace rtmp

extern "C" {
void rtmp_throw_proto_err(int32_t code, int32_t offset);
int32_t rtmp_parse_record_guarded(void *sess, const uint8_t *buf, uint32_t len);
int32_t rtmp_parse_record_inner(void *sess, const uint8_t *buf, uint32_t len);
}
