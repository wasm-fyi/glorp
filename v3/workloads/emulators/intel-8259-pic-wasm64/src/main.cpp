#include "pic8259.hpp"
#include <stdint.h>

static inline uint64_t fnv1a_u64(uint64_t h, uint64_t v) {
    h ^= v;
    return h * 1099511628211ULL;
}

static inline uint64_t mix_pic_state(uint64_t h, const DualPic8259 &pic) {
    h = fnv1a_u64(h, pic.master().irr());
    h = fnv1a_u64(h, pic.master().isr());
    h = fnv1a_u64(h, pic.master().imr());
    h = fnv1a_u64(h, pic.master().lowest_priority());
    h = fnv1a_u64(h, pic.slave().irr());
    h = fnv1a_u64(h, pic.slave().isr());
    h = fnv1a_u64(h, pic.slave().imr());
    h = fnv1a_u64(h, pic.slave().lowest_priority());
    return h;
}

static void init_pc_at_cascade(DualPic8259 &pic, bool sfnm, bool aeoi, bool level) {
    pic.reset();
    const uint8_t icw1 = static_cast<uint8_t>(0x11u | (level ? 0x08u : 0x00u));
    const uint8_t icw4 = static_cast<uint8_t>(0x01u | (aeoi ? 0x02u : 0x00u) | (sfnm ? 0x10u : 0x00u));

    // Master at vector base 0x08, cascade on IR2
    pic.write_master(0, icw1);
    pic.write_master(1, 0x08);
    pic.write_master(1, 0x04);
    pic.write_master(1, icw4);

    // Slave at vector base 0x70, slave ID 2
    pic.write_slave(0, icw1);
    pic.write_slave(1, 0x70);
    pic.write_slave(1, 0x02);
    pic.write_slave(1, static_cast<uint8_t>(0x01u | (aeoi ? 0x02u : 0x00u)));

    // Unmask all IRQs
    pic.write_master(1, 0x00);
    pic.write_slave(1, 0x00);
}

static uint64_t scenario_cascade_nested(uint64_t h) {
    DualPic8259 pic;
    init_pc_at_cascade(pic, true, false, false);

    // Raise IRQ14 (IDE), IRQ9 (ACPI), IRQ3 (COM2), IRQ1 (KBD) simultaneously
    pic.set_irq(14, true);
    pic.set_irq(9, true);
    pic.set_irq(3, true);
    pic.set_irq(1, true);
    h = mix_pic_state(h, pic);

    // First INTA should deliver IRQ1 (0x09) since IR1 > IR2(cascade) > IR3
    bool sp = false;
    uint8_t vec = pic.acknowledge(sp);
    if (vec != 0x09 || sp) return 0xDEAD0001ULL;
    h = fnv1a_u64(h, vec);

    // Send Specific EOI for IRQ1 (0x61)
    pic.write_master(0, 0x61);
    h = mix_pic_state(h, pic);

    // Next INTA should cascade into Slave and deliver IRQ9 (0x71)
    vec = pic.acknowledge(sp);
    if (vec != 0x71 || sp) return 0xDEAD0002ULL;
    h = fnv1a_u64(h, vec);

    // While IRQ9 is in service, raise higher-priority IRQ8 on slave AND IRQ0 on master
    pic.set_irq(8, true);
    pic.set_irq(0, true);
    // IRQ0 has highest master priority (vector 0x08)
    vec = pic.acknowledge(sp);
    if (vec != 0x08 || sp) return 0xDEAD0003ULL;
    h = fnv1a_u64(h, vec);
    pic.write_master(0, 0x20); // Non-specific EOI clears IRQ0

    // In SFNM, slave IRQ8 can still preempt IRQ9 because master IR2 is SFNM-exempt
    // Wait: IRQ8 was masked by slave ISR? No, slave IR1 (IRQ9) is lower priority than slave IR0 (IRQ8)!
    if (!pic.int_pending()) return 0xDEAD0004ULL;
    vec = pic.acknowledge(sp);
    if (vec != 0x70 || sp) return 0xDEAD0005ULL;
    h = fnv1a_u64(h, vec);

    // Drain remaining interrupts via non-specific EOIs
    for (int step = 0; step < 8; ++step) {
        pic.write_slave(0, 0x20);
        if (pic.read_slave(0) == 0) {
            // Check ISR via OCW3
            pic.write_slave(0, 0x0B);
            if (pic.read_slave(0) == 0) {
                pic.write_master(0, 0x20);
            }
            pic.write_slave(0, 0x0A);
        }
        if (pic.int_pending()) {
            uint8_t v = pic.acknowledge(sp);
            h = fnv1a_u64(h, static_cast<uint64_t>(v) | (sp ? 0x100ULL : 0ULL));
        }
        pic.write_master(0, 0x20);
        h = mix_pic_state(h, pic);
    }

    // Clear input lines
    for (uint8_t i = 0; i < 16; ++i) pic.set_irq(i, false);
    h = mix_pic_state(h, pic);
    return h;
}

