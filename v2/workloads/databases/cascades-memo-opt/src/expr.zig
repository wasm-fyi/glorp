const std = @import("std");
const schema = @import("schema.zig");

pub const GroupId = u32;
pub const ExprId = u32;
pub const INVALID_GROUP: GroupId = 0xFFFFFFFF;

pub const JoinType = enum(u8) {
    inner,
    left,
    semi,
};

pub const SortOrder = struct {
    col: ?schema.ColId = null,
    asc: bool = true,

    pub const NONE = SortOrder{ .col = null, .asc = true };

    pub fn eql(a: SortOrder, b: SortOrder) bool {
        if (a.col == null and b.col == null) return true;
        if (a.col == null or b.col == null) return false;
        return a.col.? == b.col.? and a.asc == b.asc;
    }

    pub fn satisfies(delivered: SortOrder, required: SortOrder) bool {
        if (required.col == null) return true;
        return eql(delivered, required);
    }
};

pub const RequiredProps = struct {
    order: SortOrder = SortOrder.NONE,

    pub const ANY = RequiredProps{ .order = SortOrder.NONE };

    pub fn eql(a: RequiredProps, b: RequiredProps) bool {
        return SortOrder.eql(a.order, b.order);
    }
};

pub const LogicalProps = struct {
    rows: f64,
    cols: schema.ColSet,
    tables: u16,
    row_width: u32,
    // SIMD summary: [selectivity, join_fanout, skew_factor, width_norm]
    profile: schema.Vec4f,
};

pub const JoinSpec = struct {
    join_type: JoinType,
    left_col: schema.ColId,
    right_col: schema.ColId,
};

pub const AggSpec = struct {
    group_col: schema.ColId,
    agg_col: schema.ColId,
};

pub const Op = union(enum) {
    // Logical operators
    logical_scan: schema.TableId,
    logical_filter: schema.Predicate,
    logical_project: schema.ColSet,
    logical_join: JoinSpec,
    logical_agg: AggSpec,
    logical_sort: SortOrder,
    logical_limit: u32,

    // Physical operators
    seq_scan: schema.TableId,
    index_scan: struct {
        table_id: schema.TableId,
        index_id: schema.IndexId,
        has_pred: bool,
        pred: schema.Predicate,
    },
    phys_filter: schema.Predicate,
    phys_project: schema.ColSet,
    hash_join: JoinSpec,
    merge_join: JoinSpec,
    nested_loop_join: JoinSpec,
    hash_agg: AggSpec,
    stream_agg: AggSpec,
    quick_sort: SortOrder,
    top_n: struct {
        order: SortOrder,
        limit: u32,
    },
    phys_limit: u32,

    pub fn isPhysical(self: Op) bool {
        return switch (self) {
            .logical_scan,
            .logical_filter,
            .logical_project,
            .logical_join,
            .logical_agg,
            .logical_sort,
            .logical_limit,
            => false,
            else => true,
        };
    }

    pub fn tagId(self: Op) u8 {
        return @intFromEnum(self);
    }

    pub fn deliveredOrder(self: Op) SortOrder {
        return switch (self) {
            .index_scan => |s| .{ .col = schema.INDEXES[s.index_id].key_col, .asc = true },
            .merge_join => |j| .{ .col = j.left_col, .asc = true },
            .stream_agg => |a| .{ .col = a.group_col, .asc = true },
            .quick_sort => |o| o,
            .top_n => |t| t.order,
            else => SortOrder.NONE,
        };
    }

    pub fn preservesChildOrder(self: Op) bool {
        return switch (self) {
            .phys_filter, .phys_project, .phys_limit => true,
            else => false,
        };
    }
};

pub const GroupExpr = struct {
    id: ExprId,
    group_id: GroupId,
    op: Op,
    children: [2]GroupId,
    num_children: u8,
    rules_applied: u32,
    is_enforcer: bool,
};

pub const ExprKey = struct {
    hash: u64,
    op_tag: u8,
    num_children: u8,
    child0: GroupId,
    child1: GroupId,
    payload0: u64,
    payload1: u64,

    pub fn from(op: Op, children: []const GroupId) ExprKey {
        const c0: GroupId = if (children.len > 0) children[0] else INVALID_GROUP;
        const c1: GroupId = if (children.len > 1) children[1] else INVALID_GROUP;
        var p0: u64 = 0;
        var p1: u64 = 0;

        switch (op) {
            .logical_scan, .seq_scan => |tid| p0 = tid,
            .index_scan => |s| {
                p0 = (@as(u64, s.table_id) << 16) | (@as(u64, s.index_id) << 8) | @as(u64, if (s.has_pred) 1 else 0);
                if (s.has_pred) {
                    p1 = (@as(u64, s.pred.col) << 40) | (@as(u64, @intFromEnum(s.pred.op)) << 32) |
                        @as(u64, @as(u32, @bitCast(s.pred.val_lo)));
                }
            },
            .logical_filter, .phys_filter => |pr| {
                p0 = (@as(u64, pr.col) << 40) | (@as(u64, @intFromEnum(pr.op)) << 32) |
                    @as(u64, @as(u32, @bitCast(pr.val_lo)));
                p1 = @as(u64, @as(u32, @bitCast(pr.val_hi)));
            },
            .logical_project, .phys_project => |cs| p0 = cs,
            .logical_join, .hash_join, .merge_join, .nested_loop_join => |j| {
                p0 = (@as(u64, @intFromEnum(j.join_type)) << 16) | (@as(u64, j.left_col) << 8) | @as(u64, j.right_col);
            },
            .logical_agg, .hash_agg, .stream_agg => |a| {
                p0 = (@as(u64, a.group_col) << 8) | @as(u64, a.agg_col);
            },
            .logical_sort, .quick_sort => |o| {
                p0 = (@as(u64, o.col orelse 255) << 1) | @as(u64, if (o.asc) 1 else 0);
            },
            .top_n => |t| {
                p0 = (@as(u64, t.order.col orelse 255) << 1) | @as(u64, if (t.order.asc) 1 else 0);
                p1 = t.limit;
            },
            .logical_limit, .phys_limit => |lim| p0 = lim,
        }

        const tag = op.tagId();
        var buf: [32]u8 = undefined;
        std.mem.writeInt(u32, buf[0..4], c0, .little);
        std.mem.writeInt(u32, buf[4..8], c1, .little);
        std.mem.writeInt(u64, buf[8..16], p0, .little);
        std.mem.writeInt(u64, buf[16..24], p1, .little);
        buf[24] = tag;
        buf[25] = @intCast(children.len);
        @memset(buf[26..32], 0);
        const h = std.hash.Wyhash.hash(0x9E3779B97F4A7C15, &buf);

        return .{
            .hash = h,
            .op_tag = tag,
            .num_children = @intCast(children.len),
            .child0 = c0,
            .child1 = c1,
            .payload0 = p0,
            .payload1 = p1,
        };
    }
};

// Initial logical plan node for building SQL query trees
pub const LogicalNode = struct {
    op: Op,
    left: ?*const LogicalNode = null,
    right: ?*const LogicalNode = null,
};
