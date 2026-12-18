#include "wasm_vm.h"
#include "xxhash.h"
#include <string.h>

typedef struct {
    uint8_t *buf;
    uint32_t len;
    uint32_t cap;
} Buf;

static void b_init(Buf *b, uint32_t cap) {
    b->buf = (uint8_t *)glorp_malloc(cap);
    b->len = 0;
    b->cap = cap;
}

static void b_u8(Buf *b, uint8_t v) {
    if (b->len < b->cap) b->buf[b->len++] = v;
}

static void b_bytes(Buf *b, const void *p, uint32_t n) {
    const uint8_t *s = (const uint8_t *)p;
    for (uint32_t i = 0; i < n; i++) b_u8(b, s[i]);
}

static void b_uleb(Buf *b, uint32_t v) {
    do {
        uint8_t byte = (uint8_t)(v & 0x7Fu);
        v >>= 7;
        if (v != 0) byte |= 0x80u;
        b_u8(b, byte);
    } while (v != 0);
}

static void b_sleb32(Buf *b, int32_t v) {
    bool more = true;
    while (more) {
        uint8_t byte = (uint8_t)(v & 0x7F);
        v >>= 7;
        if ((v == 0 && (byte & 0x40) == 0) || (v == -1 && (byte & 0x40) != 0)) {
            more = false;
        } else {
            byte |= 0x80u;
        }
        b_u8(b, byte);
    }
}

static void b_str(Buf *b, const char *s) {
    uint32_t n = (uint32_t)strlen(s);
    b_uleb(b, n);
    b_bytes(b, s, n);
}

static void b_section(Buf *dst, uint8_t sec_id, const Buf *sec) {
    b_u8(dst, sec_id);
    b_uleb(dst, sec->len);
    b_bytes(dst, sec->buf, sec->len);
}

static void b_header(Buf *dst) {
    static const uint8_t hdr[8] = { 0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00 };
    b_bytes(dst, hdr, 8);
}

static void b_code_body(Buf *sec, uint32_t n_i32_locals, uint32_t n_i64_locals, const Buf *ins) {
    Buf body;
    b_init(&body, ins->len + 32);
    uint32_t decls = (n_i32_locals > 0 ? 1u : 0u) + (n_i64_locals > 0 ? 1u : 0u);
    b_uleb(&body, decls);
    if (n_i32_locals > 0) {
        b_uleb(&body, n_i32_locals);
        b_u8(&body, VAL_I32);
    }
    if (n_i64_locals > 0) {
        b_uleb(&body, n_i64_locals);
        b_u8(&body, VAL_I64);
    }
    b_bytes(&body, ins->buf, ins->len);
    b_uleb(sec, body.len);
    b_bytes(sec, body.buf, body.len);
}

