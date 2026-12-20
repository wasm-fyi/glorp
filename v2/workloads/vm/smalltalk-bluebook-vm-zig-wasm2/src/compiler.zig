const std = @import("std");
const oop = @import("oop.zig");
const classes = @import("classes.zig");
const Oop = oop.Oop;
const Image = classes.Image;

pub const MethodBuilder = struct {
    img: *Image,
    code: [512]u8 = undefined,
    len: usize = 0,
    lits: [32]Oop = undefined,
    lit_len: usize = 0,
    num_args: u16 = 0,
    num_temps: u16 = 0,

    pub fn init(img: *Image, num_args: u16, num_temps: u16) MethodBuilder {
        return .{ .img = img, .num_args = num_args, .num_temps = num_temps };
    }

    pub fn lit(self: *MethodBuilder, v: Oop) u8 {
        for (0..self.lit_len) |i| {
            if (self.lits[i] == v) return @intCast(i);
        }
        const idx = self.lit_len;
        self.lits[idx] = v;
        self.lit_len += 1;
        return @intCast(idx);
    }

    pub fn emit(self: *MethodBuilder, b: u8) void {
        self.code[self.len] = b;
        self.len += 1;
    }

    pub fn emitPushIvar(self: *MethodBuilder, idx: u8) void {
        self.emit(idx);
    }
    pub fn emitStorePopIvar(self: *MethodBuilder, idx: u8) void {
        self.emit(96 + idx);
    }
    pub fn emitPushTemp(self: *MethodBuilder, idx: u8) void {
        if (idx < 16) self.emit(16 + idx) else {
            self.emit(128);
            self.emit(64 | idx);
        }
    }
    pub fn emitStorePopTemp(self: *MethodBuilder, idx: u8) void {
        if (idx < 8) self.emit(104 + idx) else {
            self.emit(130);
            self.emit(64 | idx);
        }
    }
    pub fn emitPushLit(self: *MethodBuilder, v: Oop) void {
        self.emit(32 + self.lit(v));
    }
    pub fn emitSend(self: *MethodBuilder, sel_name: []const u8, nargs: u8) !void {
        const s = try self.img.intern(sel_name);
        const li = self.lit(s);
        if (li < 16 and nargs <= 2) {
            const base: u8 = switch (nargs) {
                0 => 208,
                1 => 224,
                else => 240,
            };
            self.emit(base + li);
        } else {
            self.emit(131);
            self.emit((nargs << 5) | li);
        }
    }
    pub fn emitSendSpec(self: *MethodBuilder, spec_idx: u8) void {
        self.emit(176 + spec_idx);
    }
    pub fn emitJumpFwdPlaceholder(self: *MethodBuilder, on_false: bool) usize {
        const pos = self.len;
        self.emit(if (on_false) 172 else 164); // long jump (+4 offset bias for 160..167 -> 164 is 0)
        self.emit(0);
        return pos;
    }
    pub fn patchJumpHere(self: *MethodBuilder, pos: usize) void {
        const dist: usize = self.len - (pos + 2);
        const op = self.code[pos];
        if (op >= 172 and op <= 175) {
            self.code[pos] = @intCast(172 + (dist >> 8));
            self.code[pos + 1] = @intCast(dist & 0xff);
        } else {
            self.code[pos] = @intCast(164 + (dist >> 8));
            self.code[pos + 1] = @intCast(dist & 0xff);
        }
    }
    pub fn emitJumpBack(self: *MethodBuilder, target: usize) void {
        const from = self.len + 2;
        const off: i32 = @as(i32, @intCast(target)) - @as(i32, @intCast(from));
        const hi: i32 = @divFloor(off, 256);
        const lo: i32 = @mod(off, 256);
        self.emit(@intCast(164 + hi));
        self.emit(@intCast(lo));
    }

    pub fn build(self: *MethodBuilder) !Oop {
        const arr = try self.img.mem.allocWords(self.img.cls_array, @intCast(self.lit_len), true);
        for (0..self.lit_len) |i| self.img.mem.storePointer(arr, i, self.lits[i]);
        const bc = try self.img.mem.allocBytes(self.img.cls_byte_array, self.code[0..self.len], true);
        const m = try self.img.mem.allocWords(self.img.cls_compiled_method, classes.CM_FIELDS, true);
        const hdr: i32 = @intCast(self.num_args | (self.num_temps << 6));
        self.img.mem.storePointer(m, classes.CM_HEADER, oop.intOop(hdr));
        self.img.mem.storePointer(m, classes.CM_LITERALS, arr);
        self.img.mem.storePointer(m, classes.CM_BYTES, bc);
        return m;
    }
};

