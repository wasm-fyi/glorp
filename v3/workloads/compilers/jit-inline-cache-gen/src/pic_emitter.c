#include "pic_gen.h"
#include <string.h>

static void emit_u8(PICStub *pic, uint8_t b) {
    if (pic->stub_len < (int32_t)sizeof(pic->stub_bytes)) {
        pic->stub_bytes[pic->stub_len++] = b;
    }
}

static void emit_uleb(PICStub *pic, uint32_t v) {
    do {
        uint8_t b = (uint8_t)(v & 0x7fu);
        v >>= 7;
        if (v) b |= 0x80u;
        emit_u8(pic, b);
    } while (v);
}

void pic_init(PICStub *pic) {
    memset(pic, 0, sizeof(*pic));
    pic->state = IC_UNINIT;
}

/* Synthesizes compact WasmGC br_on_cast + call_ref PIC fallback chain bytecode */
void pic_emit_wasm_stub(PICStub *pic) {
    pic->stub_len = 0;

    if (pic->state == IC_UNINIT) {
        /* local.get 0; local.get 1; call $ic_miss */
        emit_u8(pic, 0x20); emit_u8(pic, 0x00);
        emit_u8(pic, 0x20); emit_u8(pic, 0x01);
        emit_u8(pic, 0x10); emit_u8(pic, 0x00);
        return;
    }

    if (pic->state == IC_MEGA) {
        /* Megamorphic indirect call_ref through vtable slot */
        emit_u8(pic, 0x20); emit_u8(pic, 0x00);
        emit_u8(pic, 0x20); emit_u8(pic, 0x01);
        emit_u8(pic, 0x20); emit_u8(pic, 0x00);
        emit_u8(pic, 0xfb); emit_u8(pic, 0x02); /* struct.get $dyn_obj $shape */
        emit_uleb(pic, 0); emit_uleb(pic, 0);
        emit_u8(pic, 0x25); emit_u8(pic, 0x01); /* table.get $mega_tbl */
        emit_u8(pic, 0xfb); emit_u8(pic, 0x17); /* ref.cast_non_null / call_ref */
        emit_u8(pic, 0x15); emit_uleb(pic, 7);  /* return_call_ref $ic_handler */
        return;
    }

    /* Emit 1..4 nested br_on_cast guards chaining into return_call_ref */
    for (uint8_t i = 0; i < pic->count; i++) {
        emit_u8(pic, 0x02); emit_u8(pic, 0x7f); /* block (result i32) */
        emit_u8(pic, 0x02); emit_uleb(pic, 0x40); /* block $hit */
        emit_u8(pic, 0x20); emit_u8(pic, 0x00); /* local.get $obj */
        /* WasmGC br_on_cast (0xfb 0x18): flags=0, label=0, src_type=0 ($dyn_obj), dst_type=1+shape */
        emit_u8(pic, 0xfb); emit_u8(pic, 0x18);
        emit_u8(pic, 0x00);
        emit_uleb(pic, 0);
        emit_uleb(pic, 0);
        emit_uleb(pic, (uint32_t)(1u + pic->shapes[i]));
        emit_u8(pic, 0x1a); /* drop on miss */
        emit_u8(pic, 0x0c); emit_u8(pic, 0x01); /* br to next guard */
        emit_u8(pic, 0x0b); /* end $hit */
        /* Cast succeeded: push arg and return_call_ref $ic_handler */
        emit_u8(pic, 0x20); emit_u8(pic, 0x01);
        emit_u8(pic, 0xd2); emit_uleb(pic, pic->handler_ids[i]); /* ref.func $handler */
        emit_u8(pic, 0x15); emit_uleb(pic, 7); /* return_call_ref $ic_handler */
        emit_u8(pic, 0x0b); /* end block */
    }
    /* Fallback miss stub */
    emit_u8(pic, 0x20); emit_u8(pic, 0x00);
    emit_u8(pic, 0x20); emit_u8(pic, 0x01);
    emit_u8(pic, 0x10); emit_u8(pic, 0x00);
}

int pic_record_miss(PICStub *pic, uint8_t shape_id, uint8_t handler_id) {
    if (pic->state == IC_MEGA) return 0;
    for (uint8_t i = 0; i < pic->count; i++) {
        if (pic->shapes[i] == shape_id) return 0;
    }
    if (pic->count < 4) {
        pic->shapes[pic->count] = shape_id;
        pic->handler_ids[pic->count] = handler_id;
        pic->count++;
        pic->state = (pic->count == 1) ? IC_MONO : IC_POLY;
    } else {
        pic->state = IC_MEGA;
    }
    pic_emit_wasm_stub(pic);
    return 1;
}