static uint64_t scenario_rotating_priority(uint64_t h) {
    DualPic8259 pic;
    init_pc_at_cascade(pic, false, false, false);

    // Test Rotate on Non-Specific EOI (OCW2 = 0xA0) over 64 bursts
    for (uint32_t round = 0; round < 64; ++round) {
        for (uint8_t irq = 0; irq < 8; ++irq) {
            if (irq == 2) continue; // skip cascade line
            if (((round + irq) & 1u) == 0) {
                pic.set_irq(irq, false);
                pic.set_irq(irq, true);
            }
        }
        while (pic.int_pending()) {
            bool sp = false;
            uint8_t vec = pic.acknowledge(sp);
            h = fnv1a_u64(h, vec);
            h = fnv1a_u64(h, pic.master().lowest_priority());
            // Rotate on Non-Specific EOI
            pic.write_master(0, 0xA0);
        }
    }

    // Test Auto-EOI with Rotate-in-Auto-EOI mode (OCW2 = 0x80) and Set Priority (0xC0 | 3)
    init_pc_at_cascade(pic, false, true, false);
    pic.write_master(0, 0x80); // Rotate on AEOI set
    pic.write_master(0, 0xC3); // Set lowest priority = 3 -> IR4 is highest
    for (uint8_t i = 0; i < 8; ++i) {
        if (i != 2) pic.set_irq(i, true);
    }
    for (int k = 0; k < 7; ++k) {
        bool sp = false;
        uint8_t vec = pic.acknowledge(sp);
        h = fnv1a_u64(h, vec);
        h = fnv1a_u64(h, pic.master().isr());
        h = fnv1a_u64(h, pic.master().lowest_priority());
    }
    // Rotate on Specific EOI (0xE0 | irq)
    init_pc_at_cascade(pic, false, false, false);
    pic.set_irq(5, true);
    bool sp = false;
    uint8_t v5 = pic.acknowledge(sp);
    pic.write_master(0, 0xE5); // Rotate on specific EOI for IR5 -> lowest_prio = 5 (IR6 highest)
    h = fnv1a_u64(h, v5);
    h = mix_pic_state(h, pic);
    return h;
}

static uint64_t scenario_smm_and_poll(uint64_t h) {
    DualPic8259 pic;
    init_pc_at_cascade(pic, false, false, false);

    // Raise IR1 (higher) and IR5 (lower)
    pic.set_irq(1, true);
    pic.set_irq(5, true);

    // Ack IR1 -> ISR bit 1 set
    bool sp = false;
    uint8_t v = pic.acknowledge(sp);
    if (v != 0x09) return 0xDEAD0010ULL;

    // Normally IR5 is blocked by ISR bit 1
    if (pic.int_pending()) return 0xDEAD0011ULL;

    // Enable Special Mask Mode (OCW3 = 0x68) and mask IR1 in IMR (0x02)
    pic.write_master(0, 0x68);
    pic.write_master(1, 0x02);

    // Now IR5 should become pending despite ISR bit 1!
    if (!pic.int_pending()) return 0xDEAD0012ULL;

    // Service IR5 via OCW3 Poll command (0x0C) instead of INTA
    pic.write_master(0, 0x0C);
    uint8_t poll_res = pic.read_master(0);
    if (poll_res != (0x80u | 5u)) return 0xDEAD0013ULL;
    h = fnv1a_u64(h, poll_res);

    // Read IRR (0x0A) and ISR (0x0B)
    pic.write_master(0, 0x0A);
    h = fnv1a_u64(h, pic.read_master(0));
    pic.write_master(0, 0x0B);
    h = fnv1a_u64(h, pic.read_master(0));

    // Exit SMM (0x48) and unmask
    pic.write_master(0, 0x48);
    pic.write_master(1, 0x00);
    pic.write_master(0, 0x20);
    pic.write_master(0, 0x20);
    h = mix_pic_state(h, pic);
    return h;
}

static uint64_t scenario_level_and_spurious(uint64_t h) {
    DualPic8259 pic;
    // Level-triggered mode
    init_pc_at_cascade(pic, false, false, true);

    pic.set_irq(4, true);
    bool sp = false;
    uint8_t v = pic.acknowledge(sp);
    if (v != 0x0C || sp) return 0xDEAD0020ULL;
    // In level mode, IRR bit stays set while line is high
    pic.write_master(0, 0x20);
    if (!pic.int_pending()) return 0xDEAD0021ULL;
    // Deassert line -> IRR clears before INTA -> spurious IRQ7!
    pic.set_irq(4, false);
    v = pic.acknowledge(sp);
    if (!sp || v != 0x0F) return 0xDEAD0022ULL;
    h = fnv1a_u64(h, v);

    // Slave spurious IRQ15 test
    pic.set_irq(11, true);
    pic.set_irq(11, false);
    v = pic.acknowledge(sp);
    if (!sp || v != 0x0F) return 0xDEAD0023ULL;
    h = fnv1a_u64(h, v);

    // Edge-triggered re-trigger check
    init_pc_at_cascade(pic, false, false, false);
    for (int cycle = 0; cycle < 32; ++cycle) {
        uint8_t irq = static_cast<uint8_t>((cycle * 5u + 1u) & 15u);
        pic.set_irq(irq, true);
        if (pic.int_pending()) {
            bool sp2 = false;
            uint8_t vec = pic.acknowledge(sp2);
            h = fnv1a_u64(h, static_cast<uint64_t>(vec) | (sp2 ? 0x100ULL : 0ULL));
            if (vec >= 0x70) {
                pic.write_slave(0, 0x20);
            }
            pic.write_master(0, 0x20);
        }
        pic.set_irq(irq, false);
    }
    h = mix_pic_state(h, pic);
    return h;
}

extern "C" uint64_t benchmark(void) {
    uint64_t h = 14695981039346656037ULL;
    for (int iter = 0; iter < 16; ++iter) {
        h = fnv1a_u64(h, static_cast<uint64_t>(iter));
        h = scenario_cascade_nested(h);
        h = scenario_rotating_priority(h);
        h = scenario_smm_and_poll(h);
        h = scenario_level_and_spurious(h);
    }
    return h;
}
