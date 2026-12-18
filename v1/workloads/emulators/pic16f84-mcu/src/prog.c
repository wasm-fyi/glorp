#include "pic16f84.h"

#define W_DEST 0u
#define F_DEST 1u

#define UNUSED __attribute__((unused))
static inline UNUSED uint16_t op_movlw(uint8_t k)  { return (uint16_t)(0x3000u | k); }
static inline UNUSED uint16_t op_retlw(uint8_t k)  { return (uint16_t)(0x3400u | k); }
static inline UNUSED uint16_t op_iorlw(uint8_t k)  { return (uint16_t)(0x3800u | k); }
static inline UNUSED uint16_t op_andlw(uint8_t k)  { return (uint16_t)(0x3900u | k); }
static inline UNUSED uint16_t op_xorlw(uint8_t k)  { return (uint16_t)(0x3A00u | k); }
static inline UNUSED uint16_t op_sublw(uint8_t k)  { return (uint16_t)(0x3C00u | k); }
static inline UNUSED uint16_t op_addlw(uint8_t k)  { return (uint16_t)(0x3E00u | k); }
static inline UNUSED uint16_t op_call(uint16_t a)  { return (uint16_t)(0x2000u | (a & 0x7FFu)); }
static inline UNUSED uint16_t op_goto(uint16_t a)  { return (uint16_t)(0x2800u | (a & 0x7FFu)); }
static inline UNUSED uint16_t op_return(void)      { return 0x0008u; }
static inline UNUSED uint16_t op_retfie(void)      { return 0x0009u; }
static inline UNUSED uint16_t op_sleep(void)       { return 0x0063u; }

