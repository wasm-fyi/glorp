const W: usize = 32;
const H: usize = 32;
const CELLS: usize = W * H;

var grid: [CELLS]i32 = undefined;
var next_grid: [CELLS]i32 = undefined;

export fn benchmark() u32 {
    // Initialize 32x32 grid with Dirichlet boundary sources.
    for (0..H) |y| {
        for (0..W) |x| {
            var val: i32 = 0;
            if (y == 0) {
                val = 65536; // Hot top edge
            } else if (y == H - 1) {
                val = 16384; // Warm bottom edge
            } else if (x == 0 or x == W - 1) {
                val = @intCast(8192 + y * 1024);
            }
            grid[y * W + x] = val;
            next_grid[y * W + x] = val;
        }
    }

    // 48 Jacobi five-point stencil thermal diffusion iterations.
    for (0..48) |_| {
        for (1..H - 1) |y| {
            const row = y * W;
            for (1..W - 1) |x| {
                const idx = row + x;
                const center = grid[idx];
                const neighbors = grid[idx - 1] + grid[idx + 1] + grid[idx - W] + grid[idx + W];
                // Weighted Jacobi update: 0.5 * center + 0.5 * avg(4 neighbors)
                next_grid[idx] = (center >> 1) + (neighbors >> 3);
            }
        }
        // Maintain an internal heat sink at (16, 16).
        next_grid[16 * W + 16] = 4096;
        @memcpy(grid[0..CELLS], next_grid[0..CELLS]);
    }

    var hash: u32 = 0x811c9dc5;
    for (0..CELLS) |i| {
        hash = (hash *% 16777619) ^ @as(u32, @bitCast(grid[i]));
    }
    return hash;
}
