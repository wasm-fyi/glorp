// Flat typed value representation & static arena pools (zero unbounded heap growth)

export const VAL_NULL: u8 = 0;
export const VAL_BOOL: u8 = 1;
export const VAL_INT: u8 = 2;
export const VAL_UINT: u8 = 3;
export const VAL_DOUBLE: u8 = 4;
export const VAL_STR: u8 = 5;
export const VAL_TIME: u8 = 6;      // epoch seconds (i64)
export const VAL_DUR: u8 = 7;       // duration seconds (i64)
export const VAL_LIST: u8 = 8;      // index into gLists
export const VAL_MAP: u8 = 9;       // index into gMaps
export const VAL_ERR: u8 = 10;      // CEL error value

export const STACK_CAP: i32 = 128;
export const MAX_LOCALS: i32 = 16;
export const MAX_COMP_FRAMES: i32 = 8;
export const MAX_LISTS: i32 = 64;
export const MAX_LIST_LEN: i32 = 24;
export const MAX_MAPS: i32 = 48;
export const MAX_MAP_ENTRIES: i32 = 16;
export const STR_POOL_CAP: i32 = 256;

// Parallel flat arrays for stack values (no GC allocation per push/pop!)
export const stkKind = new StaticArray<u8>(STACK_CAP);
export const stkI64 = new StaticArray<i64>(STACK_CAP);
export const stkF64 = new StaticArray<f64>(STACK_CAP);
export const stkRef = new StaticArray<i32>(STACK_CAP); // string id, list id, or map id
export let sp: i32 = 0;

// Locals & comprehension accumulator slots
export const locKind = new StaticArray<u8>(MAX_LOCALS);
export const locI64 = new StaticArray<i64>(MAX_LOCALS);
export const locF64 = new StaticArray<f64>(MAX_LOCALS);
export const locRef = new StaticArray<i32>(MAX_LOCALS);

// Static string table
export const strPool = new StaticArray<string>(STR_POOL_CAP);
export let strCount: i32 = 0;

// Static lists of Value records (packed into flat slots)
export const listLen = new StaticArray<i32>(MAX_LISTS);
export const listItemKind = new StaticArray<u8>(MAX_LISTS * MAX_LIST_LEN);
export const listItemI64 = new StaticArray<i64>(MAX_LISTS * MAX_LIST_LEN);
export const listItemF64 = new StaticArray<f64>(MAX_LISTS * MAX_LIST_LEN);
export const listItemRef = new StaticArray<i32>(MAX_LISTS * MAX_LIST_LEN);
export let listCount: i32 = 0;

// Static string-keyed maps
export const mapLen = new StaticArray<i32>(MAX_MAPS);
export const mapKeyId = new StaticArray<i32>(MAX_MAPS * MAX_MAP_ENTRIES);
export const mapValKind = new StaticArray<u8>(MAX_MAPS * MAX_MAP_ENTRIES);
export const mapValI64 = new StaticArray<i64>(MAX_MAPS * MAX_MAP_ENTRIES);
export const mapValF64 = new StaticArray<f64>(MAX_MAPS * MAX_MAP_ENTRIES);
export const mapValRef = new StaticArray<i32>(MAX_MAPS * MAX_MAP_ENTRIES);
export let mapCount: i32 = 0;

export function resetArenas(): void {
  sp = 0;
  strCount = 0;
  listCount = 0;
  mapCount = 0;
  for (let i = 0; i < MAX_LOCALS; i++) {
    locKind[i] = VAL_NULL;
    locI64[i] = 0;
    locF64[i] = 0.0;
    locRef[i] = 0;
  }
}

export function internStr(s: string): i32 {
  for (let i = 0; i < strCount; i++) {
    if (strPool[i] == s) return i;
  }
  if (strCount >= STR_POOL_CAP) return 0;
  const id = strCount++;
  strPool[id] = s;
  return id;
}

export function allocList(): i32 {
  if (listCount >= MAX_LISTS) return 0;
  const id = listCount++;
  listLen[id] = 0;
  return id;
}

export function listPush(
  lid: i32,
  kind: u8,
  iv: i64,
  fv: f64,
  rf: i32
): void {
  const n = listLen[lid];
  if (n >= MAX_LIST_LEN) return;
  const idx = lid * MAX_LIST_LEN + n;
  listItemKind[idx] = kind;
  listItemI64[idx] = iv;
  listItemF64[idx] = fv;
  listItemRef[idx] = rf;
  listLen[lid] = n + 1;
}

export function allocMap(): i32 {
  if (mapCount >= MAX_MAPS) return 0;
  const id = mapCount++;
  mapLen[id] = 0;
  return id;
}

export function mapSet(
  mid: i32,
  keyStrId: i32,
  kind: u8,
  iv: i64,
  fv: f64,
  rf: i32
): void {
  const n = mapLen[mid];
  const base = mid * MAX_MAP_ENTRIES;
  for (let i = 0; i < n; i++) {
    if (mapKeyId[base + i] == keyStrId) {
      mapValKind[base + i] = kind;
      mapValI64[base + i] = iv;
      mapValF64[base + i] = fv;
      mapValRef[base + i] = rf;
      return;
    }
  }
  if (n >= MAX_MAP_ENTRIES) return;
  const idx = base + n;
  mapKeyId[idx] = keyStrId;
  mapValKind[idx] = kind;
  mapValI64[idx] = iv;
  mapValF64[idx] = fv;
  mapValRef[idx] = rf;
  mapLen[mid] = n + 1;
}

export function mapFind(mid: i32, keyStrId: i32): i32 {
  const n = mapLen[mid];
  const base = mid * MAX_MAP_ENTRIES;
  for (let i = 0; i < n; i++) {
    if (mapKeyId[base + i] == keyStrId) return base + i;
  }
  return -1;
}

@inline
export function pushVal(kind: u8, iv: i64, fv: f64, rf: i32): void {
  if (sp >= STACK_CAP) return;
  stkKind[sp] = kind;
  stkI64[sp] = iv;
  stkF64[sp] = fv;
  stkRef[sp] = rf;
  sp++;
}

@inline
export function popIdx(): i32 {
  if (sp <= 0) return 0;
  return --sp;
}

export function setSp(newSp: i32): void {
  sp = newSp;
}
