const MEM_SIZE: usize = 4096;
const FB_W: usize = 64;
const FB_H: usize = 32;
const FB_SIZE: usize = FB_W * FB_H;

var mem: [MEM_SIZE]u8 = undefined;
var fb: [FB_SIZE]u8 = undefined;
var fb_copy: [FB_SIZE]u8 = undefined;
var vreg: [16]u8 = undefined;
var stack: [16]u16 = undefined;

fn emitOp(addr: usize, op: u16) void {
    mem[addr] = @intCast(op >> 8);
    mem[addr + 1] = @intCast(op & 0xff);
}

export fn benchmark() u32 {
    for (0..MEM_SIZE) |i| mem[i] = 0;
    for (0..FB_SIZE) |i| fb[i] = 0;
    for (0..16) |i| {
        vreg[i] = 0;
        stack[i] = 0;
    }

    // Sprite data at 0x050 (5 bytes tall).
    mem[0x050] = 0xf0;
    mem[0x051] = 0x90;
    mem[0x052] = 0xf0;
    mem[0x053] = 0x90;
    mem[0x054] = 0xf0;

    // Load a small CHIP-8 loop program at 0x200.
    emitOp(0x200, 0x6003); // LD V0, 3 (x)
    emitOp(0x202, 0x6102); // LD V1, 2 (y)
    emitOp(0x204, 0x6280); // LD V2, 128 (counter)
    emitOp(0x206, 0xa050); // LD I, 0x050
    emitOp(0x208, 0xd015); // DRW V0, V1, 5
    emitOp(0x20a, 0x7005); // ADD V0, 5
    emitOp(0x20c, 0x7103); // ADD V1, 3
    emitOp(0x20e, 0x8304); // ADD V3, V0 (with carry in VF)
    emitOp(0x210, 0x8433); // XOR V4, V3
    emitOp(0x212, 0x72ff); // ADD V2, -1
    emitOp(0x214, 0x3200); // SE V2, 0
    emitOp(0x216, 0x1208); // JP 0x208
    emitOp(0x218, 0x0000); // HALT sentinel

    var pc: u16 = 0x200;
    var ireg: u16 = 0;
    var sp: usize = 0;
    var steps: u32 = 0;

    while (steps < 2000) : (steps += 1) {
        const op: u16 = (@as(u16, mem[pc]) << 8) | mem[pc + 1];
        pc +%= 2;
        if (op == 0x0000) break;

        const nib = op >> 12;
        const x: usize = @intCast((op >> 8) & 0xf);
        const y: usize = @intCast((op >> 4) & 0xf);
        const kk: u8 = @intCast(op & 0xff);
        const nnn: u16 = op & 0x0fff;

        if (nib == 0x1) {
            pc = nnn;
        } else if (nib == 0x2) {
            stack[sp & 15] = pc;
            sp +%= 1;
            pc = nnn;
        } else if (nib == 0x3) {
            if (vreg[x] == kk) pc +%= 2;
        } else if (nib == 0x6) {
            vreg[x] = kk;
        } else if (nib == 0x7) {
            vreg[x] +%= kk;
        } else if (nib == 0x8) {
            const sub = op & 0xf;
            if (sub == 0x3) {
                vreg[x] ^= vreg[y];
            } else if (sub == 0x4) {
                const sum: u16 = @as(u16, vreg[x]) + @as(u16, vreg[y]);
                vreg[15] = if (sum > 255) 1 else 0;
                vreg[x] = @intCast(sum & 0xff);
            }
        } else if (nib == 0xa) {
            ireg = nnn;
        } else if (nib == 0xd) {
            const h: usize = @intCast(op & 0xf);
            vreg[15] = 0;
            for (0..h) |row| {
                const sprite = mem[(ireg + row) & 0xfff];
                const py = (@as(usize, vreg[y]) + row) & (FB_H - 1);
                for (0..8) |col| {
                    if ((sprite & (@as(u8, 0x80) >> @as(u3, @intCast(col)))) != 0) {
                        const px = (@as(usize, vreg[x]) + col) & (FB_W - 1);
                        const idx = py * FB_W + px;
                        if (fb[idx] == 1) vreg[15] = 1;
                        fb[idx] ^= 1;
                    }
                }
            }
        }
    }

    @memcpy(fb_copy[0..FB_SIZE], fb[0..FB_SIZE]);
    var hash: u32 = steps ^ (@as(u32, vreg[3]) << 8) ^ vreg[4];
    for (0..FB_SIZE) |i| {
        hash = (hash *% 16777619) ^ fb_copy[i];
    }
    return hash;
}
