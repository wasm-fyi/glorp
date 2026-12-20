const oop = @import("oop.zig");
const classes = @import("classes.zig");
const Oop = oop.Oop;
const Image = classes.Image;

pub const CACHE_SIZE = 1024;

pub const CacheEntry = struct {
    class_oop: Oop = oop.NIL_OOP,
    selector_oop: Oop = oop.NIL_OOP,
    method_oop: Oop = oop.NIL_OOP,
    prim: u16 = 0,
    valid: bool = false,
};

pub const LookupResult = struct {
    method: Oop,
    prim: u16,
    is_dnu: bool,
};

pub const MethodCache = struct {
    entries: [CACHE_SIZE]CacheEntry = @splat(.{}),
    hits: u64 = 0,
    misses: u64 = 0,
    dnu_fallbacks: u64 = 0,

    pub fn reset(self: *MethodCache) void {
        self.entries = @splat(.{});
        self.hits = 0;
        self.misses = 0;
        self.dnu_fallbacks = 0;
    }

    fn slotIndex(cls: Oop, sel: Oop) usize {
        const h = (cls ^ (sel *% 2654435761)) >> 1;
        return @intCast(h & (CACHE_SIZE - 1));
    }

    fn lookupDictChain(img: *const Image, start_cls: Oop, selector: Oop) ?Oop {
        var cls = start_cls;
        var guard: usize = 0;
        while (cls != oop.NIL_OOP and guard < 32) : (guard += 1) {
            const md = img.mem.fetchPointer(cls, classes.CLS_METHOD_DICT);
            if (md != oop.NIL_OOP) {
                const keys = img.mem.fetchPointer(md, classes.MD_KEYS);
                const vals = img.mem.fetchPointer(md, classes.MD_VALS);
                const cnt: usize = @intCast(oop.oopInt(img.mem.fetchPointer(md, classes.MD_COUNT)));
                for (0..cnt) |i| {
                    if (img.mem.fetchPointer(keys, i) == selector) {
                        return img.mem.fetchPointer(vals, i);
                    }
                }
            }
            cls = img.mem.fetchPointer(cls, classes.CLS_SUPERCLASS);
        }
        return null;
    }

    pub fn lookup(self: *MethodCache, img: *const Image, start_cls: Oop, selector: Oop) LookupResult {
        const idx = slotIndex(start_cls, selector);
        const ent = &self.entries[idx];
        if (ent.valid and ent.class_oop == start_cls and ent.selector_oop == selector) {
            self.hits += 1;
            return .{ .method = ent.method_oop, .prim = ent.prim, .is_dnu = false };
        }

        self.misses += 1;
        if (lookupDictChain(img, start_cls, selector)) |m| {
            const hdr = oop.oopInt(img.mem.fetchPointer(m, classes.CM_HEADER));
            const prim: u16 = @intCast((hdr >> 12) & 0xfff);
            ent.* = .{
                .class_oop = start_cls,
                .selector_oop = selector,
                .method_oop = m,
                .prim = prim,
                .valid = true,
            };
            return .{ .method = m, .prim = prim, .is_dnu = false };
        }

        // Fallback to doesNotUnderstand:
        self.dnu_fallbacks += 1;
        if (lookupDictChain(img, start_cls, img.sym_dnu)) |dnu_m| {
            return .{ .method = dnu_m, .prim = 0, .is_dnu = true };
        }
        return .{ .method = oop.NIL_OOP, .prim = 0, .is_dnu = true };
    }
};
