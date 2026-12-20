module vga_regs;

const uint VRAM_PLANE_BYTES = 65536;
const uint NUM_PLANES = 4;

enum VgaAluOp : char {
    NOP,
    AND,
    OR,
    XOR,
}

struct VgaState {
    char[VRAM_PLANE_BYTES][NUM_PLANES] vram;
    char[NUM_PLANES] latches;

    // Sequencer (0x3C4 / 0x3C5)
    char sc_index;
    char sc_map_mask;     // 0x02: bit i enables write to plane i
    char sc_mem_mode;     // 0x04: bit 3 = Chain-4, bit 2 = Odd/Even disable

    // Graphics Controller (0x3CE / 0x3CF)
    char gc_index;
    char gc_set_reset;    // 0x00
    char gc_en_set_reset; // 0x01
    char gc_color_cmp;    // 0x02
    char gc_data_rotate;  // 0x03: [2:0]=rot, [4:3]=ALU op
    char gc_read_map_sel; // 0x04
    char gc_mode;         // 0x05: [1:0]=write mode, [3]=read mode
    char gc_misc;         // 0x06
    char gc_color_care;   // 0x07
    char gc_bit_mask;     // 0x08

    // CRTC (0x3D4 / 0x3D5)
    char crtc_index;
    ushort crtc_start_addr;   // 0x0C/0x0D
    ushort crtc_line_compare; // 0x18 (+ overflow)
    char crtc_offset;         // 0x13: logical words per scanline
    char crtc_mode_ctrl;      // 0x17
    char crtc_h_disp;         // 0x01
    char crtc_v_disp;         // 0x12

    // Attribute Controller (0x3C0)
    char attr_flipflop;
    char attr_index;
    char attr_pel_pan;        // 0x13
    char[16] attr_palette;

    // 18-bit RAMDAC (0x3C7 / 0x3C8 / 0x3C9)
    char dac_write_idx;
    char dac_read_idx;
    char dac_sub_idx;
    char[256] dac_r;
    char[256] dac_g;
    char[256] dac_b;

    // Telemetry
    ulong cpu_reads;
    ulong cpu_writes;
    ulong latch_blits;
    ulong scanlines_drawn;
}

fn void vga_reset(VgaState* vga, uint seed) {
    for (uint p = 0; p < NUM_PLANES; p++) {
        for (uint i = 0; i < VRAM_PLANE_BYTES; i++) {
            vga.vram[p][i] = 0;
        }
        vga.latches[p] = 0;
    }

    vga.sc_index = 0;
    vga.sc_map_mask = 0x0F;
    vga.sc_mem_mode = 0x0E; // Chain-4 enabled initially (Mode 13h)

    vga.gc_index = 0;
    vga.gc_set_reset = 0;
    vga.gc_en_set_reset = 0;
    vga.gc_color_cmp = 0;
    vga.gc_data_rotate = 0;
    vga.gc_read_map_sel = 0;
    vga.gc_mode = 0x40; // 256-color shift
    vga.gc_misc = 0x05;
    vga.gc_color_care = 0x0F;
    vga.gc_bit_mask = 0xFF;

    vga.crtc_index = 0;
    vga.crtc_start_addr = 0;
    vga.crtc_line_compare = 0x3FF;
    vga.crtc_offset = 40; // 40 * 8 = 320 px
    vga.crtc_mode_ctrl = 0xE3;
    vga.crtc_h_disp = 79;
    vga.crtc_v_disp = 199;

    vga.attr_flipflop = 0;
    vga.attr_index = 0;
    vga.attr_pel_pan = 0;
    for (uint i = 0; i < 16; i++) {
        vga.attr_palette[i] = (char)i;
    }

    vga.dac_write_idx = 0;
    vga.dac_read_idx = 0;
    vga.dac_sub_idx = 0;

    // Initialize default 256-entry 18-bit VGA DAC with gamma-curved palette
    float gamma_boost = 1.0f + (float)(seed & 7) * 0.04f;
    for (uint i = 0; i < 256; i++) {
        float t = (float)i / 255.0f;
        int r = (int)((t * 63.0f) * gamma_boost);
        int g = (int)((((float)((i * 3) & 255) / 255.0f) * 63.0f));
        int b = (int)((((float)((255 - i) & 255) / 255.0f) * 63.0f));
        if (r > 63) r = 63;
        if (g > 63) g = 63;
        if (b > 63) b = 63;
        vga.dac_r[i] = (char)r;
        vga.dac_g[i] = (char)g;
        vga.dac_b[i] = (char)b;
    }

    vga.cpu_reads = 0;
    vga.cpu_writes = 0;
    vga.latch_blits = 0;
    vga.scanlines_drawn = 0;
}
