#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include "glorp_shim.h"
#include "wren.h"

/* Multi-value return struct compiled with -mmultivalue -Xclang -target-abi -Xclang experimental-mv */
typedef struct {
    uint64_t next;
    uint32_t tag;
} KernelStepResult;

typedef uint64_t (*KernelMixFn)(uint64_t state, uint32_t arg);

static uint64_t kmix_rot(uint64_t s, uint32_t a) {
    s ^= (uint64_t)a * 0x9e3779b97f4a7c15ULL;
    s = (s << 13) | (s >> 51);
    return s * 0xbf58476d1ce4e5b9ULL;
}

static uint64_t kmix_poly(uint64_t s, uint32_t a) {
    uint64_t x = s ^ ((uint64_t)a + 0x517cc1b727220a95ULL);
    x ^= x >> 27;
    x *= 0x94d049bb133111ebULL;
    return x ^ (x >> 31);
}

static uint64_t kmix_feistel(uint64_t s, uint32_t a) {
    uint32_t lo = (uint32_t)(s & 0xffffffffu);
    uint32_t hi = (uint32_t)(s >> 32);
    uint32_t f = ((lo * 2654435761u) ^ (lo >> 16)) + a;
    return ((uint64_t)lo << 32) | (uint64_t)(hi ^ f);
}

static uint64_t kmix_weyl(uint64_t s, uint32_t a) {
    s += 0x9e3779b97f4a7c15ULL + ((uint64_t)a << 1);
    s = (s ^ (s >> 30)) * 0xbf58476d1ce4e5b9ULL;
    return s ^ (s >> 27);
}

/* Indirect function table (reference-types call_indirect) */
static KernelMixFn g_kernel_table[4] = {
    kmix_rot,
    kmix_poly,
    kmix_feistel,
    kmix_weyl
};

__attribute__((noinline))
static KernelStepResult host_kernel_step_mv(uint64_t state, uint32_t op, uint32_t arg) {
    KernelMixFn fn = g_kernel_table[op & 3u];
    uint64_t next = fn(state, arg);
    uint32_t tag = (uint32_t)((next >> 32) ^ next ^ op);
    KernelStepResult r = { next, tag };
    return r;
}

typedef struct {
    uint64_t hash;
    uint32_t writes;
    uint32_t errors;
} VmRunCtx;

static void wren_write_fn(WrenVM *vm, const char *text) {
    VmRunCtx *ctx = (VmRunCtx *)wrenGetUserData(vm);
    if (!ctx || !text) return;
    size_t len = strlen(text);
    ctx->hash = glorp_fnv1a64_bytes(ctx->hash, text, len);
    ctx->writes++;
}

static void wren_error_fn(WrenVM *vm, WrenErrorType type,
                          const char *module, int line, const char *msg) {
    VmRunCtx *ctx = (VmRunCtx *)wrenGetUserData(vm);
    (void)module;
    if (!ctx) return;
    ctx->errors++;
    ctx->hash = glorp_fnv1a64_u64(ctx->hash, (uint64_t)type);
    ctx->hash = glorp_fnv1a64_u64(ctx->hash, (uint64_t)(uint32_t)line);
    if (msg) ctx->hash = glorp_fnv1a64_bytes(ctx->hash, msg, strlen(msg));
}

static void foreign_host_step(WrenVM *vm) {
    uint32_t s_lo = (uint32_t)wrenGetSlotDouble(vm, 1);
    uint32_t op   = (uint32_t)wrenGetSlotDouble(vm, 2);
    uint32_t arg  = (uint32_t)wrenGetSlotDouble(vm, 3);
    KernelStepResult res = host_kernel_step_mv((uint64_t)s_lo | 0x243f6a8800000000ULL, op, arg);
    uint32_t folded = (uint32_t)(res.next & 0x00ffffffu) ^ (res.tag & 0xffu);
    wrenSetSlotDouble(vm, 0, (double)folded);
}

static WrenForeignMethodFn bind_foreign_method(
    WrenVM *vm, const char *module, const char *className,
    bool isStatic, const char *signature) {
    (void)vm;
    (void)module;
    if (isStatic && strcmp(className, "HostKernel") == 0 &&
        strcmp(signature, "step(_,_,_)") == 0) {
        return foreign_host_step;
    }
    return NULL;
}

