// Bindings to WasmGC & Wasm Exceptions Runtime (src/gc_rt.wat)

@external("gc_vm", "gc_reset")
export declare function gcReset(): void;

@external("gc_vm", "gc_shape_add")
export declare function gcShapeAdd(parentId: i32, atom: i32): i32;

@external("gc_vm", "gc_shape_lookup")
export declare function gcShapeLookup(shapeId: i32, atom: i32): i32;

@external("gc_vm", "gc_new_object")
export declare function gcNewObject(protoId: i32): i32;

@external("gc_vm", "gc_new_array")
export declare function gcNewArray(initCap: i32): i32;

@external("gc_vm", "gc_new_closure")
export declare function gcNewClosure(fnId: i32, nUpvals: i32): i32;

@external("gc_vm", "gc_get_shape_id")
export declare function gcGetShapeId(oid: i32): i32;

@external("gc_vm", "gc_get_prop_by_slot")
export declare function gcGetPropBySlot(oid: i32, slot: i32): u64;

@external("gc_vm", "gc_get_prop_atom")
export declare function gcGetPropAtom(oid: i32, atom: i32): u64;

@external("gc_vm", "gc_set_prop")
export declare function gcSetProp(oid: i32, newShapeId: i32, slot: i32, val: u64): void;

@external("gc_vm", "gc_arr_len")
export declare function gcArrLen(oid: i32): i32;

@external("gc_vm", "gc_arr_get")
export declare function gcArrGet(oid: i32, idx: i32): u64;

@external("gc_vm", "gc_arr_set")
export declare function gcArrSet(oid: i32, idx: i32, val: u64): void;

@external("gc_vm", "gc_closure_fn")
export declare function gcClosureFn(oid: i32): i32;

@external("gc_vm", "gc_closure_get_upval")
export declare function gcClosureGetUpval(oid: i32, idx: i32): u64;

@external("gc_vm", "gc_closure_set_upval")
export declare function gcClosureSetUpval(oid: i32, idx: i32, val: u64): void;

@external("gc_vm", "gc_call_native")
export declare function gcCallNative(nativeId: i32, oid: i32, argI: i32, argV: u64): u64;

@external("gc_vm", "gc_throw")
export declare function gcThrow(kind: i32, val: u64): void;

@external("gc_vm", "gc_exec_try")
export declare function gcExecTry(frameIdx: i32, endPc: i32, sp: i32, outPtr: usize): i32;

@external("gc_vm", "gc_stat_transitions")
export declare function gcStatTransitions(): i32;

@external("gc_vm", "gc_stat_resizes")
export declare function gcStatResizes(): i32;

@external("gc_vm", "gc_stat_exns")
export declare function gcStatExns(): i32;

@external("gc_vm", "gc_stat_objs")
export declare function gcStatObjs(): i32;

// Shape transition edge cache: (parentShapeId, atom) -> childShapeId
const MAX_EDGES: i32 = 1024;
const edgeParent: usize = memory.data(MAX_EDGES * 4);
const edgeAtom: usize = memory.data(MAX_EDGES * 4);
const edgeChild: usize = memory.data(MAX_EDGES * 4);
let edgeCount: i32 = 0;

export function resetShapeEdges(): void {
  edgeCount = 0;
  gcReset();
}

export function transitionShape(parentShapeId: i32, atom: i32): i32 {
  for (let i = 0; i < edgeCount; i++) {
    if (
      load<i32>(edgeParent + <usize>(i << 2)) == parentShapeId &&
      load<i32>(edgeAtom + <usize>(i << 2)) == atom
    ) {
      return load<i32>(edgeChild + <usize>(i << 2));
    }
  }
  const child = gcShapeAdd(parentShapeId, atom);
  if (edgeCount < MAX_EDGES) {
    store<i32>(edgeParent + <usize>(edgeCount << 2), parentShapeId);
    store<i32>(edgeAtom + <usize>(edgeCount << 2), atom);
    store<i32>(edgeChild + <usize>(edgeCount << 2), child);
    edgeCount++;
  }
  return child;
}
