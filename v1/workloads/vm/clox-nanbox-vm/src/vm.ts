import {
  Value,
  NIL_VAL,
  FALSE_VAL,
  TRUE_VAL,
  boolVal,
  numberVal,
  objVal,
  isBool,
  isNil,
  isNumber,
  isObj,
  asBool,
  asNumber,
  asObj,
  isFalsey,
  valuesEqual,
} from "./value";
import {
  OP_CONSTANT,
  OP_NIL,
  OP_TRUE,
  OP_FALSE,
  OP_POP,
  OP_GET_LOCAL,
  OP_SET_LOCAL,
  OP_GET_GLOBAL,
  OP_DEFINE_GLOBAL,
  OP_SET_GLOBAL,
  OP_GET_UPVALUE,
  OP_SET_UPVALUE,
  OP_GET_PROPERTY,
  OP_SET_PROPERTY,
  OP_GET_SUPER,
  OP_EQUAL,
  OP_GREATER,
  OP_LESS,
  OP_ADD,
  OP_SUBTRACT,
  OP_MULTIPLY,
  OP_DIVIDE,
  OP_NOT,
  OP_NEGATE,
  OP_PRINT,
  OP_JUMP,
  OP_JUMP_IF_FALSE,
  OP_LOOP,
  OP_CALL,
  OP_INVOKE,
  OP_SUPER_INVOKE,
  OP_CLOSURE,
  OP_CLOSE_UPVALUE,
  OP_RETURN,
  OP_CLASS,
  OP_INHERIT,
  OP_METHOD,
  resetChunks,
  chunkReadByte,
  chunkReadConst,
} from "./chunk";
import {
  OBJ_STRING,
  OBJ_CLOSURE,
  OBJ_CLASS,
  OBJ_INSTANCE,
  OBJ_BOUND_METHOD,
  resetHeap,
  allocLargeTable,
  tableSet,
  tableGet,
  tableHas,
  tableAddAll,
  internSourceString,
  internConcatStrings,
  stringCharAt,
  newUpvalue,
  newClosure,
  closureGetUpvalue,
  closureSetUpvalue,
  newClass,
  newInstance,
  newBoundMethod,
  objGetType,
  objGetA,
  objGetB,
  objSetB,
  objGetC,
  objGetV64,
  objSetV64,
  objGetNext,
  objSetNext,
  liveObjCount,
  nextGC,
  markObject,
  markValue,
  markTable,
  traceAndSweep,
} from "./object";
import { compileLox, markCompilerRoots } from "./compiler";

const STACK_MAX: i32 = 512;
const FRAMES_MAX: i32 = 64;

const STACK_PTR: usize = memory.data(STACK_MAX * 8);
// CallFrame: closureObj(4), chunkId(4), ip(4), slotsBase(4) => 16 bytes
const FRAMES_PTR: usize = memory.data(FRAMES_MAX * 16);

let stackTop: i32 = 0;
let frameCount: i32 = 0;
let globalsTableId: i32 = 0;
let openUpvalues: i32 = -1;
let initStringObj: i32 = -1;

export let vmSteps: u64 = 0;
export let printCount: u32 = 0;
export let printHash: u64 = 14695981039346656037;
export let lastPrintedNum: f64 = 0.0;
export let runtimeErrorCode: u32 = 0;

@inline function stackGet(idx: i32): Value { return load<u64>(STACK_PTR + <usize>(idx << 3)); }
@inline function stackSet(idx: i32, v: Value): void { store<u64>(STACK_PTR + <usize>(idx << 3), v); }
@inline function push(v: Value): void { stackSet(stackTop, v); stackTop++; }
@inline function pop(): Value { stackTop--; return stackGet(stackTop); }
@inline function peek(dist: i32): Value { return stackGet(stackTop - 1 - dist); }

@inline function frameClosure(f: i32): i32 { return load<i32>(FRAMES_PTR + <usize>(f * 16)); }
@inline function frameChunk(f: i32): i32 { return load<i32>(FRAMES_PTR + <usize>(f * 16 + 4)); }
@inline function frameIp(f: i32): i32 { return load<i32>(FRAMES_PTR + <usize>(f * 16 + 8)); }
@inline function frameSetIp(f: i32, ip: i32): void { store<i32>(FRAMES_PTR + <usize>(f * 16 + 8), ip); }
@inline function frameSlots(f: i32): i32 { return load<i32>(FRAMES_PTR + <usize>(f * 16 + 12)); }

