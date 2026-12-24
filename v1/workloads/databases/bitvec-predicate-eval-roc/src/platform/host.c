#include <stdint.h>
#include <stddef.h>
extern int32_t roc_main(void);
static uint8_t heap[262144];
static size_t hp = 0;
void *roc_alloc(size_t size, unsigned int align) {
  if (align < 8) align = 8;
  hp = (hp + align - 1) & ~(size_t)(align - 1);
  if (hp + size > sizeof(heap)) __builtin_trap();
  void *p = &heap[hp];
  hp += size;
  return p;
}
void *roc_realloc(void *ptr, size_t new_size, size_t old_size, unsigned int align) {
  void *p = roc_alloc(new_size, align);
  uint8_t *d = (uint8_t *)p, *s = (uint8_t *)ptr;
  size_t n = old_size < new_size ? old_size : new_size;
  for (size_t i = 0; i < n; i++) d[i] = s[i];
  return p;
}
void roc_dealloc(void *ptr, unsigned int align) { (void)ptr; (void)align; }
void roc_panic(void *msg, unsigned int tag) { (void)msg; (void)tag; __builtin_trap(); }
void roc_crashed(void *msg, unsigned int tag) { (void)msg; (void)tag; __builtin_trap(); }
void roc_dbg(void *loc, void *msg, void *src) { (void)loc; (void)msg; (void)src; }
int32_t benchmark(void) {
  hp = 0;
  return roc_main();
}
