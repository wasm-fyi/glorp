#include "effects.h"
#include "glorp_shim.h"
#include "xxhash.h"

static const char *EFFECT_OPS_JSON =
    "["
    "{\"eff\":\"IO\",\"op\":\"print\",\"arg\":\"Str\",\"res\":\"Unit\",\"poly\":false},"
    "{\"eff\":\"IO\",\"op\":\"read\",\"arg\":\"Unit\",\"res\":\"Str\",\"poly\":false},"
    "{\"eff\":\"State\",\"op\":\"get\",\"arg\":\"Unit\",\"res\":\"Int\",\"poly\":true},"
    "{\"eff\":\"State\",\"op\":\"put\",\"arg\":\"Int\",\"res\":\"Unit\",\"poly\":true},"
    "{\"eff\":\"Exn\",\"op\":\"raise\",\"arg\":\"Int\",\"res\":\"Unit\",\"poly\":false},"
    "{\"eff\":\"Reader\",\"op\":\"ask\",\"arg\":\"Unit\",\"res\":\"Int\",\"poly\":false},"
    "{\"eff\":\"Yield\",\"op\":\"emit\",\"arg\":\"Int\",\"res\":\"Unit\",\"poly\":false},"
    "{\"eff\":\"Async\",\"op\":\"await\",\"arg\":\"Int\",\"res\":\"Int\",\"poly\":false},"
    "{\"eff\":\"Trace\",\"op\":\"log\",\"arg\":\"Str\",\"res\":\"Unit\",\"poly\":false},"
    "{\"eff\":\"Choice\",\"op\":\"flip\",\"arg\":\"Unit\",\"res\":\"Bool\",\"poly\":false}"
    "]";

static const char *PROGRAMS[] = {
    /* 1. Polymorphic higher-order map-like effect propagation */
    "let apply = fn f -> fn x -> f x in "
    "let step = fn n -> perform State.put(n + 1); perform IO.print(\"ok\"); n + 2 in "
    "apply step 41",

    /* 2. State handler discharging State while leaving IO + Trace polymorphic */
    "handle { "
    "  let s = perform State.get(()) in "
    "  perform IO.print(\"step\"); "
    "  perform State.put(s + 10); "
    "  s * 2 "
    "} with { "
    "  return x -> x + 1 | "
    "  State.get(u, k) -> k 5 | "
    "  State.put(v, k) -> k () "
    "}",

    /* 3. Nested Exn + State + Reader handlers */
    "handle { "
    "  handle { "
    "    let base = perform Reader.ask(()) in "
    "    let cur = perform State.get(()) in "
    "    if cur == 0 then perform Exn.raise(404); 0 else base + cur "
    "  } with { "
    "    return v -> v | "
    "    Exn.raise(code, k) -> code "
    "  } "
    "} with { "
    "  return r -> r | "
    "  Reader.ask(u, k) -> k 100 "
    "}",

    /* 4. Generator Yield + Trace coroutine */
    "let gen = fn n -> "
    "  perform Trace.log(\"gen\"); "
    "  perform Yield.emit(n); "
    "  perform Yield.emit(n + 1); "
    "  n + 2 "
    "in handle { gen 7 } with { "
    "  return x -> x | "
    "  Yield.emit(v, k) -> v + k () "
    "}",

    /* 5. Backtracking Choice + IO */
    "handle { "
    "  let b = perform Choice.flip(()) in "
    "  if b then perform IO.print(\"L\"); 10 else perform IO.print(\"R\"); 20 "
    "} with { "
    "  return x -> x | "
    "  Choice.flip(u, k) -> k true + k false "
    "}",

    /* 6. Async + State + Exn commutation (Rémy row permutation stress) */
    "let comp = fn a -> "
    "  let x = perform Async.await(a) in "
    "  let s = perform State.get(()) in "
    "  if x == s then perform Exn.raise(1); 0 else x + s "
    "in handle { comp 12 } with { "
    "  return r -> r | "
    "  Async.await(id, k) -> k (id + 1) "
    "}",

    /* 7. Let-polymorphic pure combinator applied to effectful callbacks */
    "let compose = fn f -> fn g -> fn x -> f (g x) in "
    "let add1 = fn x -> perform Trace.log(\"add1\"); x + 1 in "
    "let mul2 = fn x -> perform State.put(x); x * 2 in "
    "compose add1 mul2 9",

    /* 8. Full closed program discharging all effects */
    "handle { "
    "  handle { "
    "    perform IO.print(\"boot\"); "
    "    perform State.put(33); "
    "    perform State.get(()) "
    "  } with { "
    "    return v -> v | "
    "    State.get(u, k) -> k 33 | "
    "    State.put(v, k) -> k () "
    "  } "
    "} with { "
    "  return r -> r | "
    "  IO.print(msg, k) -> k () "
    "}"
};

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    gc_reset();

    EffRegistry reg;
    load_effect_registry_json(EFFECT_OPS_JSON, &reg);

    uint64_t acc = 0x243f6a8885a308d3ULL;
    const int nprogs = (int)(sizeof(PROGRAMS) / sizeof(PROGRAMS[0]));

    for (int round = 0; round < 16; round++) {
        glorp_heap_reset();
        gc_reset();
        load_effect_registry_json(EFFECT_OPS_JSON, &reg);

        for (int i = 0; i < nprogs; i++) {
            const char *err = NULL;
            Expr *ast = parse_effect_program(PROGRAMS[i], &err);
            int32_t ty_id = 0, row_id = 0;
            int ok = 0;
            uint64_t sig = infer_program_type(ast, &reg, &ty_id, &row_id, &ok);

            /* Verify Rémy row presence/discharge invariants directly on WasmGC nodes */
            int has_io = gc_row_contains(row_id, EFF_IO);
            int has_state = gc_row_contains(row_id, EFF_STATE);
            int has_exn = gc_row_contains(row_id, EFF_EXN);
            int has_trace = gc_row_contains(row_id, EFF_TRACE);

            uint64_t lane = sig ^ ((uint64_t)has_io << 8) ^ ((uint64_t)has_state << 9) ^
                            ((uint64_t)has_exn << 10) ^ ((uint64_t)has_trace << 11) ^
                            ((uint64_t)(err ? 1 : 0) << 12);
            acc = XXH64(&lane, sizeof(lane), acc + (uint64_t)(i + round * 31));
        }
        uint32_t stats[2] = {(uint32_t)gc_node_count(), (uint32_t)gc_unify_steps()};
        acc = XXH64(stats, sizeof(stats), acc);
    }
    return acc;
}