static inline UNUSED uint16_t op_movwf(uint8_t f)            { return (uint16_t)(0x0080u | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_clrf(uint8_t f)             { return (uint16_t)(0x0180u | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_clrw(void)                  { return 0x0100u; }
static inline UNUSED uint16_t op_subwf(uint8_t f, uint8_t d) { return (uint16_t)(0x0200u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_decf(uint8_t f, uint8_t d)  { return (uint16_t)(0x0300u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_iorwf(uint8_t f, uint8_t d) { return (uint16_t)(0x0400u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_andwf(uint8_t f, uint8_t d) { return (uint16_t)(0x0500u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_xorwf(uint8_t f, uint8_t d) { return (uint16_t)(0x0600u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_addwf(uint8_t f, uint8_t d) { return (uint16_t)(0x0700u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_movf(uint8_t f, uint8_t d)  { return (uint16_t)(0x0800u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_comf(uint8_t f, uint8_t d)  { return (uint16_t)(0x0900u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_incf(uint8_t f, uint8_t d)  { return (uint16_t)(0x0A00u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_decfsz(uint8_t f, uint8_t d){ return (uint16_t)(0x0B00u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_rrf(uint8_t f, uint8_t d)   { return (uint16_t)(0x0C00u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_rlf(uint8_t f, uint8_t d)   { return (uint16_t)(0x0D00u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_swapf(uint8_t f, uint8_t d) { return (uint16_t)(0x0E00u | (d << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_incfsz(uint8_t f, uint8_t d){ return (uint16_t)(0x0F00u | (d << 7) | (f & 0x7Fu)); }

static inline UNUSED uint16_t op_bcf(uint8_t f, uint8_t b)   { return (uint16_t)(0x1000u | ((b & 7u) << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_bsf(uint8_t f, uint8_t b)   { return (uint16_t)(0x1400u | ((b & 7u) << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_btfsc(uint8_t f, uint8_t b) { return (uint16_t)(0x1800u | ((b & 7u) << 7) | (f & 0x7Fu)); }
static inline UNUSED uint16_t op_btfss(uint8_t f, uint8_t b) { return (uint16_t)(0x1C00u | ((b & 7u) << 7) | (f & 0x7Fu)); }

/*
 * Embedded PIC16F84 firmware:
 * - Reset vector 0x0000 -> GOTO main (0x0020)
 * - Interrupt vector 0x0004 -> Timer0 ISR saving W & STATUS via SWAPF,
 *   incrementing GPR 0x10 (irq_ticks), clearing T0IF, restoring W/STATUS, RETFIE.
 * - Main (0x0020):
 *   1. Bank 1 setup: TRISB = 0 (all output), OPTION_REG = 0x00 (1:2 prescaler on TMR0).
 *   2. Enable Timer0 interrupts (INTCON = GIE | T0IE).
 *   3. Indirect FSR/INDF ring buffer fill + bit-shift/XOR/SWAPF filter over 0x20..0x2F.
 *   4. Cross-page computed jump table at 0x0100 using PCLATH = 0x01 + ADDWF PCL, F + RETLW.
 *   5. EEPROM write unlock sequence (0x55/0xAA) & readback check via EECON1/EECON2.
 *   6. Emit digest bytes to PORTB and SLEEP.
 */
void pic_load_firmware(Pic16F84 *p) {
    pic_init(p);
    uint16_t *rom = p->rom;

    const uint8_t GPR_W_SAVE  = 0x0Cu;
    const uint8_t GPR_ST_SAVE = 0x0Du;
    const uint8_t GPR_IRQ_CNT = 0x10u;
    const uint8_t GPR_CNT     = 0x11u;
    const uint8_t GPR_VAL     = 0x12u;
    const uint8_t GPR_ACC     = 0x13u;
    const uint8_t GPR_IDX     = 0x14u;

    /* 0x0000: Reset vector */
    rom[0x0000] = op_goto(0x0020u);

    /* 0x0004: Interrupt Service Routine */
    uint16_t a = 0x0004u;
    rom[a++] = op_movwf(GPR_W_SAVE);
    rom[a++] = op_swapf(REG_STATUS, W_DEST);
    rom[a++] = op_movwf(GPR_ST_SAVE);
    rom[a++] = op_bcf(REG_STATUS, 5); /* select Bank 0 in ISR */
    rom[a++] = op_btfss(REG_INTCON, 2); /* T0IF? */
    rom[a++] = op_goto(0x000Eu);
    rom[a++] = op_bcf(REG_INTCON, 2); /* clear T0IF */
    rom[a++] = op_incf(GPR_IRQ_CNT, F_DEST);
    /* 0x000E: restore STATUS & W without modifying Z */
    rom[a++] = op_swapf(GPR_ST_SAVE, W_DEST);
    rom[a++] = op_movwf(REG_STATUS);
    rom[a++] = op_swapf(GPR_W_SAVE, F_DEST);
    rom[a++] = op_swapf(GPR_W_SAVE, W_DEST);
    rom[a++] = op_retfie();

    /* 0x0020: Main firmware */
    a = 0x0020u;
    /* Bank 1: configure TRISB = 0x00, OPTION_REG = 0x08 (PSA=1 -> 1:1 TMR0) */
    rom[a++] = op_bsf(REG_STATUS, 5); /* RP0 = 1 -> Bank 1 */
    rom[a++] = op_clrf(REG_TRISB & 0x7Fu);
    rom[a++] = op_movlw(0x08u);
    rom[a++] = op_movwf(REG_OPTION & 0x7Fu);
    rom[a++] = op_bcf(REG_STATUS, 5); /* RP0 = 0 -> Bank 0 */

    rom[a++] = op_clrf(GPR_IRQ_CNT);
    rom[a++] = op_movlw(0xC0u);
    rom[a++] = op_movwf(REG_TMR0);
    rom[a++] = op_movlw(INT_GIE | INT_T0IE);
    rom[a++] = op_movwf(REG_INTCON);

    /* Fill 16 bytes at 0x20..0x2F via FSR/INDF */
    rom[a++] = op_movlw(0x20u);
    rom[a++] = op_movwf(REG_FSR);
    rom[a++] = op_movlw(16u);
    rom[a++] = op_movwf(GPR_CNT);
    rom[a++] = op_movlw(0x1Du);
    rom[a++] = op_movwf(GPR_VAL);

    uint16_t fill_loop = a;
    rom[a++] = op_movf(GPR_VAL, W_DEST);
    rom[a++] = op_movwf(REG_INDF);
    rom[a++] = op_addlw(0x27u);
    rom[a++] = op_movwf(GPR_VAL);
    rom[a++] = op_incf(REG_FSR, F_DEST);
    rom[a++] = op_decfsz(GPR_CNT, F_DEST);
    rom[a++] = op_goto(fill_loop);

    /* Transform buffer via RLF/RRF/SWAPF/XORWF/BTFSC and accumulate into GPR_ACC */
    rom[a++] = op_clrf(GPR_ACC);
    rom[a++] = op_movlw(0x20u);
    rom[a++] = op_movwf(REG_FSR);
    rom[a++] = op_movlw(16u);
    rom[a++] = op_movwf(GPR_CNT);

    uint16_t xform_loop = a;
    rom[a++] = op_bcf(REG_STATUS, 0); /* clear C */
    rom[a++] = op_rlf(REG_INDF, F_DEST);
    rom[a++] = op_btfsc(REG_INDF, 3);
    rom[a++] = op_swapf(REG_INDF, F_DEST);
    rom[a++] = op_movf(REG_INDF, W_DEST);
    rom[a++] = op_xorlw(0x5Au);
    rom[a++] = op_addwf(GPR_ACC, F_DEST);
    rom[a++] = op_incf(REG_FSR, F_DEST);
    rom[a++] = op_decfsz(GPR_CNT, F_DEST);
    rom[a++] = op_goto(xform_loop);

    /* Emit transformed accumulator to PORTB */
    rom[a++] = op_movf(GPR_ACC, W_DEST);
    rom[a++] = op_movwf(REG_PORTB);

    /* Call computed lookup table at 0x0100 with PCLATH=1 for indices 0..7 */
    rom[a++] = op_clrf(GPR_IDX);
    uint16_t lut_loop = a;
    rom[a++] = op_movlw(0x01u);
    rom[a++] = op_movwf(REG_PCLATH);
    rom[a++] = op_movf(GPR_IDX, W_DEST);
    rom[a++] = op_call(0x0100u);
    rom[a++] = op_movwf(REG_PORTB);
    rom[a++] = op_clrf(REG_PCLATH);
    rom[a++] = op_incf(GPR_IDX, F_DEST);
    rom[a++] = op_movlw(8u);
    rom[a++] = op_subwf(GPR_IDX, W_DEST); /* W = idx - 8 */
    rom[a++] = op_btfss(REG_STATUS, 2);   /* skip when Z=1 (idx==8) */
    rom[a++] = op_goto(lut_loop);

    /* EEPROM write + readback verification at EEADR=0x05 */
    rom[a++] = op_bcf(REG_INTCON, 7); /* disable GIE during EEPROM unlock */
    rom[a++] = op_movlw(0x05u);
    rom[a++] = op_movwf(REG_EEADR);
    rom[a++] = op_movf(GPR_ACC, W_DEST);
    rom[a++] = op_movwf(REG_EEDATA);
    rom[a++] = op_bsf(REG_STATUS, 5); /* Bank 1 */
    rom[a++] = op_bsf(REG_EECON1 & 0x7Fu, 2); /* WREN = 1 */
    rom[a++] = op_movlw(0x55u);
    rom[a++] = op_movwf(REG_EECON2 & 0x7Fu);
    rom[a++] = op_movlw(0xAAu);
    rom[a++] = op_movwf(REG_EECON2 & 0x7Fu);
    rom[a++] = op_bsf(REG_EECON1 & 0x7Fu, 1); /* WR = 1 */
    rom[a++] = op_bcf(REG_EECON1 & 0x7Fu, 2); /* WREN = 0 */
    rom[a++] = op_bcf(REG_STATUS, 5); /* Bank 0 */

    rom[a++] = op_clrf(REG_EEDATA);
    rom[a++] = op_bsf(REG_STATUS, 5); /* Bank 1 */
    rom[a++] = op_bsf(REG_EECON1 & 0x7Fu, 0); /* RD = 1 */
    rom[a++] = op_bcf(REG_STATUS, 5); /* Bank 0 */
    rom[a++] = op_movf(REG_EEDATA, W_DEST);
    rom[a++] = op_movwf(REG_PORTB);

    /* Emit IRQ tick count to PORTB and sleep */
    rom[a++] = op_movf(GPR_IRQ_CNT, W_DEST);
    rom[a++] = op_movwf(REG_PORTB);
    rom[a++] = op_sleep();

    /* Computed lookup table at 0x0100 (requires PCLATH = 0x01) */
    a = 0x0100u;
    rom[a++] = op_addwf(REG_PCL, F_DEST);
    rom[a++] = op_retlw(0x11u);
    rom[a++] = op_retlw(0x22u);
    rom[a++] = op_retlw(0x44u);
    rom[a++] = op_retlw(0x88u);
    rom[a++] = op_retlw(0x99u);
    rom[a++] = op_retlw(0xAAu);
    rom[a++] = op_retlw(0xCCu);
    rom[a++] = op_retlw(0xF0u);
}
