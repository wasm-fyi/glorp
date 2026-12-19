#pragma once
#include <stddef.h>
#include <stdint.h>
#include "wasm_types.hpp"

namespace glorp_wasm {

class ByteReader {
public:
    ByteReader(const uint8_t* data, size_t size)
        : data_(data), size_(size), pos_(0) {}

    bool eof() const { return pos_ >= size_; }
    size_t pos() const { return pos_; }
    size_t size() const { return size_; }
    size_t remaining() const { return pos_ <= size_ ? (size_ - pos_) : 0; }
    const uint8_t* cur() const { return data_ + pos_; }

    Status skip(size_t n) {
        if (n > remaining()) return Status::ErrUnexpectedEof;
        pos_ += n;
        return Status::Ok;
    }

    Status read_u8(uint8_t& out) {
        if (pos_ >= size_) return Status::ErrUnexpectedEof;
        out = data_[pos_++];
        return Status::Ok;
    }

    Status read_u32_le(uint32_t& out) {
        if (remaining() < 4) return Status::ErrUnexpectedEof;
        out = static_cast<uint32_t>(data_[pos_])
            | (static_cast<uint32_t>(data_[pos_ + 1]) << 8)
            | (static_cast<uint32_t>(data_[pos_ + 2]) << 16)
            | (static_cast<uint32_t>(data_[pos_ + 3]) << 24);
        pos_ += 4;
        return Status::Ok;
    }

    Status read_u64_le(uint64_t& out) {
        if (remaining() < 8) return Status::ErrUnexpectedEof;
        uint32_t lo = 0, hi = 0;
        read_u32_le(lo);
        read_u32_le(hi);
        out = static_cast<uint64_t>(lo) | (static_cast<uint64_t>(hi) << 32);
        return Status::Ok;
    }

    Status read_u32_leb(uint32_t& out) {
        uint32_t result = 0;
        uint32_t shift = 0;
        for (int i = 0; i < 5; i++) {
            uint8_t byte = 0;
            Status st = read_u8(byte);
            if (st != Status::Ok) return st;
            if (i == 4 && (byte & 0xF0u) != 0) return Status::ErrMalformedLeb;
            result |= static_cast<uint32_t>(byte & 0x7Fu) << shift;
            if ((byte & 0x80u) == 0) {
                out = result;
                return Status::Ok;
            }
            shift += 7;
        }
        return Status::ErrMalformedLeb;
    }

    Status read_i32_leb(int32_t& out) {
        uint32_t result = 0;
        uint32_t shift = 0;
        uint8_t byte = 0;
        for (int i = 0; i < 5; i++) {
            Status st = read_u8(byte);
            if (st != Status::Ok) return st;
            if (i == 4) {
                uint8_t hi = byte & 0xF8u;
                if (hi != 0x00u && hi != 0x78u) return Status::ErrMalformedLeb;
            }
            result |= static_cast<uint32_t>(byte & 0x7Fu) << shift;
            shift += 7;
            if ((byte & 0x80u) == 0) {
                if (shift < 32 && (byte & 0x40u) != 0) {
                    result |= (~0u << shift);
                }
                out = static_cast<int32_t>(result);
                return Status::Ok;
            }
        }
        return Status::ErrMalformedLeb;
    }

    Status read_i64_leb(int64_t& out) {
        uint64_t result = 0;
        uint32_t shift = 0;
        uint8_t byte = 0;
        for (int i = 0; i < 10; i++) {
            Status st = read_u8(byte);
            if (st != Status::Ok) return st;
            if (i == 9) {
                uint8_t hi = byte & 0xFEu;
                if (hi != 0x00u && hi != 0x7Eu) return Status::ErrMalformedLeb;
            }
            result |= static_cast<uint64_t>(byte & 0x7Fu) << shift;
            shift += 7;
            if ((byte & 0x80u) == 0) {
                if (shift < 64 && (byte & 0x40u) != 0) {
                    result |= (~0ULL << shift);
                }
                out = static_cast<int64_t>(result);
                return Status::Ok;
            }
        }
        return Status::ErrMalformedLeb;
    }

    Status read_name(NameSlice& out) {
        uint32_t n = 0;
        Status st = read_u32_leb(n);
        if (st != Status::Ok) return st;
        if (n > remaining()) return Status::ErrUnexpectedEof;
        out.ptr = data_ + pos_;
        out.len = n;
        pos_ += n;
        return Status::Ok;
    }

private:
    const uint8_t* data_;
    size_t size_;
    size_t pos_;
};

} // namespace glorp_wasm