// Module 1: fib(i32)->i32, gcd(i32,i32)->i32, driver(i32)->i32
static void build_mod_fib_gcd(Buf *out) {
    b_init(out, 2048);
    b_header(out);

    // Type section: 0: (i32)->i32, 1: (i32, i32)->i32
    Buf tsec; b_init(&tsec, 64);
    b_uleb(&tsec, 2);
    b_u8(&tsec, 0x60); b_uleb(&tsec, 1); b_u8(&tsec, VAL_I32); b_uleb(&tsec, 1); b_u8(&tsec, VAL_I32);
    b_u8(&tsec, 0x60); b_uleb(&tsec, 2); b_u8(&tsec, VAL_I32); b_u8(&tsec, VAL_I32); b_uleb(&tsec, 1); b_u8(&tsec, VAL_I32);
    b_section(out, 1, &tsec);

    // Function section: f0=fib(t0), f1=gcd(t1), f2=driver(t0)
    Buf fsec; b_init(&fsec, 32);
    b_uleb(&fsec, 3);
    b_uleb(&fsec, 0); b_uleb(&fsec, 1); b_uleb(&fsec, 0);
    b_section(out, 3, &fsec);

    // Global section: g0 = mut i32 (0)
    Buf gsec; b_init(&gsec, 32);
    b_uleb(&gsec, 1);
    b_u8(&gsec, VAL_I32); b_u8(&gsec, 1); b_u8(&gsec, 0x41); b_sleb32(&gsec, 0); b_u8(&gsec, 0x0B);
    b_section(out, 6, &gsec);

    // Export section: "fib"->0, "gcd"->1, "driver"->2
    Buf esec; b_init(&esec, 64);
    b_uleb(&esec, 3);
    b_str(&esec, "fib"); b_u8(&esec, 0); b_uleb(&esec, 0);
    b_str(&esec, "gcd"); b_u8(&esec, 0); b_uleb(&esec, 1);
    b_str(&esec, "driver"); b_u8(&esec, 0); b_uleb(&esec, 2);
    b_section(out, 7, &esec);

    // Code section
    Buf csec; b_init(&csec, 512);
    b_uleb(&csec, 3);

    // f0: fib(n): if (n <= 1) return n; else return fib(n-1) + fib(n-2)
    {
        Buf c; b_init(&c, 128);
        b_u8(&c, 0x20); b_uleb(&c, 0); // local.get 0
        b_u8(&c, 0x41); b_sleb32(&c, 1); // i32.const 1
        b_u8(&c, 0x4C); // i32.le_s
        b_u8(&c, 0x04); b_u8(&c, VAL_I32); // if (result i32)
        b_u8(&c, 0x20); b_uleb(&c, 0);
        b_u8(&c, 0x05); // else
        b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x6B); b_u8(&c, 0x10); b_uleb(&c, 0);
        b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x41); b_sleb32(&c, 2); b_u8(&c, 0x6B); b_u8(&c, 0x10); b_uleb(&c, 0);
        b_u8(&c, 0x6A); // i32.add
        b_u8(&c, 0x0B); // end if
        b_u8(&c, 0x0B); // end func
        b_code_body(&csec, 0, 0, &c);
    }

    // f1: gcd(a, b): block { loop { br_if 1 (b == 0); tmp = a % b; a = b; b = tmp; br 0; } } return a
    {
        Buf c; b_init(&c, 128);
        // local 2 = tmp
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY); // block
        b_u8(&c, 0x03); b_u8(&c, VAL_EMPTY); // loop
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x45); // b == 0
        b_u8(&c, 0x0D); b_uleb(&c, 1); // br_if 1 (exit block)
        b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x70); // a %u b
        b_u8(&c, 0x21); b_uleb(&c, 2); // set tmp
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x21); b_uleb(&c, 0); // a = b
        b_u8(&c, 0x20); b_uleb(&c, 2); b_u8(&c, 0x21); b_uleb(&c, 1); // b = tmp
        b_u8(&c, 0x0C); b_uleb(&c, 0); // br 0 (loop)
        b_u8(&c, 0x0B); // end loop
        b_u8(&c, 0x0B); // end block
        b_u8(&c, 0x20); b_uleb(&c, 0);
        b_u8(&c, 0x0B);
        b_code_body(&csec, 1, 0, &c);
    }

    // f2: driver(n): runs loop i=1..n accumulating rotl(fib(i%12+3) ^ gcd(i*37+11, 210), i) + popcnt
    {
        Buf c; b_init(&c, 256);
        // locals: 0=n, 1=i, 2=acc, 3=t
        b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x21); b_uleb(&c, 1); // i = 1
        b_u8(&c, 0x41); b_sleb32(&c, 0); b_u8(&c, 0x21); b_uleb(&c, 2); // acc = 0
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY); // block
        b_u8(&c, 0x03); b_u8(&c, VAL_EMPTY); // loop
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x4A); // i > n
        b_u8(&c, 0x0D); b_uleb(&c, 1); // br_if 1
        // t = fib((i % 10) + 3)
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 10); b_u8(&c, 0x70);
        b_u8(&c, 0x41); b_sleb32(&c, 3); b_u8(&c, 0x6A);
        b_u8(&c, 0x10); b_uleb(&c, 0);
        // ^ gcd(i*37 + 11, 210)
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 37); b_u8(&c, 0x6C);
        b_u8(&c, 0x41); b_sleb32(&c, 11); b_u8(&c, 0x6A);
        b_u8(&c, 0x41); b_sleb32(&c, 210);
        b_u8(&c, 0x10); b_uleb(&c, 1);
        b_u8(&c, 0x73); // xor
        b_u8(&c, 0x22); b_uleb(&c, 3); // tee t
        // acc = rotl(acc ^ t, 7) + popcnt(t)
        b_u8(&c, 0x20); b_uleb(&c, 2); b_u8(&c, 0x73);
        b_u8(&c, 0x41); b_sleb32(&c, 7); b_u8(&c, 0x77); // rotl
        b_u8(&c, 0x20); b_uleb(&c, 3); b_u8(&c, 0x69); // popcnt
        b_u8(&c, 0x6A); // add
        b_u8(&c, 0x22); b_uleb(&c, 2); // tee acc
        b_u8(&c, 0x24); b_uleb(&c, 0); // global.set 0
        // i = i + 1
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x6A);
        b_u8(&c, 0x21); b_uleb(&c, 1);
        b_u8(&c, 0x0C); b_uleb(&c, 0);
        b_u8(&c, 0x0B); // end loop
        b_u8(&c, 0x0B); // end block
        b_u8(&c, 0x23); b_uleb(&c, 0); // global.get 0
        b_u8(&c, 0x0B);
        b_code_body(&csec, 3, 0, &c);
    }

    b_section(out, 10, &csec);
}

