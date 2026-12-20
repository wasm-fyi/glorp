#ifndef ZMACHINE_HPP
#define ZMACHINE_HPP

#include <stdint.h>
#include <stddef.h>

static constexpr uint32_t ZMEM_SIZE = 65536u;
static constexpr uint32_t ZSTACK_MAX = 1024u;
static constexpr uint32_t ZFRAMES_MAX = 64u;
static constexpr uint32_t ZOUT_MAX = 2048u;

enum class ZRunStatus : uint16_t {
    RUNNING = 0,
    HALTED  = 1,
    ERROR   = 2,
};

struct ZCallFrame {
    uint32_t return_pc;
    uint16_t locals[15];
    uint8_t  num_locals;
    uint8_t  store_var;
    uint8_t  discard_result;
    uint16_t stack_base;
};

struct ZDecodedOp {
    uint8_t  form;      // 0=0OP, 1=1OP, 2=2OP, 3=VAR, 4=EXT
    uint8_t  opcode;
    uint8_t  argc;
    uint16_t args[8];
};

// Multi-value return types (compiled with -mmultivalue -Xclang -target-abi -Xclang experimental-mv)
struct ZDecodeRet {
    uint32_t next_pc;
    uint32_t packed_meta; // form | (opcode << 8) | (argc << 16)
};

struct ZStepRet {
    uint32_t next_pc;
    uint32_t status_and_hash;
};

struct ZMachine {
    uint8_t  mem[ZMEM_SIZE];
    uint32_t mem_len;
    uint16_t static_base;
    uint16_t high_base;
    uint16_t obj_table;
    uint16_t globals_addr;
    uint16_t abbrev_addr;

    uint32_t pc;
    uint16_t stack[ZSTACK_MAX];
    uint16_t sp;
    ZCallFrame frames[ZFRAMES_MAX];
    uint16_t fp;

    uint32_t rng_state;
    uint32_t steps;
    uint32_t op_hash;
    ZRunStatus status;

    char     out_buf[ZOUT_MAX];
    uint32_t out_len;

    void reset(const uint8_t *image, uint32_t len, uint32_t seed);

    inline uint8_t rd8(uint32_t addr) const {
        return mem[addr & 0xFFFFu];
    }
    inline void wr8(uint32_t addr, uint8_t v) {
        if ((addr & 0xFFFFu) < static_base) {
            mem[addr & 0xFFFFu] = v;
        }
    }
    inline uint16_t rd16(uint32_t addr) const {
        return (uint16_t(rd8(addr)) << 8) | uint16_t(rd8(addr + 1u));
    }
    inline void wr16(uint32_t addr, uint16_t v) {
        wr8(addr, uint8_t(v >> 8));
        wr8(addr + 1u, uint8_t(v & 0xFFu));
    }

    uint16_t read_var(uint8_t var);
    void     write_var(uint8_t var, uint16_t val);

    // Object-tree primitives (Z-Machine v5 14-byte object records)
    uint32_t obj_addr(uint16_t obj) const;
    bool     test_attr(uint16_t obj, uint16_t attr) const;
    void     set_attr(uint16_t obj, uint16_t attr);
    void     clear_attr(uint16_t obj, uint16_t attr);
    void     remove_obj(uint16_t obj);
    void     insert_obj(uint16_t obj, uint16_t dest);
    uint16_t get_parent(uint16_t obj) const;
    uint16_t get_sibling(uint16_t obj) const;
    uint16_t get_child(uint16_t obj) const;
    uint32_t find_prop_entry(uint16_t obj, uint16_t prop, uint16_t *out_len) const;
    uint16_t get_prop(uint16_t obj, uint16_t prop) const;
    uint16_t get_prop_addr(uint16_t obj, uint16_t prop) const;
    uint16_t get_next_prop(uint16_t obj, uint16_t prop) const;
    void     put_prop(uint16_t obj, uint16_t prop, uint16_t val);
    uint16_t get_prop_len(uint16_t data_addr) const;

    // Z-string 5-bit unpacker
    void     emit_char(char c);
    uint32_t print_zstr(uint32_t addr, bool allow_abbrev);

    // Call / return / branch
    void     do_call(uint16_t packed_addr, uint8_t argc, const uint16_t *argv, uint8_t store_var, bool discard);
    void     do_ret(uint16_t val);
    void     do_branch(bool cond);

    ZDecodeRet decode_at(uint32_t addr, ZDecodedOp *out);
    ZStepRet   step();
    uint32_t   run(uint32_t max_steps);
};

#endif
