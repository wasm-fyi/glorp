const std = @import("std");

pub const EdgePolicyContext = struct {
    num_vertices: u64,
    src_deg: u32,
    dst_deg: u32,
    edge_ordinal: u64,
};

pub const EdgeWeightFn = *const fn (ctx: *const EdgePolicyContext, raw_w: u32) u32;

pub const BfsVisitState = struct {
    visited_count: u64,
    weighted_depth_sum: u64,
    parity_xor: u64,
    hub_hits: u64,
    max_depth: u32,
};

pub const BfsVisitorFn = *const fn (state: *BfsVisitState, vertex: u32, depth: u32, deg: u32) void;

pub const RankBlendFn = *const fn (old_rank: u64, new_rank: u64, teleport: u64, damp_q16: u32) u64;

// --- Edge Weight Policies (dispatched via wasm64 table64) ---

fn weightDirect(ctx: *const EdgePolicyContext, raw_w: u32) u32 {
    _ = ctx;
    return (raw_w & 0xFF) + 1;
}

fn weightHubBoost(ctx: *const EdgePolicyContext, raw_w: u32) u32 {
    const base: u64 = (raw_w & 0x7F) + 4;
    const boost: u64 = @min(ctx.dst_deg, 32);
    return @intCast(base + (boost * 3));
}

fn weightInverseSource(ctx: *const EdgePolicyContext, raw_w: u32) u32 {
    const base: u64 = ((raw_w & 0xFF) + 8) << 4;
    const denom: u64 = @max(ctx.src_deg, 1);
    return @intCast(@max(base / denom, 1));
}

fn weightCommunityBridge(ctx: *const EdgePolicyContext, raw_w: u32) u32 {
    const mod_mask: u64 = (ctx.edge_ordinal ^ ctx.num_vertices) & 7;
    return ((raw_w & 0x3F) + 2) * @as(u32, @intCast(mod_mask + 1));
}

pub const EDGE_POLICIES = [4]EdgeWeightFn{
    &weightDirect,
    &weightHubBoost,
    &weightInverseSource,
    &weightCommunityBridge,
};

// --- BFS Visitor Policies (dispatched via wasm64 table64) ---

fn visitAccumulate(state: *BfsVisitState, vertex: u32, depth: u32, deg: u32) void {
    state.visited_count += 1;
    state.weighted_depth_sum +%= @as(u64, depth) * (@as(u64, deg) + 1);
    state.parity_xor ^= (@as(u64, vertex) << 17) ^ (@as(u64, depth) * 0x9e3779b97f4a7c15);
    if (depth > state.max_depth) state.max_depth = depth;
}

fn visitHubTracker(state: *BfsVisitState, vertex: u32, depth: u32, deg: u32) void {
    state.visited_count += 1;
    if (deg >= 12) {
        state.hub_hits += 1;
        state.weighted_depth_sum +%= @as(u64, vertex) ^ (@as(u64, deg) * @as(u64, depth + 1));
    }
    if (depth > state.max_depth) state.max_depth = depth;
}

fn visitParityFold(state: *BfsVisitState, vertex: u32, depth: u32, deg: u32) void {
    state.visited_count += 1;
    const mix = (@as(u64, vertex) *% 0xbf58476d1ce4e5b9) ^ (@as(u64, deg) +% @as(u64, depth));
    state.parity_xor = std.math.rotl(u64, state.parity_xor ^ mix, 11);
    if (depth > state.max_depth) state.max_depth = depth;
}

pub const BFS_VISITORS = [3]BfsVisitorFn{
    &visitAccumulate,
    &visitHubTracker,
    &visitParityFold,
};

// --- PageRank Update Policies (dispatched via wasm64 table64) ---

fn rankStandardDamp(old_rank: u64, incoming_q32: u64, teleport_q32: u64, damp_q16: u32) u64 {
    _ = old_rank;
    const d: u128 = damp_q16;
    const contrib: u64 = @intCast((@as(u128, incoming_q32) * d) >> 16);
    return contrib + teleport_q32;
}

fn rankHeavyLazy(old_rank: u64, incoming_q32: u64, teleport_q32: u64, damp_q16: u32) u64 {
    // Lazy random walk: 50% stay at current vertex, 50% follow damped transition
    const d: u128 = damp_q16;
    const contrib: u64 = @intCast((@as(u128, incoming_q32) * d) >> 16);
    const step = contrib + teleport_q32;
    return (old_rank >> 1) + (step >> 1);
}

fn rankMomentumRelax(old_rank: u64, incoming_q32: u64, teleport_q32: u64, damp_q16: u32) u64 {
    // Over-relaxed Gauss-style blend (0.75 * new + 0.25 * old)
    const d: u128 = damp_q16;
    const contrib: u64 = @intCast((@as(u128, incoming_q32) * d) >> 16);
    const step = contrib + teleport_q32;
    return ((step * 3) >> 2) + (old_rank >> 2);
}

pub const RANK_BLENDS = [3]RankBlendFn{
    &rankStandardDamp,
    &rankHeavyLazy,
    &rankMomentumRelax,
};

pub inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}
