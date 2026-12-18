// Apache Thrift wire types and unified protocol interface

export const TTYPE_STOP: u8 = 0;
export const TTYPE_VOID: u8 = 1;
export const TTYPE_BOOL: u8 = 2;
export const TTYPE_BYTE: u8 = 3;
export const TTYPE_DOUBLE: u8 = 4;
export const TTYPE_I16: u8 = 6;
export const TTYPE_I32: u8 = 8;
export const TTYPE_I64: u8 = 10;
export const TTYPE_STRING: u8 = 11;
export const TTYPE_STRUCT: u8 = 12;
export const TTYPE_MAP: u8 = 13;
export const TTYPE_SET: u8 = 14;
export const TTYPE_LIST: u8 = 15;

export const TMSG_CALL: u8 = 1;
export const TMSG_REPLY: u8 = 2;
export const TMSG_EXCEPTION: u8 = 3;
export const TMSG_ONEWAY: u8 = 4;

export const PROTO_BINARY: u8 = 0;
export const PROTO_COMPACT: u8 = 1;

export const MAX_FIELD_STACK: i32 = 32;

// ProtocolState layout (static memory, 128 bytes):
// [0..16):   WireCursor
// [16]:      protoKind (0 = Binary, 1 = Compact)
// [17]:      hasPendingBoolField (0/1)
// [18]:      hasPendingBoolVal (0/1)
// [19]:      pendingBoolVal (0/1)
// [20..22):  pendingBoolFieldId (i16)
// [22..24):  lastFieldId (i16)
// [24..28):  stackTop (i32)
// [28..92):  fieldIdStack[32] (i16 x 32 = 64 bytes)
export const PROTO_STATE_SIZE: usize = 96;
