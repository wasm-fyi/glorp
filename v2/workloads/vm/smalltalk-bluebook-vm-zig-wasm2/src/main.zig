const std = @import("std");
const oop = @import("oop.zig");
const classes = @import("classes.zig");
const vm_mod = @import("vm.zig");
const comp = @import("compiler.zig");

const Oop = oop.Oop;
const MethodBuilder = comp.MethodBuilder;

var g_mem: oop.ObjectMemory = undefined;
var g_img: classes.Image = undefined;
var g_vm: vm_mod.VM = undefined;

fn fnv64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

export fn benchmark() u64 {
    g_mem.init();
    g_img.bootstrap(&g_mem) catch return 0xDEAD000800000001;
    comp.installStandardMethods(&g_img) catch return 0xDEAD000800000002;
    g_vm = vm_mod.VM.init(&g_img);
    g_vm.mcache.reset();

    var chk: u64 = 14695981039346656037;

    // Scenario 1: SmallInteger factorial, fib, gcd driver method
    {
        var mb = MethodBuilder.init(&g_img, 0, 1);
        mb.emitPushLit(oop.intOop(10));
        mb.emitSend("factorial", 0) catch return 0xDEAD000800000003;
        mb.emitPushLit(oop.intOop(16));
        mb.emitSend("fib", 0) catch return 0xDEAD000800000004;
        mb.emitSendSpec(0); // + -> 3628800 + 987 = 3629787
        mb.emitPushLit(oop.intOop(1071));
        mb.emitPushLit(oop.intOop(462));
        mb.emitSend("gcd:", 1) catch return 0xDEAD000800000005; // 21
        mb.emitSendSpec(0); // + -> 3629808
        mb.emit(124);
        const m = mb.build() catch return 0xDEAD000800000006;
        const r = g_vm.runMethod(m, oop.NIL_OOP, &[_]Oop{}, 500000) catch return 0xDEAD000800000007;
        if (!oop.isInt(r) or oop.oopInt(r) != 3629808) return 0xDEAD000800000008;
        chk = fnv64(chk, @intCast(oop.oopInt(r)));
    }

    // Scenario 2: Point & Rectangle geometry pipeline (64 rectangles, area + intersects + containsPoint)
    {
        var mb = MethodBuilder.init(&g_img, 0, 5); // t0=i, t1=sum, t2=r1, t3=r2, t4=pt
        mb.emit(117); // 0
        mb.emitStorePopTemp(1); // sum := 0
        mb.emit(118); // 1
        mb.emitStorePopTemp(0); // i := 1
        const top = mb.len;
        mb.emitPushTemp(0);
        mb.emitPushLit(oop.intOop(48));
        mb.emitSendSpec(4); // <= 48
        const jend = mb.emitJumpFwdPlaceholder(true);

        // r1 := Rectangle new origin: (i @ (i * 2)) corner: ((i + 10) @ (i * 2 + 12))
        mb.emitPushLit(g_img.cls_rectangle);
        mb.emitSendSpec(28); // new
        mb.emitPushTemp(0);
        mb.emitPushTemp(0); mb.emit(119); mb.emitSendSpec(8);
        mb.emitSendSpec(11); // @
        mb.emitPushTemp(0); mb.emitPushLit(oop.intOop(10)); mb.emitSendSpec(0);
        mb.emitPushTemp(0); mb.emit(119); mb.emitSendSpec(8); mb.emitPushLit(oop.intOop(12)); mb.emitSendSpec(0);
        mb.emitSendSpec(11); // @
        mb.emitSend("origin:corner:", 2) catch return 0xDEAD000800000009;
        mb.emitStorePopTemp(2);

        // r2 := Rectangle new origin: ((i + 5) @ (i * 2 + 4)) corner: ((i + 20) @ (i * 2 + 20))
        mb.emitPushLit(g_img.cls_rectangle);
        mb.emitSendSpec(28);
        mb.emitPushTemp(0); mb.emitPushLit(oop.intOop(5)); mb.emitSendSpec(0);
        mb.emitPushTemp(0); mb.emit(119); mb.emitSendSpec(8); mb.emitPushLit(oop.intOop(4)); mb.emitSendSpec(0);
        mb.emitSendSpec(11);
        mb.emitPushTemp(0); mb.emitPushLit(oop.intOop(20)); mb.emitSendSpec(0);
        mb.emitPushTemp(0); mb.emit(119); mb.emitSendSpec(8); mb.emitPushLit(oop.intOop(20)); mb.emitSendSpec(0);
        mb.emitSendSpec(11);
        mb.emitSend("origin:corner:", 2) catch return 0xDEAD00080000000A;
        mb.emitStorePopTemp(3);

        // pt := (i + 7) @ (i * 2 + 6)
        mb.emitPushTemp(0); mb.emitPushLit(oop.intOop(7)); mb.emitSendSpec(0);
        mb.emitPushTemp(0); mb.emit(119); mb.emitSendSpec(8); mb.emitPushLit(oop.intOop(6)); mb.emitSendSpec(0);
        mb.emitSendSpec(11);
        mb.emitStorePopTemp(4);

        // if (r1 intersects: r2) and (r1 containsPoint: pt) -> sum += r1 area + r2 area
        mb.emitPushTemp(2);
        mb.emitPushTemp(3);
        mb.emitSend("intersects:", 1) catch return 0xDEAD00080000000B;
        const jskip = mb.emitJumpFwdPlaceholder(true);
        mb.emitPushTemp(2);
        mb.emitPushTemp(4);
        mb.emitSend("containsPoint:", 1) catch return 0xDEAD00080000000C;
        const jskip2 = mb.emitJumpFwdPlaceholder(true);
        mb.emitPushTemp(1);
        mb.emitPushTemp(2); mb.emitSend("area", 0) catch return 0xDEAD00080000000D;
        mb.emitPushTemp(3); mb.emitSend("area", 0) catch return 0xDEAD00080000000E;
        mb.emitSendSpec(0);
        mb.emitSendSpec(0);
        mb.emitStorePopTemp(1);
        mb.patchJumpHere(jskip);
        mb.patchJumpHere(jskip2);

        mb.emitPushTemp(0); mb.emit(118); mb.emitSendSpec(0);
        mb.emitStorePopTemp(0);
        mb.emitJumpBack(top);
        mb.patchJumpHere(jend);
        mb.emitPushTemp(1);
        mb.emit(124);

        const m = mb.build() catch return 0xDEAD00080000000F;
        const r = g_vm.runMethod(m, oop.NIL_OOP, &[_]Oop{}, 500000) catch return 0xDEAD000800000010;
        // Each iteration: r1 area = 10*12=120, r2 area = 15*16=240, sum = 360 * 48 = 17280
        if (!oop.isInt(r) or oop.oopInt(r) != 17280) return 0xDEAD000800000011;
        chk = fnv64(chk, @intCast(oop.oopInt(r)));
    }

    // Scenario 3: Array detect:ifNone: with BlockContext & non-local ^ return + do: summation
    {
        const arr = g_mem.allocWords(g_img.cls_array, 12, false) catch return 0xDEAD000800000012;
        for (0..12) |k| {
            g_mem.storePointer(arr, k, oop.intOop(@intCast((k + 1) * 7)));
        }
        var mb = MethodBuilder.init(&g_img, 1, 0); // temp0 = arr
        mb.emitPushTemp(0);
        // Block 1: [:x | x > 45]
        mb.emit(112);
        mb.emit(118);
        mb.emitSendSpec(24); // blockCopy: 1
        const jb1 = mb.emitJumpFwdPlaceholder(false);
        mb.emitPushTemp(0);
        mb.emitPushLit(oop.intOop(45));
        mb.emitSendSpec(3); // >
        mb.emit(125);
        mb.patchJumpHere(jb1);
        // Block 2 (ifNone): [-1]
        mb.emit(112);
        mb.emit(117);
        mb.emitSendSpec(24); // blockCopy: 0
        const jb2 = mb.emitJumpFwdPlaceholder(false);
        mb.emit(116);
        mb.emit(125);
        mb.patchJumpHere(jb2);
        mb.emitSend("detect:ifNone:", 2) catch return 0xDEAD000800000013;
        mb.emit(124);

        const m = mb.build() catch return 0xDEAD000800000014;
        const r = g_vm.runMethod(m, oop.NIL_OOP, &[_]Oop{arr}, 100000) catch return 0xDEAD000800000015;
        // First multiple of 7 > 45 is 49!
        if (!oop.isInt(r) or oop.oopInt(r) != 49 or g_vm.non_local_returns == 0) return 0xDEAD000800000016;
        chk = fnv64(chk, @intCast(oop.oopInt(r)));
        chk = fnv64(chk, g_vm.non_local_returns);
    }

    // Scenario 4: ProxyObject doesNotUnderstand: forwarding + explicit GC sweep check
    {
        var mb = MethodBuilder.init(&g_img, 0, 2); // temp0=proxy, temp1=acc
        mb.emitPushLit(g_img.cls_proxy);
        mb.emitSendSpec(28); // new
        mb.emitStorePopTemp(0);
        mb.emitPushTemp(0);
        mb.emitPushLit(oop.intOop(10)); // target = 10 -> fib = 55
        mb.emitSend("target:", 1) catch return 0xDEAD000800000017;
        mb.emit(135);
        mb.emitPushTemp(0);
        mb.emitPushLit(oop.intOop(7));
        mb.emitSend("computeMagic:", 1) catch return 0xDEAD000800000018; // triggers DNU: 10 fib + 7*3 = 55 + 21 = 76
        mb.emitStorePopTemp(1);
        mb.emitPushTemp(1);
        mb.emitPushTemp(0);
        mb.emitSend("dnuCount", 0) catch return 0xDEAD000800000019; // 1
        mb.emitSendSpec(0); // 76 + 1 = 77
        mb.emit(124);

        const m = mb.build() catch return 0xDEAD00080000001A;
        const r = g_vm.runMethod(m, oop.NIL_OOP, &[_]Oop{}, 100000) catch return 0xDEAD00080000001B;
        if (!oop.isInt(r) or oop.oopInt(r) != 77 or g_vm.mcache.dnu_fallbacks == 0) return 0xDEAD00080000001C;
        chk = fnv64(chk, @intCast(oop.oopInt(r)));
    }

    // Force a final full GC with no temporary roots and verify dead frames were reclaimed
    g_mem.collectGarbage(&[_]Oop{});
    if (g_mem.total_freed == 0 or g_vm.mcache.hits == 0 or g_vm.mcache.misses == 0) {
        return 0xDEAD00080000001D;
    }

    chk = fnv64(chk, g_vm.steps);
    chk = fnv64(chk, g_vm.sends);
    chk = fnv64(chk, g_vm.mcache.hits);
    chk = fnv64(chk, g_vm.mcache.misses);
    chk = fnv64(chk, g_vm.mcache.dnu_fallbacks);
    chk = fnv64(chk, g_mem.total_allocs);
    chk = fnv64(chk, g_mem.total_freed);
    chk = fnv64(chk, g_mem.gc_runs);

    return chk;
}
