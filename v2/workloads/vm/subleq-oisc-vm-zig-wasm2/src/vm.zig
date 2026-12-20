const std = @import("std");

pub const MEM_SIZE: usize = 4096;

pub const SubleqVM = struct {
    mem: [MEM_SIZE]i32 = @splat(0),
    pc: i32 = 0,
    steps: u64 = 0,
    halted: bool = false,

    pub fn reset(self: *SubleqVM) void {
        @memset(&self.mem, 0);
        self.pc = 0;
        self.steps = 0;
        self.halted = false;
    }

    pub fn run(self: *SubleqVM, start_pc: i32, max_steps: u64) bool {
        self.pc = start_pc;
        self.steps = 0;
        self.halted = false;

        while (self.steps < max_steps) {
            if (self.pc < 0) {
                self.halted = true;
                return true;
            }
            const upc: usize = @intCast(self.pc);
            if (upc + 2 >= MEM_SIZE) return false;

            const a = self.mem[upc];
            const b = self.mem[upc + 1];
            const c = self.mem[upc + 2];

            if (a < 0 or b < 0) return false;
            const ua: usize = @intCast(a);
            const ub: usize = @intCast(b);
            if (ua >= MEM_SIZE or ub >= MEM_SIZE) return false;

            const diff = self.mem[ub] -% self.mem[ua];
            self.mem[ub] = diff;
            self.steps += 1;

            if (diff <= 0) {
                self.pc = c;
            } else {
                self.pc += 3;
            }
        }
        return false;
    }
};
