#pragma once

#include "mfm_disk.hpp"
#include <stdint.h>

namespace fdc {

// Status bits
static constexpr uint8_t ST_BUSY       = 0x01u;
static constexpr uint8_t ST_DRQ_INDEX  = 0x02u;
static constexpr uint8_t ST_TK0_LOST   = 0x04u;
static constexpr uint8_t ST_CRC_ERR    = 0x08u;
static constexpr uint8_t ST_RNF_SEEK   = 0x10u;
static constexpr uint8_t ST_SPIN_RECT  = 0x20u;
static constexpr uint8_t ST_WRITE_PROT = 0x40u;
static constexpr uint8_t ST_MOTOR_ON   = 0x80u;

enum class FdcState : uint8_t {
    Idle = 0,
    Type1Step,
    ReadSectorSearch,
    ReadSectorData,
    WriteSectorSearch,
    WriteSectorData,
    ReadAddrSearch,
    ReadAddrData,
    ReadTrackData,
    WriteTrackData,
};

class Wd1770 {
public:
    void init(MfmDiskImage* disk);
    void select_side(uint8_t side);

    uint8_t read_reg(uint8_t reg);
    void write_reg(uint8_t reg, uint8_t val);

    // Advance rotational head & DRQ byte pacing by N byte-times (32us per MFM byte)
    void tick(uint32_t byte_ticks);

    bool drq() const { return drq_; }
    bool intrq() const { return intrq_; }
    uint8_t physical_track() const { return phys_track_; }
    uint32_t step_pulses() const { return step_pulses_; }
    uint32_t intrq_count() const { return intrq_count_; }

private:
    MfmDiskImage* disk_ = nullptr;
    uint8_t side_ = 0;
    uint8_t phys_track_ = 0;
    uint16_t head_pos_ = 0;

    // WD1770 Registers
    uint8_t cmd_reg_ = 0;
    uint8_t status_reg_ = 0;
    uint8_t track_reg_ = 0;
    uint8_t sector_reg_ = 1;
    uint8_t data_reg_ = 0;

    bool drq_ = false;
    bool intrq_ = false;
    int8_t step_dir_ = 1; // +1 in, -1 out
    FdcState state_ = FdcState::Idle;
    uint8_t cur_cmd_flags_ = 0;

    // Type I execution state
    uint8_t target_track_ = 0;
    uint16_t step_wait_ = 0;
    uint16_t step_period_bytes_ = 187; // 6ms default
    bool verify_after_step_ = false;

    // Type II / III transfer state
    uint16_t xfer_bytes_left_ = 0;
    uint16_t xfer_crc_ = 0xFFFFu;
    uint8_t crc_bytes_left_ = 0;
    uint8_t id_crc_stage_ = 0;
    uint16_t search_budget_ = 0;
    uint8_t sync_a1_count_ = 0;
    uint8_t id_fields_[6] = {};
    uint8_t id_idx_ = 0;
    bool fmt_crc_pending_ = false;
    uint16_t fmt_crc_ = 0xFFFFu;
    uint8_t fmt_crc_hi_ = 0;
    uint8_t fmt_crc_lo_ = 0;
    uint8_t fmt_crc_emit_ = 0;

    // Telemetry
    uint32_t step_pulses_ = 0;
    uint32_t intrq_count_ = 0;

    void start_command(uint8_t cmd);
    void finish_command(uint8_t err_flags = 0);
    void advance_head(uint16_t bytes = 1);
    uint8_t cur_byte() const;
    bool cur_is_sync() const;
    bool verify_track_id();
    void handle_type2_byte();
    void handle_type3_byte();
};

} // namespace fdc
