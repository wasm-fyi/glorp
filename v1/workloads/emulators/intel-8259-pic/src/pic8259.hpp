#pragma once
#include <stdint.h>

class Pic8259 {
public:
    void reset(bool is_master);
    void write(uint8_t a0, uint8_t val);
    uint8_t read(uint8_t a0);

    void set_irq_line(uint8_t irq, bool level);
    int highest_pending_irq() const;
    bool int_pending() const;
    uint8_t acknowledge(bool &out_spurious);

    uint8_t irr() const { return irr_; }
    uint8_t imr() const { return imr_; }
    uint8_t isr() const { return isr_; }
    uint8_t lowest_priority() const { return lowest_prio_; }
    uint8_t vector_base() const { return static_cast<uint8_t>(icw2_ & 0xF8u); }
    uint8_t cascade_mask() const { return icw3_; }
    bool is_single() const { return single_mode_; }
    bool is_sfnm() const { return special_fully_nested_; }
    bool auto_eoi() const { return auto_eoi_; }

private:
    uint8_t priority_of(uint8_t irq) const;
    void perform_eoi(int irq, bool rotate);

    uint8_t irr_ = 0;
    uint8_t imr_ = 0xFF;
    uint8_t isr_ = 0;
    uint8_t input_lines_ = 0;

    uint8_t icw1_ = 0;
    uint8_t icw2_ = 0;
    uint8_t icw3_ = 0;
    uint8_t icw4_ = 0;
    uint8_t icw_step_ = 0;
    bool need_icw4_ = false;
    bool initialized_ = false;

    bool is_master_ = true;
    bool single_mode_ = false;
    bool level_triggered_ = false;
    bool auto_eoi_ = false;
    bool rotate_on_aeoi_ = false;
    bool special_mask_mode_ = false;
    bool special_fully_nested_ = false;
    bool read_isr_ = false;
    bool poll_mode_ = false;
    uint8_t lowest_prio_ = 7;
};

class DualPic8259 {
public:
    void reset();
    void write_master(uint8_t a0, uint8_t val);
    void write_slave(uint8_t a0, uint8_t val);
    uint8_t read_master(uint8_t a0);
    uint8_t read_slave(uint8_t a0);

    void set_irq(uint8_t irq, bool level);
    bool int_pending() const;
    uint8_t acknowledge(bool &out_spurious);

    const Pic8259 &master() const { return master_; }
    const Pic8259 &slave() const { return slave_; }

private:
    void sync_cascade();

    Pic8259 master_;
    Pic8259 slave_;
};
