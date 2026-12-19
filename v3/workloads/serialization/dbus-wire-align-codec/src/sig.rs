use smallvec::SmallVec;

#[link(wasm_import_module = "dbus_exn")]
extern "C" {
    pub fn dbus_exn_reset();
    pub fn dbus_exn_fault_digest() -> i32;
    pub fn dbus_exn_align_check(base: *const u8, pos: usize, align: usize, limit: usize) -> i32;
    pub fn dbus_exn_raise_guard(kind: i32, a0: i32, a1: i32) -> i32;
}

#[derive(Debug, Clone, PartialEq)]
pub enum DbusType {
    Byte,
    Bool,
    Int16,
    Uint16,
    Int32,
    Uint32,
    Int64,
    Uint64,
    Double,
    UnixFd,
    Str,
    ObjPath,
    Signature,
    Variant,
    Array(Box<DbusType>),
    Struct(Vec<DbusType>),
    DictEntry(Box<DbusType>, Box<DbusType>),
}

impl DbusType {
    pub fn alignment(&self) -> usize {
        match self {
            DbusType::Byte | DbusType::Signature | DbusType::Variant => 1,
            DbusType::Int16 | DbusType::Uint16 => 2,
            DbusType::Bool
            | DbusType::Int32
            | DbusType::Uint32
            | DbusType::UnixFd
            | DbusType::Str
            | DbusType::ObjPath
            | DbusType::Array(_) => 4,
            DbusType::Int64
            | DbusType::Uint64
            | DbusType::Double
            | DbusType::Struct(_)
            | DbusType::DictEntry(_, _) => 8,
        }
    }

    pub fn is_basic(&self) -> bool {
        matches!(
            self,
            DbusType::Byte
                | DbusType::Bool
                | DbusType::Int16
                | DbusType::Uint16
                | DbusType::Int32
                | DbusType::Uint32
                | DbusType::Int64
                | DbusType::Uint64
                | DbusType::Double
                | DbusType::UnixFd
                | DbusType::Str
                | DbusType::ObjPath
                | DbusType::Signature
        )
    }

    pub fn write_sig(&self, out: &mut String) {
        match self {
            DbusType::Byte => out.push('y'),
            DbusType::Bool => out.push('b'),
            DbusType::Int16 => out.push('n'),
            DbusType::Uint16 => out.push('q'),
            DbusType::Int32 => out.push('i'),
            DbusType::Uint32 => out.push('u'),
            DbusType::Int64 => out.push('x'),
            DbusType::Uint64 => out.push('t'),
            DbusType::Double => out.push('d'),
            DbusType::UnixFd => out.push('h'),
            DbusType::Str => out.push('s'),
            DbusType::ObjPath => out.push('o'),
            DbusType::Signature => out.push('g'),
            DbusType::Variant => out.push('v'),
            DbusType::Array(elem) => {
                out.push('a');
                elem.write_sig(out);
            }
            DbusType::Struct(fields) => {
                out.push('(');
                for f in fields {
                    f.write_sig(out);
                }
                out.push(')');
            }
            DbusType::DictEntry(k, v) => {
                out.push('{');
                k.write_sig(out);
                v.write_sig(out);
                out.push('}');
            }
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DbusError {
    BadEndian,
    BadAlign,
    BadSignature,
    BadString,
    Bounds,
    BodyMismatch,
}

fn raise_sig_err(pos: usize, code: i32) -> DbusError {
    unsafe {
        let _ = dbus_exn_raise_guard(3, pos as i32, code);
    }
    DbusError::BadSignature
}

fn parse_one(
    bytes: &[u8],
    pos: &mut usize,
    struct_depth: usize,
    array_depth: usize,
    in_array_direct: bool,
) -> Result<DbusType, DbusError> {
    if *pos >= bytes.len() {
        return Err(raise_sig_err(*pos, 1));
    }
    let ch = bytes[*pos];
    *pos += 1;
    match ch {
        b'y' => Ok(DbusType::Byte),
        b'b' => Ok(DbusType::Bool),
        b'n' => Ok(DbusType::Int16),
        b'q' => Ok(DbusType::Uint16),
        b'i' => Ok(DbusType::Int32),
        b'u' => Ok(DbusType::Uint32),
        b'x' => Ok(DbusType::Int64),
        b't' => Ok(DbusType::Uint64),
        b'd' => Ok(DbusType::Double),
        b'h' => Ok(DbusType::UnixFd),
        b's' => Ok(DbusType::Str),
        b'o' => Ok(DbusType::ObjPath),
        b'g' => Ok(DbusType::Signature),
        b'v' => Ok(DbusType::Variant),
        b'a' => {
            if array_depth >= 32 {
                return Err(raise_sig_err(*pos, 2));
            }
            let elem = parse_one(bytes, pos, struct_depth, array_depth + 1, true)?;
            Ok(DbusType::Array(Box::new(elem)))
        }
        b'(' => {
            if struct_depth >= 32 {
                return Err(raise_sig_err(*pos, 3));
            }
            let mut fields = Vec::new();
            while *pos < bytes.len() && bytes[*pos] != b')' {
                fields.push(parse_one(bytes, pos, struct_depth + 1, array_depth, false)?);
            }
            if *pos >= bytes.len() || bytes[*pos] != b')' || fields.is_empty() {
                return Err(raise_sig_err(*pos, 4));
            }
            *pos += 1;
            Ok(DbusType::Struct(fields))
        }
        b'{' => {
            if !in_array_direct || struct_depth >= 32 {
                return Err(raise_sig_err(*pos, 5));
            }
            let key = parse_one(bytes, pos, struct_depth + 1, array_depth, false)?;
            if !key.is_basic() {
                return Err(raise_sig_err(*pos, 6));
            }
            let val = parse_one(bytes, pos, struct_depth + 1, array_depth, false)?;
            if *pos >= bytes.len() || bytes[*pos] != b'}' {
                return Err(raise_sig_err(*pos, 7));
            }
            *pos += 1;
            Ok(DbusType::DictEntry(Box::new(key), Box::new(val)))
        }
        _ => Err(raise_sig_err(*pos, 8)),
    }
}

pub fn parse_signature(sig: &str) -> Result<SmallVec<[DbusType; 4]>, DbusError> {
    let bytes = sig.as_bytes();
    if bytes.len() > 255 {
        return Err(raise_sig_err(bytes.len(), 9));
    }
    let mut pos = 0usize;
    let mut out = SmallVec::new();
    while pos < bytes.len() {
        out.push(parse_one(bytes, &mut pos, 0, 0, false)?);
    }
    Ok(out)
}
