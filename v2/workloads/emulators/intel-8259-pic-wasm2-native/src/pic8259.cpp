#include "pic8259.hpp"

void Pic8259::reset(bool is_master) {
    irr_ = 0;
    imr_ = 0xFF;
    isr_ = 0;
    input_lines_ = 0;
    icw1_ = 0;
    icw2_ = 0;
    icw3_ = 0;
    icw4_ = 0;
    icw_step_ = 0;
    need_icw4_ = false;
    initialized_ = false;
    is_master_ = is_master;
    single_mode_ = false;
    level_triggered_ = false;
    auto_eoi_ = false;
    rotate_on_aeoi_ = false;
    special_mask_mode_ = false;
    special_fully_nested_ = false;
    read_isr_ = false;
    poll_mode_ = false;
    lowest_prio_ = 7;
}

uint8_t Pic8259::priority_of(uint8_t irq) const {
    // Priority 0 is highest, 7 is lowest.
    // lowest_prio_ has priority 7; (lowest_prio_ + 1) & 7 has priority 0.
    return static_cast<uint8_t>((irq + 7u - lowest_prio_) & 7u);
}

void Pic8259::set_irq_line(uint8_t irq, bool level) {
    if (irq >= 8u) return;
    const uint8_t mask = static_cast<uint8_t>(1u << irq);
    const bool prev = (input_lines_ & mask) != 0;
    if (level) {
        input_lines_ |= mask;
    } else {
        input_lines_ &= static_cast<uint8_t>(~mask);
    }

    if (level_triggered_) {
        if (level) {
            irr_ |= mask;
        } else {
            irr_ &= static_cast<uint8_t>(~mask);
        }
    } else {
        if (!prev && level) {
            irr_ |= mask;
        }
    }
}

int Pic8259::highest_pending_irq() const {
    if (!initialized_) return -1;
    const uint8_t unmasked = static_cast<uint8_t>(irr_ & static_cast<uint8_t>(~imr_));
    if (unmasked == 0) return -1;

    uint8_t active_isr = isr_;
    if (special_mask_mode_) {
        // In SMM, masked bits in ISR do not block lower priority requests.
        active_isr &= static_cast<uint8_t>(~imr_);
    }

    int best_irq = -1;
    uint8_t best_prio = 8;

    for (uint8_t prio = 0; prio < 8u; ++prio) {
        const uint8_t irq = static_cast<uint8_t>((lowest_prio_ + 1u + prio) & 7u);
        const uint8_t bit = static_cast<uint8_t>(1u << irq);

        if ((active_isr & bit) != 0) {
            // In SFNM on master, a slave cascade bit in ISR does not block
            // another higher-priority interrupt from the same slave.
            if (!(special_fully_nested_ && is_master_ && !single_mode_ && ((icw3_ & bit) != 0))) {
                break;
            }
        }

        if ((unmasked & bit) != 0) {
            if (prio < best_prio) {
                best_prio = prio;
                best_irq = static_cast<int>(irq);
            }
            break;
        }
    }
    return best_irq;
}

bool Pic8259::int_pending() const {
    return highest_pending_irq() >= 0;
}

uint8_t Pic8259::acknowledge(bool &out_spurious) {
    const int irq = highest_pending_irq();
    if (irq < 0) {
        // Spurious IRQ7 if IRR drops between INT assertion and INTA.
        out_spurious = true;
        return static_cast<uint8_t>((icw2_ & 0xF8u) | 7u);
    }

    out_spurious = false;
    const uint8_t bit = static_cast<uint8_t>(1u << irq);
    if (!level_triggered_) {
        irr_ &= static_cast<uint8_t>(~bit);
    }

    if (auto_eoi_) {
        if (rotate_on_aeoi_) {
            lowest_prio_ = static_cast<uint8_t>(irq);
        }
    } else {
        isr_ |= bit;
    }

    return static_cast<uint8_t>((icw2_ & 0xF8u) | static_cast<uint8_t>(irq));
}

void Pic8259::perform_eoi(int specific_irq, bool rotate) {
    int target = -1;
    if (specific_irq >= 0) {
        const uint8_t bit = static_cast<uint8_t>(1u << specific_irq);
        if ((isr_ & bit) != 0) {
            target = specific_irq;
        }
    } else {
        // Non-specific EOI clears highest-priority active ISR bit.
        for (uint8_t prio = 0; prio < 8u; ++prio) {
            const uint8_t irq = static_cast<uint8_t>((lowest_prio_ + 1u + prio) & 7u);
            const uint8_t bit = static_cast<uint8_t>(1u << irq);
            if ((isr_ & bit) != 0) {
                target = static_cast<int>(irq);
                break;
            }
        }
    }

    if (target >= 0) {
        isr_ &= static_cast<uint8_t>(~(1u << target));
        if (rotate) {
            lowest_prio_ = static_cast<uint8_t>(target);
        }
    }
}

