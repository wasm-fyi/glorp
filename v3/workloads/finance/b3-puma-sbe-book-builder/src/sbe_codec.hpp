#pragma once
#include <stdint.h>
#include <stddef.h>

namespace b3 {

constexpr uint16_t B3_SCHEMA_ID = 2;
constexpr uint16_t B3_SCHEMA_VERSION = 8;

enum class TemplateId : uint16_t {
    SequenceReset = 50,
    IncrementalMBO = 52,
    SnapshotFullRefresh = 53,
};

enum class MDUpdateAction : uint8_t {
    New = 0,
    Change = 1,
    Delete = 2,
    DeleteThru = 3,
    DeleteFrom = 4,
    Overlay = 5,
};

enum class MDEntryType : uint8_t {
    Bid = 0,
    Offer = 1,
    Trade = 2,
};

struct SbePacketHeader {
    uint32_t msg_seq_num;
    uint32_t channel_id;
    uint64_t sending_time_ns;
    uint16_t block_length;
    uint16_t template_id;
    uint16_t schema_id;
    uint16_t schema_version;
};

struct SbeIncEntry {
    uint64_t security_id;
    uint64_t order_id;
    int64_t price_ticks;     // fixed-point 1e-4 BRL ticks
    int64_t size;
    uint32_t rpt_seq;
    uint32_t position_no;
    uint8_t update_action;   // MDUpdateAction
    uint8_t entry_type;      // MDEntryType
    uint16_t flags;
};

struct SbeSnapHeader {
    uint64_t security_id;
    uint32_t last_msg_seq_num;
    uint32_t rpt_seq;
    uint32_t tot_num_reports;
    uint32_t num_entries;
};

struct SbeSnapEntry {
    uint64_t order_id;
    int64_t price_ticks;
    int64_t size;
    uint32_t position_no;
    uint8_t entry_type;
    uint8_t pad[3];
};

class SbeWriter {
public:
    SbeWriter(uint8_t *buf, size_t cap);
    void beginPacket(uint32_t seq, uint32_t channel, uint64_t send_ns, TemplateId tpl, uint16_t root_block_len);
    void writeU16(uint16_t v);
    void writeU32(uint32_t v);
    void writeU64(uint64_t v);
    void writeI64(int64_t v);
    void writeU8(uint8_t v);
    void writeIncHeader(uint16_t num_in_group);
    void writeIncEntry(const SbeIncEntry &e);
    void writeSnapFull(const SbeSnapHeader &hdr, const SbeSnapEntry *entries);
    size_t finishPacket() const { return pos_; }

private:
    uint8_t *buf_;
    size_t cap_;
    size_t pos_;
};

class SbeReader {
public:
    SbeReader(const uint8_t *buf, size_t len);
    bool readHeader(SbePacketHeader &hdr);
    bool readIncGroupHeader(uint16_t &num_in_group);
    bool readIncEntry(SbeIncEntry &e);
    bool readSnapHeader(SbeSnapHeader &hdr);
    bool readSnapEntry(SbeSnapEntry &e);
    bool ok() const { return !err_; }

private:
    uint8_t readU8();
    uint16_t readU16();
    uint32_t readU32();
    uint64_t readU64();
    int64_t readI64();

    const uint8_t *buf_;
    size_t len_;
    size_t pos_;
    bool err_;
};

} // namespace b3
