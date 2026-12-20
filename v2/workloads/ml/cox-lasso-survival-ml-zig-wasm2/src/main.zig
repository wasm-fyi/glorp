const std = @import("std");
const cox_math = @import("cox_math.zig");
const data_gen = @import("data_gen.zig");
const coxnet = @import("coxnet.zig");
const eval = @import("eval.zig");

var g_heap_buf: [512 * 1024]u8 = undefined;

fn runScenario(
    alloc: std.mem.Allocator,
    train_spec: data_gen.SimSpec,
    val_spec: data_gen.SimSpec,
    n_lambdas: usize,
    lambda_ratio: f64,
    hasher: *std.hash.XxHash64,
) !u64 {
    const train = try data_gen.generateSurvivalCohort(alloc, train_spec);
    const val = try data_gen.generateSurvivalCohort(alloc, val_spec);
    var ws = try coxnet.CoxWorkspace.init(alloc, train.n, train.p);
    const val_eta = try alloc.alloc(f64, val.n);

    ws.zeroBeta();
    const lmax = coxnet.computeLambdaMax(&train, &ws);
    if (!(lmax > 0.01 and lmax < 5.0)) return 1;

    // 1. At lambda = lambda_max, exact solution must be all zeros
    const res_max = coxnet.fitSingleLambda(&train, &ws, lmax * (1.0 + 1e-6), 20, 1e-6);
    if (res_max.nnz != 0) return 2;

    // 2. Trace regularization path from lambda_max down to lambda_min
    const lmin = lmax * lambda_ratio;
    const log_step = (@log(lmin) - @log(lmax)) / @as(f64, @floatFromInt(n_lambdas - 1));

    var best_c_index: f64 = 0.0;
    var prev_nll: f64 = 1e9;
    for (0..n_lambdas) |k| {
        const lam = lmax * @exp(log_step * @as(f64, @floatFromInt(k)));
        const step = coxnet.fitSingleLambda(&train, &ws, lam, 60, 1e-5);
        if (step.kkt_max_violation > 1e-3) return 300 + k;
        // Smaller lambda should allow lower (or equal) unpenalized negative log-likelihood
        if (k > 0 and step.neg_log_lik > prev_nll + 1e-4) return 400 + k;
        prev_nll = step.neg_log_lik;

        const c_idx = eval.concordanceIndex(&val, ws.beta, val_eta);
        if (c_idx > best_c_index) best_c_index = c_idx;

        const nnz_u64: u64 = @intCast(step.nnz);
        const out_u64: u64 = @intCast(step.outer_iters);
        hasher.update(std.mem.asBytes(&nnz_u64));
        hasher.update(std.mem.asBytes(&out_u64));
        eval.quantizeHashF64(hasher, step.neg_log_lik, 1e6);
        eval.quantizeHashF64(hasher, c_idx, 1e6);
        for (ws.beta) |b| {
            eval.quantizeHashF64(hasher, b, 1e5);
        }
    }

    if (best_c_index < 0.72) return 5;
    return 0;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();
    var hasher = std.hash.XxHash64.init(0x9e3779b97f4a7c15);

    const beta1 = [_]f64{
        0.95,  -0.80, 0.0,   0.0,  0.75, 0.0,  -0.65, 0.0,
        0.0,   0.55,  0.0,   0.0,  0.0,  0.0,  0.0,   0.0,
        0.0,   0.0,   0.0,   0.0,  0.0,  0.0,  0.0,   0.0,
    };
    const rc1 = runScenario(
        alloc,
        .{
            .n = 180,
            .p = 24,
            .seed = 0xC0C5_1A55_0001_0001,
            .rho = 0.35,
            .baseline_scale = 0.12,
            .weibull_shape = 1.4,
            .censor_rate = 0.06,
            .tie_grid = 0.0,
            .true_beta = &beta1,
        },
        .{
            .n = 96,
            .p = 24,
            .seed = 0xC0C5_1A55_0001_0002,
            .rho = 0.35,
            .baseline_scale = 0.12,
            .weibull_shape = 1.4,
            .censor_rate = 0.06,
            .tie_grid = 0.0,
            .true_beta = &beta1,
        },
        14,
        0.06,
        &hasher,
    ) catch return 0xDEAD_0001;
    if (rc1 != 0) return 0xDEAD_1000 +% rc1;

    fba.reset();

    // Scenario 2: Breslow tied event times + moderate censoring + correlated features
    const beta2 = [_]f64{
        1.10,  0.0,   0.85,  0.0,  0.0,  -0.95, 0.0,   0.0,
        0.75,  0.0,   0.0,   0.0,  -0.80, 0.0,  0.0,   0.0,
    };
    const rc2 = runScenario(
        alloc,
        .{
            .n = 160,
            .p = 16,
            .seed = 0xC0C5_1A55_0002_0001,
            .rho = 0.40,
            .baseline_scale = 0.14,
            .weibull_shape = 1.2,
            .censor_rate = 0.08,
            .tie_grid = 0.10,
            .true_beta = &beta2,
        },
        .{
            .n = 80,
            .p = 16,
            .seed = 0xC0C5_1A55_0002_0002,
            .rho = 0.40,
            .baseline_scale = 0.14,
            .weibull_shape = 1.2,
            .censor_rate = 0.08,
            .tie_grid = 0.10,
            .true_beta = &beta2,
        },
        12,
        0.08,
        &hasher,
    ) catch return 0xDEAD_0003;
    if (rc2 != 0) return 0xDEAD_2000 +% rc2;

    return hasher.final();
}
