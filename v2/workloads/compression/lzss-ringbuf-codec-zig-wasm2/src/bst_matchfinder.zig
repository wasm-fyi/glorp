pub const N: usize = 4096;
pub const F: usize = 18;
pub const THRESHOLD: usize = 2;
pub const NIL: u16 = N;

pub const BstMatchfinder = struct {
    text_buf: [N + F - 1]u8,
    lson: [N + 1]u16,
    rson: [N + 257]u16,
    dad: [N + 1]u16,
    match_position: usize,
    match_length: usize,

    pub fn reset(self: *BstMatchfinder) void {
        for (0..(N - F)) |i| {
            self.text_buf[i] = ' ';
        }
        for ((N - F)..(N + F - 1)) |i| {
            self.text_buf[i] = 0;
        }
        self.initTree();
        self.match_position = 0;
        self.match_length = 0;
    }

    pub fn initTree(self: *BstMatchfinder) void {
        for ((N + 1)..(N + 257)) |i| {
            self.rson[i] = NIL;
        }
        for (0..N) |i| {
            self.dad[i] = NIL;
        }
        self.lson[N] = NIL;
        self.dad[N] = NIL;
    }

    pub fn insertNode(self: *BstMatchfinder, r: usize) void {
        var cmp: i32 = 1;
        var p: usize = N + 1 + @as(usize, self.text_buf[r]);
        self.rson[r] = NIL;
        self.lson[r] = NIL;
        self.match_length = 0;

        while (true) {
            if (cmp >= 0) {
                if (self.rson[p] != NIL) {
                    p = self.rson[p];
                } else {
                    self.rson[p] = @intCast(r);
                    self.dad[r] = @intCast(p);
                    return;
                }
            } else {
                if (self.lson[p] != NIL) {
                    p = self.lson[p];
                } else {
                    self.lson[p] = @intCast(r);
                    self.dad[r] = @intCast(p);
                    return;
                }
            }

            var i: usize = 1;
            while (i < F) : (i += 1) {
                cmp = @as(i32, self.text_buf[r + i]) - @as(i32, self.text_buf[p + i]);
                if (cmp != 0) break;
            }
            if (i > self.match_length) {
                self.match_position = p;
                self.match_length = i;
                if (self.match_length >= F) break;
            }
        }

        self.dad[r] = self.dad[p];
        self.lson[r] = self.lson[p];
        self.rson[r] = self.rson[p];
        self.dad[self.lson[p]] = @intCast(r);
        self.dad[self.rson[p]] = @intCast(r);
        if (self.rson[self.dad[p]] == p) {
            self.rson[self.dad[p]] = @intCast(r);
        } else {
            self.lson[self.dad[p]] = @intCast(r);
        }
        self.dad[p] = NIL;
    }

    pub fn deleteNode(self: *BstMatchfinder, p: usize) void {
        if (self.dad[p] == NIL) return;

        var q: usize = undefined;
        if (self.rson[p] == NIL) {
            q = self.lson[p];
        } else if (self.lson[p] == NIL) {
            q = self.rson[p];
        } else {
            q = self.lson[p];
            if (self.rson[q] != NIL) {
                while (true) {
                    q = self.rson[q];
                    if (self.rson[q] == NIL) break;
                }
                self.rson[self.dad[q]] = self.lson[q];
                self.dad[self.lson[q]] = self.dad[q];
                self.lson[q] = self.lson[p];
                self.dad[self.lson[p]] = @intCast(q);
            }
            self.rson[q] = self.rson[p];
            self.dad[self.rson[p]] = @intCast(q);
        }

        self.dad[q] = self.dad[p];
        if (self.rson[self.dad[p]] == p) {
            self.rson[self.dad[p]] = @intCast(q);
        } else {
            self.lson[self.dad[p]] = @intCast(q);
        }
        self.dad[p] = NIL;
    }
};
