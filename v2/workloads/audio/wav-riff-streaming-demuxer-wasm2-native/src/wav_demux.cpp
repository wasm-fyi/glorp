#include "wav_demux.hpp"
#include "glorp_shim.h"
#include <string.h>

static constexpr uint32_t fourcc(char a, char b, char c, char d) {
    return (uint32_t)(uint8_t)a |
           ((uint32_t)(uint8_t)b << 8) |
           ((uint32_t)(uint8_t)c << 16) |
           ((uint32_t)(uint8_t)d << 24);
}

static inline uint16_t get_u16_le(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static inline uint16_t get_u16_be(const uint8_t *p) {
    return ((uint16_t)p[0] << 8) | (uint16_t)p[1];
}

static inline uint32_t get_u32_le(const uint8_t *p) {
    return (uint32_t)p[0] |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static inline uint32_t get_u32_be(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) |
           ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) |
           (uint32_t)p[3];
}

uint16_t ChunkedRiffDemuxer::read_u16(const uint8_t *p) const {
    return (fmt_.endian == RiffEndian::Little) ? get_u16_le(p) : get_u16_be(p);
}

uint32_t ChunkedRiffDemuxer::read_u32(const uint8_t *p) const {
    return (fmt_.endian == RiffEndian::Little) ? get_u32_le(p) : get_u32_be(p);
}

void ChunkedRiffDemuxer::reset(float **planar_out, uint32_t max_frames_per_channel) {
    state_ = State::RiffHeader;
    fmt_ = WavStreamFormat{};
    hdr_pos_ = 0;
    fmt_len_ = 0;
    fmt_pos_ = 0;
    fmt_seen_ = false;
    data_seen_ = false;
    cur_chunk_id_ = 0;
    cur_chunk_rem_ = 0;
    cur_chunk_odd_ = false;
    frame_pos_ = 0;
    planar_ = planar_out;
    max_frames_ = max_frames_per_channel;
    frames_decoded_ = 0;
    meta_chunks_ = 0;
    meta_hash_ = glorp_fnv1a64_init();
}

bool ChunkedRiffDemuxer::parse_riff_header() {
    uint32_t tag = get_u32_le(hdr_buf_);
    if (tag == fourcc('R', 'I', 'F', 'F')) {
        fmt_.endian = RiffEndian::Little;
    } else if (tag == fourcc('R', 'I', 'F', 'X')) {
        fmt_.endian = RiffEndian::Big;
    } else {
        state_ = State::Error;
        return false;
    }
    uint32_t form = get_u32_le(hdr_buf_ + 8);
    if (form != fourcc('W', 'A', 'V', 'E')) {
        state_ = State::Error;
        return false;
    }
    meta_hash_ = glorp_fnv1a64_bytes(meta_hash_, hdr_buf_, 12);
    hdr_pos_ = 0;
    state_ = State::ChunkHeader;
    return true;
}

bool ChunkedRiffDemuxer::parse_chunk_header() {
    cur_chunk_id_ = get_u32_le(hdr_buf_);
    uint32_t size = read_u32(hdr_buf_ + 4);
    cur_chunk_rem_ = size;
    cur_chunk_odd_ = (size & 1u) != 0u;
    hdr_pos_ = 0;

    if (cur_chunk_id_ == fourcc('f', 'm', 't', ' ')) {
        if (size < 16u || size > sizeof(fmt_buf_)) {
            state_ = State::Error;
            return false;
        }
        fmt_len_ = size;
        fmt_pos_ = 0;
        state_ = State::FmtChunk;
    } else if (cur_chunk_id_ == fourcc('d', 'a', 't', 'a')) {
        if (!fmt_seen_) {
            state_ = State::Error;
            return false;
        }
        data_seen_ = true;
        frame_pos_ = 0;
        state_ = (cur_chunk_rem_ == 0u) ? State::ChunkHeader : State::DataChunk;
    } else if (cur_chunk_id_ == fourcc('L', 'I', 'S', 'T') ||
               cur_chunk_id_ == fourcc('b', 'e', 'x', 't') ||
               cur_chunk_id_ == fourcc('c', 'u', 'e', ' ') ||
               cur_chunk_id_ == fourcc('s', 'm', 'p', 'l')) {
        meta_chunks_++;
        meta_hash_ = glorp_fnv1a64_u64(meta_hash_, cur_chunk_id_);
        meta_hash_ = glorp_fnv1a64_u64(meta_hash_, size);
        if (cur_chunk_rem_ == 0u) {
            state_ = State::ChunkHeader;
        } else {
            state_ = State::MetaChunk;
        }
    } else {
        if (cur_chunk_rem_ == 0u) {
            state_ = State::ChunkHeader;
        } else {
            state_ = State::SkipChunk;
        }
    }
    return true;
}

