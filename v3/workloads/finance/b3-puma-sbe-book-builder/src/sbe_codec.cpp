#include "sbe_codec.hpp"
#include <string.h>

namespace b3 {

SbeWriter::SbeWriter(uint8_t *buf, size_t cap) : buf_(buf), cap_(cap), pos_(0) {}

void SbeWriter::writeU8(uint8_t v) {
    if (pos_ + 1 <= cap_) buf_[pos_++] = v;
}

void SbeWriter::writeU16(uint16_t v) {
    if (pos_ + 2 <= cap_) {
        buf_[pos_++] = static_cast<uint8_t>(v & 0xffu);
        buf_[pos_++] = static_cast<uint8_t>((v >> 8) & 0xffu);
    }
}

void SbeWriter::writeU32(uint32_t v) {
    if (pos_ + 4 <= cap_) {
        for (int i = 0; i < 4; ++i) {
            buf_[pos_++] = static_cast<uint8_t>((v >> (i * 8)) & 0xffu);
        }
    }
}

void SbeWriter::writeU64(uint64_t v) {
    if (pos_ + 8 <= cap_) {
        for (int i = 0; i < 8; ++i) {
            buf_[pos_++] = static_cast<uint8_t>((v >> (i * 8)) & 0xffu);
        }
    }
}

void SbeWriter::writeI64(int64_t v) {
    writeU64(static_cast<uint64_t>(v));
}

void SbeWriter::beginPacket(uint32_t seq, uint32_t channel, uint64_t send_ns, TemplateId tpl, uint16_t root_block_len) {
    pos_ = 0;
    writeU32(seq);
    writeU32(channel);
    writeU64(send_ns);
    writeU16(root_block_len);
    writeU16(static_cast<uint16_t>(tpl));
    writeU16(B3_SCHEMA_ID);
    writeU16(B3_SCHEMA_VERSION);
}

void SbeWriter::writeIncHeader(uint16_t num_in_group) {
    writeU16(44); // SBE group entry blockLength
    writeU16(num_in_group);
}

void SbeWriter::writeIncEntry(const SbeIncEntry &e) {
    writeU64(e.security_id);
    writeU64(e.order_id);
    writeI64(e.price_ticks);
    writeI64(e.size);
    writeU32(e.rpt_seq);
    writeU32(e.position_no);
    writeU8(e.update_action);
    writeU8(e.entry_type);
    writeU16(e.flags);
}

void SbeWriter::writeSnapFull(const SbeSnapHeader &hdr, const SbeSnapEntry *entries) {
    writeU64(hdr.security_id);
    writeU32(hdr.last_msg_seq_num);
    writeU32(hdr.rpt_seq);
    writeU32(hdr.tot_num_reports);
    writeU32(hdr.num_entries);
    writeU16(32); // SBE snap group entry blockLength
    writeU16(static_cast<uint16_t>(hdr.num_entries));
    for (uint32_t i = 0; i < hdr.num_entries; ++i) {
        writeU64(entries[i].order_id);
        writeI64(entries[i].price_ticks);
        writeI64(entries[i].size);
        writeU32(entries[i].position_no);
        writeU8(entries[i].entry_type);
        writeU8(entries[i].pad[0]);
        writeU8(entries[i].pad[1]);
        writeU8(entries[i].pad[2]);
    }
}

SbeReader::SbeReader(const uint8_t *buf, size_t len) : buf_(buf), len_(len), pos_(0), err_(false) {}

uint8_t SbeReader::readU8() {
    if (pos_ + 1 > len_) { err_ = true; return 0; }
    return buf_[pos_++];
}

uint16_t SbeReader::readU16() {
    if (pos_ + 2 > len_) { err_ = true; return 0; }
    uint16_t v = static_cast<uint16_t>(buf_[pos_]) | (static_cast<uint16_t>(buf_[pos_ + 1]) << 8);
    pos_ += 2;
    return v;
}

uint32_t SbeReader::readU32() {
    if (pos_ + 4 > len_) { err_ = true; return 0; }
    uint32_t v = 0;
    for (int i = 0; i < 4; ++i) {
        v |= static_cast<uint32_t>(buf_[pos_ + i]) << (i * 8);
    }
    pos_ += 4;
    return v;
}

uint64_t SbeReader::readU64() {
    if (pos_ + 8 > len_) { err_ = true; return 0; }
    uint64_t v = 0;
    for (int i = 0; i < 8; ++i) {
        v |= static_cast<uint64_t>(buf_[pos_ + i]) << (i * 8);
    }
    pos_ += 8;
    return v;
}

int64_t SbeReader::readI64() {
    return static_cast<int64_t>(readU64());
}

bool SbeReader::readHeader(SbePacketHeader &hdr) {
    hdr.msg_seq_num = readU32();
    hdr.channel_id = readU32();
    hdr.sending_time_ns = readU64();
    hdr.block_length = readU16();
    hdr.template_id = readU16();
    hdr.schema_id = readU16();
    hdr.schema_version = readU16();
    return !err_ && hdr.schema_id == B3_SCHEMA_ID;
}

bool SbeReader::readIncGroupHeader(uint16_t &num_in_group) {
    uint16_t blen = readU16();
    num_in_group = readU16();
    return !err_ && blen == 44;
}

bool SbeReader::readIncEntry(SbeIncEntry &e) {
    e.security_id = readU64();
    e.order_id = readU64();
    e.price_ticks = readI64();
    e.size = readI64();
    e.rpt_seq = readU32();
    e.position_no = readU32();
    e.update_action = readU8();
    e.entry_type = readU8();
    e.flags = readU16();
    return !err_;
}

bool SbeReader::readSnapHeader(SbeSnapHeader &hdr) {
    hdr.security_id = readU64();
    hdr.last_msg_seq_num = readU32();
    hdr.rpt_seq = readU32();
    hdr.tot_num_reports = readU32();
    hdr.num_entries = readU32();
    uint16_t blen = readU16();
    uint16_t grp_n = readU16();
    return !err_ && blen == 32 && grp_n == hdr.num_entries;
}

bool SbeReader::readSnapEntry(SbeSnapEntry &e) {
    e.order_id = readU64();
    e.price_ticks = readI64();
    e.size = readI64();
    e.position_no = readU32();
    e.entry_type = readU8();
    e.pad[0] = readU8();
    e.pad[1] = readU8();
    e.pad[2] = readU8();
    return !err_;
}

} // namespace b3
