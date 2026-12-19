module vga_hw;

import vga_regs;

fn char ror8(char v, uint count) @inline {
    uint c = count & 7;
    if (c == 0) return v;
    return (char)(((uint)v >> c) | (((uint)v << (8 - c)) & 0xFF));
}

fn char apply_alu(char val, char latch, uint op) @inline {
    switch (op & 3) {
        case 0: return val;
        case 1: return val & latch;
        case 2: return val | latch;
        default: return val ^ latch;
    }
}

fn void vga_io_write(vga_regs::VgaState* vga, ushort port, char val) {
    switch (port) {
        case 0x3C4:
            vga.sc_index = val & 0x07;
            break;
        case 0x3C5:
            switch (vga.sc_index) {
                case 0x02: vga.sc_map_mask = val & 0x0F; break;
                case 0x04: vga.sc_mem_mode = val; break;
                default: break;
            }
            break;
        case 0x3CE:
            vga.gc_index = val & 0x0F;
            break;
        case 0x3CF:
            switch (vga.gc_index) {
                case 0x00: vga.gc_set_reset = val & 0x0F; break;
                case 0x01: vga.gc_en_set_reset = val & 0x0F; break;
                case 0x02: vga.gc_color_cmp = val & 0x0F; break;
                case 0x03: vga.gc_data_rotate = val & 0x1F; break;
                case 0x04: vga.gc_read_map_sel = val & 0x03; break;
                case 0x05: vga.gc_mode = val; break;
                case 0x06: vga.gc_misc = val; break;
                case 0x07: vga.gc_color_care = val & 0x0F; break;
                case 0x08: vga.gc_bit_mask = val; break;
                default: break;
            }
            break;
        case 0x3D4:
            vga.crtc_index = val & 0x1F;
            break;
        case 0x3D5:
            switch (vga.crtc_index) {
                case 0x01: vga.crtc_h_disp = val; break;
                case 0x07:
                    // Overflow bit 4 -> line_compare bit 8
                    vga.crtc_line_compare = (vga.crtc_line_compare & 0x2FF) | (((ushort)(val & 0x10)) << 4);
                    break;
                case 0x09:
                    // Max scanline bit 6 -> line_compare bit 9
                    vga.crtc_line_compare = (vga.crtc_line_compare & 0x1FF) | (((ushort)(val & 0x40)) << 3);
                    break;
                case 0x0C:
                    vga.crtc_start_addr = (vga.crtc_start_addr & 0x00FF) | ((ushort)val << 8);
                    break;
                case 0x0D:
                    vga.crtc_start_addr = (vga.crtc_start_addr & 0xFF00) | (ushort)val;
                    break;
                case 0x12: vga.crtc_v_disp = val; break;
                case 0x13: vga.crtc_offset = val; break;
                case 0x17: vga.crtc_mode_ctrl = val; break;
                case 0x18:
                    vga.crtc_line_compare = (vga.crtc_line_compare & 0x300) | (ushort)val;
                    break;
                default: break;
            }
            break;
        case 0x3C0:
            if (vga.attr_flipflop == 0) {
                vga.attr_index = val & 0x1F;
                vga.attr_flipflop = 1;
            } else {
                if (vga.attr_index < 16) {
                    vga.attr_palette[vga.attr_index] = val & 0x3F;
                } else if (vga.attr_index == 0x13) {
                    vga.attr_pel_pan = val & 0x0F;
                }
                vga.attr_flipflop = 0;
            }
            break;
        case 0x3C8:
            vga.dac_write_idx = val;
            vga.dac_sub_idx = 0;
            break;
        case 0x3C9:
            char c = val & 0x3F;
            if (vga.dac_sub_idx == 0) {
                vga.dac_r[vga.dac_write_idx] = c;
                vga.dac_sub_idx = 1;
            } else if (vga.dac_sub_idx == 1) {
                vga.dac_g[vga.dac_write_idx] = c;
                vga.dac_sub_idx = 2;
            } else {
                vga.dac_b[vga.dac_write_idx] = c;
                vga.dac_sub_idx = 0;
                vga.dac_write_idx = (char)((uint)vga.dac_write_idx + 1);
            }
            break;
        default:
            break;
    }
}

