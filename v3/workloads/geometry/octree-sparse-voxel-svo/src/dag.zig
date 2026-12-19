const std = @import("std");
const morton = @import("morton.zig");
const svo = @import("svo.zig");

pub const MAX_DAG_NODES: usize = 131072;
pub const HASH_TABLE_CAP: usize = 262144; // power of 2, load factor < 0.5
const EMPTY_SLOT: u32 = 0xFFFF_FFFF;

/// Deduplicated Sparse Voxel DAG node addressed via true 64-bit memory64 pointers.
pub const DagNode = struct {
    children: [8]?*const DagNode,
    hash: u64,
    voxel_count: u32,
    oct_normal: u16,
    contour: u8,
    valid_mask: u8,
    leaf_mask: u8,
    material: u8,
    level: u8,
    _pad: u8 = 0,
};

pub const DagBuildResult = struct {
    root: *const DagNode,
    unique_nodes: usize,
    svo_nodes_visited: usize,
    dedup_merges: usize,
    level_unique_counts: [morton.MAX_DEPTH + 1]u32,
};

pub const DagPool = struct {
    nodes: [MAX_DAG_NODES]DagNode,
    table: [HASH_TABLE_CAP]u32,
    used: usize,
    visited: usize,
    merges: usize,
    level_unique_counts: [morton.MAX_DEPTH + 1]u32,

    pub fn reset(self: *DagPool) void {
        self.used = 0;
        self.visited = 0;
        self.merges = 0;
        @memset(&self.table, EMPTY_SLOT);
        @memset(&self.level_unique_counts, 0);
    }

    fn computeNodeHash(candidate: *const DagNode) u64 {
        var h = std.hash.XxHash64.init(0x5356_4441_4736_3400);
        const header = [_]u64{
            @as(u64, candidate.level),
            @as(u64, candidate.valid_mask) |
                (@as(u64, candidate.leaf_mask) << 8) |
                (@as(u64, candidate.material) << 16) |
                (@as(u64, candidate.contour) << 24) |
                (@as(u64, candidate.oct_normal) << 32),
            @as(u64, candidate.voxel_count),
        };
        h.update(std.mem.sliceAsBytes(&header));

        // Hash canonical child Merkle hashes (content-addressed, independent of base address)
        var child_hashes: [8]u64 = undefined;
        for (candidate.children, 0..) |ch, i| {
            child_hashes[i] = if (ch) |p| p.hash else 0;
        }
        h.update(std.mem.sliceAsBytes(&child_hashes));
        return h.final();
    }

    fn nodesEqual(a: *const DagNode, b: *const DagNode) bool {
        if (a.hash != b.hash) return false;
        if (a.level != b.level or
            a.valid_mask != b.valid_mask or
            a.leaf_mask != b.leaf_mask or
            a.material != b.material or
            a.oct_normal != b.oct_normal or
            a.contour != b.contour or
            a.voxel_count != b.voxel_count)
        {
            return false;
        }
        for (a.children, b.children) |ca, cb| {
            if (ca != cb) return false;
        }
        return true;
    }

    fn intern(self: *DagPool, candidate_in: DagNode) ?*const DagNode {
        var candidate = candidate_in;
        candidate.hash = computeNodeHash(&candidate);

        const mask: usize = HASH_TABLE_CAP - 1;
        var slot: usize = @intCast(candidate.hash & mask);
        var probes: usize = 0;
        while (probes < HASH_TABLE_CAP) : (probes += 1) {
            const idx = self.table[slot];
            if (idx == EMPTY_SLOT) {
                if (self.used >= MAX_DAG_NODES) return null;
                const new_idx: u32 = @intCast(self.used);
                self.nodes[new_idx] = candidate;
                self.table[slot] = new_idx;
                self.used += 1;
                self.level_unique_counts[candidate.level] += 1;
                return &self.nodes[new_idx];
            }
            const existing = &self.nodes[idx];
            if (nodesEqual(existing, &candidate)) {
                self.merges += 1;
                return existing;
            }
            slot = (slot + 1) & mask;
        }
        return null;
    }

    /// Bottom-up post-order SVO -> SVDAG deduplication.
    fn compressRec(self: *DagPool, node: *const svo.SvoNode) ?*const DagNode {
        self.visited += 1;
        var cand: DagNode = .{
            .children = @splat(null),
            .hash = 0,
            .voxel_count = node.voxel_count,
            .oct_normal = node.oct_normal,
            .contour = node.contour,
            .valid_mask = node.valid_mask,
            .leaf_mask = node.leaf_mask,
            .material = node.material,
            .level = node.level,
        };

        if (node.valid_mask != 0) {
            const src_children = node.first_child orelse return null;
            var packed_idx: usize = 0;
            var oct: u4 = 0;
            while (oct < 8) : (oct += 1) {
                const bit = @as(u8, 1) << @as(u3, @intCast(oct));
                if ((node.valid_mask & bit) != 0) {
                    cand.children[oct] = self.compressRec(&src_children[packed_idx]) orelse return null;
                    packed_idx += 1;
                }
            }
        }

        return self.intern(cand);
    }

    pub fn buildFromSvo(self: *DagPool, svo_root: *const svo.SvoNode) ?DagBuildResult {
        self.reset();
        const dag_root = self.compressRec(svo_root) orelse return null;
        return .{
            .root = dag_root,
            .unique_nodes = self.used,
            .svo_nodes_visited = self.visited,
            .dedup_merges = self.merges,
            .level_unique_counts = self.level_unique_counts,
        };
    }
};

/// Lookup voxel occupancy and attributes directly in the 64-bit pointer-linked SVDAG.
pub fn lookupVoxel(root: *const DagNode, x: u32, y: u32, z: u32) ?*const DagNode {
    const code = morton.encode3D(x, y, z);
    var cur: *const DagNode = root;
    var level: u5 = 0;
    while (level < morton.MAX_DEPTH) : (level += 1) {
        const oct = morton.octantAtLevel(code, level);
        cur = cur.children[oct] orelse return null;
    }
    return cur;
}