bool ChunkedRiffDemuxer::parse_fmt_chunk() {
    uint16_t format_tag = read_u16(fmt_buf_ + 0);
    uint16_t channels = read_u16(fmt_buf_ + 2);
    uint32_t sample_rate = read_u32(fmt_buf_ + 4);
    uint16_t block_align = read_u16(fmt_buf_ + 12);
    uint16_t bits = read_u16(fmt_buf_ + 14);

    if (channels == 0 || channels > MAX_CHANNELS || sample_rate == 0) {
        state_ = State::Error;
        return false;
    }

    if (format_tag == 1) {
        fmt_.encoding = SampleEncoding::PcmInt;
    } else if (format_tag == 3) {
        fmt_.encoding = SampleEncoding::IeeeFloat;
    } else if (format_tag == 0xFFFEu && fmt_len_ >= 40) {
        uint16_t subfmt = read_u16(fmt_buf_ + 24);
        if (subfmt == 1) {
            fmt_.encoding = SampleEncoding::PcmInt;
        } else if (subfmt == 3) {
            fmt_.encoding = SampleEncoding::IeeeFloat;
        } else {
            state_ = State::Error;
            return false;
        }
    } else {
        state_ = State::Error;
        return false;
    }

    if (fmt_.encoding == SampleEncoding::PcmInt) {
        if (bits != 16 && bits != 24 && bits != 32) {
            state_ = State::Error;
            return false;
        }
    } else {
        if (bits != 32) {
            state_ = State::Error;
            return false;
        }
    }

    uint16_t expected_align = (uint16_t)(channels * (bits / 8u));
    if (block_align != expected_align || block_align > sizeof(frame_buf_)) {
        state_ = State::Error;
        return false;
    }

    fmt_.channels = channels;
    fmt_.sample_rate = sample_rate;
    fmt_.bits_per_sample = bits;
    fmt_.block_align = block_align;
    fmt_seen_ = true;
    meta_hash_ = glorp_fnv1a64_u64(meta_hash_, ((uint64_t)channels << 32) | sample_rate);
    return true;
}

void ChunkedRiffDemuxer::decode_frame(const uint8_t *frame_bytes) {
    if (frames_decoded_ >= max_frames_) return;

    const uint32_t bps = fmt_.bits_per_sample / 8u;
    const uint32_t idx = frames_decoded_;
    const bool le = (fmt_.endian == RiffEndian::Little);

    for (uint16_t ch = 0; ch < fmt_.channels; ch++) {
        const uint8_t *s = frame_bytes + ch * bps;
        float val = 0.0f;

        if (fmt_.encoding == SampleEncoding::PcmInt) {
            if (bps == 2u) {
                int16_t iv = (int16_t)(le ? get_u16_le(s) : get_u16_be(s));
                val = (float)iv * (1.0f / 32768.0f);
            } else if (bps == 3u) {
                uint32_t u = le
                    ? ((uint32_t)s[0] | ((uint32_t)s[1] << 8) | ((uint32_t)s[2] << 16))
                    : (((uint32_t)s[0] << 16) | ((uint32_t)s[1] << 8) | (uint32_t)s[2]);
                if (u & 0x800000u) u |= 0xFF000000u;
                int32_t iv = (int32_t)u;
                val = (float)iv * (1.0f / 8388608.0f);
            } else {
                int32_t iv = (int32_t)(le ? get_u32_le(s) : get_u32_be(s));
                val = (float)((double)iv * (1.0 / 2147483648.0));
            }
        } else {
            uint32_t bits = le ? get_u32_le(s) : get_u32_be(s);
            memcpy(&val, &bits, sizeof(float));
        }

        planar_[ch][idx] = val;
    }

    frames_decoded_++;
}