fn char vga_mem_read(vga_regs::VgaState* vga, ushort offset) {
    vga.cpu_reads++;
    bool chain4 = (vga.sc_mem_mode & 0x08) != 0;
    if (chain4) {
        uint plane = (uint)(offset & 3);
        uint addr = (uint)(offset >> 2) & 0xFFFF;
        for (uint p = 0; p < 4; p++) {
            vga.latches[p] = vga.vram[p][addr];
        }
        return vga.latches[plane];
    }

    uint addr = (uint)offset;
    for (uint p = 0; p < 4; p++) {
        vga.latches[p] = vga.vram[p][addr];
    }

    char read_mode = (vga.gc_mode >> 3) & 1;
    if (read_mode == 0) {
        return vga.latches[vga.gc_read_map_sel & 3];
    }

    // Read Mode 1: Color Compare across 8 pixels in parallel
    char result = 0xFF;
    for (uint p = 0; p < 4; p++) {
        if (((vga.gc_color_care >> p) & 1) != 0) {
            char cmp_plane = (((vga.gc_color_cmp >> p) & 1) != 0) ? (char)0xFF : (char)0x00;
            result &= ~(vga.latches[p] ^ cmp_plane);
        }
    }
    return result;
}

fn void vga_mem_write(vga_regs::VgaState* vga, ushort offset, char data) {
    vga.cpu_writes++;
    bool chain4 = (vga.sc_mem_mode & 0x08) != 0;
    if (chain4) {
        uint plane = (uint)(offset & 3);
        uint addr = (uint)(offset >> 2) & 0xFFFF;
        if (((vga.sc_map_mask >> plane) & 1) != 0) {
            vga.vram[plane][addr] = data;
        }
        return;
    }

    uint addr = (uint)offset;
    uint write_mode = (uint)(vga.gc_mode & 3);
    uint rot = (uint)(vga.gc_data_rotate & 7);
    uint alu_op = (uint)((vga.gc_data_rotate >> 3) & 3);
    char mask = vga.gc_bit_mask;

    if (write_mode == 1) {
        vga.latch_blits++;
    }

    for (uint p = 0; p < 4; p++) {
        if (((vga.sc_map_mask >> p) & 1) == 0) continue;

        char latch = vga.latches[p];
        char out_byte = latch;

        switch (write_mode) {
            case 0: {
                char src;
                if (((vga.gc_en_set_reset >> p) & 1) != 0) {
                    src = (((vga.gc_set_reset >> p) & 1) != 0) ? (char)0xFF : (char)0x00;
                } else {
                    src = ror8(data, rot);
                }
                char alu = apply_alu(src, latch, alu_op);
                out_byte = (alu & mask) | (latch & ~mask);
                break;
            }
            case 1:
                // Write Mode 1: direct 32-bit latch copy (4 bytes in 1 cycle)
                out_byte = latch;
                break;
            case 2: {
                char expanded = (((data >> p) & 1) != 0) ? (char)0xFF : (char)0x00;
                char alu = apply_alu(expanded, latch, alu_op);
                out_byte = (alu & mask) | (latch & ~mask);
                break;
            }
            default: {
                // Write Mode 3: rotated data AND bit_mask selects Set/Reset vs Latch
                char eff_mask = ror8(data, rot) & mask;
                char sr = (((vga.gc_set_reset >> p) & 1) != 0) ? (char)0xFF : (char)0x00;
                out_byte = (sr & eff_mask) | (latch & ~eff_mask);
                break;
            }
        }

        vga.vram[p][addr] = out_byte;
    }
}
