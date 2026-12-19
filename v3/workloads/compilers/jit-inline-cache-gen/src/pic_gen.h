#ifndef PIC_GEN_H
#define PIC_GEN_H

#include <stdint.h>

typedef enum {
    SHAPE_PT2D = 0,
    SHAPE_PT3D = 1,
    SHAPE_RECT = 2,
    SHAPE_CIRCLE = 3,
    SHAPE_SPRITE = 4,
    SHAPE_WIDGET = 5
} ShapeKind;

typedef enum {
    IC_UNINIT = 0,
    IC_MONO = 1,
    IC_POLY = 2,
    IC_MEGA = 3
} ICState;

typedef struct {
    uint8_t shapes[4];
    uint8_t handler_ids[4];
    uint8_t count;
    uint8_t state;
    uint8_t stub_bytes[192];
    int32_t stub_len;
} PICStub;

void pic_init(PICStub *pic);
void pic_emit_wasm_stub(PICStub *pic);
int pic_record_miss(PICStub *pic, uint8_t shape_id, uint8_t handler_id);

/* WasmGC br_on_cast + call_ref 4-entry PIC runtime in src/pic_runtime.wat */
extern void pic_rt_reset(void);
extern int32_t pic_rt_alloc_obj(int32_t shape_id, int32_t a, int32_t b, int32_t c);
extern int32_t pic_rt_create_site(void);
extern int32_t pic_rt_dispatch(int32_t site_id, int32_t obj_id, int32_t arg);
extern int32_t pic_rt_site_stats(int32_t site_id);

#endif
