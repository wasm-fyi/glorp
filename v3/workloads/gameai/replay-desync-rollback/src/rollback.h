#ifndef ROLLBACK_H
#define ROLLBACK_H

#include <stdint.h>

/* Q16.16 fixed-point helpers */
#define FP_ONE      65536
#define FP_HALF     32768
#define FP_MUL(a,b) ((int32_t)(((int64_t)(a) * (int64_t)(b)) >> 16))

#define STAGE_LEFT  (-400 * FP_ONE)
#define STAGE_RIGHT (400 * FP_ONE)
#define GROUND_Y    0

#define INP_LEFT    (1u << 0)
#define INP_RIGHT   (1u << 1)
#define INP_UP      (1u << 2)
#define INP_DOWN    (1u << 3)
#define INP_LIGHT   (1u << 4)
#define INP_HEAVY   (1u << 5)
#define INP_SPECIAL (1u << 6)
#define INP_DASH    (1u << 7)

#define MAX_PROJECTILES 8
#define RING_CAPACITY   16

typedef enum {
    ACT_IDLE = 0,
    ACT_WALK,
    ACT_JUMP,
    ACT_STARTUP,
    ACT_ACTIVE,
    ACT_RECOVERY,
    ACT_HITSTUN,
    ACT_BLOCKSTUN,
    ACT_DASH
} ActionState;

typedef struct {
    int32_t x, y;
    int32_t vx, vy;
    int32_t hp;
    int32_t meter;
    int32_t facing;      /* +1 or -1 */
    uint32_t action;
    int32_t state_timer;
    int32_t hitstun;
    int32_t combo_count;
    uint16_t prev_input;
    uint16_t move_id;
    int32_t hitbox[4];   /* x0, y0, x1, y1 */
    int32_t hitbox_active;
} FighterState;

typedef struct {
    int32_t active;
    int32_t owner;
    int32_t x, y;
    int32_t vx, vy;
    int32_t ttl;
    int32_t dmg;
} Projectile;

typedef struct {
    uint32_t frame;
    int32_t hitstop;
    uint64_t sim_rng;
    FighterState p[2];
    Projectile proj[MAX_PROJECTILES];
} GameState;

typedef struct {
    uint32_t rollbacks;
    uint32_t resim_frames;
    uint32_t desyncs;
    uint32_t audit_caught;
    uint64_t final_fnv;
} RollbackSummary;

void game_init(GameState *gs, uint64_t seed);
void game_step(GameState *gs, uint16_t in0, uint16_t in1);
uint64_t game_state_fnv(const GameState *gs);

RollbackSummary run_rollback_match(uint64_t seed, uint32_t num_frames,
                                     int32_t base_delay, int32_t jitter_mask);

/* Imported from src/rollback_mem.wat via wasm-merge */
void rb_snapshot_reset(void);
void rb_save_snapshot(int32_t slot, const void *src_ptr, int32_t byte_len,
                      uint32_t fnv_lo, uint32_t fnv_hi);
void rb_load_snapshot(int32_t slot, void *dst_ptr, int32_t byte_len);
int32_t rb_verify_slot_exn(int32_t slot, const void *state_ptr, int32_t word_len);

#endif
