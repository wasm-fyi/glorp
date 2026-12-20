// XZ/LZMA2 BCJ ARM64 BL/ADRP relative <-> absolute address converter
// Matches XZ Utils arm64.c.

pub fn filterArm64(now_pos: usize, buf: []u8, is_encoder: bool) usize {
    const size = buf.len & ~@as(usize, 3);
    var i: usize = 0;

    while (i < size) : (i += 4) {
        var pc: u32 = @truncate(now_pos +% i);
        var instr: u32 = @as(u32, buf[i]) |
            (@as(u32, buf[i + 1]) << 8) |
            (@as(u32, buf[i + 2]) << 16) |
            (@as(u32, buf[i + 3]) << 24);

        // BL imm26: opcode 100101xxxxxx...
        if ((instr >> 26) == 0x25) {
            const src: u32 = instr & 0x03FFFFFF;
            pc >>= 2;
            const dest: u32 = if (is_encoder) (src +% pc) else (src -% pc);
            instr = (instr & 0xFC000000) | (dest & 0x03FFFFFF);
            buf[i] = @truncate(instr);
            buf[i + 1] = @truncate(instr >> 8);
            buf[i + 2] = @truncate(instr >> 16);
            buf[i + 3] = @truncate(instr >> 24);
        } else if ((instr & 0x9F000000) == 0x90000000) {
            // ADRP rd, label: 21-bit signed page offset
            const src: u32 = ((instr >> 29) & 3) | ((instr >> 3) & 0x001FFFFC);
            if (((src +% 0x00020000) & 0x001C0000) != 0) {
                continue;
            }
            pc >>= 12;
            var dest: u32 = if (is_encoder) (src +% pc) else (src -% pc);
            dest &= 0x0003FFFF;
            instr &= 0x9000001F;
            instr |= (dest & 3) << 29;
            instr |= (dest & 0x0003FFFC) << 3;
            instr |= (0 -% (dest & 0x00020000)) & 0x00E00000;
            buf[i] = @truncate(instr);
            buf[i + 1] = @truncate(instr >> 8);
            buf[i + 2] = @truncate(instr >> 16);
            buf[i + 3] = @truncate(instr >> 24);
        }
    }

    return size;
}