@inline
function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

export function collectGarbage(): void {
  for (let i: i32 = 0; i < stackTop; i++) {
    markValue(stackGet(i));
  }
  for (let i: i32 = 0; i < frameCount; i++) {
    markObject(frameClosure(i));
  }
  let uv = openUpvalues;
  while (uv >= 0) {
    markObject(uv);
    uv = objGetNext(uv);
  }
  markTable(globalsTableId);
  markObject(initStringObj);
  markCompilerRoots();
  traceAndSweep();
}

@inline
function maybeGC(): void {
  if (liveObjCount >= nextGC) {
    collectGarbage();
  }
}

function captureUpvalue(slot: i32): i32 {
  let prev: i32 = -1;
  let cur = openUpvalues;
  while (cur >= 0 && objGetA(cur) > slot) {
    prev = cur;
    cur = objGetNext(cur);
  }
  if (cur >= 0 && objGetA(cur) == slot) {
    return cur;
  }
  maybeGC();
  const created = newUpvalue(slot);
  if (created < 0) return -1;
  objSetNext(created, cur);
  if (prev < 0) {
    openUpvalues = created;
  } else {
    objSetNext(prev, created);
  }
  return created;
}

function closeUpvalues(lastSlot: i32): void {
  while (openUpvalues >= 0 && objGetA(openUpvalues) >= lastSlot) {
    const uv = openUpvalues;
    objSetV64(uv, stackGet(objGetA(uv)));
    objSetB(uv, 1); // isClosed = true
    openUpvalues = objGetNext(uv);
  }
}

function callClosure(closureObj: i32, argCount: i32): bool {
  const fnObj = objGetA(closureObj);
  const arity = objGetA(fnObj);
  if (argCount != arity) {
    runtimeErrorCode = 1;
    return false;
  }
  if (frameCount >= FRAMES_MAX) {
    runtimeErrorCode = 2;
    return false;
  }
  const f = frameCount;
  frameCount++;
  store<i32>(FRAMES_PTR + <usize>(f * 16), closureObj);
  store<i32>(FRAMES_PTR + <usize>(f * 16 + 4), objGetC(fnObj));
  store<i32>(FRAMES_PTR + <usize>(f * 16 + 8), 0);
  store<i32>(FRAMES_PTR + <usize>(f * 16 + 12), stackTop - argCount - 1);
  return true;
}

function callValue(callee: Value, argCount: i32): bool {
  if (isObj(callee)) {
    const id = asObj(callee);
    const t = objGetType(id);
    if (t == OBJ_CLOSURE) {
      return callClosure(id, argCount);
    } else if (t == OBJ_CLASS) {
      maybeGC();
      const inst = newInstance(id);
      if (inst < 0) { runtimeErrorCode = 3; return false; }
      stackSet(stackTop - argCount - 1, objVal(inst));
      const methodsTid = objGetB(id);
      if (tableHas(methodsTid, initStringObj)) {
        const initVal = tableGet(methodsTid, initStringObj);
        return callClosure(asObj(initVal), argCount);
      } else if (argCount != 0) {
        runtimeErrorCode = 4;
        return false;
      }
      return true;
    } else if (t == OBJ_BOUND_METHOD) {
      stackSet(stackTop - argCount - 1, objGetV64(id));
      return callClosure(objGetA(id), argCount);
    }
  }
  runtimeErrorCode = 5;
  return false;
}

function invokeFromClass(klassObj: i32, nameObj: i32, argCount: i32): bool {
  const methodsTid = objGetB(klassObj);
  if (!tableHas(methodsTid, nameObj)) {
    runtimeErrorCode = 6;
    return false;
  }
  const methodVal = tableGet(methodsTid, nameObj);
  return callClosure(asObj(methodVal), argCount);
}

function invoke(nameObj: i32, argCount: i32): bool {
  const receiver = peek(argCount);
  if (!isObj(receiver) || objGetType(asObj(receiver)) != OBJ_INSTANCE) {
    runtimeErrorCode = 7;
    return false;
  }
  const instObj = asObj(receiver);
  const fieldsTid = objGetB(instObj);
  if (tableHas(fieldsTid, nameObj)) {
    const val = tableGet(fieldsTid, nameObj);
    stackSet(stackTop - argCount - 1, val);
    return callValue(val, argCount);
  }
  return invokeFromClass(objGetA(instObj), nameObj, argCount);
}

