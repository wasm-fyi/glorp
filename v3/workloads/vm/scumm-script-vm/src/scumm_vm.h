#ifndef SCUMM_VM_H
#define SCUMM_VM_H

#include <stdint.h>

#define ROOM_IMPORT __attribute__((import_module("room_rt")))
ROOM_IMPORT extern void room_mem_reset(void);
ROOM_IMPORT extern int32_t room_var_get(int32_t idx);
ROOM_IMPORT extern void room_var_set(int32_t idx, int32_t val);
ROOM_IMPORT extern int32_t room_obj_get(int32_t obj);
ROOM_IMPORT extern void room_obj_set(int32_t obj, int32_t state);
ROOM_IMPORT extern int32_t room_actor_move(int32_t actor, int32_t tx, int32_t ty);
ROOM_IMPORT extern int32_t room_checksum(void);

typedef enum {
    SO_STOP_OBJECT_CODE = 0,
    SO_PUSH_WORD,
    SO_GET_VAR,
    SO_SET_VAR,
    SO_ADD,
    SO_SUB,
    SO_MUL,
    SO_EQ,
    SO_LT,
    SO_JMP,
    SO_JNZ,
    SO_START_SCRIPT,
    SO_STOP_SCRIPT,
    SO_FREEZE_SCRIPTS,
    SO_UNFREEZE_SCRIPTS,
    SO_CUTSCENE,
    SO_END_CUTSCENE,
    SO_WALK_ACTOR,
    SO_SET_OBJ_STATE,
    SO_GET_OBJ_STATE,
    SO_DELAY,
    SO_BREAK_HERE,
    SO_OP_COUNT
} ScummOp;

typedef enum {
    SS_DEAD = 0,
    SS_RUNNING = 1,
    SS_PAUSED = 2
} ScriptStatus;

#define MAX_SLOTS 16
#define MAX_SCRIPTS 8
#define MAX_CODE 512

typedef struct {
    uint8_t op;
    int32_t arg0;
    int32_t arg1;
} ScummInsn;

typedef struct {
    uint16_t start_pc;
    uint16_t end_pc;
    uint8_t default_prio;
} ScriptDef;

typedef struct {
    uint8_t status;
    uint8_t script_id;
    uint8_t priority;
    uint8_t freeze_count;
    uint8_t cutscene_override;
    uint16_t pc;
    uint16_t delay_ticks;
    int32_t locals[4];
} ScriptSlot;

void scumm_init(void);
void scumm_start_script(uint8_t script_id, uint8_t priority, const int32_t *args, int32_t argc);
void scumm_run_ticks(int32_t n_ticks);
uint32_t scumm_get_ops(void);
uint32_t scumm_get_switches(void);
uint32_t scumm_get_cutscenes(void);

#endif
