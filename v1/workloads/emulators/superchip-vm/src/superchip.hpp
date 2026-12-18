#pragma once
#include <stddef.h>
#include <stdint.h>

class SuperChipVM {
public:
    static constexpr size_t RAM_SIZE = 8192;
    static constexpr size_t FB_W = 128;
    static constexpr size_t FB_H = 64;
    static constexpr size_t FB_SIZE = FB_W * FB_H;
    static constexpr uint16_t PROG_BASE = 0x0200;

    uint8_t ram[RAM_SIZE];
    uint8_t fb[FB_SIZE];
    uint8_t v[16];
    uint8_t rpl[8];
    uint16_t stack[16];
    uint8_t keys[16];

    uint16_t pc;
    uint16_t reg_i;
    uint8_t sp;
    uint8_t dt;
    uint8_t st;
    bool hires;
    bool halted;
    uint32_t rng;
    uint32_t cycles;
    uint32_t collisions;

    void coldReset(uint32_t seed);
    void warmReset(uint32_t seed);
    void loadFonts();
    void clearScreen();
    void scrollDown(uint8_t n);
    void scrollRight4();
    void scrollLeft4();
    bool step();
    void tickTimers();

private:
    uint8_t nextRngByte();
    void drawSprite(uint8_t vx, uint8_t vy, uint8_t n);
};