function bindMethod(klassObj: i32, nameObj: i32): bool {
  const methodsTid = objGetB(klassObj);
  if (!tableHas(methodsTid, nameObj)) {
    runtimeErrorCode = 8;
    return false;
  }
  const methodVal = tableGet(methodsTid, nameObj);
  maybeGC();
  const bm = newBoundMethod(peek(0), asObj(methodVal));
  if (bm < 0) { runtimeErrorCode = 9; return false; }
  pop();
  push(objVal(bm));
  return true;
}

function recordPrint(v: Value): void {
  printCount++;
  if (isNumber(v)) {
    const num = asNumber(v);
    lastPrintedNum = num;
    // Normalize -0.0 to +0.0 before hashing
    const norm = num == 0.0 ? 0.0 : num;
    printHash = fnv64(printHash, reinterpret<u64>(norm));
  } else if (isBool(v)) {
    printHash = fnv64(printHash, asBool(v) ? 0x101 : 0x100);
  } else if (isNil(v)) {
    printHash = fnv64(printHash, 0x200);
  } else if (isObj(v)) {
    const id = asObj(v);
    const t = objGetType(id);
    if (t == OBJ_STRING) {
      const n = objGetB(id);
      printHash = fnv64(printHash, u64(n) | 0x30000);
      for (let i: i32 = 0; i < n; i++) {
        printHash = fnv64(printHash, u64(stringCharAt(id, i)));
      }
    } else {
      printHash = fnv64(printHash, u64(t) | 0x40000);
    }
  }
}

export function initVM(): void {
  resetChunks();
  resetHeap();
  stackTop = 0;
  frameCount = 0;
  openUpvalues = -1;
  globalsTableId = allocLargeTable();
  initStringObj = internSourceString("init", 0, 4);
  vmSteps = 0;
  printCount = 0;
  printHash = 14695981039346656037;
  lastPrintedNum = 0.0;
  runtimeErrorCode = 0;
}