static const char *WREN_PROGRAM =
"class HostKernel {\n"
"  foreign static step(state, op, arg)\n"
"}\n"
"\n"
"class Expr {\n"
"  construct new(tag) { _tag = tag }\n"
"  tag { _tag }\n"
"  eval(env) { 0 }\n"
"  weight { 1 }\n"
"  mix(acc) { ((acc * 131) + _tag) & 0x7fffffff }\n"
"}\n"
"\n"
"class LitExpr is Expr {\n"
"  construct new(val) {\n"
"    super(1)\n"
"    _val = val\n"
"  }\n"
"  eval(env) { _val }\n"
"  mix(acc) { super.mix(acc ^ _val) }\n"
"}\n"
"\n"
"class VarExpr is Expr {\n"
"  construct new(idx) {\n"
"    super(2)\n"
"    _idx = idx\n"
"  }\n"
"  eval(env) { env[_idx % env.count] }\n"
"  weight { 2 }\n"
"}\n"
"\n"
"class BinExpr is Expr {\n"
"  construct new(op, left, right) {\n"
"    super(3 + op)\n"
"    _op = op\n"
"    _left = left\n"
"    _right = right\n"
"  }\n"
"  eval(env) {\n"
"    var a = _left.eval(env)\n"
"    var b = _right.eval(env)\n"
"    if (_op == 0) return (a + b) & 0x3fffffff\n"
"    if (_op == 1) return (a - b) & 0x3fffffff\n"
"    if (_op == 2) return ((a & 0xfff) * (b & 0xfff)) ^ (a >> 3)\n"
"    return (a ^ (b << 2)) & 0x3fffffff\n"
"  }\n"
"  weight { 1 + _left.weight + _right.weight }\n"
"}\n"
"\n"
"class ClosureNode is Expr {\n"
"  construct new(fn, base) {\n"
"    super(9)\n"
"    _fn = fn\n"
"    _base = base\n"
"  }\n"
"  eval(env) { _fn.call(_base, env[0]) }\n"
"  weight { 3 }\n"
"}\n"
"\n"
"class Scheduler {\n"
"  construct new() {\n"
"    _queue = []\n"
"    _results = []\n"
"  }\n"
"  spawn(taskFn) {\n"
"    _queue.add(Fiber.new(taskFn))\n"
"  }\n"
"  runAll() {\n"
"    var ticks = 0\n"
"    while (!_queue.isEmpty) {\n"
"      var next = []\n"
"      for (f in _queue) {\n"
"        var val = f.call(ticks)\n"
"        if (val != null) _results.add(val)\n"
"        if (!f.isDone) next.add(f)\n"
"        ticks = ticks + 1\n"
"      }\n"
"      _queue = next\n"
"    }\n"
"    return _results\n"
"  }\n"
"}\n"
"\n"
"class BenchDriver {\n"
"  static makeCounterClosure(seed) {\n"
"    var state = seed\n"
"    var step = 3\n"
"    return Fn.new { |base, x|\n"
"      state = HostKernel.step(state ^ base, state + step, x)\n"
"      step = (step + 5) & 31\n"
"      return state\n"
"    }\n"
"  }\n"
"\n"
"  static makeStreamPipeline(limit, seed) {\n"
"    var source = Fiber.new {\n"
"      var x = seed\n"
"      for (i in 0...limit) {\n"
"        x = ((x * 73) + i * 19 + 7) & 0xfffff\n"
"        Fiber.yield(x)\n"
"      }\n"
"      return -1\n"
"    }\n"
"    var filter = Fiber.new {\n"
"      while (true) {\n"
"        var v = source.call()\n"
"        if (v < 0) break\n"
"        if ((v & 3) != 0) {\n"
"          Fiber.yield(v ^ (v >> 5))\n"
"        }\n"
"      }\n"
"      return -1\n"
"    }\n"
"    return filter\n"
"  }\n"
"\n"
"  static buildAst(depth, seed) {\n"
"    if (depth <= 0) {\n"
"      if ((seed & 1) == 0) return LitExpr.new((seed * 17 + 3) & 0xfff)\n"
"      return VarExpr.new(seed & 7)\n"
"    }\n"
"    var l = buildAst(depth - 1, seed + 1)\n"
"    var r = buildAst(depth - 1, seed * 3 + 2)\n"
"    return BinExpr.new(seed & 3, l, r)\n"
"  }\n"
"\n"
"  static runRound(roundSeed) {\n"
"    var sched = Scheduler.new()\n"
"    var acc = roundSeed & 0x7fffffff\n"
"\n"
"    // Spawn cooperative fibers sharing and mutating open upvalues across yields\n"
"    var sharedUpval = roundSeed * 11 + 5\n"
"    for (w in 0...6) {\n"
"      var closure = makeCounterClosure(roundSeed + w * 29)\n"
"      var ast = buildAst(3, roundSeed + w * 7)\n"
"      var cnode = ClosureNode.new(closure, w + 1)\n"
"      var env = [w + 2, 7, 13, 19, 23, 31, 37, 41]\n"
"      sched.spawn {\n"
"        var localAcc = w * 101 + 3\n"
"        for (step in 0...5) {\n"
"          env[step % 8] = (env[step % 8] + sharedUpval + step) & 0xffff\n"
"          var v1 = ast.eval(env)\n"
"          var v2 = cnode.eval(env)\n"
"          sharedUpval = (sharedUpval + (v1 & 0x3ff) + step) & 0x7fffffff\n"
"          localAcc = (localAcc ^ v1 ^ v2 ^ ast.weight) & 0x7fffffff\n"
"          var tick = Fiber.yield(localAcc)\n"
"          localAcc = (localAcc + tick * 13 + ast.mix(localAcc)) & 0x7fffffff\n"
"        }\n"
"        return localAcc\n"
"      }\n"
"    }\n"
"\n"
"    // Fiber transfer ping-pong coroutine pair\n"
"    var ping\n"
"    var pong\n"
"    var bounce = 0\n"
"    ping = Fiber.new { |n|\n"
"      var s = n\n"
"      while (bounce < 12) {\n"
"        bounce = bounce + 1\n"
"        s = pong.transfer((s * 31 + bounce) & 0xfffff)\n"
"      }\n"
"      return s\n"
"    }\n"
"    pong = Fiber.new { |n|\n"
"      var s = n\n"
"      while (true) {\n"
"        s = ping.transfer((s ^ 0x5a5a) + bounce * 7)\n"
"      }\n"
"    }\n"
"    var pingRes = ping.call(roundSeed & 0xfff)\n"
"    acc = (acc ^ pingRes ^ sharedUpval) & 0x7fffffff\n"
"\n"
"    // Try/abort fiber error recovery\n"
"    var guarded = Fiber.new {\n"
"      if ((roundSeed & 1) == 0) Fiber.abort(\"expected-guard\")\n"
"      return 4242\n"
"    }\n"
"    var err = guarded.try()\n"
"    acc = (acc ^ (guarded.error != null ? 0x1357 : 4242)) & 0x7fffffff\n"
"    if (err is Num) acc = (acc + err) & 0x7fffffff\n"
"\n"
"    // Run cooperative scheduler + stream pipeline\n"
"    var resList = sched.runAll()\n"
"    for (item in resList) {\n"
"      acc = ((acc * 33) ^ item) & 0x7fffffff\n"
"    }\n"
"    var pipe = makeStreamPipeline(28, roundSeed + 99)\n"
"    while (true) {\n"
"      var pv = pipe.call()\n"
"      if (pv < 0) break\n"
"      acc = (acc ^ pv) & 0x7fffffff\n"
"    }\n"
"    System.print(\"round=\" + acc.toString)\n"
"    return acc\n"
"  }\n"
"}\n";

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    VmRunCtx ctx;
    ctx.hash = glorp_fnv1a64_init();
    ctx.writes = 0;
    ctx.errors = 0;

    WrenConfiguration config;
    wrenInitConfiguration(&config);
    config.writeFn = wren_write_fn;
    config.errorFn = wren_error_fn;
    config.bindForeignMethodFn = bind_foreign_method;
    config.initialHeapSize = 512u * 1024u;
    config.minHeapSize = 256u * 1024u;
    config.heapGrowthPercent = 50;
    config.userData = &ctx;

    WrenVM *vm = wrenNewVM(&config);
    WrenInterpretResult res = wrenInterpret(vm, "main", WREN_PROGRAM);
    ctx.hash = glorp_fnv1a64_u64(ctx.hash, (uint64_t)res);

    if (res == WREN_RESULT_SUCCESS) {
        WrenHandle *driverCls = NULL;
        wrenEnsureSlots(vm, 2);
        wrenGetVariable(vm, "main", "BenchDriver", 0);
        driverCls = wrenGetSlotHandle(vm, 0);
        WrenHandle *runFn = wrenMakeCallHandle(vm, "runRound(_)");

        for (uint32_t round = 0; round < 6; round++) {
            wrenEnsureSlots(vm, 2);
            wrenSetSlotHandle(vm, 0, driverCls);
            wrenSetSlotDouble(vm, 1, (double)(17u + round * 131u));
            WrenInterpretResult r = wrenCall(vm, runFn);
            uint32_t out = (uint32_t)wrenGetSlotDouble(vm, 0);
            ctx.hash = glorp_fnv1a64_u64(ctx.hash, (uint64_t)r);
            ctx.hash = glorp_fnv1a64_u64(ctx.hash, (uint64_t)out);
            if ((round & 1u) == 1u) {
                wrenCollectGarbage(vm);
            }
        }

        wrenReleaseHandle(vm, runFn);
        wrenReleaseHandle(vm, driverCls);
    }

    if (res != WREN_RESULT_SUCCESS || ctx.errors != 0 || ctx.writes != 12) {
        __builtin_trap();
    }

    ctx.hash = glorp_fnv1a64_u64(ctx.hash, (uint64_t)ctx.writes);
    ctx.hash = glorp_fnv1a64_u64(ctx.hash, (uint64_t)ctx.errors);
    wrenFreeVM(vm);
    return ctx.hash;
}