// Module 2: call_indirect table + br_table + linear memory sort + memory.grow + OOB/type trap tests
static void build_mod_indirect_and_mem(Buf *out) {
    b_init(out, 4096);
    b_header(out);

    // Types: 0: (i32, i32)->i32, 1: (i32)->i32
    Buf tsec; b_init(&tsec, 64);
    b_uleb(&tsec, 2);
    b_u8(&tsec, 0x60); b_uleb(&tsec, 2); b_u8(&tsec, VAL_I32); b_u8(&tsec, VAL_I32); b_uleb(&tsec, 1); b_u8(&tsec, VAL_I32);
    b_u8(&tsec, 0x60); b_uleb(&tsec, 1); b_u8(&tsec, VAL_I32); b_uleb(&tsec, 1); b_u8(&tsec, VAL_I32);
    b_section(out, 1, &tsec);

    // Functions:
    // 0..3: binops (t0)
    // 4: unary mismatch (t1)
    // 5: dispatch_and_sort(n) (t1)
    // 6: oob_load(addr) (t1)
    // 7: bad_indirect(idx) (t1)
    Buf fsec; b_init(&fsec, 32);
    b_uleb(&fsec, 8);
    b_uleb(&fsec, 0); b_uleb(&fsec, 0); b_uleb(&fsec, 0); b_uleb(&fsec, 0);
    b_uleb(&fsec, 1); b_uleb(&fsec, 1); b_uleb(&fsec, 1); b_uleb(&fsec, 1);
    b_section(out, 3, &fsec);

    // Table section: funcref, min=6, max=6
    Buf tblsec; b_init(&tblsec, 16);
    b_uleb(&tblsec, 1);
    b_u8(&tblsec, 0x70); b_u8(&tblsec, 1); b_uleb(&tblsec, 6); b_uleb(&tblsec, 6);
    b_section(out, 4, &tblsec);

    // Memory section: min=1, max=4
    Buf msec; b_init(&msec, 16);
    b_uleb(&msec, 1);
    b_u8(&msec, 1); b_uleb(&msec, 1); b_uleb(&msec, 4);
    b_section(out, 5, &msec);

    // Export section
    Buf esec; b_init(&esec, 128);
    b_uleb(&esec, 3);
    b_str(&esec, "run"); b_u8(&esec, 0); b_uleb(&esec, 5);
    b_str(&esec, "oob"); b_u8(&esec, 0); b_uleb(&esec, 6);
    b_str(&esec, "bad_ind"); b_u8(&esec, 0); b_uleb(&esec, 7);
    b_section(out, 7, &esec);

    // Element section: offset 0 -> [0, 1, 2, 3, 4] (slot 5 stays uninitialized)
    Buf elsec; b_init(&elsec, 32);
    b_uleb(&elsec, 1);
    b_uleb(&elsec, 0);
    b_u8(&elsec, 0x41); b_sleb32(&elsec, 0); b_u8(&elsec, 0x0B);
    b_uleb(&elsec, 5);
    b_uleb(&elsec, 0); b_uleb(&elsec, 1); b_uleb(&elsec, 2); b_uleb(&elsec, 3); b_uleb(&elsec, 4);
    b_section(out, 9, &elsec);

    // Code section
    Buf csec; b_init(&csec, 2048);
    b_uleb(&csec, 8);

    // f0: add(a,b)
    { Buf c; b_init(&c, 16); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x6A); b_u8(&c, 0x0B); b_code_body(&csec, 0, 0, &c); }
    // f1: sub(a,b)
    { Buf c; b_init(&c, 16); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x6B); b_u8(&c, 0x0B); b_code_body(&csec, 0, 0, &c); }
    // f2: mul(a,b)
    { Buf c; b_init(&c, 16); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x6C); b_u8(&c, 0x0B); b_code_body(&csec, 0, 0, &c); }
    // f3: rot_xor(a,b) -> rotl(a ^ b, 5)
    { Buf c; b_init(&c, 32); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x73); b_u8(&c, 0x41); b_sleb32(&c, 5); b_u8(&c, 0x77); b_u8(&c, 0x0B); b_code_body(&csec, 0, 0, &c); }
    // f4: unary(x) -> x + 1
    { Buf c; b_init(&c, 16); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x6A); b_u8(&c, 0x0B); b_code_body(&csec, 0, 0, &c); }

    // f5: run(n):
    //   1) Uses br_table to select ops and call_indirect to populate n integers at mem[0x100 + i*4]
    //   2) Bubble sorts mem[0x100 .. 0x100 + n*4]
    //   3) Grows memory by 1 page (returns old pages = 1), writes sorted elements to page 1 (0x10000 + i*4), hashes & returns i32
    {
        Buf c; b_init(&c, 1024);
        // locals: 0=n, 1=i, 2=j, 3=a, 4=b, 5=acc
        // Fill array using call_indirect & br_table
        b_u8(&c, 0x41); b_sleb32(&c, 0); b_u8(&c, 0x21); b_uleb(&c, 1); // i = 0
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x03); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x4E); // i >= n
        b_u8(&c, 0x0D); b_uleb(&c, 1);

        // br_table switch on (i & 3) producing slot index in local 3
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY); // b_done
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY); // c2
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY); // c1
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY); // c0
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 3); b_u8(&c, 0x71); // i & 3
        b_u8(&c, 0x0E); b_uleb(&c, 3); b_uleb(&c, 0); b_uleb(&c, 1); b_uleb(&c, 2); b_uleb(&c, 3);
        b_u8(&c, 0x0B); // end c0 -> case 0
        b_u8(&c, 0x41); b_sleb32(&c, 2); b_u8(&c, 0x21); b_uleb(&c, 3); b_u8(&c, 0x0C); b_uleb(&c, 2);
        b_u8(&c, 0x0B); // end c1 -> case 1
        b_u8(&c, 0x41); b_sleb32(&c, 3); b_u8(&c, 0x21); b_uleb(&c, 3); b_u8(&c, 0x0C); b_uleb(&c, 1);
        b_u8(&c, 0x0B); // end c2 -> case 2
        b_u8(&c, 0x41); b_sleb32(&c, 0); b_u8(&c, 0x21); b_uleb(&c, 3);
        b_u8(&c, 0x0B); // end b_done -> default (case 3 -> slot 1)

        // addr = 0x100 + i*4
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 4); b_u8(&c, 0x6C);
        b_u8(&c, 0x41); b_sleb32(&c, 256); b_u8(&c, 0x6A);
        // val = call_indirect(type 0, arg0 = i*13 + 7, arg1 = mem[0x100 + (i&3)*4], table_slot = local 3)
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 13); b_u8(&c, 0x6C);
        b_u8(&c, 0x41); b_sleb32(&c, 7); b_u8(&c, 0x6A);
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 3); b_u8(&c, 0x71);
        b_u8(&c, 0x41); b_sleb32(&c, 4); b_u8(&c, 0x6C);
        b_u8(&c, 0x28); b_uleb(&c, 2); b_uleb(&c, 256); // i32.load offset=256
        b_u8(&c, 0x20); b_uleb(&c, 3); // func table index
        b_u8(&c, 0x11); b_uleb(&c, 0); b_u8(&c, 0); // call_indirect type 0
        b_u8(&c, 0x36); b_uleb(&c, 2); b_uleb(&c, 0); // i32.store

        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x6A); b_u8(&c, 0x21); b_uleb(&c, 1);
        b_u8(&c, 0x0C); b_uleb(&c, 0);
        b_u8(&c, 0x0B); b_u8(&c, 0x0B);

        // Bubble sort mem[256 .. 256 + n*4]
        b_u8(&c, 0x41); b_sleb32(&c, 0); b_u8(&c, 0x21); b_uleb(&c, 1); // i = 0
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x03); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x4E);
        b_u8(&c, 0x0D); b_uleb(&c, 1);

        b_u8(&c, 0x41); b_sleb32(&c, 0); b_u8(&c, 0x21); b_uleb(&c, 2); // j = 0
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x03); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x20); b_uleb(&c, 2); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x6B); b_u8(&c, 0x4E); // j >= n-1
        b_u8(&c, 0x0D); b_uleb(&c, 1);

        // a = mem[256 + j*4], b = mem[260 + j*4]
        b_u8(&c, 0x20); b_uleb(&c, 2); b_u8(&c, 0x41); b_sleb32(&c, 4); b_u8(&c, 0x6C);
        b_u8(&c, 0x28); b_uleb(&c, 2); b_uleb(&c, 256); b_u8(&c, 0x22); b_uleb(&c, 3);
        b_u8(&c, 0x20); b_uleb(&c, 2); b_u8(&c, 0x41); b_sleb32(&c, 4); b_u8(&c, 0x6C);
        b_u8(&c, 0x28); b_uleb(&c, 2); b_uleb(&c, 260); b_u8(&c, 0x22); b_uleb(&c, 4);
        b_u8(&c, 0x4A); // a > b
        b_u8(&c, 0x04); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x20); b_uleb(&c, 2); b_u8(&c, 0x41); b_sleb32(&c, 4); b_u8(&c, 0x6C); b_u8(&c, 0x20); b_uleb(&c, 4); b_u8(&c, 0x36); b_uleb(&c, 2); b_uleb(&c, 256);
        b_u8(&c, 0x20); b_uleb(&c, 2); b_u8(&c, 0x41); b_sleb32(&c, 4); b_u8(&c, 0x6C); b_u8(&c, 0x20); b_uleb(&c, 3); b_u8(&c, 0x36); b_uleb(&c, 2); b_uleb(&c, 260);
        b_u8(&c, 0x0B); // end if

        b_u8(&c, 0x20); b_uleb(&c, 2); b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x6A); b_u8(&c, 0x21); b_uleb(&c, 2);
        b_u8(&c, 0x0C); b_uleb(&c, 0);
        b_u8(&c, 0x0B); b_u8(&c, 0x0B);

        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x6A); b_u8(&c, 0x21); b_uleb(&c, 1);
        b_u8(&c, 0x0C); b_uleb(&c, 0);
        b_u8(&c, 0x0B); b_u8(&c, 0x0B);

        // Grow memory by 1 page -> acc = old_pages (1)
        b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x40); b_u8(&c, 0);
        b_u8(&c, 0x21); b_uleb(&c, 5);

        // Copy sorted elements to page 1 (offset 65536) and fold into acc
        b_u8(&c, 0x41); b_sleb32(&c, 0); b_u8(&c, 0x21); b_uleb(&c, 1);
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x03); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x4E);
        b_u8(&c, 0x0D); b_uleb(&c, 1);

        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 4); b_u8(&c, 0x6C);
        b_u8(&c, 0x28); b_uleb(&c, 2); b_uleb(&c, 256); b_u8(&c, 0x21); b_uleb(&c, 3);
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 4); b_u8(&c, 0x6C);
        b_u8(&c, 0x20); b_uleb(&c, 3); b_u8(&c, 0x36); b_uleb(&c, 2); b_uleb(&c, 65536);

        b_u8(&c, 0x20); b_uleb(&c, 5); b_u8(&c, 0x41); b_sleb32(&c, 131); b_u8(&c, 0x6C);
        b_u8(&c, 0x20); b_uleb(&c, 3); b_u8(&c, 0x73);
        b_u8(&c, 0x21); b_uleb(&c, 5);

        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x6A); b_u8(&c, 0x21); b_uleb(&c, 1);
        b_u8(&c, 0x0C); b_uleb(&c, 0);
        b_u8(&c, 0x0B); b_u8(&c, 0x0B);

        b_u8(&c, 0x20); b_uleb(&c, 5);
        b_u8(&c, 0x0B);
        b_code_body(&csec, 5, 0, &c);
    }

    // f6: oob_load(addr) -> i32.load(addr)
    { Buf c; b_init(&c, 16); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x28); b_uleb(&c, 2); b_uleb(&c, 0); b_u8(&c, 0x0B); b_code_body(&csec, 0, 0, &c); }
    // f7: bad_indirect(idx) -> call_indirect(type 0, 10, 20, idx)
    { Buf c; b_init(&c, 32); b_u8(&c, 0x41); b_sleb32(&c, 10); b_u8(&c, 0x41); b_sleb32(&c, 20); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x11); b_uleb(&c, 0); b_u8(&c, 0); b_u8(&c, 0x0B); b_code_body(&csec, 0, 0, &c); }

    b_section(out, 10, &csec);

    // Data section: initialize mem[256..272] with 4 seed integers
    Buf dsec; b_init(&dsec, 64);
    b_uleb(&dsec, 1);
    b_uleb(&dsec, 0);
    b_u8(&dsec, 0x41); b_sleb32(&dsec, 256); b_u8(&dsec, 0x0B);
    static const int32_t seeds[4] = { 19, -7, 42, 105 };
    b_uleb(&dsec, 16);
    b_bytes(&dsec, seeds, 16);
    b_section(out, 11, &dsec);
}