export function runLox(source: string, maxSteps: u64): bool {
  const scriptFn = compileLox(source);
  if (scriptFn < 0) {
    runtimeErrorCode = 99;
    return false;
  }

  push(objVal(scriptFn));
  const scriptClosure = newClosure(scriptFn);
  if (scriptClosure < 0) {
    runtimeErrorCode = 98;
    return false;
  }
  pop();
  push(objVal(scriptClosure));
  callClosure(scriptClosure, 0);

  while (vmSteps < maxSteps) {
    vmSteps++;
    const f = frameCount - 1;
    const cid = frameChunk(f);
    let ip = frameIp(f);
    const slots = frameSlots(f);
    const instr = chunkReadByte(cid, ip);
    ip++;
    frameSetIp(f, ip);

    if (instr == OP_CONSTANT) {
      const idx = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      push(chunkReadConst(cid, idx));
    } else if (instr == OP_NIL) {
      push(NIL_VAL);
    } else if (instr == OP_TRUE) {
      push(TRUE_VAL);
    } else if (instr == OP_FALSE) {
      push(FALSE_VAL);
    } else if (instr == OP_POP) {
      pop();
    } else if (instr == OP_GET_LOCAL) {
      const slot = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      push(stackGet(slots + slot));
    } else if (instr == OP_SET_LOCAL) {
      const slot = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      stackSet(slots + slot, peek(0));
    } else if (instr == OP_GET_GLOBAL) {
      const idx = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      const nameObj = asObj(chunkReadConst(cid, idx));
      if (!tableHas(globalsTableId, nameObj)) {
        runtimeErrorCode = 10;
        return false;
      }
      push(tableGet(globalsTableId, nameObj));
    } else if (instr == OP_DEFINE_GLOBAL) {
      const idx = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      const nameObj = asObj(chunkReadConst(cid, idx));
      tableSet(globalsTableId, nameObj, peek(0));
      pop();
    } else if (instr == OP_SET_GLOBAL) {
      const idx = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      const nameObj = asObj(chunkReadConst(cid, idx));
      if (tableSet(globalsTableId, nameObj, peek(0))) {
        runtimeErrorCode = 11;
        return false;
      }
    } else if (instr == OP_GET_UPVALUE) {
      const slot = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      const uv = closureGetUpvalue(frameClosure(f), slot);
      if (objGetB(uv) != 0) {
        push(objGetV64(uv));
      } else {
        push(stackGet(objGetA(uv)));
      }
    } else if (instr == OP_SET_UPVALUE) {
      const slot = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      const uv = closureGetUpvalue(frameClosure(f), slot);
      if (objGetB(uv) != 0) {
        objSetV64(uv, peek(0));
      } else {
        stackSet(objGetA(uv), peek(0));
      }
    } else if (instr == OP_GET_PROPERTY) {
      const idx = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      const instVal = peek(0);
      if (!isObj(instVal) || objGetType(asObj(instVal)) != OBJ_INSTANCE) {
        runtimeErrorCode = 12;
        return false;
      }
      const instObj = asObj(instVal);
      const nameObj = asObj(chunkReadConst(cid, idx));
      const fieldsTid = objGetB(instObj);
      if (tableHas(fieldsTid, nameObj)) {
        const val = tableGet(fieldsTid, nameObj);
        pop();
        push(val);
      } else if (!bindMethod(objGetA(instObj), nameObj)) {
        return false;
      }
    } else if (instr == OP_SET_PROPERTY) {
      const idx = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      const instVal = peek(1);
      if (!isObj(instVal) || objGetType(asObj(instVal)) != OBJ_INSTANCE) {
        runtimeErrorCode = 13;
        return false;
      }
      const instObj = asObj(instVal);
      const nameObj = asObj(chunkReadConst(cid, idx));
      tableSet(objGetB(instObj), nameObj, peek(0));
      const val = pop();
      pop();
      push(val);
    } else if (instr == OP_GET_SUPER) {
      const idx = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      const nameObj = asObj(chunkReadConst(cid, idx));
      const superclassObj = asObj(pop());
      if (!bindMethod(superclassObj, nameObj)) return false;
    } else if (instr == OP_EQUAL) {
      const b = pop();
      const a = pop();
      push(boolVal(valuesEqual(a, b)));
    } else if (instr == OP_GREATER) {
      const b = pop();
      const a = pop();
      if (!isNumber(a) || !isNumber(b)) { runtimeErrorCode = 14; return false; }
      push(boolVal(asNumber(a) > asNumber(b)));
    } else if (instr == OP_LESS) {
      const b = pop();
      const a = pop();
      if (!isNumber(a) || !isNumber(b)) { runtimeErrorCode = 15; return false; }
      push(boolVal(asNumber(a) < asNumber(b)));
    } else if (instr == OP_ADD) {
      const b = peek(0);
      const a = peek(1);
      if (isObj(a) && isObj(b) && objGetType(asObj(a)) == OBJ_STRING && objGetType(asObj(b)) == OBJ_STRING) {
        maybeGC();
        const sObj = internConcatStrings(asObj(peek(1)), asObj(peek(0)));
        if (sObj < 0) { runtimeErrorCode = 16; return false; }
        pop();
        pop();
        push(objVal(sObj));
      } else if (isNumber(a) && isNumber(b)) {
        pop();
        pop();
        push(numberVal(asNumber(a) + asNumber(b)));
      } else {
        runtimeErrorCode = 17;
        return false;
      }
    } else if (instr == OP_SUBTRACT) {
      const b = pop();
      const a = pop();
      if (!isNumber(a) || !isNumber(b)) { runtimeErrorCode = 18; return false; }
      push(numberVal(asNumber(a) - asNumber(b)));
    } else if (instr == OP_MULTIPLY) {
      const b = pop();
      const a = pop();
      if (!isNumber(a) || !isNumber(b)) { runtimeErrorCode = 19; return false; }
      push(numberVal(asNumber(a) * asNumber(b)));
    } else if (instr == OP_DIVIDE) {
      const b = pop();
      const a = pop();
      if (!isNumber(a) || !isNumber(b)) { runtimeErrorCode = 20; return false; }
      push(numberVal(asNumber(a) / asNumber(b)));
    } else if (instr == OP_NOT) {
      push(boolVal(isFalsey(pop())));
    } else if (instr == OP_NEGATE) {
      const v = pop();
      if (!isNumber(v)) { runtimeErrorCode = 21; return false; }
      push(numberVal(-asNumber(v)));
    } else if (instr == OP_PRINT) {
      recordPrint(pop());
    } else if (instr == OP_JUMP) {
      const off = (i32(chunkReadByte(cid, ip)) << 8) | i32(chunkReadByte(cid, ip + 1));
      frameSetIp(f, ip + 2 + off);
    } else if (instr == OP_JUMP_IF_FALSE) {
      const off = (i32(chunkReadByte(cid, ip)) << 8) | i32(chunkReadByte(cid, ip + 1));
      frameSetIp(f, ip + 2 + (isFalsey(peek(0)) ? off : 0));
    } else if (instr == OP_LOOP) {
      const off = (i32(chunkReadByte(cid, ip)) << 8) | i32(chunkReadByte(cid, ip + 1));
      frameSetIp(f, ip + 2 - off);
    } else if (instr == OP_CALL) {
      const argCount = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      if (!callValue(peek(argCount), argCount)) return false;
    } else if (instr == OP_INVOKE) {
      const idx = i32(chunkReadByte(cid, ip));
      const argCount = i32(chunkReadByte(cid, ip + 1));
      frameSetIp(f, ip + 2);
      const nameObj = asObj(chunkReadConst(cid, idx));
      if (!invoke(nameObj, argCount)) return false;
    } else if (instr == OP_SUPER_INVOKE) {
      const idx = i32(chunkReadByte(cid, ip));
      const argCount = i32(chunkReadByte(cid, ip + 1));
      frameSetIp(f, ip + 2);
      const nameObj = asObj(chunkReadConst(cid, idx));
      const superclassObj = asObj(pop());
      if (!invokeFromClass(superclassObj, nameObj, argCount)) return false;
    } else if (instr == OP_CLOSURE) {
      const idx = i32(chunkReadByte(cid, ip));
      let nip = ip + 1;
      const fnObj = asObj(chunkReadConst(cid, idx));
      maybeGC();
      const cl = newClosure(fnObj);
      if (cl < 0) { runtimeErrorCode = 22; return false; }
      push(objVal(cl));
      const uvCount = objGetB(cl);
      for (let i: i32 = 0; i < uvCount; i++) {
        const isLocal = chunkReadByte(cid, nip);
        const uvIdx = i32(chunkReadByte(cid, nip + 1));
        nip += 2;
        if (isLocal != 0) {
          closureSetUpvalue(cl, i, captureUpvalue(slots + uvIdx));
        } else {
          closureSetUpvalue(cl, i, closureGetUpvalue(frameClosure(f), uvIdx));
        }
      }
      frameSetIp(f, nip);
    } else if (instr == OP_CLOSE_UPVALUE) {
      closeUpvalues(stackTop - 1);
      pop();
    } else if (instr == OP_RETURN) {
      const res = pop();
      closeUpvalues(slots);
      frameCount--;
      if (frameCount == 0) {
        pop();
        return true;
      }
      stackTop = slots;
      push(res);
    } else if (instr == OP_CLASS) {
      const idx = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      const nameObj = asObj(chunkReadConst(cid, idx));
      maybeGC();
      const kObj = newClass(nameObj);
      if (kObj < 0) { runtimeErrorCode = 23; return false; }
      push(objVal(kObj));
    } else if (instr == OP_INHERIT) {
      const superVal = peek(1);
      if (!isObj(superVal) || objGetType(asObj(superVal)) != OBJ_CLASS) {
        runtimeErrorCode = 24;
        return false;
      }
      const subObj = asObj(peek(0));
      tableAddAll(objGetB(asObj(superVal)), objGetB(subObj));
      pop(); // subclass
    } else if (instr == OP_METHOD) {
      const idx = i32(chunkReadByte(cid, ip));
      frameSetIp(f, ip + 1);
      const nameObj = asObj(chunkReadConst(cid, idx));
      const methodVal = peek(0);
      const klassObj = asObj(peek(1));
      tableSet(objGetB(klassObj), nameObj, methodVal);
      pop();
    } else {
      runtimeErrorCode = 25;
      return false;
    }
  }

  runtimeErrorCode = 97;
  return false;
}
