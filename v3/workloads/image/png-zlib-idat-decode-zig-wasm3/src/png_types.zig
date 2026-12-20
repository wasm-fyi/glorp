pub const PNG_SIGNATURE = [8]u8{ 0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A };

pub const CHUNK_IHDR: u32 = 0x49484452;
pub const CHUNK_PLTE: u32 = 0x504C5445;
pub const CHUNK_TRNS: u32 = 0x74524E53;
pub const CHUNK_IDAT: u32 = 0x49444154;
pub const CHUNK_IEND: u32 = 0x49454E44;

pub const ColorType = enum(u8) {
    grayscale = 0,
    rgb = 2,
    indexed = 3,
    grayscale_alpha = 4,
    rgba = 6,

    pub fn channels(self: ColorType) u8 {
        return switch (self) {
            .grayscale => 1,
            .rgb => 3,
            .indexed => 1,
            .grayscale_alpha => 2,
            .rgba => 4,
        };
    }

    pub fn fromU8(v: u8) ?ColorType {
        return switch (v) {
            0 => .grayscale,
            2 => .rgb,
            3 => .indexed,
            4 => .grayscale_alpha,
            6 => .rgba,
            else => null,
        };
    }
};

pub const FilterType = enum(u8) {
    none = 0,
    sub = 1,
    up = 2,
    avg = 3,
    paeth = 4,
};

pub const InterlaceMethod = enum(u8) {
    none = 0,
    adam7 = 1,
};

pub const Ihdr = struct {
    width: u32,
    height: u32,
    bit_depth: u8,
    color_type: ColorType,
    compression: u8,
    filter_method: u8,
    interlace: InterlaceMethod,

    pub fn bitsPerPixel(self: Ihdr) usize {
        return @as(usize, self.color_type.channels()) * @as(usize, self.bit_depth);
    }

    pub fn bytesPerPixelFilter(self: Ihdr) usize {
        return (self.bitsPerPixel() + 7) / 8;
    }

    pub fn scanlineBytes(self: Ihdr, row_width: u32) usize {
        return (@as(usize, row_width) * self.bitsPerPixel() + 7) / 8;
    }
};

pub inline fn readBe32(buf: []const u8) u32 {
    return (@as(u32, buf[0]) << 24) |
        (@as(u32, buf[1]) << 16) |
        (@as(u32, buf[2]) << 8) |
        @as(u32, buf[3]);
}

pub inline fn writeBe32(buf: []u8, v: u32) void {
    buf[0] = @intCast((v >> 24) & 0xFF);
    buf[1] = @intCast((v >> 16) & 0xFF);
    buf[2] = @intCast((v >> 8) & 0xFF);
    buf[3] = @intCast(v & 0xFF);
}
