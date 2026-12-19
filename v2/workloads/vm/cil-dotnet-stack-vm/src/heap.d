module heap;

import ldc.intrinsics;
import types;

extern(C):

enum HEAP_BYTES       = 131072;
enum MAX_OBJECTS      = 4096;
enum MAX_STATIC_SLOTS = 64;

struct ObjHeader {
    uint  typeId;
    uint  genericInstId;
    uint  payloadOffset;
    uint  byteSize;
    uint  arrayLen;
    uint  elemSize;
    ubyte isBoxed;
    ubyte isArray;
}

struct CilHeap {
    ubyte[HEAP_BYTES]          arena;
    uint                       bump;
    ObjHeader[MAX_OBJECTS]     objects;
    uint                       objectCount; /* handle 0 is null; valid handles start at 1 */
    EvalSlot[MAX_STATIC_SLOTS] statics;
    ulong                      bulkCopyBytes;
    ulong                      boxCount;
    ulong                      unboxCount;
}

/* Non-inlined bulk-memory struct copy & zero helpers so LLVM emits genuine
 * Wasm 2.0 `memory.copy` and `memory.fill` instructions! */
pragma(inline, false)
void bulkCopyBytes(void* dst, const(void)* src, uint len) {
    if (len == 0) return;
    llvm_memcpy(dst, src, len, false);
}

pragma(inline, false)
void bulkZeroBytes(void* dst, uint len) {
    if (len == 0) return;
    llvm_memset(dst, 0, len, false);
}

void heapReset(ref CilHeap h) {
    /* Clear headers and static slots via bulk-memory fill */
    bulkZeroBytes(&h.statics[0], cast(uint)(EvalSlot.sizeof * MAX_STATIC_SLOTS));
    h.bump = 16; /* reserve offset 0..15 as null sentinel */
    h.objectCount = 1; /* handle 0 == null */
    h.objects[0] = ObjHeader.init;
    h.bulkCopyBytes = 0;
    h.boxCount = 0;
    h.unboxCount = 0;
}

uint allocObject(ref CilHeap h, uint typeId, uint genericInstId, uint byteSize, ubyte isBoxed = 0) {
    uint aligned = (byteSize + 7u) & ~7u;
    if (aligned == 0) aligned = 8;
    if (h.objectCount >= MAX_OBJECTS || h.bump + aligned > HEAP_BYTES) {
        return 0;
    }
    uint handle = h.objectCount++;
    uint off = h.bump;
    h.bump += aligned;

    bulkZeroBytes(&h.arena[off], aligned);

    ObjHeader* hdr = &h.objects[handle];
    hdr.typeId = typeId;
    hdr.genericInstId = genericInstId;
    hdr.payloadOffset = off;
    hdr.byteSize = byteSize;
    hdr.arrayLen = 0;
    hdr.elemSize = 0;
    hdr.isBoxed = isBoxed;
    hdr.isArray = 0;
    return handle;
}

uint allocArray(ref CilHeap h, uint arrayTypeId, uint elemSize, uint count) {
    uint totalBytes = elemSize * count;
    uint aligned = (totalBytes + 7u) & ~7u;
    if (aligned == 0) aligned = 8;
    if (h.objectCount >= MAX_OBJECTS || h.bump + aligned > HEAP_BYTES) {
        return 0;
    }
    uint handle = h.objectCount++;
    uint off = h.bump;
    h.bump += aligned;

    bulkZeroBytes(&h.arena[off], aligned);

    ObjHeader* hdr = &h.objects[handle];
    hdr.typeId = arrayTypeId;
    hdr.genericInstId = 0;
    hdr.payloadOffset = off;
    hdr.byteSize = totalBytes;
    hdr.arrayLen = count;
    hdr.elemSize = elemSize;
    hdr.isBoxed = 0;
    hdr.isArray = 1;
    return handle;
}

uint boxValueStruct(ref CilHeap h, uint typeId, uint genericInstId, const(ubyte)* src, uint byteSize) {
    uint handle = allocObject(h, typeId, genericInstId, byteSize, 1);
    if (handle == 0) return 0;
    bulkCopyBytes(&h.arena[h.objects[handle].payloadOffset], src, byteSize);
    h.bulkCopyBytes += byteSize;
    h.boxCount++;
    return handle;
}

void copyStructPayload(ref CilHeap h, ubyte* dst, const(ubyte)* src, uint byteSize) {
    bulkCopyBytes(dst, src, byteSize);
    h.bulkCopyBytes += byteSize;
}

/* Little-endian scalar readers/writers on byte buffers */
int readI32LE(const(ubyte)* p) {
    uint v = cast(uint)p[0] | (cast(uint)p[1] << 8) | (cast(uint)p[2] << 16) | (cast(uint)p[3] << 24);
    return cast(int)v;
}

long readI64LE(const(ubyte)* p) {
    ulong lo = cast(uint)readI32LE(p);
    ulong hi = cast(uint)readI32LE(p + 4);
    return cast(long)(lo | (hi << 32));
}

void writeI32LE(ubyte* p, int val) {
    uint v = cast(uint)val;
    p[0] = cast(ubyte)(v & 0xFF);
    p[1] = cast(ubyte)((v >> 8) & 0xFF);
    p[2] = cast(ubyte)((v >> 16) & 0xFF);
    p[3] = cast(ubyte)((v >> 24) & 0xFF);
}

void writeI64LE(ubyte* p, long val) {
    ulong v = cast(ulong)val;
    writeI32LE(p, cast(int)(v & 0xFFFFFFFFu));
    writeI32LE(p + 4, cast(int)((v >> 32) & 0xFFFFFFFFu));
}
