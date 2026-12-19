const pde = @import("chemotaxis.zig");

export fn benchmark() u64 {
    pde.init(&pde.sim);
    var s: usize = 0;
    while (s < pde.STEPS) : (s += 1) {
        pde.step(&pde.sim);
    }
    return pde.hashState(&pde.sim);
}
