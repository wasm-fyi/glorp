const std = @import("std");
const vr = @import("value_rep.zig");

/// Deduplicated Field: (token_index, ValueRep)
pub const Field = struct {
    token_idx: u32,
    value_rep: vr.ValueRep,
};

/// OpenUSD Spec record in the SPECS section
pub const Spec = struct {
    path_idx: u32,
    fieldset_idx: u32,
    spec_type: vr.SpecType,
};

/// Hierarchical SdfPath node (for constructing the compressed jump-encoded PATHS tree)
pub const PathNode = struct {
    path_idx: u32,
    element_token_idx: u32,
    is_property: bool,
    parent: ?u32,
    children: std.ArrayListUnmanaged(u32) = .empty,
};

/// Flattened jump-encoded path tree entry matching OpenUSD Crate `PATHS` section
pub const CompressedPathEntry = struct {
    path_idx: i32,
    /// Positive = prim child token_idx; Negative = -(property_token_idx + 1)
    elem_token: i32,
    /// OpenUSD jump encoding:
    ///   0  = neither child nor sibling
    ///  -1  = only child (follows immediately at i+1)
    ///  -2  = only sibling (follows immediately at i+1)
    ///  >0  = both child (at i+1) and sibling (at i + jump)
    jump: i32,
};

/// Hash-deduplicated Crate Structural Tables
pub const CrateTables = struct {
    gpa: std.mem.Allocator,

    // 1. TOKENS
    tokens: std.ArrayListUnmanaged([]const u8) = .empty,
    token_map: std.StringHashMapUnmanaged(u32) = .empty,

    // 2. STRINGS (maps string index -> token index)
    strings: std.ArrayListUnmanaged(u32) = .empty,
    string_map: std.AutoHashMapUnmanaged(u32, u32) = .empty,

    // 3. FIELDS
    fields: std.ArrayListUnmanaged(Field) = .empty,
    field_map: std.AutoHashMapUnmanaged(u128, u32) = .empty,

    // 4. FIELDSETS (flattened runs of field_idx terminated by -1; deduplicated by hash)
    fieldset_indices: std.ArrayListUnmanaged(i32) = .empty,
    fieldset_map: std.AutoHashMapUnmanaged(u64, u32) = .empty,

    // 5. PATHS tree
    path_nodes: std.ArrayListUnmanaged(PathNode) = .empty,

    // 6. SPECS
    specs: std.ArrayListUnmanaged(Spec) = .empty,

    pub fn init(gpa: std.mem.Allocator) !CrateTables {
        var self = CrateTables{ .gpa = gpa };
        // Token 0 = empty string "" (root)
        _ = try self.internToken("");
        // Path 0 = absolute pseudo-root "/"
        try self.path_nodes.append(gpa, .{
            .path_idx = 0,
            .element_token_idx = 0,
            .is_property = false,
            .parent = null,
        });
        return self;
    }

    pub fn internToken(self: *CrateTables, s: []const u8) !u32 {
        if (self.token_map.get(s)) |idx| return idx;
        const copy = try self.gpa.dupe(u8, s);
        const idx: u32 = @intCast(self.tokens.items.len);
        try self.tokens.append(self.gpa, copy);
        try self.token_map.put(self.gpa, copy, idx);
        return idx;
    }

    pub fn internString(self: *CrateTables, s: []const u8) !u32 {
        const tok_idx = try self.internToken(s);
        if (self.string_map.get(tok_idx)) |sidx| return sidx;
        const sidx: u32 = @intCast(self.strings.items.len);
        try self.strings.append(self.gpa, tok_idx);
        try self.string_map.put(self.gpa, tok_idx, sidx);
        return sidx;
    }

    pub fn internField(self: *CrateTables, token_name: []const u8, rep: vr.ValueRep) !u32 {
        const tok = try self.internToken(token_name);
        const key: u128 = (@as(u128, tok) << 64) | @as(u128, rep.bits);
        if (self.field_map.get(key)) |fidx| return fidx;
        const fidx: u32 = @intCast(self.fields.items.len);
        try self.fields.append(self.gpa, .{ .token_idx = tok, .value_rep = rep });
        try self.field_map.put(self.gpa, key, fidx);
        return fidx;
    }

    /// Sort and deduplicate a fieldset (list of field indices)
    pub fn internFieldSet(self: *CrateTables, raw_fields: []const u32) !u32 {
        const sorted = try self.gpa.dupe(u32, raw_fields);
        std.sort.pdq(u32, sorted, {}, std.sort.asc(u32));

        // Compute content hash for deduplication
        var h = std.hash.Wyhash.init(0x9e3779b97f4a7c15);
        for (sorted) |fi| {
            var b: [4]u8 = undefined;
            std.mem.writeInt(u32, &b, fi, .little);
            h.update(&b);
        }
        const sig = h.final();
        if (self.fieldset_map.get(sig)) |existing_start| {
            // Confirm exact match to guard against hash collision
            var ok = true;
            for (sorted, 0..) |fi, i| {
                const idx = existing_start + i;
                if (idx >= self.fieldset_indices.items.len or self.fieldset_indices.items[idx] != @as(i32, @intCast(fi))) {
                    ok = false;
                    break;
                }
            }
            if (ok and existing_start + sorted.len < self.fieldset_indices.items.len and self.fieldset_indices.items[existing_start + sorted.len] == -1) {
                return existing_start;
            }
        }

        const start: u32 = @intCast(self.fieldset_indices.items.len);
        for (sorted) |fi| {
            try self.fieldset_indices.append(self.gpa, @intCast(fi));
        }
        try self.fieldset_indices.append(self.gpa, -1); // OpenUSD fieldset terminator
        try self.fieldset_map.put(self.gpa, sig, start);
        return start;
    }

    pub fn addPrimPath(self: *CrateTables, parent_idx: u32, elem_name: []const u8) !u32 {
        const tok = try self.internToken(elem_name);
        const pidx: u32 = @intCast(self.path_nodes.items.len);
        try self.path_nodes.append(self.gpa, .{
            .path_idx = pidx,
            .element_token_idx = tok,
            .is_property = false,
            .parent = parent_idx,
        });
        try self.path_nodes.items[parent_idx].children.append(self.gpa, pidx);
        return pidx;
    }

    pub fn addPropertyPath(self: *CrateTables, prim_idx: u32, prop_name: []const u8) !u32 {
        const tok = try self.internToken(prop_name);
        const pidx: u32 = @intCast(self.path_nodes.items.len);
        try self.path_nodes.append(self.gpa, .{
            .path_idx = pidx,
            .element_token_idx = tok,
            .is_property = true,
            .parent = prim_idx,
        });
        try self.path_nodes.items[prim_idx].children.append(self.gpa, pidx);
        return pidx;
    }

    pub fn addSpec(self: *CrateTables, path_idx: u32, fieldset_idx: u32, spec_type: vr.SpecType) !void {
        try self.specs.append(self.gpa, .{
            .path_idx = path_idx,
            .fieldset_idx = fieldset_idx,
            .spec_type = spec_type,
        });
    }

    /// Flatten hierarchical path tree into OpenUSD's jump-encoded pre-order traversal!
    pub fn buildCompressedPaths(self: *const CrateTables) ![]CompressedPathEntry {
        var out = std.ArrayListUnmanaged(CompressedPathEntry).empty;
        try self.emitPathSubtree(0, false, &out);
        return out.items;
    }

    fn emitPathSubtree(
        self: *const CrateTables,
        node_idx: u32,
        has_sibling: bool,
        out: *std.ArrayListUnmanaged(CompressedPathEntry),
    ) !void {
        const node = &self.path_nodes.items[node_idx];
        const has_child = node.children.items.len > 0;
        const my_pos = out.items.len;

        const elem_code: i32 = if (node.is_property)
            -(@as(i32, @intCast(node.element_token_idx)) + 1)
        else
            @intCast(node.element_token_idx);

        const initial_jump: i32 = if (!has_child and !has_sibling)
            0
        else if (has_child and !has_sibling)
            -1
        else if (!has_child and has_sibling)
            -2
        else
            0; // patched to positive sibling delta after children emitted

        try out.append(self.gpa, .{
            .path_idx = @intCast(node.path_idx),
            .elem_token = elem_code,
            .jump = initial_jump,
        });

        if (has_child) {
            for (node.children.items, 0..) |child_idx, ci| {
                const child_has_sib = (ci + 1) < node.children.items.len;
                try self.emitPathSubtree(child_idx, child_has_sib, out);
            }
            if (has_sibling) {
                const next_sib_pos = out.items.len;
                out.items[my_pos].jump = @intCast(next_sib_pos - my_pos);
            }
        }
    }
};
