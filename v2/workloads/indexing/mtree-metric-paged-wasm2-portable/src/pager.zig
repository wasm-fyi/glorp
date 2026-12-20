const std = @import("std");
const metric = @import("metric.zig");

pub const NODE_CAP: usize = 16;
pub const INVALID_PAGE: u32 = std.math.maxInt(u32);

pub const Entry = struct {
    vec: metric.PointVec,
    parent_dist: f32,
    radius: f32,       // covering radius (0 for leaf objects)
    obj_id: u32,       // object ID for leaf, or representative object ID for routing
    child_page: u32,   // INVALID_PAGE for leaf entries
};

pub const PageKind = enum(u8) {
    leaf = 0,
    internal = 1,
};

pub const Page = struct {
    kind: PageKind,
    count: u16,
    page_id: u32,
    parent_page: u32,
    entries: [NODE_CAP]Entry,

    pub fn init(id: u32, kind: PageKind) Page {
        return .{
            .kind = kind,
            .count = 0,
            .page_id = id,
            .parent_page = INVALID_PAGE,
            .entries = undefined,
        };
    }
};

pub const Pager = struct {
    pages: []Page,
    num_pages: u32,
    alloc_limit: u32,

    pub fn init(alloc: std.mem.Allocator, max_pages: u32) !Pager {
        const buf = try alloc.alloc(Page, max_pages);
        return .{
            .pages = buf,
            .num_pages = 0,
            .alloc_limit = max_pages,
        };
    }

    pub fn allocPage(self: *Pager, kind: PageKind) !u32 {
        if (self.num_pages >= self.alloc_limit) return error.OutOfPages;
        const id = self.num_pages;
        self.num_pages += 1;
        self.pages[id] = Page.init(id, kind);
        return id;
    }

    pub inline fn get(self: *Pager, page_id: u32) *Page {
        return &self.pages[page_id];
    }

    pub inline fn getConst(self: *const Pager, page_id: u32) *const Page {
        return &self.pages[page_id];
    }

    pub fn digest(self: *const Pager) u64 {
        var h = std.hash.Wyhash.init(0x4D545245_45504147);
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u32, buf[0..4], self.num_pages, .little);
        h.update(buf[0..4]);
        for (self.pages[0..self.num_pages]) |*p| {
            buf[0] = @intFromEnum(p.kind);
            std.mem.writeInt(u16, buf[1..3], p.count, .little);
            h.update(buf[0..3]);
            for (0..p.count) |i| {
                const e = &p.entries[i];
                std.mem.writeInt(u32, buf[0..4], e.obj_id, .little);
                std.mem.writeInt(u32, buf[4..8], e.child_page, .little);
                h.update(&buf);
            }
        }
        return h.final();
    }
};