// Module 3: 64-bit ARX cipher operating on 32 i64 words in linear memory
static void build_mod_arx64(Buf *out) {
    b_init(out, 1024);
    b_header(out);

    Buf tsec; b_init(&tsec, 32);
    b_uleb(&tsec, 1);
    b_u8(&tsec, 0x60); b_uleb(&tsec, 1); b_u8(&tsec, VAL_I32); b_uleb(&tsec, 1); b_u8(&tsec, VAL_I32);
    b_section(out, 1, &tsec);

    Buf fsec; b_init(&fsec, 16);
    b_uleb(&fsec, 1);
    b_uleb(&fsec, 0);
    b_section(out, 3, &fsec);

    Buf msec; b_init(&msec, 16);
    b_uleb(&msec, 1);
    b_u8(&msec, 0); b_uleb(&msec, 1);
    b_section(out, 5, &msec);

    Buf esec; b_init(&esec, 32);
    b_uleb(&esec, 1);
    b_str(&esec, "arx"); b_u8(&esec, 0); b_uleb(&esec, 0);
    b_section(out, 7, &esec);

    // f0: arx(rounds): init 32 i64s at mem[0..256], run rounds of ARX mixing, return i32.wrap_i64(xor_sum)
    Buf csec; b_init(&csec, 512);
    b_uleb(&csec, 1);
    {
        Buf c; b_init(&c, 384);
        // locals: 0=rounds, 1=i(i32), 2=r(i32), | 3=x(i64), 4=y(i64), 5=acc(i64)
        // init loop i=0..31: mem[i*8] = extend_u(i) * 0x9e3779b9 + 17
        b_u8(&c, 0x41); b_sleb32(&c, 0); b_u8(&c, 0x21); b_uleb(&c, 1);
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x03); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 32); b_u8(&c, 0x4E); b_u8(&c, 0x0D); b_uleb(&c, 1);
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 8); b_u8(&c, 0x6C);
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0xAD); // i64.extend_i32_u
        b_u8(&c, 0x42); b_sleb32(&c, 0x1234567); b_u8(&c, 0x7E); // mul
        b_u8(&c, 0x42); b_sleb32(&c, 17); b_u8(&c, 0x7C); // add
        b_u8(&c, 0x37); b_uleb(&c, 3); b_uleb(&c, 0); // i64.store
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x6A); b_u8(&c, 0x21); b_uleb(&c, 1);
        b_u8(&c, 0x0C); b_uleb(&c, 0);
        b_u8(&c, 0x0B); b_u8(&c, 0x0B);

        // rounds loop r=0..rounds-1
        b_u8(&c, 0x41); b_sleb32(&c, 0); b_u8(&c, 0x21); b_uleb(&c, 2);
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x03); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x20); b_uleb(&c, 2); b_u8(&c, 0x20); b_uleb(&c, 0); b_u8(&c, 0x4E); b_u8(&c, 0x0D); b_uleb(&c, 1);

        b_u8(&c, 0x41); b_sleb32(&c, 0); b_u8(&c, 0x21); b_uleb(&c, 1);
        b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x03); b_u8(&c, VAL_EMPTY);
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 31); b_u8(&c, 0x4E); b_u8(&c, 0x0D); b_uleb(&c, 1);

        // x = mem[i*8], y = mem[(i+1)*8]; x += y; y = rotl(y, 13) ^ x; x = rotr(x, 7)
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 8); b_u8(&c, 0x6C);
        b_u8(&c, 0x29); b_uleb(&c, 3); b_uleb(&c, 0); b_u8(&c, 0x21); b_uleb(&c, 3);
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 8); b_u8(&c, 0x6C);
        b_u8(&c, 0x29); b_uleb(&c, 3); b_uleb(&c, 8); b_u8(&c, 0x21); b_uleb(&c, 4);

        b_u8(&c, 0x20); b_uleb(&c, 3); b_u8(&c, 0x20); b_uleb(&c, 4); b_u8(&c, 0x7C); b_u8(&c, 0x21); b_uleb(&c, 3);
        b_u8(&c, 0x20); b_uleb(&c, 4); b_u8(&c, 0x42); b_sleb32(&c, 13); b_u8(&c, 0x89);
        b_u8(&c, 0x20); b_uleb(&c, 3); b_u8(&c, 0x85); b_u8(&c, 0x21); b_uleb(&c, 4);
        b_u8(&c, 0x20); b_uleb(&c, 3); b_u8(&c, 0x42); b_sleb32(&c, 7); b_u8(&c, 0x8A); b_u8(&c, 0x21); b_uleb(&c, 3);

        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 8); b_u8(&c, 0x6C); b_u8(&c, 0x20); b_uleb(&c, 3); b_u8(&c, 0x37); b_uleb(&c, 3); b_uleb(&c, 0);
        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 8); b_u8(&c, 0x6C); b_u8(&c, 0x20); b_uleb(&c, 4); b_u8(&c, 0x37); b_uleb(&c, 3); b_uleb(&c, 8);

        b_u8(&c, 0x20); b_uleb(&c, 1); b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x6A); b_u8(&c, 0x21); b_uleb(&c, 1);
        b_u8(&c, 0x0C); b_uleb(&c, 0);
        b_u8(&c, 0x0B); b_u8(&c, 0x0B);

        b_u8(&c, 0x20); b_uleb(&c, 2); b_u8(&c, 0x41); b_sleb32(&c, 1); b_u8(&c, 0x6A); b_u8(&c, 0x21); b_uleb(&c, 2);
        b_u8(&c, 0x0C); b_uleb(&c, 0);
        b_u8(&c, 0x0B); b_u8(&c, 0x0B);

        // acc = mem[0] ^ mem[248]
        b_u8(&c, 0x41); b_sleb32(&c, 0); b_u8(&c, 0x29); b_uleb(&c, 3); b_uleb(&c, 0);
        b_u8(&c, 0x41); b_sleb32(&c, 248); b_u8(&c, 0x29); b_uleb(&c, 3); b_uleb(&c, 0);
        b_u8(&c, 0x85);
        b_u8(&c, 0xA7); // i32.wrap_i64
        b_u8(&c, 0x0B);
        b_code_body(&csec, 2, 3, &c);
    }
    b_section(out, 10, &csec);
}

