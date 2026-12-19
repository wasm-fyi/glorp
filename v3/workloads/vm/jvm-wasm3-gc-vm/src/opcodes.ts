// Standard JVM Bytecode Opcodes (JVMS Chapter 6)

export const OP_NOP: u8 = 0x00;
export const OP_ACONST_NULL: u8 = 0x01;
export const OP_ICONST_M1: u8 = 0x02;
export const OP_ICONST_0: u8 = 0x03;
export const OP_ICONST_1: u8 = 0x04;
export const OP_ICONST_2: u8 = 0x05;
export const OP_ICONST_3: u8 = 0x06;
export const OP_ICONST_4: u8 = 0x07;
export const OP_ICONST_5: u8 = 0x08;
export const OP_BIPUSH: u8 = 0x10;
export const OP_SIPUSH: u8 = 0x11;
export const OP_LDC: u8 = 0x12;

export const OP_ILOAD: u8 = 0x15;
export const OP_ALOAD: u8 = 0x19;
export const OP_ILOAD_0: u8 = 0x1a;
export const OP_ILOAD_1: u8 = 0x1b;
export const OP_ILOAD_2: u8 = 0x1c;
export const OP_ILOAD_3: u8 = 0x1d;
export const OP_ALOAD_0: u8 = 0x2a;
export const OP_ALOAD_1: u8 = 0x2b;
export const OP_ALOAD_2: u8 = 0x2c;
export const OP_ALOAD_3: u8 = 0x2d;

export const OP_IALOAD: u8 = 0x2e;
export const OP_AALOAD: u8 = 0x32;

export const OP_ISTORE: u8 = 0x36;
export const OP_ASTORE: u8 = 0x3a;
export const OP_ISTORE_0: u8 = 0x3b;
export const OP_ISTORE_1: u8 = 0x3c;
export const OP_ISTORE_2: u8 = 0x3d;
export const OP_ISTORE_3: u8 = 0x3e;
export const OP_ASTORE_0: u8 = 0x4b;
export const OP_ASTORE_1: u8 = 0x4c;
export const OP_ASTORE_2: u8 = 0x4d;
export const OP_ASTORE_3: u8 = 0x4e;

export const OP_IASTORE: u8 = 0x4f;
export const OP_AASTORE: u8 = 0x53;

export const OP_POP: u8 = 0x57;
export const OP_POP2: u8 = 0x58;
export const OP_DUP: u8 = 0x59;
export const OP_DUP_X1: u8 = 0x5a;
export const OP_SWAP: u8 = 0x5f;

export const OP_IADD: u8 = 0x60;
export const OP_ISUB: u8 = 0x64;
export const OP_IMUL: u8 = 0x68;
export const OP_IDIV: u8 = 0x6c;
export const OP_IREM: u8 = 0x70;
export const OP_INEG: u8 = 0x74;
export const OP_ISHL: u8 = 0x78;
export const OP_ISHR: u8 = 0x7a;
export const OP_IUSHR: u8 = 0x7c;
export const OP_IAND: u8 = 0x7e;
export const OP_IOR: u8 = 0x80;
export const OP_IXOR: u8 = 0x82;
export const OP_IINC: u8 = 0x84;

export const OP_IFEQ: u8 = 0x99;
export const OP_IFNE: u8 = 0x9a;
export const OP_IFLT: u8 = 0x9b;
export const OP_IFGE: u8 = 0x9c;
export const OP_IFGT: u8 = 0x9d;
export const OP_IFLE: u8 = 0x9e;
export const OP_IF_ICMPEQ: u8 = 0x9f;
export const OP_IF_ICMPNE: u8 = 0xa0;
export const OP_IF_ICMPLT: u8 = 0xa1;
export const OP_IF_ICMPGE: u8 = 0xa2;
export const OP_IF_ICMPGT: u8 = 0xa3;
export const OP_IF_ICMPLE: u8 = 0xa4;
export const OP_IF_ACMPEQ: u8 = 0xa5;
export const OP_IF_ACMPNE: u8 = 0xa6;
export const OP_GOTO: u8 = 0xa7;
export const OP_TABLESWITCH: u8 = 0xaa;

export const OP_IRETURN: u8 = 0xac;
export const OP_ARETURN: u8 = 0xb0;
export const OP_RETURN: u8 = 0xb1;

export const OP_GETSTATIC: u8 = 0xb2;
export const OP_PUTSTATIC: u8 = 0xb3;
export const OP_GETFIELD: u8 = 0xb4;
export const OP_PUTFIELD: u8 = 0xb5;
export const OP_INVOKEVIRTUAL: u8 = 0xb6;
export const OP_INVOKESPECIAL: u8 = 0xb7;
export const OP_INVOKESTATIC: u8 = 0xb8;
export const OP_INVOKEINTERFACE: u8 = 0xb9;

export const OP_NEW: u8 = 0xbb;
export const OP_NEWARRAY: u8 = 0xbc;
export const OP_ANEWARRAY: u8 = 0xbd;
export const OP_ARRAYLENGTH: u8 = 0xbe;
export const OP_ATHROW: u8 = 0xbf;
export const OP_CHECKCAST: u8 = 0xc0;
export const OP_INSTANCEOF: u8 = 0xc1;
export const OP_IFNULL: u8 = 0xc6;
export const OP_IFNONNULL: u8 = 0xc7;
export const OP_GC_HINT: u8 = 0xfe;
