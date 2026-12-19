// PowerVR2 CLX2 Tile Accelerator (TA): 4MB VRAM Display List & 32x32 Tile Binner
const std = @import("std");

pub const SCREEN_W: i32 = 640;
pub const SCREEN_H: i32 = 480;
pub const TILE_SIZE: i32 = 32;
pub const TILES_X: i32 = SCREEN_W / TILE_SIZE; // 20
pub const TILES_Y: i32 = SCREEN_H / TILE_SIZE; // 15
pub const NUM_TILES: usize = @intCast(TILES_X * TILES_Y); // 300

pub const SUBPIX_SHIFT: u5 = 4; // Q28.4 subpixel coordinates (16 subpixels/px)
pub const SUBPIX_SCALE: i32 = 1 << SUBPIX_SHIFT;

pub const VRAM_SIZE: usize = 4 * 1024 * 1024; // 4 MiB Memory64 VRAM
pub const REGION_ARRAY_OFF: usize = 0;
pub const TRI_TABLE_OFF: usize = 32 * 1024;
pub const MAX_TRIS: usize = 8192;
pub const OLB_ARENA_OFF: usize = TRI_TABLE_OFF + MAX_TRIS * @sizeOf(TriangleObj); // 1,081,344
pub const TEX_MEM_OFF: usize = VRAM_SIZE - 64 * 1024; // 4,128,768
pub const OLB_ARENA_LIMIT: usize = TEX_MEM_OFF;

pub const LIST_OPAQUE: u8 = 0;
pub const LIST_PUNCH_THROUGH: u8 = 1;
pub const LIST_TRANSLUCENT: u8 = 2;
pub const LIST_MODIFIER_VOL: u8 = 3;
pub const NUM_LISTS: usize = 4;

pub const OLB_CAP: usize = 14;

pub const Vertex = struct {
    x_px: i32, // screen X in pixels (can be slightly outside 0..640)
    y_px: i32, // screen Y in pixels
    inv_w: i32, // 1/W in [1..262143] (larger = closer)
    u_q8: i32, // texture U in Q8 [0..32767]
    v_q8: i32, // texture V in Q8 [0..32767]
    r: u8,
    g: u8,
    b: u8,
    a: u8,
};

pub const TriangleObj = extern struct {
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,
    x2: i32,
    y2: i32,
    area2: i64,
    inv_w: [3]i32,
    avg_inv_w: i32,
    uw: [3]i64,
    vw: [3]i64,
    r: [3]u8,
    g: [3]u8,
    b: [3]u8,
    a: [3]u8,
    tex_id: u8,
    list_type: u8,
    is_backface: u8,
    flags: u8,
    pad: [4]u32,
};

pub const TileListHead = extern struct {
    head_olb_off: u32,
    tail_olb_off: u32,
    total_tris: u32,
    reserved: u32,
};

pub const OlbBlock = extern struct {
    next_off: u32,
    count: u32,
    tri_ids: [OLB_CAP]u32,
};

comptime {
    if (@sizeOf(TriangleObj) != 128) @compileError("TriangleObj must be 128 bytes");
    if (@sizeOf(TileListHead) != 16) @compileError("TileListHead must be 16 bytes");
    if (@sizeOf(OlbBlock) != 64) @compileError("OlbBlock must be 64 bytes");
}

