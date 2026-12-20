const admm = @import("admm.zig");
const problems = @import("problems.zig");

var g_ws: admm.OsqpWorkspace = undefined;
var g_pb: problems.ProblemBuilder = undefined;
var g_res: admm.OsqpResult = undefined;

export fn benchmark() u64 {
    return problems.runSuite(&g_ws, &g_pb, &g_res);
}
