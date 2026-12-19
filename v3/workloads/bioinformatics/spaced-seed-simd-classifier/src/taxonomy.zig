//! Hierarchical viral/bacterial taxonomy tree with O(depth) LCA and reference genome synthesizer.

const std = @import("std");

pub const NUM_TAXONS: usize = 27;
pub const NUM_SPECIES: usize = 18;
pub const GENOME_LEN: usize = 1600;

pub const TaxonNode = struct {
    id: u16,
    parent: u16,
    depth: u8,
    rank: u8, // 0=root, 1=superkingdom, 2=genus, 3=species
};

pub const TaxonomyTree = struct {
    nodes: [NUM_TAXONS]TaxonNode,
    genomes: [NUM_SPECIES][]u8, // 2-bit encoded bases 0..3
    species_tax_ids: [NUM_SPECIES]u16,

    pub fn lca(self: *const TaxonomyTree, a_in: u16, b_in: u16) u16 {
        if (a_in == 0) return b_in;
        if (b_in == 0) return a_in;
        var a = a_in;
        var b = b_in;
        while (self.nodes[a].depth > self.nodes[b].depth) {
            a = self.nodes[a].parent;
        }
        while (self.nodes[b].depth > self.nodes[a].depth) {
            b = self.nodes[b].parent;
        }
        while (a != b) {
            a = self.nodes[a].parent;
            b = self.nodes[b].parent;
        }
        return a;
    }

    pub fn isAncestor(self: *const TaxonomyTree, anc: u16, desc_in: u16) bool {
        var cur = desc_in;
        while (true) {
            if (cur == anc) return true;
            if (cur == 1) return anc == 1;
            cur = self.nodes[cur].parent;
        }
    }
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub fn buildTaxonomyAndGenomes(alloc: std.mem.Allocator, seed: u64) !TaxonomyTree {
    var tree: TaxonomyTree = undefined;

    // Taxon 0 unused sentinel; 1 = Root
    tree.nodes[0] = .{ .id = 0, .parent = 0, .depth = 0, .rank = 0 };
    tree.nodes[1] = .{ .id = 1, .parent = 1, .depth = 0, .rank = 0 };
    // Superkingdoms: 2 = Bacteria, 3 = Viruses
    tree.nodes[2] = .{ .id = 2, .parent = 1, .depth = 1, .rank = 1 };
    tree.nodes[3] = .{ .id = 3, .parent = 1, .depth = 1, .rank = 1 };
    // Genera: 4,5,6 under Bacteria; 7,8 under Viruses
    tree.nodes[4] = .{ .id = 4, .parent = 2, .depth = 2, .rank = 2 };
    tree.nodes[5] = .{ .id = 5, .parent = 2, .depth = 2, .rank = 2 };
    tree.nodes[6] = .{ .id = 6, .parent = 2, .depth = 2, .rank = 2 };
    tree.nodes[7] = .{ .id = 7, .parent = 3, .depth = 2, .rank = 2 };
    tree.nodes[8] = .{ .id = 8, .parent = 3, .depth = 2, .rank = 2 };

    // 18 species: ids 9..26
    const genus_map = [NUM_SPECIES]u16{
        4, 4, 4, 4,
        5, 5, 5, 5,
        6, 6, 6,
        7, 7, 7, 7,
        8, 8, 8,
    };

    var rng = seed;
    // Shared conserved anchor templates per genus (first 320 bp homologous across genus!)
    var genus_anchor: [5][320]u8 = undefined;
    for (0..5) |g| {
        for (0..320) |p| {
            genus_anchor[g][p] = @intCast(splitmix64(&rng) & 3);
        }
    }

    for (0..NUM_SPECIES) |s| {
        const tid: u16 = @intCast(9 + s);
        const par = genus_map[s];
        tree.nodes[tid] = .{ .id = tid, .parent = par, .depth = 3, .rank = 3 };
        tree.species_tax_ids[s] = tid;

        const seq = try alloc.alloc(u8, GENOME_LEN);
        const g_idx = par - 4;
        for (0..GENOME_LEN) |p| {
            if (p < 320) {
                // Conserved genus core with 6% species divergence (exercises LCA!)
                const base = genus_anchor[g_idx][p];
                if ((splitmix64(&rng) % 100) < 6) {
                    seq[p] = @intCast((base + 1 + (splitmix64(&rng) % 3)) & 3);
                } else {
                    seq[p] = base;
                }
            } else {
                // Species-specific genomic region with GC% signature
                const gc_bias: u64 = if ((s & 1) == 0) 58 else 42;
                const r = splitmix64(&rng) % 100;
                if (r < gc_bias / 2) {
                    seq[p] = 1; // C
                } else if (r < gc_bias) {
                    seq[p] = 2; // G
                } else if (r < gc_bias + (100 - gc_bias) / 2) {
                    seq[p] = 0; // A
                } else {
                    seq[p] = 3; // T
                }
            }
        }
        tree.genomes[s] = seq;
    }

    return tree;
}