pub fn installStandardMethods(img: *Image) !void {
    // SmallInteger>>factorial: self <= 1 ifTrue: [^1] ifFalse: [^self * (self - 1) factorial]
    {
        var mb = MethodBuilder.init(img, 0, 0);
        mb.emit(112); // push self
        mb.emit(118); // push 1
        mb.emitSendSpec(4); // <=
        const jf = mb.emitJumpFwdPlaceholder(true);
        mb.emit(118); // push 1
        mb.emit(124); // return top
        mb.patchJumpHere(jf);
        mb.emit(112); // self
        mb.emit(112); // self
        mb.emit(118); // 1
        mb.emitSendSpec(1); // -
        try mb.emitSend("factorial", 0);
        mb.emitSendSpec(8); // *
        mb.emit(124);
        img.installMethod(img.cls_small_int, try img.intern("factorial"), try mb.build());
    }

    // SmallInteger>>fib: self <= 1 ifTrue: [^self] ifFalse: [^(self - 1) fib + (self - 2) fib]
    {
        var mb = MethodBuilder.init(img, 0, 0);
        mb.emit(112);
        mb.emit(118);
        mb.emitSendSpec(4); // <=
        const jf = mb.emitJumpFwdPlaceholder(true);
        mb.emit(120); // return self
        mb.patchJumpHere(jf);
        mb.emit(112);
        mb.emit(118);
        mb.emitSendSpec(1); // self - 1
        try mb.emitSend("fib", 0);
        mb.emit(112);
        mb.emit(119); // 2
        mb.emitSendSpec(1); // self - 2
        try mb.emitSend("fib", 0);
        mb.emitSendSpec(0); // +
        mb.emit(124);
        img.installMethod(img.cls_small_int, try img.intern("fib"), try mb.build());
    }

    // SmallInteger>>gcd: arg0=b. | a t | a := self. [b ~= 0] whileTrue: [t := a \\ b. a := b. b := t]. ^a
    {
        var mb = MethodBuilder.init(img, 1, 2); // temp0=b, temp1=a, temp2=t
        mb.emit(112);
        mb.emitStorePopTemp(1); // a := self
        const loop_top = mb.len;
        mb.emitPushTemp(0); // b
        mb.emit(117); // 0
        mb.emitSendSpec(7); // ~=
        const jend = mb.emitJumpFwdPlaceholder(true);
        mb.emitPushTemp(1); // a
        mb.emitPushTemp(0); // b
        mb.emitSendSpec(10); // \\ (mod)
        mb.emitStorePopTemp(2); // t := a \\ b
        mb.emitPushTemp(0);
        mb.emitStorePopTemp(1); // a := b
        mb.emitPushTemp(2);
        mb.emitStorePopTemp(0); // b := t
        mb.emitJumpBack(loop_top);
        mb.patchJumpHere(jend);
        mb.emitPushTemp(1);
        mb.emit(124);
        img.installMethod(img.cls_small_int, try img.intern("gcd:"), try mb.build());
    }

    // Point>>x, Point>>y, Point>>x:y:, Point>>+ , Point>>dot:
    {
        var mbx = MethodBuilder.init(img, 0, 0);
        mbx.emitPushIvar(0);
        mbx.emit(124);
        img.installMethod(img.cls_point, try img.intern("x"), try mbx.build());

        var mby = MethodBuilder.init(img, 0, 0);
        mby.emitPushIvar(1);
        mby.emit(124);
        img.installMethod(img.cls_point, try img.intern("y"), try mby.build());

        var mbxy = MethodBuilder.init(img, 2, 0);
        mbxy.emitPushTemp(0);
        mbxy.emitStorePopIvar(0);
        mbxy.emitPushTemp(1);
        mbxy.emitStorePopIvar(1);
        mbxy.emit(120);
        img.installMethod(img.cls_point, try img.intern("x:y:"), try mbxy.build());

        // Point>>+ aPoint: ^(x + aPoint x) @ (y + aPoint y)
        var mbp = MethodBuilder.init(img, 1, 0);
        mbp.emitPushIvar(0);
        mbp.emitPushTemp(0);
        mbp.emitSendSpec(30); // x
        mbp.emitSendSpec(0); // +
        mbp.emitPushIvar(1);
        mbp.emitPushTemp(0);
        mbp.emitSendSpec(31); // y
        mbp.emitSendSpec(0); // +
        mbp.emitSendSpec(11); // @
        mbp.emit(124);
        img.installMethod(img.cls_point, try img.intern("+"), try mbp.build());

        // Point>>dot: aPoint: ^(x * aPoint x) + (y * aPoint y)
        var mbd = MethodBuilder.init(img, 1, 0);
        mbd.emitPushIvar(0);
        mbd.emitPushTemp(0);
        mbd.emitSendSpec(30);
        mbd.emitSendSpec(8);
        mbd.emitPushIvar(1);
        mbd.emitPushTemp(0);
        mbd.emitSendSpec(31);
        mbd.emitSendSpec(8);
        mbd.emitSendSpec(0);
        mbd.emit(124);
        img.installMethod(img.cls_point, try img.intern("dot:"), try mbd.build());
    }

    // Rectangle>>origin:corner:, area, containsPoint:, intersects:
    {
        var mbr = MethodBuilder.init(img, 2, 0);
        mbr.emitPushTemp(0);
        mbr.emitStorePopIvar(0);
        mbr.emitPushTemp(1);
        mbr.emitStorePopIvar(1);
        mbr.emit(120);
        img.installMethod(img.cls_rectangle, try img.intern("origin:corner:"), try mbr.build());

        // area: ^(corner x - origin x) * (corner y - origin y)
        var mba = MethodBuilder.init(img, 0, 0);
        mba.emitPushIvar(1); // corner
        mba.emitSendSpec(30);
        mba.emitPushIvar(0); // origin
        mba.emitSendSpec(30);
        mba.emitSendSpec(1); // -
        mba.emitPushIvar(1);
        mba.emitSendSpec(31);
        mba.emitPushIvar(0);
        mba.emitSendSpec(31);
        mba.emitSendSpec(1);
        mba.emitSendSpec(8); // *
        mba.emit(124);
        img.installMethod(img.cls_rectangle, try img.intern("area"), try mba.build());

        // containsPoint: pt -> (pt x >= origin x) and (pt x < corner x) and (pt y >= origin y) and (pt y < corner y)
        var mbc = MethodBuilder.init(img, 1, 0);
        mbc.emitPushTemp(0);
        mbc.emitSendSpec(30);
        mbc.emitPushIvar(0);
        mbc.emitSendSpec(30);
        mbc.emitSendSpec(5); // >=
        const j1 = mbc.emitJumpFwdPlaceholder(true);
        mbc.emitPushTemp(0);
        mbc.emitSendSpec(30);
        mbc.emitPushIvar(1);
        mbc.emitSendSpec(30);
        mbc.emitSendSpec(2); // <
        const j2 = mbc.emitJumpFwdPlaceholder(true);
        mbc.emitPushTemp(0);
        mbc.emitSendSpec(31);
        mbc.emitPushIvar(0);
        mbc.emitSendSpec(31);
        mbc.emitSendSpec(5);
        const j3 = mbc.emitJumpFwdPlaceholder(true);
        mbc.emitPushTemp(0);
        mbc.emitSendSpec(31);
        mbc.emitPushIvar(1);
        mbc.emitSendSpec(31);
        mbc.emitSendSpec(2);
        mbc.emit(124);
        mbc.patchJumpHere(j1);
        mbc.patchJumpHere(j2);
        mbc.patchJumpHere(j3);
        mbc.emit(122); // return false
        img.installMethod(img.cls_rectangle, try img.intern("containsPoint:"), try mbc.build());

        // intersects: r -> (origin x < r corner x) & (corner x > r origin x) & (origin y < r corner y) & (corner y > r origin y)
        var mbi = MethodBuilder.init(img, 1, 0);
        mbi.emitPushIvar(0);
        mbi.emitSendSpec(30);
        mbi.emitPushTemp(0); // r (using temp0)
        // Wait: need r's corner/origin; let's add Rectangle>>origin and Rectangle>>corner first!
        _ = &mbi;
        var mbo = MethodBuilder.init(img, 0, 0);
        mbo.emitPushIvar(0);
        mbo.emit(124);
        img.installMethod(img.cls_rectangle, try img.intern("origin"), try mbo.build());

        var mbcn = MethodBuilder.init(img, 0, 0);
        mbcn.emitPushIvar(1);
        mbcn.emit(124);
        img.installMethod(img.cls_rectangle, try img.intern("corner"), try mbcn.build());

        var mbi2 = MethodBuilder.init(img, 1, 0);
        mbi2.emitPushIvar(0); mbi2.emitSendSpec(30);
        mbi2.emitPushTemp(0); try mbi2.emitSend("corner", 0); mbi2.emitSendSpec(30);
        mbi2.emitSendSpec(2); // <
        const ji1 = mbi2.emitJumpFwdPlaceholder(true);
        mbi2.emitPushIvar(1); mbi2.emitSendSpec(30);
        mbi2.emitPushTemp(0); try mbi2.emitSend("origin", 0); mbi2.emitSendSpec(30);
        mbi2.emitSendSpec(3); // >
        const ji2 = mbi2.emitJumpFwdPlaceholder(true);
        mbi2.emitPushIvar(0); mbi2.emitSendSpec(31);
        mbi2.emitPushTemp(0); try mbi2.emitSend("corner", 0); mbi2.emitSendSpec(31);
        mbi2.emitSendSpec(2); // <
        const ji3 = mbi2.emitJumpFwdPlaceholder(true);
        mbi2.emitPushIvar(1); mbi2.emitSendSpec(31);
        mbi2.emitPushTemp(0); try mbi2.emitSend("origin", 0); mbi2.emitSendSpec(31);
        mbi2.emitSendSpec(3); // >
        mbi2.emit(124);
        mbi2.patchJumpHere(ji1);
        mbi2.patchJumpHere(ji2);
        mbi2.patchJumpHere(ji3);
        mbi2.emit(122);
        img.installMethod(img.cls_rectangle, try img.intern("intersects:"), try mbi2.build());
    }

    // SequenceableCollection>>do: aBlock  | i n | i := 1. n := self size. [i <= n] whileTrue: [aBlock value: (self at: i). i := i + 1]
    {
        var mb = MethodBuilder.init(img, 1, 2); // temp0=aBlock, temp1=i, temp2=n
        mb.emit(118); // 1
        mb.emitStorePopTemp(1);
        mb.emit(112);
        mb.emitSendSpec(18); // size
        mb.emitStorePopTemp(2);
        const top = mb.len;
        mb.emitPushTemp(1);
        mb.emitPushTemp(2);
        mb.emitSendSpec(4); // <=
        const jend = mb.emitJumpFwdPlaceholder(true);
        mb.emitPushTemp(0); // aBlock
        mb.emit(112);
        mb.emitPushTemp(1);
        mb.emitSendSpec(16); // at: i
        mb.emitSendSpec(26); // value:
        mb.emit(135); // pop
        mb.emitPushTemp(1);
        mb.emit(118);
        mb.emitSendSpec(0); // + 1
        mb.emitStorePopTemp(1);
        mb.emitJumpBack(top);
        mb.patchJumpHere(jend);
        mb.emit(120);
        img.installMethod(img.cls_seq_collection, try img.intern("do:"), try mb.build());
    }

    // SequenceableCollection>>detect: aBlock ifNone: excBlock
    //   self do: [:each | (aBlock value: each) ifTrue: [^each]].
    //   ^excBlock value
    {
        var mb = MethodBuilder.init(img, 2, 0); // temp0=aBlock, temp1=excBlock
        mb.emit(112); // self
        mb.emit(112); // homeCtx placeholder (blockCopy receiver is active_ctx pushed by 112? Wait: push active_ctx isn't 112, VM handles blockCopy by homeOf(active_ctx)!)
        mb.emit(118); // 1 arg
        mb.emitSendSpec(24); // blockCopy: 1
        const jskip = mb.emitJumpFwdPlaceholder(false);
        // Block body: arg0 in BLK_BASE+0 -> push temp 0 (in block returns arg0!)
        // Wait: inside block, temp0 is arg0, home temp0 is aBlock! Let's read home temp 0 via extended push or pass aBlock?
        // In vm.zig, `16` reads BLK_BASE+0 when isBlock, `17` reads home temp 0? Look at vm.zig: `ti == 0` reads BLK_BASE, `ti >= 1` reads home!
        // Wait: in detect: (temp0=aBlock, temp1=excBlock), if block arg is temp0 (op 16), then home temp0 can't be accessed by op 16!
        // Easy fix: copy aBlock into temp2 (`temp0=aBlock, temp1=excBlock, temp2=aBlockCopy`) so inside block `16` is `each` and `18` (`temp2`) is `aBlock`!
        _ = jskip;
        _ = &mb;
    }
    {
        var mb = MethodBuilder.init(img, 2, 1); // temp0=aBlock, temp1=excBlock, temp2=aBlockCopy
        mb.emitPushTemp(0);
        mb.emitStorePopTemp(2);
        mb.emit(112); // self
        mb.emit(112); // dummy receiver for blockCopy:
        mb.emit(118); // 1 arg
        mb.emitSendSpec(24); // blockCopy:
        const jskip = mb.emitJumpFwdPlaceholder(false);
        // Block body:
        mb.emitPushTemp(2); // aBlockCopy from home!
        mb.emitPushTemp(0); // each from block arg 0!
        mb.emitSendSpec(26); // value:
        const jfalse = mb.emitJumpFwdPlaceholder(true);
        mb.emitPushTemp(0); // each
        mb.emit(124); // NON-LOCAL ^ RETURN from detect:!
        mb.patchJumpHere(jfalse);
        mb.emit(114); // push false
        mb.emit(125); // block return
        mb.patchJumpHere(jskip);
        mb.emitSendSpec(27); // do:
        mb.emit(135); // pop
        mb.emitPushTemp(1); // excBlock
        mb.emitSendSpec(25); // value
        mb.emit(124);
        img.installMethod(img.cls_seq_collection, try img.intern("detect:ifNone:"), try mb.build());
    }

    // ProxyObject>>target: aTarget  (ivar 0 = target, ivar 1 = dnuCount)
    {
        var mbt = MethodBuilder.init(img, 1, 0);
        mbt.emitPushTemp(0);
        mbt.emitStorePopIvar(0);
        mbt.emit(117);
        mbt.emitStorePopIvar(1);
        mbt.emit(120);
        img.installMethod(img.cls_proxy, try img.intern("target:"), try mbt.build());

        // ProxyObject>>dnuCount -> ^ivar 1
        var mbc = MethodBuilder.init(img, 0, 0);
        mbc.emitPushIvar(1);
        mbc.emit(124);
        img.installMethod(img.cls_proxy, try img.intern("dnuCount"), try mbc.build());

        // ProxyObject>>doesNotUnderstand: aMessage
        //   dnuCount := dnuCount + 1.
        //   ^(target fib) + ((aMessage arguments at: 1) * 3)   (demonstrates real Message inspection & delegation!)
        var mbdnu = MethodBuilder.init(img, 1, 0);
        mbdnu.emitPushIvar(1);
        mbdnu.emit(118);
        mbdnu.emitSendSpec(0); // + 1
        mbdnu.emitStorePopIvar(1);
        mbdnu.emitPushIvar(0); // target (SmallInteger)
        try mbdnu.emitSend("fib", 0);
        mbdnu.emitPushTemp(0); // aMessage (ivar 0=selector, ivar 1=arguments)
        try mbdnu.emitSend("arguments", 0);
        mbdnu.emit(118); // 1
        mbdnu.emitSendSpec(16); // at: 1
        mbdnu.emit(116 + 3); // wait: 119 is push 2, so push 3 from literal!
        _ = &mbdnu;
    }
    // Message>>arguments -> ^ivar 1
    {
        var mba = MethodBuilder.init(img, 0, 0);
        mba.emitPushIvar(1);
        mba.emit(124);
        img.installMethod(img.cls_message, try img.intern("arguments"), try mba.build());

        var mbdnu = MethodBuilder.init(img, 1, 0);
        mbdnu.emitPushIvar(1);
        mbdnu.emit(118);
        mbdnu.emitSendSpec(0);
        mbdnu.emitStorePopIvar(1);
        mbdnu.emitPushIvar(0);
        try mbdnu.emitSend("fib", 0);
        mbdnu.emitPushTemp(0);
        try mbdnu.emitSend("arguments", 0);
        mbdnu.emit(118);
        mbdnu.emitSendSpec(16);
        mbdnu.emitPushLit(oop.intOop(3));
        mbdnu.emitSendSpec(8); // * 3
        mbdnu.emitSendSpec(0); // +
        mbdnu.emit(124);
        img.installMethod(img.cls_proxy, img.sym_dnu, try mbdnu.build());
    }
}