// Malformed module (stray else outside if) to test structured control-flow rejection
static void build_malformed_module(Buf *out) {
    b_init(out, 128);
    b_header(out);
    Buf tsec; b_init(&tsec, 16);
    b_uleb(&tsec, 1);
    b_u8(&tsec, 0x60); b_uleb(&tsec, 0); b_uleb(&tsec, 0);
    b_section(out, 1, &tsec);

    Buf fsec; b_init(&fsec, 8);
    b_uleb(&fsec, 1); b_uleb(&fsec, 0);
    b_section(out, 3, &fsec);

    Buf csec; b_init(&csec, 32);
    b_uleb(&csec, 1);
    Buf c; b_init(&c, 16);
    b_u8(&c, 0x02); b_u8(&c, VAL_EMPTY); // block
    b_u8(&c, 0x05); // illegal else inside block!
    b_u8(&c, 0x0B);
    b_u8(&c, 0x0B);
    b_code_body(&csec, 0, 0, &c);
    b_section(out, 10, &csec);
}

static WasmModule g_mod;
static WasmVM g_vm;

uint64_t run_wasm_suite(void) {
    uint64_t acc = 14695981039346656037ULL;
    WasmVal arg, ret;

    // 1. fib / gcd / driver module
    Buf m1;
    build_mod_fib_gcd(&m1);
    if (!wasm_decode_module(&g_mod, m1.buf, m1.len)) return 0xDEAD0001ULL;
    wasm_vm_init(&g_vm, &g_mod);

    arg.type = VAL_I32; arg.u.i32 = 16;
    if (!wasm_vm_invoke(&g_vm, "fib", &arg, 1, &ret, 2000000)) return 0xDEAD0002ULL;
    if (ret.u.i32 != 987) return 0xDEAD0003ULL;
    acc = XXH64(&ret.u.i32, 4, acc);

    WasmVal gargs[2];
    gargs[0].type = VAL_I32; gargs[0].u.i32 = 1071;
    gargs[1].type = VAL_I32; gargs[1].u.i32 = 462;
    if (!wasm_vm_invoke(&g_vm, "gcd", gargs, 2, &ret, 100000)) return 0xDEAD0004ULL;
    if (ret.u.i32 != 21) return 0xDEAD0005ULL;
    acc = XXH64(&ret.u.i32, 4, acc);

    arg.type = VAL_I32; arg.u.i32 = 40;
    if (!wasm_vm_invoke(&g_vm, "driver", &arg, 1, &ret, 5000000)) return 0xDEAD0006ULL;
    acc = XXH64(&ret.u.i32, 4, acc);
    acc = glorp_fnv1a64_u64(acc, g_vm.steps);
    acc = glorp_fnv1a64_u64(acc, g_vm.call_count);
    acc = glorp_fnv1a64_u64(acc, g_mod.section_hash);

    // 2. call_indirect + br_table + linear memory sort + memory.grow + traps
    Buf m2;
    build_mod_indirect_and_mem(&m2);
    if (!wasm_decode_module(&g_mod, m2.buf, m2.len)) return 0xDEAD0010ULL;
    wasm_vm_init(&g_vm, &g_mod);

    arg.type = VAL_I32; arg.u.i32 = 32;
    if (!wasm_vm_invoke(&g_vm, "run", &arg, 1, &ret, 2000000)) return 0xDEAD0011ULL;
    if (g_mod.mem.pages != 2) return 0xDEAD0012ULL;
    // Verify sorted order on page 1 (offset 65536)
    for (uint32_t i = 0; i < 31; i++) {
        int32_t a, b;
        memcpy(&a, g_mod.mem.data + 65536u + i * 4u, 4);
        memcpy(&b, g_mod.mem.data + 65536u + (i + 1u) * 4u, 4);
        if (a > b) return 0xDEAD0013ULL;
    }
    acc = XXH64(g_mod.mem.data + 65536u, 128, acc);
    acc = glorp_fnv1a64_u64(acc, (uint64_t)(uint32_t)ret.u.i32);
    acc = glorp_fnv1a64_u64(acc, g_vm.mem_ops);

    // Test OOB memory trap
    arg.u.i32 = (int32_t)(2u * WASM_PAGE_SIZE - 2u);
    if (wasm_vm_invoke(&g_vm, "oob", &arg, 1, &ret, 1000) || g_vm.trap != TRAP_OOB_MEMORY) {
        return 0xDEAD0014ULL;
    }
    acc = glorp_fnv1a64_u64(acc, (uint64_t)g_vm.trap);

    // Test call_indirect signature mismatch trap (slot 4 has type 1) & uninitialized trap (slot 5)
    arg.u.i32 = 4;
    if (wasm_vm_invoke(&g_vm, "bad_ind", &arg, 1, &ret, 1000) || g_vm.trap != TRAP_INDIRECT_TYPE) {
        return 0xDEAD0015ULL;
    }
    arg.u.i32 = 5;
    if (wasm_vm_invoke(&g_vm, "bad_ind", &arg, 1, &ret, 1000) || g_vm.trap != TRAP_INDIRECT_UNINIT) {
        return 0xDEAD0016ULL;
    }
    acc = glorp_fnv1a64_u64(acc, (uint64_t)g_vm.trap);

    // 3. 64-bit ARX linear-memory cipher module
    Buf m3;
    build_mod_arx64(&m3);
    if (!wasm_decode_module(&g_mod, m3.buf, m3.len)) return 0xDEAD0020ULL;
    wasm_vm_init(&g_vm, &g_mod);
    arg.type = VAL_I32; arg.u.i32 = 32;
    if (!wasm_vm_invoke(&g_vm, "arx", &arg, 1, &ret, 2000000)) return 0xDEAD0021ULL;
    acc = XXH64(g_mod.mem.data, 256, acc);
    acc = glorp_fnv1a64_u64(acc, (uint64_t)(uint32_t)ret.u.i32);

    // 4. Structured control-flow rejection check
    Buf m4;
    build_malformed_module(&m4);
    if (wasm_decode_module(&g_mod, m4.buf, m4.len)) return 0xDEAD0030ULL;

    return acc;
}
