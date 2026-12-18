#include "wd1770.hpp"
#include "crc16.hpp"

namespace fdc {

static constexpr uint16_t kStepPeriods[4] = { 187, 375, 625, 937 }; // 6, 12, 20, 30ms @ 32us/byte

void Wd1770::init(MfmDiskImage* disk) {
    disk_ = disk;
    side_ = 0;
    phys_track_ = 0;
    head_pos_ = 0;
    cmd_reg_ = 0;
    status_reg_ = ST_TK0_LOST;
    track_reg_ = 0;
    sector_reg_ = 1;
    data_reg_ = 0;
    drq_ = false;
    intrq_ = false;
    step_dir_ = 1;
    state_ = FdcState::Idle;
    cur_cmd_flags_ = 0;
    target_track_ = 0;
    step_wait_ = 0;
    step_period_bytes_ = 187;
    verify_after_step_ = false;
    xfer_bytes_left_ = 0;
    xfer_crc_ = 0xFFFFu;
    crc_bytes_left_ = 0;
    id_crc_stage_ = 0;
    search_budget_ = 0;
    sync_a1_count_ = 0;
    fmt_crc_pending_ = false;
    fmt_crc_ = 0xFFFFu;
    fmt_crc_emit_ = 0;
    step_pulses_ = 0;
    intrq_count_ = 0;
}

void Wd1770::select_side(uint8_t side) {
    side_ = side & 1u;
}

uint8_t Wd1770::cur_byte() const {
    return disk_->tracks[phys_track_][side_][head_pos_];
}

bool Wd1770::cur_is_sync() const {
    return disk_->sync_marks[phys_track_][side_][head_pos_] != 0;
}

void Wd1770::advance_head(uint16_t bytes) {
    head_pos_ = static_cast<uint16_t>((head_pos_ + bytes) % kTrackBytes);
}

uint8_t Wd1770::read_reg(uint8_t reg) {
    switch (reg & 3u) {
    case 0: {
        intrq_ = false;
        uint8_t s = status_reg_;
        // Type I status shows TRACK0 and INDEX pulse dynamically
        if ((cmd_reg_ & 0x80u) == 0 || (cmd_reg_ & 0xF0u) == 0xD0u) {
            if (phys_track_ == 0) s |= ST_TK0_LOST;
            else s &= static_cast<uint8_t>(~ST_TK0_LOST);
            if (head_pos_ < 64) s |= ST_DRQ_INDEX;
            else s &= static_cast<uint8_t>(~ST_DRQ_INDEX);
        } else {
            if (drq_) s |= ST_DRQ_INDEX;
            else s &= static_cast<uint8_t>(~ST_DRQ_INDEX);
        }
        return s;
    }
    case 1:
        return track_reg_;
    case 2:
        return sector_reg_;
    default:
        if (drq_ && (state_ == FdcState::ReadSectorData || state_ == FdcState::ReadAddrData || state_ == FdcState::ReadTrackData)) {
            drq_ = false;
            status_reg_ &= static_cast<uint8_t>(~ST_DRQ_INDEX);
        }
        return data_reg_;
    }
}

void Wd1770::write_reg(uint8_t reg, uint8_t val) {
    switch (reg & 3u) {
    case 0:
        start_command(val);
        break;
    case 1:
        if ((status_reg_ & ST_BUSY) == 0) track_reg_ = val;
        break;
    case 2:
        if ((status_reg_ & ST_BUSY) == 0) sector_reg_ = val;
        break;
    default:
        data_reg_ = val;
        if (drq_ && (state_ == FdcState::WriteSectorData || state_ == FdcState::WriteTrackData)) {
            drq_ = false;
            status_reg_ &= static_cast<uint8_t>(~ST_DRQ_INDEX);
        }
        break;
    }
}

void Wd1770::finish_command(uint8_t err_flags) {
    status_reg_ = static_cast<uint8_t>((status_reg_ & ST_MOTOR_ON) | err_flags);
    if (disk_->write_protected && (cmd_reg_ & 0xF0u) != 0x80u && (cmd_reg_ & 0xF0u) != 0xC0u) {
        status_reg_ |= ST_WRITE_PROT;
    }
    drq_ = false;
    state_ = FdcState::Idle;
    intrq_ = true;
    ++intrq_count_;
}

bool Wd1770::verify_track_id() {
    // Scan up to 1 full revolution for any valid IDAM matching phys_track_
    uint16_t saved_pos = head_pos_;
    uint8_t a1s = 0;
    for (uint16_t i = 0; i < kTrackBytes; ++i) {
        uint8_t b = cur_byte();
        bool sync = cur_is_sync();
        advance_head(1);
        if (sync && b == 0xA1u) {
            ++a1s;
            continue;
        }
        if (a1s >= 3 && b == 0xFEu) {
            uint16_t crc = 0xFFFFu;
            crc = crc16_step(crc, 0xA1u);
            crc = crc16_step(crc, 0xA1u);
            crc = crc16_step(crc, 0xA1u);
            crc = crc16_step(crc, 0xFEu);
            uint8_t trk = cur_byte(); advance_head(1); crc = crc16_step(crc, trk);
            uint8_t sid = cur_byte(); advance_head(1); crc = crc16_step(crc, sid);
            uint8_t sec = cur_byte(); advance_head(1); crc = crc16_step(crc, sec);
            uint8_t sz  = cur_byte(); advance_head(1); crc = crc16_step(crc, sz);
            uint8_t c_hi = cur_byte(); advance_head(1);
            uint8_t c_lo = cur_byte(); advance_head(1);
            uint16_t stored = (static_cast<uint16_t>(c_hi) << 8) | c_lo;
            if (crc == stored && trk == track_reg_) {
                return true;
            }
            if (crc != stored) {
                status_reg_ |= ST_CRC_ERR;
            }
        }
        a1s = 0;
    }
    head_pos_ = saved_pos;
    return false;
}

void Wd1770::start_command(uint8_t cmd) {
    uint8_t top = cmd & 0xF0u;
    if (top == 0xD0u) {
        // Type IV: Force Interrupt
        cmd_reg_ = cmd;
        state_ = FdcState::Idle;
        drq_ = false;
        status_reg_ &= static_cast<uint8_t>(~(ST_BUSY | ST_DRQ_INDEX));
        if ((cmd & 0x0Fu) != 0) {
            intrq_ = true;
            ++intrq_count_;
        } else {
            intrq_ = false;
        }
        return;
    }

    if ((status_reg_ & ST_BUSY) != 0) return;

    cmd_reg_ = cmd;
    cur_cmd_flags_ = cmd & 0x0Fu;
    intrq_ = false;
    drq_ = false;
    sync_a1_count_ = 0;
    status_reg_ = ST_BUSY | ST_MOTOR_ON;

    if ((cmd & 0x80u) == 0) {
        // Type I commands
        step_period_bytes_ = kStepPeriods[cmd & 0x03u];
        verify_after_step_ = (cmd & 0x04u) != 0;
        if (top == 0x00u) {
            // RESTORE
            target_track_ = 0;
            step_dir_ = -1;
        } else if (top == 0x10u) {
            // SEEK
            target_track_ = data_reg_;
            step_dir_ = (target_track_ >= track_reg_) ? 1 : -1;
        } else {
            // STEP / STEP_IN / STEP_OUT
            if (top == 0x40u || top == 0x50u) step_dir_ = 1;
            else if (top == 0x60u || top == 0x70u) step_dir_ = -1;
            int next = static_cast<int>(phys_track_) + step_dir_;
            if (next < 0) next = 0;
            if (next >= kNumTracks) next = kNumTracks - 1;
            target_track_ = static_cast<uint8_t>(next);
        }
        step_wait_ = step_period_bytes_;
        state_ = FdcState::Type1Step;
        return;
    }

    if (top == 0x80u || top == 0x90u) {
        // Type II: Read Sector (single / multi)
        state_ = FdcState::ReadSectorSearch;
        search_budget_ = static_cast<uint16_t>(kTrackBytes * 3u);
        id_crc_stage_ = 0;
        return;
    }

    if (top == 0xA0u || top == 0xB0u) {
        // Type II: Write Sector (single / multi)
        if (disk_->write_protected) {
            finish_command(ST_WRITE_PROT);
            return;
        }
        state_ = FdcState::WriteSectorSearch;
        search_budget_ = static_cast<uint16_t>(kTrackBytes * 3u);
        id_crc_stage_ = 0;
        return;
    }

    if (top == 0xC0u) {
        // Type III: Read Address
        state_ = FdcState::ReadAddrSearch;
        search_budget_ = static_cast<uint16_t>(kTrackBytes * 2u);
        return;
    }

    if (top == 0xE0u) {
        // Type III: Read Track
        head_pos_ = 0;
        xfer_bytes_left_ = kTrackBytes;
        state_ = FdcState::ReadTrackData;
        return;
    }

    if (top == 0xF0u) {
        // Type III: Write Track (Format)
        if (disk_->write_protected) {
            finish_command(ST_WRITE_PROT);
            return;
        }
        head_pos_ = 0;
        xfer_bytes_left_ = kTrackBytes;
        fmt_crc_pending_ = false;
        fmt_crc_emit_ = 0;
        state_ = FdcState::WriteTrackData;
        // Assert initial DRQ immediately for first format byte
        drq_ = true;
        status_reg_ |= ST_DRQ_INDEX;
        return;
    }

    finish_command(0);
}

void Wd1770::handle_type2_byte() {
    if (state_ == FdcState::ReadSectorSearch || state_ == FdcState::WriteSectorSearch) {
        if (search_budget_ == 0) {
            finish_command(ST_RNF_SEEK);
            return;
        }
        --search_budget_;

        uint8_t b = cur_byte();
        bool sync = cur_is_sync();
        advance_head(1);

        if (id_crc_stage_ == 0) {
            // Looking for IDAM (3x sync 0xA1 + 0xFE)
            if (sync && b == 0xA1u) {
                ++sync_a1_count_;
                return;
            }
            if (sync_a1_count_ >= 3 && b == 0xFEu) {
                sync_a1_count_ = 0;
                xfer_crc_ = 0xFFFFu;
                xfer_crc_ = crc16_step(xfer_crc_, 0xA1u);
                xfer_crc_ = crc16_step(xfer_crc_, 0xA1u);
                xfer_crc_ = crc16_step(xfer_crc_, 0xA1u);
                xfer_crc_ = crc16_step(xfer_crc_, 0xFEu);
                id_idx_ = 0;
                id_crc_stage_ = 1;
                return;
            }
            sync_a1_count_ = 0;
            return;
        }

        if (id_crc_stage_ == 1) {
            id_fields_[id_idx_++] = b;
            if (id_idx_ <= 4) {
                xfer_crc_ = crc16_step(xfer_crc_, b);
            }
            if (id_idx_ == 6) {
                uint16_t stored = (static_cast<uint16_t>(id_fields_[4]) << 8) | id_fields_[5];
                if (xfer_crc_ != stored) {
                    status_reg_ |= ST_CRC_ERR;
                    id_crc_stage_ = 0;
                } else if (id_fields_[0] == track_reg_ && id_fields_[2] == sector_reg_) {
                    // Matched sector ID! Now search for DAM (0xFB / 0xF8)
                    id_crc_stage_ = 2;
                    sync_a1_count_ = 0;
                } else {
                    id_crc_stage_ = 0;
                }
            }
            return;
        }

        // id_crc_stage_ == 2: Wait for Data Address Mark (DAM)
        if (sync && b == 0xA1u) {
            ++sync_a1_count_;
            return;
        }
        if (sync_a1_count_ >= 3 && (b == 0xFBu || b == 0xF8u)) {
            sync_a1_count_ = 0;
            xfer_crc_ = 0xFFFFu;
            xfer_crc_ = crc16_step(xfer_crc_, 0xA1u);
            xfer_crc_ = crc16_step(xfer_crc_, 0xA1u);
            xfer_crc_ = crc16_step(xfer_crc_, 0xA1u);
            if (state_ == FdcState::ReadSectorSearch) {
                if (b == 0xF8u) status_reg_ |= ST_SPIN_RECT;
                xfer_crc_ = crc16_step(xfer_crc_, b);
                xfer_bytes_left_ = 512;
                crc_bytes_left_ = 2;
                state_ = FdcState::ReadSectorData;
            } else {
                // Write Sector: overwrite DAM depending on a0 bit (cur_cmd_flags_ & 1)
                uint8_t dam = (cur_cmd_flags_ & 0x01u) ? 0xF8u : 0xFBu;
                uint16_t dam_pos = (head_pos_ + kTrackBytes - 1u) % kTrackBytes;
                disk_->tracks[phys_track_][side_][dam_pos] = dam;
                disk_->sync_marks[phys_track_][side_][dam_pos] = 0;
                xfer_crc_ = crc16_step(xfer_crc_, dam);
                xfer_bytes_left_ = 512;
                crc_bytes_left_ = 2;
                state_ = FdcState::WriteSectorData;
                drq_ = true;
                status_reg_ |= ST_DRQ_INDEX;
            }
            return;
        }
        sync_a1_count_ = 0;
        return;
    }

    if (state_ == FdcState::ReadSectorData) {
        if (xfer_bytes_left_ > 0) {
            if (drq_) status_reg_ |= ST_TK0_LOST; // Lost data overrun
            uint8_t b = cur_byte();
            advance_head(1);
            xfer_crc_ = crc16_step(xfer_crc_, b);
            data_reg_ = b;
            drq_ = true;
            status_reg_ |= ST_DRQ_INDEX;
            --xfer_bytes_left_;
            return;
        }
        if (crc_bytes_left_ > 0) {
            uint8_t b = cur_byte();
            advance_head(1);
            id_fields_[2 - crc_bytes_left_] = b;
            --crc_bytes_left_;
            if (crc_bytes_left_ == 0) {
                uint16_t stored = (static_cast<uint16_t>(id_fields_[0]) << 8) | id_fields_[1];
                if (stored != xfer_crc_) {
                    finish_command((status_reg_ & ST_SPIN_RECT) | ST_CRC_ERR);
                    return;
                }
                if ((cmd_reg_ & 0x10u) != 0 && sector_reg_ < 9) {
                    // Multi-sector read
                    ++sector_reg_;
                    state_ = FdcState::ReadSectorSearch;
                    search_budget_ = static_cast<uint16_t>(kTrackBytes * 2u);
                    id_crc_stage_ = 0;
                    sync_a1_count_ = 0;
                } else {
                    finish_command(status_reg_ & (ST_SPIN_RECT | ST_TK0_LOST));
                }
            }
        }
        return;
    }

    if (state_ == FdcState::WriteSectorData) {
        if (xfer_bytes_left_ > 0) {
            uint8_t val = data_reg_;
            if (drq_) {
                status_reg_ |= ST_TK0_LOST;
                val = 0x00u;
            }
            disk_->tracks[phys_track_][side_][head_pos_] = val;
            disk_->sync_marks[phys_track_][side_][head_pos_] = 0;
            advance_head(1);
            xfer_crc_ = crc16_step(xfer_crc_, val);
            --xfer_bytes_left_;
            if (xfer_bytes_left_ > 0) {
                drq_ = true;
                status_reg_ |= ST_DRQ_INDEX;
            }
            return;
        }
        if (crc_bytes_left_ > 0) {
            uint8_t crc_b = (crc_bytes_left_ == 2)
                ? static_cast<uint8_t>(xfer_crc_ >> 8)
                : static_cast<uint8_t>(xfer_crc_ & 0xFFu);
            disk_->tracks[phys_track_][side_][head_pos_] = crc_b;
            disk_->sync_marks[phys_track_][side_][head_pos_] = 0;
            advance_head(1);
            --crc_bytes_left_;
            if (crc_bytes_left_ == 0) {
                if ((cmd_reg_ & 0x10u) != 0 && sector_reg_ < 9) {
                    ++sector_reg_;
                    state_ = FdcState::WriteSectorSearch;
                    search_budget_ = static_cast<uint16_t>(kTrackBytes * 2u);
                    id_crc_stage_ = 0;
                    sync_a1_count_ = 0;
                } else {
                    finish_command(status_reg_ & ST_TK0_LOST);
                }
            }
        }
    }
}

void Wd1770::handle_type3_byte() {
    if (state_ == FdcState::ReadAddrSearch) {
        if (search_budget_ == 0) {
            finish_command(ST_RNF_SEEK);
            return;
        }
        --search_budget_;
        uint8_t b = cur_byte();
        bool sync = cur_is_sync();
        advance_head(1);
        if (sync && b == 0xA1u) {
            ++sync_a1_count_;
            return;
        }
        if (sync_a1_count_ >= 3 && b == 0xFEu) {
            sync_a1_count_ = 0;
            xfer_crc_ = 0xFFFFu;
            xfer_crc_ = crc16_step(xfer_crc_, 0xA1u);
            xfer_crc_ = crc16_step(xfer_crc_, 0xA1u);
            xfer_crc_ = crc16_step(xfer_crc_, 0xA1u);
            xfer_crc_ = crc16_step(xfer_crc_, 0xFEu);
            xfer_bytes_left_ = 6;
            id_idx_ = 0;
            state_ = FdcState::ReadAddrData;
            return;
        }
        sync_a1_count_ = 0;
        return;
    }

    if (state_ == FdcState::ReadAddrData) {
        uint8_t b = cur_byte();
        advance_head(1);
        id_fields_[id_idx_++] = b;
        if (id_idx_ <= 4) xfer_crc_ = crc16_step(xfer_crc_, b);
        data_reg_ = b;
        drq_ = true;
        status_reg_ |= ST_DRQ_INDEX;
        --xfer_bytes_left_;
        if (xfer_bytes_left_ == 0) {
            sector_reg_ = id_fields_[0]; // WD1770 places track addr into sector reg after Read Address
            uint16_t stored = (static_cast<uint16_t>(id_fields_[4]) << 8) | id_fields_[5];
            finish_command((stored != xfer_crc_) ? ST_CRC_ERR : 0);
        }
        return;
    }

    if (state_ == FdcState::ReadTrackData) {
        uint8_t b = cur_byte();
        advance_head(1);
        data_reg_ = b;
        drq_ = true;
        status_reg_ |= ST_DRQ_INDEX;
        --xfer_bytes_left_;
        if (xfer_bytes_left_ == 0) {
            finish_command(0);
        }
        return;
    }

    if (state_ == FdcState::WriteTrackData) {
        if (fmt_crc_emit_ > 0) {
            uint8_t out_b = (fmt_crc_emit_ == 2) ? fmt_crc_hi_ : fmt_crc_lo_;
            disk_->tracks[phys_track_][side_][head_pos_] = out_b;
            disk_->sync_marks[phys_track_][side_][head_pos_] = 0;
            advance_head(1);
            --fmt_crc_emit_;
            --xfer_bytes_left_;
            if (xfer_bytes_left_ == 0) {
                finish_command(0);
            } else if (fmt_crc_emit_ == 0) {
                drq_ = true;
                status_reg_ |= ST_DRQ_INDEX;
            }
            return;
        }

        uint8_t raw = data_reg_;
        if (drq_) {
            status_reg_ |= ST_TK0_LOST;
            raw = 0x4Eu;
        }
        if (raw == 0xF5u) {
            // Write 0xA1 sync mark & preset/step CRC
            if (!fmt_crc_pending_) {
                fmt_crc_ = 0xFFFFu;
                fmt_crc_pending_ = true;
            }
            disk_->tracks[phys_track_][side_][head_pos_] = 0xA1u;
            disk_->sync_marks[phys_track_][side_][head_pos_] = 1;
            fmt_crc_ = crc16_step(fmt_crc_, 0xA1u);
            advance_head(1);
            --xfer_bytes_left_;
        } else if (raw == 0xF6u) {
            disk_->tracks[phys_track_][side_][head_pos_] = 0xC2u;
            disk_->sync_marks[phys_track_][side_][head_pos_] = 1;
            advance_head(1);
            --xfer_bytes_left_;
        } else if (raw == 0xF7u) {
            fmt_crc_hi_ = static_cast<uint8_t>(fmt_crc_ >> 8);
            fmt_crc_lo_ = static_cast<uint8_t>(fmt_crc_ & 0xFFu);
            fmt_crc_pending_ = false;
            fmt_crc_emit_ = 2;
            // Emit first CRC byte immediately
            disk_->tracks[phys_track_][side_][head_pos_] = fmt_crc_hi_;
            disk_->sync_marks[phys_track_][side_][head_pos_] = 0;
            advance_head(1);
            --fmt_crc_emit_;
            --xfer_bytes_left_;
            if (xfer_bytes_left_ == 0) {
                finish_command(0);
            }
            return;
        } else {
            disk_->tracks[phys_track_][side_][head_pos_] = raw;
            disk_->sync_marks[phys_track_][side_][head_pos_] = 0;
            if (fmt_crc_pending_) {
                fmt_crc_ = crc16_step(fmt_crc_, raw);
            }
            advance_head(1);
            --xfer_bytes_left_;
        }

        if (xfer_bytes_left_ == 0) {
            finish_command(status_reg_ & ST_TK0_LOST);
        } else {
            drq_ = true;
            status_reg_ |= ST_DRQ_INDEX;
        }
    }
}

void Wd1770::tick(uint32_t byte_ticks) {
    for (uint32_t t = 0; t < byte_ticks; ++t) {
        if (state_ == FdcState::Idle) {
            advance_head(1);
            continue;
        }

        if (state_ == FdcState::Type1Step) {
            advance_head(1);
            if (step_wait_ > 0) {
                --step_wait_;
                continue;
            }
            uint8_t top = cmd_reg_ & 0xF0u;
            bool update_trk = (top == 0x00u || top == 0x10u || (cmd_reg_ & 0x10u) != 0);

            if (top == 0x00u) {
                if (phys_track_ == 0) {
                    track_reg_ = 0;
                    if (verify_after_step_ && !verify_track_id()) {
                        finish_command(ST_RNF_SEEK | (status_reg_ & ST_CRC_ERR));
                    } else {
                        finish_command(0);
                    }
                    continue;
                }
                --phys_track_;
                ++step_pulses_;
                step_wait_ = step_period_bytes_;
                continue;
            }

            if (top == 0x10u) {
                if (track_reg_ == target_track_) {
                    if (verify_after_step_ && !verify_track_id()) {
                        finish_command(ST_RNF_SEEK | (status_reg_ & ST_CRC_ERR));
                    } else {
                        finish_command(0);
                    }
                    continue;
                }
                if (track_reg_ < target_track_) {
                    if (phys_track_ + 1 < kNumTracks) ++phys_track_;
                    ++track_reg_;
                } else {
                    if (phys_track_ > 0) --phys_track_;
                    --track_reg_;
                }
                ++step_pulses_;
                step_wait_ = step_period_bytes_;
                continue;
            }

            // Single STEP / STEP_IN / STEP_OUT
            int next = static_cast<int>(phys_track_) + step_dir_;
            if (next >= 0 && next < kNumTracks) {
                phys_track_ = static_cast<uint8_t>(next);
                if (update_trk) {
                    track_reg_ = static_cast<uint8_t>(static_cast<int>(track_reg_) + step_dir_);
                }
                ++step_pulses_;
            }
            if (verify_after_step_ && !verify_track_id()) {
                finish_command(ST_RNF_SEEK | (status_reg_ & ST_CRC_ERR));
            } else {
                finish_command(0);
            }
            continue;
        }

        if (state_ == FdcState::ReadSectorSearch || state_ == FdcState::ReadSectorData ||
            state_ == FdcState::WriteSectorSearch || state_ == FdcState::WriteSectorData) {
            handle_type2_byte();
            continue;
        }

        handle_type3_byte();
    }
}

} // namespace fdc
