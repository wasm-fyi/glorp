const std = @import("std");
const geom = @import("geom.zig");

pub const PAGE_FANOUT: usize = 16;

pub const RTreePage = struct {
    mbr: geom.Rect,
    count: u16,
    level: u16, // 0 = leaf page (child_ids are object IDs), >0 = internal page (child_ids are page IDs)
    child_mbrs: [PAGE_FANOUT]geom.Rect,
    child_ids: [PAGE_FANOUT]u32,
};

pub const PageSlab = struct {
    pages: std.ArrayListUnmanaged(RTreePage),
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator, estimated_pages: usize) !PageSlab {
        var pages: std.ArrayListUnmanaged(RTreePage) = .empty;
        try pages.ensureTotalCapacity(allocator, estimated_pages);
        return .{
            .pages = pages,
            .allocator = allocator,
        };
    }

    pub fn allocPage(self: *PageSlab, level: u16) !u32 {
        const id: u32 = @intCast(self.pages.items.len);
        const p = try self.pages.addOne(self.allocator);
        p.* = .{
            .mbr = geom.Rect.empty(),
            .count = 0,
            .level = level,
            .child_mbrs = @splat(geom.Rect.empty()),
            .child_ids = @splat(0),
        };
        return id;
    }
};
