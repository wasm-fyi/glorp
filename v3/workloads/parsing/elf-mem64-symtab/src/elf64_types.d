module elf64_types;

extern (C) @nogc nothrow:

// ELF Identification indices
enum ubyte EI_MAG0 = 0;
enum ubyte EI_MAG1 = 1;
enum ubyte EI_MAG2 = 2;
enum ubyte EI_MAG3 = 3;
enum ubyte EI_CLASS = 4;
enum ubyte EI_DATA = 5;
enum ubyte EI_VERSION = 6;
enum ubyte EI_OSABI = 7;

enum ubyte ELFCLASS64 = 2;
enum ubyte ELFDATA2LSB = 1;
enum ubyte EV_CURRENT = 1;

enum ushort ET_REL = 1;
enum ushort ET_EXEC = 2;
enum ushort ET_DYN = 3;
enum ushort EM_X86_64 = 62;

// Section types
enum uint SHT_NULL = 0;
enum uint SHT_PROGBITS = 1;
enum uint SHT_SYMTAB = 2;
enum uint SHT_STRTAB = 3;
enum uint SHT_RELA = 4;
enum uint SHT_HASH = 5;
enum uint SHT_DYNAMIC = 6;
enum uint SHT_NOBITS = 8;
enum uint SHT_DYNSYM = 11;

// Section flags
enum ulong SHF_WRITE = 0x1;
enum ulong SHF_ALLOC = 0x2;
enum ulong SHF_EXECINSTR = 0x4;

// Symbol binding & types
enum ubyte STB_LOCAL = 0;
enum ubyte STB_GLOBAL = 1;
enum ubyte STB_WEAK = 2;

enum ubyte STT_NOTYPE = 0;
enum ubyte STT_OBJECT = 1;
enum ubyte STT_FUNC = 2;
enum ubyte STT_SECTION = 3;
enum ubyte STT_FILE = 4;

enum ushort SHN_UNDEF = 0;
enum ushort SHN_ABS = 0xFFF1;
enum ushort SHN_COMMON = 0xFFF2;

// x86_64 relocations
enum uint R_X86_64_NONE = 0;
enum uint R_X86_64_64 = 1;
enum uint R_X86_64_PC32 = 2;
enum uint R_X86_64_GOT32 = 3;
enum uint R_X86_64_PLT32 = 4;
enum uint R_X86_64_GLOB_DAT = 6;
enum uint R_X86_64_JUMP_SLOT = 7;
enum uint R_X86_64_RELATIVE = 8;
enum uint R_X86_64_GOTPCREL = 9;
enum uint R_X86_64_32 = 10;
enum uint R_X86_64_32S = 11;

struct Elf64_Ehdr {
    ubyte[16] e_ident;
    ushort e_type;
    ushort e_machine;
    uint e_version;
    ulong e_entry;
    ulong e_phoff;
    ulong e_shoff;
    uint e_flags;
    ushort e_ehsize;
    ushort e_phentsize;
    ushort e_phnum;
    ushort e_shentsize;
    ushort e_shnum;
    ushort e_shstrndx;
}

struct Elf64_Shdr {
    uint sh_name;
    uint sh_type;
    ulong sh_flags;
    ulong sh_addr;
    ulong sh_offset;
    ulong sh_size;
    uint sh_link;
    uint sh_info;
    ulong sh_addralign;
    ulong sh_entsize;
}

struct Elf64_Sym {
    uint st_name;
    ubyte st_info;
    ubyte st_other;
    ushort st_shndx;
    ulong st_value;
    ulong st_size;
}

struct Elf64_Rela {
    ulong r_offset;
    ulong r_info;
    long r_addend;
}

static assert(Elf64_Ehdr.sizeof == 64);
static assert(Elf64_Shdr.sizeof == 64);
static assert(Elf64_Sym.sizeof == 24);
static assert(Elf64_Rela.sizeof == 24);

ubyte elf64StBind(ubyte info) { return cast(ubyte)(info >> 4); }
ubyte elf64StType(ubyte info) { return cast(ubyte)(info & 0x0F); }
ubyte elf64StInfo(ubyte bind, ubyte type) { return cast(ubyte)((bind << 4) | (type & 0x0F)); }
uint elf64RSym(ulong info) { return cast(uint)(info >> 32); }
uint elf64RType(ulong info) { return cast(uint)(info & 0xFFFFFFFFUL); }
ulong elf64RInfo(uint sym, uint type) { return (cast(ulong)sym << 32) | cast(ulong)type; }

// Shim + xxHash + Wasm exception bridge declarations
void* glorp_malloc(size_t size);
void glorp_heap_reset();
void* memcpy(void* dst, const(void)* src, size_t n);
void* memset(void* dst, int c, size_t n);
ulong XXH64(const(void)* input, size_t length, ulong seed);

ulong elf_validate_ehdr_exn(const(void)* ehdr, ulong img_limit);
ulong elf_check_range64_exn(ulong off, ulong sz, ulong limit);
ulong elf_check_sym_str_exn(ulong off, uint sym_idx, uint sym_cnt, uint str_off, uint str_sz);
