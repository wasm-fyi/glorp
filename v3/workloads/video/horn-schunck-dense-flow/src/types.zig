const std = @import("std");

pub const BASE_W: usize = 96;
pub const BASE_H: usize = 96;
pub const BASE_PIX: usize = BASE_W * BASE_H; // 9216
pub const NUM_LEVELS: usize = 3;

pub const LevelDesc = struct {
    w: usize,
    h: usize,
    offset: usize,
};

// Finest-to-coarsest levels: 0=96x96, 1=48x48, 2=24x24
pub const LEVELS = [NUM_LEVELS]LevelDesc{
    .{ .w = 96, .h = 96, .offset = 0 },
    .{ .w = 48, .h = 48, .offset = 9216 },
    .{ .w = 24, .h = 24, .offset = 11520 },
};

pub const TOTAL_PYR_PIX: usize = 9216 + 2304 + 576; // 12096

pub const HsParams = struct {
    alpha_sq: f32 = 256.0, // smoothness regularization alpha = 16.0
    omega: f32 = 1.72,     // Red-Black SOR over-relaxation factor
    sor_iters: usize = 45, // Red-Black sweeps per warp iteration
    warp_iters: usize = 2, // outer incremental warping steps per level
};

pub const HsWorkspace = struct {
    pyr0: []f32,
    pyr1: []f32,
    horiz: []f32,
    warped1: []f32,
    ix: []f32,
    iy: []f32,
    it: []f32,
    u_ping: []f32,
    v_ping: []f32,
    u_pong: []f32,
    v_pong: []f32,
    du: []f32,
    dv: []f32,
    q_buf: []i32,

    pub fn alloc(allocator: std.mem.Allocator) !HsWorkspace {
        return .{
            .pyr0 = try allocator.alloc(f32, TOTAL_PYR_PIX),
            .pyr1 = try allocator.alloc(f32, TOTAL_PYR_PIX),
            .horiz = try allocator.alloc(f32, BASE_PIX),
            .warped1 = try allocator.alloc(f32, BASE_PIX),
            .ix = try allocator.alloc(f32, BASE_PIX),
            .iy = try allocator.alloc(f32, BASE_PIX),
            .it = try allocator.alloc(f32, BASE_PIX),
            .u_ping = try allocator.alloc(f32, BASE_PIX),
            .v_ping = try allocator.alloc(f32, BASE_PIX),
            .u_pong = try allocator.alloc(f32, BASE_PIX),
            .v_pong = try allocator.alloc(f32, BASE_PIX),
            .du = try allocator.alloc(f32, BASE_PIX),
            .dv = try allocator.alloc(f32, BASE_PIX),
            .q_buf = try allocator.alloc(i32, BASE_PIX),
        };
    }
};
