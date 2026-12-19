#ifndef WAV_DEMUX_HPP
#define WAV_DEMUX_HPP

#include <stddef.h>
#include <stdint.h>

enum class RiffEndian : uint8_t {
    Little = 0,
    Big = 1,
};

enum class SampleEncoding : uint8_t {
    Unknown = 0,
    PcmInt = 1,
    IeeeFloat = 3,
};

struct WavStreamFormat {
    RiffEndian endian = RiffEndian::Little;
    SampleEncoding encoding = SampleEncoding::Unknown;
    uint16_t channels = 0;
    uint32_t sample_rate = 0;
    uint16_t bits_per_sample = 0;
    uint16_t block_align = 0;
};

class ChunkedRiffDemuxer {
public:
    static constexpr uint32_t MAX_CHANNELS = 8;

    void reset(float **planar_out, uint32_t max_frames_per_channel);
    bool feed(const uint8_t *bytes, size_t len);
    bool finish();

    const WavStreamFormat &format() const { return fmt_; }
    uint32_t frames_decoded() const { return frames_decoded_; }
    uint32_t metadata_chunks_seen() const { return meta_chunks_; }
    uint64_t metadata_hash() const { return meta_hash_; }
    bool has_error() const { return state_ == State::Error; }

private:
    enum class State : uint8_t {
        RiffHeader = 0,
        ChunkHeader = 1,
        FmtChunk = 2,
        DataChunk = 3,
        MetaChunk = 4,
        SkipChunk = 5,
        PadByte = 6,
        Error = 7,
    };

    uint16_t read_u16(const uint8_t *p) const;
    uint32_t read_u32(const uint8_t *p) const;
    bool parse_riff_header();
    bool parse_chunk_header();
    bool parse_fmt_chunk();
    void decode_frame(const uint8_t *frame_bytes);

    State state_ = State::RiffHeader;
    WavStreamFormat fmt_{};

    uint8_t hdr_buf_[12]{};
    uint32_t hdr_pos_ = 0;

    uint8_t fmt_buf_[64]{};
    uint32_t fmt_len_ = 0;
    uint32_t fmt_pos_ = 0;
    bool fmt_seen_ = false;
    bool data_seen_ = false;

    uint32_t cur_chunk_id_ = 0;
    uint32_t cur_chunk_rem_ = 0;
    bool cur_chunk_odd_ = false;

    uint8_t frame_buf_[MAX_CHANNELS * 4]{};
    uint32_t frame_pos_ = 0;

    float **planar_ = nullptr;
    uint32_t max_frames_ = 0;
    uint32_t frames_decoded_ = 0;

    uint32_t meta_chunks_ = 0;
    uint64_t meta_hash_ = 14695981039346656037ULL;
};

#endif