bool ChunkedRiffDemuxer::feed(const uint8_t *bytes, size_t len) {
    size_t pos = 0;
    while (pos < len) {
        if (state_ == State::Error) return false;

        if (state_ == State::RiffHeader) {
            size_t take = 12u - hdr_pos_;
            if (take > len - pos) take = len - pos;
            memcpy(hdr_buf_ + hdr_pos_, bytes + pos, take);
            hdr_pos_ += (uint32_t)take;
            pos += take;
            if (hdr_pos_ == 12u && !parse_riff_header()) return false;
        } else if (state_ == State::ChunkHeader) {
            size_t take = 8u - hdr_pos_;
            if (take > len - pos) take = len - pos;
            memcpy(hdr_buf_ + hdr_pos_, bytes + pos, take);
            hdr_pos_ += (uint32_t)take;
            pos += take;
            if (hdr_pos_ == 8u && !parse_chunk_header()) return false;
        } else if (state_ == State::FmtChunk) {
            size_t take = fmt_len_ - fmt_pos_;
            if (take > len - pos) take = len - pos;
            memcpy(fmt_buf_ + fmt_pos_, bytes + pos, take);
            fmt_pos_ += (uint32_t)take;
            pos += take;
            cur_chunk_rem_ -= (uint32_t)take;
            if (fmt_pos_ == fmt_len_) {
                if (!parse_fmt_chunk()) return false;
                state_ = cur_chunk_odd_ ? State::PadByte : State::ChunkHeader;
            }
        } else if (state_ == State::DataChunk) {
            size_t avail = len - pos;
            if (avail > cur_chunk_rem_) avail = cur_chunk_rem_;
            while (avail > 0) {
                if (frame_pos_ == 0 && avail >= fmt_.block_align) {
                    decode_frame(bytes + pos);
                    pos += fmt_.block_align;
                    cur_chunk_rem_ -= fmt_.block_align;
                    avail -= fmt_.block_align;
                } else {
                    size_t need = fmt_.block_align - frame_pos_;
                    if (need > avail) need = avail;
                    memcpy(frame_buf_ + frame_pos_, bytes + pos, need);
                    frame_pos_ += (uint32_t)need;
                    pos += need;
                    cur_chunk_rem_ -= (uint32_t)need;
                    avail -= need;
                    if (frame_pos_ == fmt_.block_align) {
                        decode_frame(frame_buf_);
                        frame_pos_ = 0;
                    }
                }
            }
            if (cur_chunk_rem_ == 0u) {
                state_ = cur_chunk_odd_ ? State::PadByte : State::ChunkHeader;
            }
        } else if (state_ == State::MetaChunk) {
            size_t take = cur_chunk_rem_;
            if (take > len - pos) take = len - pos;
            meta_hash_ = glorp_fnv1a64_bytes(meta_hash_, bytes + pos, take);
            pos += take;
            cur_chunk_rem_ -= (uint32_t)take;
            if (cur_chunk_rem_ == 0u) {
                state_ = cur_chunk_odd_ ? State::PadByte : State::ChunkHeader;
            }
        } else if (state_ == State::SkipChunk) {
            size_t take = cur_chunk_rem_;
            if (take > len - pos) take = len - pos;
            pos += take;
            cur_chunk_rem_ -= (uint32_t)take;
            if (cur_chunk_rem_ == 0u) {
                state_ = cur_chunk_odd_ ? State::PadByte : State::ChunkHeader;
            }
        } else if (state_ == State::PadByte) {
            pos += 1u;
            cur_chunk_odd_ = false;
            state_ = State::ChunkHeader;
        }
    }
    return true;
}

bool ChunkedRiffDemuxer::finish() {
    return state_ != State::Error &&
           fmt_seen_ &&
           data_seen_ &&
           hdr_pos_ == 0u &&
           cur_chunk_rem_ == 0u &&
           frame_pos_ == 0u;
}
