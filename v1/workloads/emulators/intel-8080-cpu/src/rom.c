#include "rom.h"

typedef struct {
    I8080 *c;
    uint16_t p;
} Asm80;

static inline void em8(Asm80 *a, uint8_t b) { a->c->mem[a->p++] = b; }
static inline void em16(Asm80 *a, uint16_t v) {
    a->c->mem[a->p++] = (uint8_t)(v & 0xFFu);
    a->c->mem[a->p++] = (uint8_t)(v >> 8);
}

void i8080_load_suite(I8080 *c) {
    // Reset vector 0x0000 -> JMP 0x0100
    {
        Asm80 a = { c, 0x0000 };
        em8(&a, 0xC3); em16(&a, 0x0100);
    }

    // RST 1 (0x0008): feed A to CRC-8 port 0x02 and return
    {
        Asm80 a = { c, 0x0008 };
        em8(&a, 0xD3); em8(&a, 0x02); // OUT 0x02
        em8(&a, 0xC9);                // RET
    }

    // RST 7 (0x0038): timer interrupt ISR -> increment counter at 0x2000, re-enable EI, RET
    {
        Asm80 a = { c, 0x0038 };
        em8(&a, 0xF5);                // PUSH PSW
        em8(&a, 0x3A); em16(&a, 0x2000); // LDA 0x2000
        em8(&a, 0x3C);                // INR A
        em8(&a, 0x32); em16(&a, 0x2000); // STA 0x2000
        em8(&a, 0xF1);                // POP PSW
        em8(&a, 0xFB);                // EI
        em8(&a, 0xC9);                // RET
    }

    // Subroutine 0x0300: 16-bit unsigned multiply DE * BC -> HL (shift-and-add using DAD H / RAL)
    {
        Asm80 a = { c, 0x0300 };
        em8(&a, 0x21); em16(&a, 0x0000); // LXI H, 0
        em8(&a, 0x3E); em8(&a, 16);      // MVI A, 16 (bit counter)
        uint16_t mul_loop = a.p;
        em8(&a, 0x29);                   // DAD H
        em8(&a, 0xF5);                   // PUSH PSW
        em8(&a, 0x79); em8(&a, 0x17);    // MOV A, C; RAL? Wait: shift BC left by 1 via DAD?
        // Shift BC left: MOV A,C; RAL; MOV C,A; MOV A,B; RAL; MOV B,A
        // Let's write cleanly from saved PSW:
        a.p -= 2; // rewind MOV A,C; RAL
        em8(&a, 0xAF);                   // XRA A (clear CY)
        em8(&a, 0x79); em8(&a, 0x17); em8(&a, 0x4F); // MOV A,C; RAL; MOV C,A
        em8(&a, 0x78); em8(&a, 0x17); em8(&a, 0x47); // MOV A,B; RAL; MOV B,A
        em8(&a, 0xD2); em16(&a, (uint16_t)(a.p + 3)); // JNC skip DAD D
        em8(&a, 0x19);                   // DAD D
        em8(&a, 0xF1);                   // POP PSW
        em8(&a, 0x3D);                   // DCR A
        em8(&a, 0xC2); em16(&a, mul_loop); // JNZ mul_loop
        em8(&a, 0xC9);                   // RET
    }

    // Main program @ 0x0100
    {
        Asm80 a = { c, 0x0100 };
        em8(&a, 0x31); em16(&a, 0xF000); // LXI SP, 0xF000

        // 1. Arm virtual timer on port 0x03 (fires RST 7 every 24 instructions) and enable EI
        em8(&a, 0x3E); em8(&a, 24);
        em8(&a, 0xD3); em8(&a, 0x03); // OUT 0x03
        em8(&a, 0xFB);                // EI

        // 2. BCD DAA addition loop (accumulate 1..30 in BCD, verify AC/CY/P/S/Z)
        em8(&a, 0x06); em8(&a, 30);   // MVI B, 30
        em8(&a, 0x0E); em8(&a, 0x01); // MVI C, 1
        em8(&a, 0x3E); em8(&a, 0x00); // MVI A, 0
        uint16_t bcd_loop = a.p;
        em8(&a, 0x81);                // ADD C
        em8(&a, 0x27);                // DAA
        em8(&a, 0xCF);                // RST 1 (feed to CRC-8)
        em8(&a, 0x57);                // MOV D, A
        em8(&a, 0x79);                // MOV A, C
        em8(&a, 0xC6); em8(&a, 0x01); // ADI 1
        em8(&a, 0x27);                // DAA
        em8(&a, 0x4F);                // MOV C, A
        em8(&a, 0x7A);                // MOV A, D
        em8(&a, 0x05);                // DCR B
        em8(&a, 0xC2); em16(&a, bcd_loop); // JNZ bcd_loop
        em8(&a, 0x32); em16(&a, 0x2001); // STA 0x2001

        // 3. Call 16-bit multiply subroutine 4 times & test XCHG / XTHL / SHLD / LHLD
        for (int k = 0; k < 4; k++) {
            em8(&a, 0x11); em16(&a, (uint16_t)(123 + k * 41)); // LXI D
            em8(&a, 0x01); em16(&a, (uint16_t)(57 + k * 19));  // LXI B
            em8(&a, 0xCD); em16(&a, 0x0300);                   // CALL mul16
            em8(&a, 0x22); em16(&a, (uint16_t)(0x2010 + k * 2)); // SHLD
            em8(&a, 0x7C); em8(&a, 0xCF);                      // MOV A, H; RST 1
            em8(&a, 0x7D); em8(&a, 0xCF);                      // MOV A, L; RST 1
        }
        em8(&a, 0x2A); em16(&a, 0x2010); // LHLD 0x2010
        em8(&a, 0xE5);                   // PUSH H
        em8(&a, 0x2A); em16(&a, 0x2012); // LHLD 0x2012
        em8(&a, 0xE3);                   // XTHL
        em8(&a, 0xEB);                   // XCHG
        em8(&a, 0xE1);                   // POP H
        em8(&a, 0x19);                   // DAD D
        em8(&a, 0x22); em16(&a, 0x2020); // SHLD 0x2020

        // 4. UART RX -> transform -> UART TX streaming via IN/OUT ports 0x00/0x01
        em8(&a, 0x06); em8(&a, 32);   // MVI B, 32
        uint16_t uart_loop = a.p;
        em8(&a, 0xDB); em8(&a, 0x00); // IN 0x00 (status)
        em8(&a, 0xE6); em8(&a, 0x01); // ANI 0x01
        em8(&a, 0xCA); em16(&a, (uint16_t)(a.p + 9)); // JZ skip RX/TX
        em8(&a, 0xDB); em8(&a, 0x01); // IN 0x01 (RX)
        em8(&a, 0xEE); em8(&a, 0x5A); // XRI 0x5A
        em8(&a, 0xCF);                // RST 1 (CRC-8)
        em8(&a, 0xD3); em8(&a, 0x01); // OUT 0x01 (TX)
        em8(&a, 0x05);                // DCR B
        em8(&a, 0xC2); em16(&a, uart_loop);

        // Read final CRC-8 from port 0x02 and store at 0x2002
        em8(&a, 0xF3);                // DI
        em8(&a, 0xDB); em8(&a, 0x02); // IN 0x02
        em8(&a, 0x32); em16(&a, 0x2002);
        em8(&a, 0x76);                // HLT
    }
}
