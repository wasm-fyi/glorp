use alloc::vec::Vec;

pub struct WasmModBuilder {
    buf: Vec<u8>,
}

impl WasmModBuilder {
    pub fn new() -> Self {
        let mut buf = Vec::with_capacity(512);
        buf.extend_from_slice(&[0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00]);
        Self { buf }
    }

    pub fn push_u32_leb(out: &mut Vec<u8>, mut v: u32) {
        loop {
            let mut b = (v & 0x7f) as u8;
            v >>= 7;
            if v != 0 {
                b |= 0x80;
            }
            out.push(b);
            if v == 0 {
                break;
            }
        }
    }

    pub fn section(&mut self, id: u8, payload: &[u8]) {
        self.buf.push(id);
        Self::push_u32_leb(&mut self.buf, payload.len() as u32);
        self.buf.extend_from_slice(payload);
    }

    pub fn build_single_func_module(
        params: &[u8],
        results: &[u8],
        locals: &[(u32, u8)],
        code: &[u8],
        has_memory: bool,
        has_table: bool,
        global_mut: Option<bool>,
    ) -> Vec<u8> {
        let mut m = Self::new();

        // Type section: 1 functype
        let mut sec = Vec::new();
        Self::push_u32_leb(&mut sec, 1);
        sec.push(0x60);
        Self::push_u32_leb(&mut sec, params.len() as u32);
        sec.extend_from_slice(params);
        Self::push_u32_leb(&mut sec, results.len() as u32);
        sec.extend_from_slice(results);
        m.section(1, &sec);

        // Function section: [0]
        m.section(3, &[0x01, 0x00]);

        if has_table {
            m.section(4, &[0x01, 0x70, 0x00, 0x02]);
        }
        if has_memory {
            m.section(5, &[0x01, 0x00, 0x01]);
        }
        if let Some(is_mut) = global_mut {
            let mut g = Vec::new();
            g.push(0x01);
            g.push(0x7f); // i32
            g.push(if is_mut { 0x01 } else { 0x00 });
            g.push(0x41);
            g.push(0x2a);
            g.push(0x0b);
            m.section(6, &g);
        }

        // Code section
        let mut body = Vec::new();
        Self::push_u32_leb(&mut body, locals.len() as u32);
        for &(cnt, vt) in locals {
            Self::push_u32_leb(&mut body, cnt);
            body.push(vt);
        }
        body.extend_from_slice(code);

        let mut csec = Vec::new();
        Self::push_u32_leb(&mut csec, 1);
        Self::push_u32_leb(&mut csec, body.len() as u32);
        csec.extend_from_slice(&body);
        m.section(10, &csec);

        m.buf
    }
}
