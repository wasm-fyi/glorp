const std = @import("std");
const types = @import("types.zig");
const graph_mod = @import("graph_csr.zig");
const synth_mod = @import("synth_ledger.zig");
const det_mod = @import("detectors.zig");

const TemporalMultigraph = graph_mod.TemporalMultigraph;
const DetectorWorkspace = det_mod.DetectorWorkspace;

var g_graph: TemporalMultigraph = undefined;
var g_ws: DetectorWorkspace = undefined;

export fn benchmark() callconv(.c) u64 {
    g_graph.reset();
    g_ws.reset();

    synth_mod.populateFinancialLedger(&g_graph);
    g_graph.buildCsr();

    const summary = det_mod.runAllDetectors(&g_graph, &g_ws);

    var final_words: [9]u64 = .{
        g_graph.edge_count,
        summary.smurf_in_alerts,
        summary.smurf_out_alerts,
        summary.gather_scatter_alerts,
        summary.peel_chains_detected,
        summary.max_peel_hops,
        summary.cycles_detected,
        summary.flagged_accounts,
        summary.top_risk_hash,
    };

    var out: [32]u8 = undefined;
    std.crypto.hash.Blake3.hash(std.mem.asBytes(&final_words), &out, .{});
    return std.mem.readInt(u64, out[0..8], .little);
}
