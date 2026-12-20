#ifndef I8080_H
#define I8080_H

#include <stdint.h>
#include <stdbool.h>

#define I8080_FLAG_S  0x80u
#define I8080_FLAG_Z  0x40u
#define I8080_FLAG_AC 0x10u
#define I8080_FLAG_P  0x04u
#define I8080_FLAG_CY 0x01u

typedef struct I8080 {
    uint8_t a, b, c, d, e, h, l;
    uint8_t f;
    uint16_t sp;
    uint16_t pc;
    bool inte;
    bool ei_delay;
    bool halted;
    bool irq_pending;
    uint8_t irq_rst_vec; // 0..7 for RST n

    // Virtual I/O ports
    uint8_t uart_tx[128];
    uint8_t uart_tx_len;
    uint8_t uart_rx[64];
    uint8_t uart_rx_idx;
    uint8_t crc8_acc;
    uint16_t irq_timer;
    uint16_t irq_timer_reload;

    uint64_t cycles;
    uint32_t irq_count;
    uint8_t mem[65536];
} I8080;

void i8080_reset(I8080 *cpu);
void i8080_step(I8080 *cpu);
void i8080_raise_rst(I8080 *cpu, uint8_t rst_num);

#endif
