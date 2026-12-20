pub const PassInfo = struct {
    x_start: u32,
    y_start: u32,
    x_step: u32,
    y_step: u32,
};

pub const ADAM7_PASSES = [7]PassInfo{
    .{ .x_start = 0, .y_start = 0, .x_step = 8, .y_step = 8 },
    .{ .x_start = 4, .y_start = 0, .x_step = 8, .y_step = 8 },
    .{ .x_start = 0, .y_start = 4, .x_step = 4, .y_step = 8 },
    .{ .x_start = 2, .y_start = 0, .x_step = 4, .y_step = 4 },
    .{ .x_start = 0, .y_start = 2, .x_step = 2, .y_step = 4 },
    .{ .x_start = 1, .y_start = 0, .x_step = 2, .y_step = 2 },
    .{ .x_start = 0, .y_start = 1, .x_step = 1, .y_step = 2 },
};

pub fn passDims(pass: PassInfo, full_w: u32, full_h: u32) struct { w: u32, h: u32 } {
    const pw = if (full_w <= pass.x_start) 0 else (full_w - pass.x_start + pass.x_step - 1) / pass.x_step;
    const ph = if (full_h <= pass.y_start) 0 else (full_h - pass.y_start + pass.y_step - 1) / pass.y_step;
    return .{ .w = pw, .h = ph };
}
