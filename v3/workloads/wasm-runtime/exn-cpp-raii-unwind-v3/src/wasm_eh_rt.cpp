#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

namespace {

struct TypeInfo {
  const void *vptr;
  const char *name;
};

struct SiTypeInfo : TypeInfo {
  const TypeInfo *base;
};

struct CxaExceptionHeader {
  const TypeInfo *tinfo;
  void *(*destructor)(void *);
  uint32_t handler_count;
  uint32_t rethrown;
};

struct UnwindWasmContext {
  uint32_t lpad_index;
  const uint8_t *lsda;
  uint32_t selector;
};

static constexpr uint32_t CATCH_STACK_MAX = 64;
static void *g_catch_stack[CATCH_STACK_MAX];
static uint32_t g_catch_top = 0;

static uint64_t read_uleb(const uint8_t **p) {
  uint64_t r = 0;
  uint32_t shift = 0;
  while (true) {
    uint8_t b = *(*p)++;
    r |= uint64_t(b & 0x7fu) << shift;
    if ((b & 0x80u) == 0) break;
    shift += 7;
  }
  return r;
}

static int64_t read_sleb(const uint8_t **p) {
  uint64_t r = 0;
  uint32_t shift = 0;
  uint8_t b = 0;
  do {
    b = *(*p)++;
    r |= uint64_t(b & 0x7fu) << shift;
    shift += 7;
  } while (b & 0x80u);
  if ((shift < 64u) && (b & 0x40u)) r |= (~uint64_t(0)) << shift;
  return int64_t(r);
}

} // namespace

extern "C" {

void *_ZTVN10__cxxabiv117__class_type_infoE[4] = {};
void *_ZTVN10__cxxabiv120__si_class_type_infoE[4] = {};
UnwindWasmContext __wasm_lpad_context = {0, nullptr, 0};

void eh_runtime_reset(void) {
  g_catch_top = 0;
  __wasm_lpad_context = {0, nullptr, 0};
}

void _ZSt9terminatev(void) {
  __builtin_trap();
}

void *__cxa_allocate_exception(size_t thrown_size) {
  size_t total = sizeof(CxaExceptionHeader) + ((thrown_size + 7u) & ~size_t(7u));
  uint8_t *raw = static_cast<uint8_t *>(glorp_malloc(total));
  CxaExceptionHeader *hdr = reinterpret_cast<CxaExceptionHeader *>(raw);
  hdr->tinfo = nullptr;
  hdr->destructor = nullptr;
  hdr->handler_count = 0;
  hdr->rethrown = 0;
  return raw + sizeof(CxaExceptionHeader);
}

void __cxa_free_exception(void *thrown_object) {
  glorp_free(reinterpret_cast<CxaExceptionHeader *>(thrown_object) - 1);
}

void __cxa_throw(void *thrown_object, const TypeInfo *tinfo, void *(*dest)(void *)) {
  CxaExceptionHeader *hdr = reinterpret_cast<CxaExceptionHeader *>(thrown_object) - 1;
  hdr->tinfo = tinfo;
  hdr->destructor = dest;
  hdr->handler_count = 0;
  hdr->rethrown = 0;
  __builtin_wasm_throw(0, thrown_object);
}

void __cxa_rethrow(void) {
  if (g_catch_top == 0) _ZSt9terminatev();
  void *exn = g_catch_stack[g_catch_top - 1u];
  CxaExceptionHeader *hdr = reinterpret_cast<CxaExceptionHeader *>(exn) - 1;
  hdr->rethrown = 1;
  __builtin_wasm_throw(0, exn);
}

void *__cxa_begin_catch(void *exn_ptr) {
  CxaExceptionHeader *hdr = reinterpret_cast<CxaExceptionHeader *>(exn_ptr) - 1;
  hdr->handler_count++;
  hdr->rethrown = 0;
  if (g_catch_top >= CATCH_STACK_MAX) _ZSt9terminatev();
  g_catch_stack[g_catch_top++] = exn_ptr;
  return exn_ptr;
}

void __cxa_end_catch(void) {
  if (g_catch_top == 0) return;
  void *exn = g_catch_stack[--g_catch_top];
  CxaExceptionHeader *hdr = reinterpret_cast<CxaExceptionHeader *>(exn) - 1;
  if (hdr->handler_count > 0) hdr->handler_count--;
  if (hdr->handler_count == 0 && hdr->rethrown == 0 && hdr->destructor) {
    (void)hdr->destructor(exn);
    hdr->destructor = nullptr;
  }
}

static bool type_matches(const TypeInfo *catch_ti, const TypeInfo *thrown_ti) {
  if (!catch_ti) return true;
  const void *si_vptr = &_ZTVN10__cxxabiv120__si_class_type_infoE[2];
  const TypeInfo *cur = thrown_ti;
  while (cur) {
    if (cur == catch_ti) return true;
    if (cur->vptr == si_vptr) {
      cur = static_cast<const SiTypeInfo *>(cur)->base;
    } else {
      break;
    }
  }
  return false;
}

uint32_t _Unwind_CallPersonality(void *exn_ptr) {
  const uint8_t *p = __wasm_lpad_context.lsda;
  if (!p) {
    __wasm_lpad_context.selector = 0;
    return 0;
  }
  p++;
  uint8_t tt_enc = *p++;
  const uint8_t *tt_base = nullptr;
  if (tt_enc != 0xffu) {
    uint64_t tt_off = read_uleb(&p);
    tt_base = p + tt_off;
  }
  p++;
  uint64_t cs_len = read_uleb(&p);
  const uint8_t *cs_end = p + cs_len;
  const uint8_t *action_table = cs_end;

  uint64_t action_idx = 0;
  bool found_cs = false;
  while (p < cs_end) {
    uint64_t lpad = read_uleb(&p);
    uint64_t act = read_uleb(&p);
    if (lpad == __wasm_lpad_context.lpad_index) {
      action_idx = act;
      found_cs = true;
      break;
    }
  }
  if (!found_cs || action_idx == 0) {
    __wasm_lpad_context.selector = 0;
    return 0;
  }

  const CxaExceptionHeader *hdr = reinterpret_cast<const CxaExceptionHeader *>(exn_ptr) - 1;
  const TypeInfo *thrown_ti = hdr->tinfo;
  const uint8_t *act_ptr = action_table + (action_idx - 1);
  while (true) {
    int64_t tfilter = read_sleb(&act_ptr);
    const uint8_t *next_pos = act_ptr;
    int64_t next_off = read_sleb(&act_ptr);
    if (tfilter > 0) {
      const TypeInfo *catch_ti = nullptr;
      if (tt_base) {
        uintptr_t val = 0;
        const uint8_t *slot = tt_base - size_t(tfilter) * sizeof(uintptr_t);
        for (size_t i = 0; i < sizeof(uintptr_t); i++) {
          val |= uintptr_t(slot[i]) << (8u * i);
        }
        catch_ti = reinterpret_cast<const TypeInfo *>(val);
      }
      if (type_matches(catch_ti, thrown_ti)) {
        __wasm_lpad_context.selector = uint32_t(tfilter);
        return 1;
      }
    }
    if (next_off == 0) break;
    act_ptr = next_pos + next_off;
  }
  __wasm_lpad_context.selector = 0;
  return 0;
}

} // extern "C"