pub const TaState = struct {
    vram: []u8,
    tri_count: u32,
    olb_cursor: usize,
    olb_allocs: u64,
    binned_refs: u64,
    culled_tris: u64,

    pub fn init(vram: []u8) TaState {
        return .{
            .vram = vram,
            .tri_count = 0,
            .olb_cursor = OLB_ARENA_OFF,
            .olb_allocs = 0,
            .binned_refs = 0,
            .culled_tris = 0,
        };
    }

    pub inline fn tileListHead(self: *TaState, tile_idx: usize, list_type: u8) *TileListHead {
        const idx = tile_idx * NUM_LISTS + @as(usize, list_type);
        const off = REGION_ARRAY_OFF + idx * @sizeOf(TileListHead);
        const ptr: *align(1) TileListHead = @ptrCast(&self.vram[off]);
        return @alignCast(ptr);
    }

    pub inline fn triObj(self: *const TaState, tri_id: u32) *const TriangleObj {
        const off = TRI_TABLE_OFF + @as(usize, tri_id) * @sizeOf(TriangleObj);
        const ptr: *align(1) const TriangleObj = @ptrCast(&self.vram[off]);
        return @alignCast(ptr);
    }

    inline fn allocOlb(self: *TaState) u32 {
        if (self.olb_cursor + @sizeOf(OlbBlock) > OLB_ARENA_LIMIT) @trap();
        const off: u32 = @intCast(self.olb_cursor);
        self.olb_cursor += @sizeOf(OlbBlock);
        self.olb_allocs += 1;
        const blk: *OlbBlock = @alignCast(@ptrCast(&self.vram[off]));
        blk.next_off = 0;
        blk.count = 0;
        return off;
    }

    fn appendTriToTile(self: *TaState, tile_idx: usize, list_type: u8, tri_id: u32) void {
        const head = self.tileListHead(tile_idx, list_type);
        if (head.head_olb_off == 0) {
            const blk_off = self.allocOlb();
            head.head_olb_off = blk_off;
            head.tail_olb_off = blk_off;
        }
        var tail: *OlbBlock = @alignCast(@ptrCast(&self.vram[head.tail_olb_off]));
        if (tail.count >= OLB_CAP) {
            const new_off = self.allocOlb();
            tail.next_off = new_off;
            head.tail_olb_off = new_off;
            tail = @alignCast(@ptrCast(&self.vram[new_off]));
        }
        tail.tri_ids[tail.count] = tri_id;
        tail.count += 1;
        head.total_tris += 1;
        self.binned_refs += 1;
    }

    pub fn submitStrip(
        self: *TaState,
        verts: []const Vertex,
        list_type: u8,
        tex_id: u8,
        flags: u8,
    ) void {
        if (verts.len < 3) return;
        var i: usize = 0;
        while (i + 2 < verts.len) : (i += 1) {
            // Alternating triangle strip winding
            if ((i & 1) == 0) {
                self.submitTriangle(verts[i], verts[i + 1], verts[i + 2], list_type, tex_id, flags);
            } else {
                self.submitTriangle(verts[i + 1], verts[i], verts[i + 2], list_type, tex_id, flags);
            }
        }
    }

    pub fn submitTriangle(
        self: *TaState,
        in_v0: Vertex,
        in_v1: Vertex,
        in_v2: Vertex,
        list_type: u8,
        tex_id: u8,
        flags: u8,
    ) void {
        const sx0: i64 = @as(i64, in_v0.x_px) << SUBPIX_SHIFT;
        const sy0: i64 = @as(i64, in_v0.y_px) << SUBPIX_SHIFT;
        const sx1: i64 = @as(i64, in_v1.x_px) << SUBPIX_SHIFT;
        const sy1: i64 = @as(i64, in_v1.y_px) << SUBPIX_SHIFT;
        const sx2: i64 = @as(i64, in_v2.x_px) << SUBPIX_SHIFT;
        const sy2: i64 = @as(i64, in_v2.y_px) << SUBPIX_SHIFT;

        var area2: i64 = (sx1 - sx0) * (sy2 - sy0) - (sy1 - sy0) * (sx2 - sx0);
        if (area2 == 0) {
            self.culled_tris += 1;
            return;
        }

        const v0 = in_v0;
        var v1 = in_v1;
        var v2 = in_v2;
        var is_backface: u8 = 0;

        if (area2 < 0) {
            if (list_type != LIST_MODIFIER_VOL and (flags & 1) == 0) {
                self.culled_tris += 1;
                return;
            }
            // Flip v1/v2 so edge equations are positive inside CCW triangle
            const tmp = v1;
            v1 = v2;
            v2 = tmp;
            area2 = -area2;
            is_backface = 1;
        }

        // Compute screen-clipped pixel bounding box
        const min_x_px = @max(@as(i32, 0), @min(v0.x_px, @min(v1.x_px, v2.x_px)));
        const max_x_px = @min(SCREEN_W - 1, @max(v0.x_px, @max(v1.x_px, v2.x_px)));
        const min_y_px = @max(@as(i32, 0), @min(v0.y_px, @min(v1.y_px, v2.y_px)));
        const max_y_px = @min(SCREEN_H - 1, @max(v0.y_px, @max(v1.y_px, v2.y_px)));

        if (min_x_px > max_x_px or min_y_px > max_y_px) {
            self.culled_tris += 1;
            return;
        }

        if (@as(usize, self.tri_count) >= MAX_TRIS) @trap();
        const tri_id = self.tri_count;
        self.tri_count += 1;

        const tri_off = TRI_TABLE_OFF + @as(usize, tri_id) * @sizeOf(TriangleObj);
        const tri: *TriangleObj = @alignCast(@ptrCast(&self.vram[tri_off]));

        tri.x0 = v0.x_px << SUBPIX_SHIFT;
        tri.y0 = v0.y_px << SUBPIX_SHIFT;
        tri.x1 = v1.x_px << SUBPIX_SHIFT;
        tri.y1 = v1.y_px << SUBPIX_SHIFT;
        tri.x2 = v2.x_px << SUBPIX_SHIFT;
        tri.y2 = v2.y_px << SUBPIX_SHIFT;
        tri.area2 = area2;

        const iw0 = std.math.clamp(v0.inv_w, 1, 262143);
        const iw1 = std.math.clamp(v1.inv_w, 1, 262143);
        const iw2 = std.math.clamp(v2.inv_w, 1, 262143);
        tri.inv_w = .{ iw0, iw1, iw2 };
        tri.avg_inv_w = @intCast(@divTrunc(@as(i64, iw0) + iw1 + iw2, 3));

        tri.uw = .{
            @as(i64, std.math.clamp(v0.u_q8, 0, 32767)) * @as(i64, iw0),
            @as(i64, std.math.clamp(v1.u_q8, 0, 32767)) * @as(i64, iw1),
            @as(i64, std.math.clamp(v2.u_q8, 0, 32767)) * @as(i64, iw2),
        };
        tri.vw = .{
            @as(i64, std.math.clamp(v0.v_q8, 0, 32767)) * @as(i64, iw0),
            @as(i64, std.math.clamp(v1.v_q8, 0, 32767)) * @as(i64, iw1),
            @as(i64, std.math.clamp(v2.v_q8, 0, 32767)) * @as(i64, iw2),
        };
        tri.r = .{ v0.r, v1.r, v2.r };
        tri.g = .{ v0.g, v1.g, v2.g };
        tri.b = .{ v0.b, v1.b, v2.b };
        tri.a = .{ v0.a, v1.a, v2.a };
        tri.tex_id = tex_id;
        tri.list_type = list_type;
        tri.is_backface = is_backface;
        tri.flags = flags;
        tri.pad = .{ 0, 0, 0, 0 };

        // Bin triangle into 32x32 tiles overlapped by its bounding box & edge planes
        const tx0: i32 = @divFloor(min_x_px, TILE_SIZE);
        const tx1: i32 = @divFloor(max_x_px, TILE_SIZE);
        const ty0: i32 = @divFloor(min_y_px, TILE_SIZE);
        const ty1: i32 = @divFloor(max_y_px, TILE_SIZE);

        const dx01 = @as(i64, tri.x1) - tri.x0;
        const dy01 = @as(i64, tri.y1) - tri.y0;
        const dx12 = @as(i64, tri.x2) - tri.x1;
        const dy12 = @as(i64, tri.y2) - tri.y1;
        const dx20 = @as(i64, tri.x0) - tri.x2;
        const dy20 = @as(i64, tri.y0) - tri.y2;

        var ty: i32 = ty0;
        while (ty <= ty1) : (ty += 1) {
            const tile_y0: i64 = @as(i64, ty * TILE_SIZE) << SUBPIX_SHIFT;
            const tile_y1: i64 = @as(i64, (ty + 1) * TILE_SIZE - 1) << SUBPIX_SHIFT;

            var tx: i32 = tx0;
            while (tx <= tx1) : (tx += 1) {
                const tile_x0: i64 = @as(i64, tx * TILE_SIZE) << SUBPIX_SHIFT;
                const tile_x1: i64 = @as(i64, (tx + 1) * TILE_SIZE - 1) << SUBPIX_SHIFT;

                // Trivial reject if all 4 tile corners are on the negative side of any edge
                if (tileOutsideEdge(tri.x0, tri.y0, dx01, dy01, tile_x0, tile_y0, tile_x1, tile_y1) or
                    tileOutsideEdge(tri.x1, tri.y1, dx12, dy12, tile_x0, tile_y0, tile_x1, tile_y1) or
                    tileOutsideEdge(tri.x2, tri.y2, dx20, dy20, tile_x0, tile_y0, tile_x1, tile_y1))
                {
                    continue;
                }

                const tile_idx: usize = @intCast(ty * TILES_X + tx);
                self.appendTriToTile(tile_idx, list_type, tri_id);
            }
        }
    }
};

inline fn tileOutsideEdge(
    vx: i32,
    vy: i32,
    dx: i64,
    dy: i64,
    x0: i64,
    y0: i64,
    x1: i64,
    y1: i64,
) bool {
    const cx: i64 = if (dy <= 0) x1 else x0;
    const cy: i64 = if (dx >= 0) y1 else y0;
    const val = (cy - vy) * dx - (cx - vx) * dy;
    return val < 0;
}
