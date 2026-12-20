const std = @import("std");

pub const TypeId = u32;

pub const TypeNode = union(enum) {
    t_int: void,
    t_bool: void,
    t_unit: void,
    t_var: u32,
    t_arrow: struct { param: TypeId, ret: TypeId },
    t_pair: struct { fst: TypeId, snd: TypeId },
    t_list: TypeId,
    t_option: TypeId,
};

pub const Scheme = struct {
    qvars: []const u32,
    body: TypeId,
};

pub const TypePool = struct {
    nodes: std.ArrayListUnmanaged(TypeNode) = .empty,
    int_id: TypeId = 0,
    bool_id: TypeId = 1,
    unit_id: TypeId = 2,

    pub fn init(alloc: std.mem.Allocator) !TypePool {
        var pool = TypePool{};
        try pool.nodes.append(alloc, .t_int);
        try pool.nodes.append(alloc, .t_bool);
        try pool.nodes.append(alloc, .t_unit);
        return pool;
    }

    pub fn mkVar(self: *TypePool, alloc: std.mem.Allocator, vid: u32) !TypeId {
        const id: TypeId = @intCast(self.nodes.items.len);
        try self.nodes.append(alloc, .{ .t_var = vid });
        return id;
    }

    pub fn mkArrow(self: *TypePool, alloc: std.mem.Allocator, param: TypeId, ret: TypeId) !TypeId {
        const id: TypeId = @intCast(self.nodes.items.len);
        try self.nodes.append(alloc, .{ .t_arrow = .{ .param = param, .ret = ret } });
        return id;
    }

    pub fn mkPair(self: *TypePool, alloc: std.mem.Allocator, fst: TypeId, snd: TypeId) !TypeId {
        const id: TypeId = @intCast(self.nodes.items.len);
        try self.nodes.append(alloc, .{ .t_pair = .{ .fst = fst, .snd = snd } });
        return id;
    }

    pub fn mkList(self: *TypePool, alloc: std.mem.Allocator, elem: TypeId) !TypeId {
        const id: TypeId = @intCast(self.nodes.items.len);
        try self.nodes.append(alloc, .{ .t_list = elem });
        return id;
    }

    pub fn mkOption(self: *TypePool, alloc: std.mem.Allocator, elem: TypeId) !TypeId {
        const id: TypeId = @intCast(self.nodes.items.len);
        try self.nodes.append(alloc, .{ .t_option = elem });
        return id;
    }
};
