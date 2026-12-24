const W: usize = 32;
const H: usize = 32;
const CELLS: usize = W * H;
const INF: u16 = 60000;

var walls: [CELLS]u8 = undefined;
var walls_copy: [CELLS]u8 = undefined;
var g_score: [CELLS]u16 = undefined;
var closed: [CELLS]u8 = undefined;
var heap_node: [CELLS]u16 = undefined;
var heap_f: [CELLS]u16 = undefined;

fn manhattan(a: usize, b: usize) u16 {
    const ax: i32 = @intCast(a & 31);
    const ay: i32 = @intCast(a >> 5);
    const bx: i32 = @intCast(b & 31);
    const by: i32 = @intCast(b >> 5);
    const dx = if (ax > bx) ax - bx else bx - ax;
    const dy = if (ay > by) ay - by else by - ay;
    return @intCast(dx + dy);
}

fn astar(start: usize, goal: usize) u16 {
    for (0..CELLS) |i| {
        g_score[i] = INF;
        closed[i] = 0;
    }
    var heap_len: usize = 0;
    g_score[start] = 0;
    heap_node[0] = @intCast(start);
    heap_f[0] = manhattan(start, goal);
    heap_len = 1;

    const dirs = [4]i32{ 1, -1, @intCast(W), -@as(i32, @intCast(W)) };

    while (heap_len > 0) {
        const cur: usize = heap_node[0];
        heap_len -= 1;
        if (heap_len > 0) {
            heap_node[0] = heap_node[heap_len];
            heap_f[0] = heap_f[heap_len];
            var idx: usize = 0;
            while (true) {
                const l = idx * 2 + 1;
                const r = l + 1;
                var sm = idx;
                if (l < heap_len and heap_f[l] < heap_f[sm]) sm = l;
                if (r < heap_len and heap_f[r] < heap_f[sm]) sm = r;
                if (sm == idx) break;
                const tn = heap_node[idx];
                const tf = heap_f[idx];
                heap_node[idx] = heap_node[sm];
                heap_f[idx] = heap_f[sm];
                heap_node[sm] = tn;
                heap_f[sm] = tf;
                idx = sm;
            }
        }
        if (closed[cur] != 0) continue;
        closed[cur] = 1;
        if (cur == goal) return g_score[cur];

        const cx = cur & 31;
        const cy = cur >> 5;
        const ng = g_score[cur] + 1;

        for (0..4) |d| {
            if (d == 0 and cx == W - 1) continue;
            if (d == 1 and cx == 0) continue;
            if (d == 2 and cy == H - 1) continue;
            if (d == 3 and cy == 0) continue;
            const nxt: usize = @intCast(@as(i32, @intCast(cur)) + dirs[d]);
            if (walls[nxt] != 0 or closed[nxt] != 0) continue;
            if (ng < g_score[nxt]) {
                g_score[nxt] = ng;
                if (heap_len < CELLS) {
                    var i = heap_len;
                    heap_len += 1;
                    heap_node[i] = @intCast(nxt);
                    heap_f[i] = ng + manhattan(nxt, goal);
                    while (i > 0) {
                        const p = (i - 1) >> 1;
                        if (heap_f[p] <= heap_f[i]) break;
                        const tn = heap_node[p];
                        const tf = heap_f[p];
                        heap_node[p] = heap_node[i];
                        heap_f[p] = heap_f[i];
                        heap_node[i] = tn;
                        heap_f[i] = tf;
                        i = p;
                    }
                }
            }
        }
    }
    return INF;
}

export fn benchmark() u32 {
    var acc: u32 = 0x811c9dc5;
    var rng: u32 = 0x551234aa;

    for (0..12) |map_id| {
        for (0..CELLS) |i| {
            rng = rng *% 1664525 +% 1013904223;
            const x = i & 31;
            const y = i >> 5;
            // Procedural corridor walls with guaranteed open border lane.
            const blocked = (x > 1 and x < 30 and y > 1 and y < 30) and ((rng >> 24) < 75);
            walls_copy[i] = if (blocked) 1 else 0;
        }
        walls_copy[1 * W + 1] = 0;
        walls_copy[30 * W + 30] = 0;
        @memcpy(walls[0..CELLS], walls_copy[0..CELLS]);

        const dist = astar(1 * W + 1, 30 * W + 30);
        acc = (acc *% 16777619) ^ (@as(u32, dist) +% @as(u32, @intCast(map_id)));
    }
    return acc;
}
