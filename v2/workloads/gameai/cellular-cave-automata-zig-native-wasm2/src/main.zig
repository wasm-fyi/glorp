const W: usize = 48;
const H: usize = 48;
const CELLS: usize = W * H;

var grid: [CELLS]u8 = undefined;
var next_grid: [CELLS]u8 = undefined;
var visited: [CELLS]u8 = undefined;
var queue: [CELLS]u16 = undefined;

export fn benchmark() u32 {
    var rng: u32 = 0xcafebabe;
    // Seed cavern map with ~45% walls and solid outer border.
    for (0..H) |y| {
        for (0..W) |x| {
            rng = rng *% 1664525 +% 1013904223;
            const border = (x == 0 or y == 0 or x == W - 1 or y == H - 1);
            grid[y * W + x] = if (border or ((rng >> 24) < 115)) 1 else 0;
        }
    }

    // 6 smoothing passes using B5678/S45678 rule.
    for (0..6) |_| {
        for (0..H) |y| {
            for (0..W) |x| {
                const idx = y * W + x;
                if (x == 0 or y == 0 or x == W - 1 or y == H - 1) {
                    next_grid[idx] = 1;
                    continue;
                }
                const n: u8 =
                    grid[idx - W - 1] + grid[idx - W] + grid[idx - W + 1] +
                    grid[idx - 1] + grid[idx + 1] +
                    grid[idx + W - 1] + grid[idx + W] + grid[idx + W + 1];
                if (grid[idx] == 1) {
                    next_grid[idx] = if (n >= 4) 1 else 0;
                } else {
                    next_grid[idx] = if (n >= 5) 1 else 0;
                }
            }
        }
        @memcpy(grid[0..CELLS], next_grid[0..CELLS]);
    }

    // Flood-fill open floor rooms and count rooms + largest room size.
    for (0..CELLS) |i| visited[i] = 0;
    var rooms: u32 = 0;
    var largest: u32 = 0;
    var room_hash: u32 = 0x811c9dc5;

    for (0..CELLS) |start| {
        if (grid[start] != 0 or visited[start] != 0) continue;
        rooms += 1;
        var head: usize = 0;
        var tail: usize = 0;
        queue[tail] = @intCast(start);
        tail += 1;
        visited[start] = 1;

        while (head < tail) {
            const cur: usize = queue[head];
            head += 1;
            const cx = cur % W;
            const cy = cur / W;
            const nbrs = [4]usize{
                if (cx + 1 < W) cur + 1 else cur,
                if (cx > 0) cur - 1 else cur,
                if (cy + 1 < H) cur + W else cur,
                if (cy > 0) cur - W else cur,
            };
            for (nbrs) |nb| {
                if (grid[nb] == 0 and visited[nb] == 0) {
                    visited[nb] = 1;
                    queue[tail] = @intCast(nb);
                    tail += 1;
                }
            }
        }

        const sz: u32 = @intCast(tail);
        if (sz > largest) largest = sz;
        room_hash = (room_hash *% 16777619) ^ sz;
    }

    return room_hash ^ (rooms *% 65521) ^ (largest *% 257);
}
