#ifndef PIC16F84_H
#define PIC16F84_H

#include <stdint.h>
#include <stddef.h>

enum {
    REG_INDF   = 0x00,
    REG_TMR0   = 0x01,
    REG_PCL    = 0x02,
    REG_STATUS = 0x03,
    REG_FSR    = 0x04,
    REG_PORTA  = 0x05,
    REG_PORTB  = 0x06,
    REG_EEDATA = 0x08,
    REG_EEADR  = 0x09,
    REG_PCLATH = 0x0A,
    REG_INTCON = 0x0B,

    REG_OPTION = 0x81,
    REG_TRISA  = 0x85,
    REG_TRISB  = 0x86,
    REG_EECON1 = 0x88,
    REG_EECON2 = 0x89
};

enum {
    ST_C   = 1u << 0,
    ST_DC  = 1u << 1,
    ST_Z   = 1u << 2,
    ST_PD  = 1u << 3,
    ST_TO  = 1u << 4,
    ST_RP0 = 1u << 5,
    ST_IRP = 1u << 7
};

enum {
    INT_RBIF = 1u << 0,
    INT_INTF = 1u << 1,
    INT_T0IF = 1u << 2,
    INT_RBIE = 1u << 3,
    INT_INTE = 1u << 4,
    INT_T0IE = 1u << 5,
    INT_EEIE = 1u << 6,
    INT_GIE  = 1u << 7
};

enum {
    EE_RD    = 1u << 0,
    EE_WR    = 1u << 1,
    EE_WREN  = 1u << 2,
    EE_WRERR = 1u << 3,
    EE_EEIF  = 1u << 4
};

#define PIC_ROM_WORDS 1024u
#define PIC_OUT_CAP   256u

typedef struct {
    uint16_t rom[PIC_ROM_WORDS];
    uint8_t ram[256];
    uint8_t eeprom[64];
    uint16_t stack[8];
    uint8_t sp;
    uint8_t w;
    uint16_t pc;
    uint8_t prescaler_cnt;
    uint8_t ee_unlock_step;
    uint8_t skip_next;
    uint8_t halted;
    uint32_t isr_count;
    uint64_t cycles;
    uint8_t out_buf[PIC_OUT_CAP];
    uint16_t out_len;
} Pic16F84;

void pic_init(Pic16F84 *p);
int pic_step(Pic16F84 *p);
uint64_t pic_run(Pic16F84 *p, uint32_t max_cycles);
void pic_load_firmware(Pic16F84 *p);

#endif