void Pic8259::write(uint8_t a0, uint8_t val) {
    if ((a0 & 1u) == 0) {
        if ((val & 0x10u) != 0) {
            // ICW1 initialization sequence starts
            icw1_ = val;
            single_mode_ = (val & 0x02u) != 0;
            level_triggered_ = (val & 0x08u) != 0;
            need_icw4_ = (val & 0x01u) != 0;

            imr_ = 0;
            isr_ = 0;
            irr_ = level_triggered_ ? input_lines_ : 0;
            lowest_prio_ = 7;
            special_mask_mode_ = false;
            special_fully_nested_ = false;
            rotate_on_aeoi_ = false;
            auto_eoi_ = false;
            read_isr_ = false;
            poll_mode_ = false;
            icw4_ = 0;
            icw3_ = 0;
            initialized_ = false;
            icw_step_ = 2;
            return;
        }

        if (!initialized_) return;

        if ((val & 0x08u) == 0) {
            // OCW2: EOI and Priority Rotation commands
            const uint8_t cmd = static_cast<uint8_t>((val >> 5) & 0x07u);
            const uint8_t lvl = static_cast<uint8_t>(val & 0x07u);
            switch (cmd) {
                case 0: // Rotate in Auto-EOI mode (clear)
                    rotate_on_aeoi_ = false;
                    break;
                case 1: // Non-specific EOI
                    perform_eoi(-1, false);
                    break;
                case 2: // NOP
                    break;
                case 3: // Specific EOI
                    perform_eoi(lvl, false);
                    break;
                case 4: // Rotate in Auto-EOI mode (set)
                    rotate_on_aeoi_ = true;
                    break;
                case 5: // Rotate on Non-specific EOI
                    perform_eoi(-1, true);
                    break;
                case 6: // Set Priority command
                    lowest_prio_ = lvl;
                    break;
                case 7: // Rotate on Specific EOI
                    perform_eoi(lvl, true);
                    break;
            }
        } else {
            // OCW3: Special Mask Mode, Poll, Register Read Select
            if ((val & 0x04u) != 0) {
                poll_mode_ = true;
            }
            if ((val & 0x02u) != 0) {
                read_isr_ = (val & 0x01u) != 0;
            }
            if ((val & 0x40u) != 0) {
                special_mask_mode_ = (val & 0x20u) != 0;
            }
        }
        return;
    }

    // a0 == 1
    if (icw_step_ == 2) {
        icw2_ = val;
        if (!single_mode_) {
            icw_step_ = 3;
        } else if (need_icw4_) {
            icw_step_ = 4;
        } else {
            icw_step_ = 0;
            initialized_ = true;
        }
        return;
    }
    if (icw_step_ == 3) {
        icw3_ = val;
        if (need_icw4_) {
            icw_step_ = 4;
        } else {
            icw_step_ = 0;
            initialized_ = true;
        }
        return;
    }
    if (icw_step_ == 4) {
        icw4_ = val;
        auto_eoi_ = (val & 0x02u) != 0;
        special_fully_nested_ = (val & 0x10u) != 0;
        icw_step_ = 0;
        initialized_ = true;
        return;
    }

    // OCW1: Interrupt Mask Register
    imr_ = val;
}

uint8_t Pic8259::read(uint8_t a0) {
    if ((a0 & 1u) == 0) {
        if (poll_mode_) {
            poll_mode_ = false;
            const int irq = highest_pending_irq();
            if (irq < 0) return 0x00;
            bool spurious = false;
            (void)acknowledge(spurious);
            return static_cast<uint8_t>(0x80u | static_cast<uint8_t>(irq));
        }
        return read_isr_ ? isr_ : irr_;
    }
    return imr_;
}

void DualPic8259::reset() {
    master_.reset(true);
    slave_.reset(false);
}

void DualPic8259::sync_cascade() {
    if (!master_.is_single()) {
        // Slave INT drives master IR2 (or whichever bit is configured in ICW3)
        const uint8_t mask = master_.cascade_mask();
        const bool slave_int = slave_.int_pending();
        for (uint8_t bit = 0; bit < 8u; ++bit) {
            if ((mask & (1u << bit)) != 0) {
                master_.set_irq_line(bit, slave_int);
            }
        }
    }
}

void DualPic8259::write_master(uint8_t a0, uint8_t val) {
    master_.write(a0, val);
    sync_cascade();
}

void DualPic8259::write_slave(uint8_t a0, uint8_t val) {
    slave_.write(a0, val);
    sync_cascade();
}

uint8_t DualPic8259::read_master(uint8_t a0) {
    const uint8_t r = master_.read(a0);
    sync_cascade();
    return r;
}

uint8_t DualPic8259::read_slave(uint8_t a0) {
    const uint8_t r = slave_.read(a0);
    sync_cascade();
    return r;
}

void DualPic8259::set_irq(uint8_t irq, bool level) {
    if (irq < 8u) {
        master_.set_irq_line(irq, level);
    } else if (irq < 16u) {
        slave_.set_irq_line(static_cast<uint8_t>(irq - 8u), level);
        sync_cascade();
    }
}

bool DualPic8259::int_pending() const {
    return master_.int_pending();
}

uint8_t DualPic8259::acknowledge(bool &out_spurious) {
    const int m_irq = master_.highest_pending_irq();
    if (m_irq < 0) {
        out_spurious = true;
        return static_cast<uint8_t>(master_.vector_base() | 7u);
    }

    bool m_spurious = false;
    const uint8_t m_vec = master_.acknowledge(m_spurious);
    if (!master_.is_single() && ((master_.cascade_mask() & (1u << m_irq)) != 0)) {
        bool s_spurious = false;
        const uint8_t s_vec = slave_.acknowledge(s_spurious);
        out_spurious = m_spurious || s_spurious;
        sync_cascade();
        return s_vec;
    }

    out_spurious = m_spurious;
    sync_cascade();
    return m_vec;
}
