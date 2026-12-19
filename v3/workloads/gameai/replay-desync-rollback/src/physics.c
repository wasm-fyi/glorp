#include "rollback.h"
#include "glorp_shim.h"
#include "string.h"
#include <wasm_simd128.h>

void game_init(GameState *gs, uint64_t seed) {
    memset(gs, 0, sizeof(*gs));
    gs->frame = 0;
    gs->hitstop = 0;
    gs->sim_rng = seed;

    gs->p[0].x = -140 * FP_ONE;
    gs->p[0].y = 0;
    gs->p[0].hp = 10000;
    gs->p[0].facing = 1;
    gs->p[0].action = ACT_IDLE;

    gs->p[1].x = 140 * FP_ONE;
    gs->p[1].y = 0;
    gs->p[1].hp = 10000;
    gs->p[1].facing = -1;
    gs->p[1].action = ACT_IDLE;
}

static inline int32_t aabb_overlap_simd(const int32_t a[4], const int32_t b[4]) {
    /* a = [ax0, ay0, ax1, ay1], b = [bx0, by0, bx1, by1] */
    v128_t va = wasm_v128_load((const void *)a);
    v128_t vb = wasm_v128_load((const void *)b);
    /* Shuffle to compare (ax1 >= bx0, ay1 >= by0, bx1 >= ax0, by1 >= ay0) */
    v128_t a_hi = wasm_i32x4_shuffle(va, vb, 2, 3, 6, 7); /* [ax1, ay1, bx1, by1] */
    v128_t b_lo = wasm_i32x4_shuffle(vb, va, 0, 1, 4, 5); /* [bx0, by0, ax0, ay0] */
    v128_t cmp = wasm_i32x4_lt(a_hi, b_lo);
    v128_t zero = wasm_i32x4_splat(0);
    v128_t one = wasm_i32x4_splat(1);
    v128_t miss = wasm_i32x4_relaxed_laneselect(one, zero, cmp);
    int32_t sum = wasm_i32x4_extract_lane(miss, 0)
                + wasm_i32x4_extract_lane(miss, 1)
                + wasm_i32x4_extract_lane(miss, 2)
                + wasm_i32x4_extract_lane(miss, 3);
    return sum == 0;
}

static void spawn_projectile(GameState *gs, int32_t owner) {
    for (int i = 0; i < MAX_PROJECTILES; i++) {
        if (!gs->proj[i].active) {
            const FighterState *f = &gs->p[owner];
            gs->proj[i].active = 1;
            gs->proj[i].owner = owner;
            gs->proj[i].x = f->x + f->facing * (38 * FP_ONE);
            gs->proj[i].y = f->y + (48 * FP_ONE);
            gs->proj[i].vx = f->facing * (9 * FP_ONE);
            gs->proj[i].vy = 0;
            gs->proj[i].ttl = 72;
            gs->proj[i].dmg = 420;
            return;
        }
    }
}

static void step_fighter_state(GameState *gs, int32_t pid, uint16_t inp) {
    FighterState *f = &gs->p[pid];
    FighterState *opp = &gs->p[pid ^ 1];
    uint16_t pressed = (uint16_t)(inp & (uint16_t)(~f->prev_input));
    f->prev_input = inp;

    if (f->y == GROUND_Y && (f->action == ACT_IDLE || f->action == ACT_WALK)) {
        f->facing = (opp->x >= f->x) ? 1 : -1;
    }

    if (f->hitstun > 0) {
        f->hitstun--;
        if (f->hitstun == 0) {
            f->action = ACT_IDLE;
            f->combo_count = 0;
        }
    } else if (f->action == ACT_STARTUP || f->action == ACT_ACTIVE ||
               f->action == ACT_RECOVERY || f->action == ACT_DASH) {
        f->state_timer--;
        if (f->action == ACT_STARTUP && f->state_timer <= 0) {
            f->action = ACT_ACTIVE;
            f->state_timer = (f->move_id == 2) ? 5 : 4;
            if (f->move_id == 3) {
                spawn_projectile(gs, pid);
                f->hitbox_active = 0;
            } else {
                int32_t reach = (f->move_id == 2) ? (68 * FP_ONE) : (48 * FP_ONE);
                int32_t x0 = (f->facing > 0) ? (f->x + 12 * FP_ONE) : (f->x - reach);
                int32_t x1 = (f->facing > 0) ? (f->x + reach) : (f->x - 12 * FP_ONE);
                f->hitbox[0] = x0;
                f->hitbox[1] = f->y + 24 * FP_ONE;
                f->hitbox[2] = x1;
                f->hitbox[3] = f->y + 78 * FP_ONE;
                f->hitbox_active = 1;
            }
        } else if (f->action == ACT_ACTIVE && f->state_timer <= 0) {
            f->action = ACT_RECOVERY;
            f->state_timer = (f->move_id == 2) ? 11 : 7;
            f->hitbox_active = 0;
        } else if ((f->action == ACT_RECOVERY || f->action == ACT_DASH) && f->state_timer <= 0) {
            f->action = (f->y > GROUND_Y) ? ACT_JUMP : ACT_IDLE;
            f->hitbox_active = 0;
        }
    } else {
        /* Neutral / Airborne control */
        if ((pressed & INP_SPECIAL) && f->meter >= 200) {
            f->meter -= 200;
            f->action = ACT_STARTUP;
            f->move_id = 3;
            f->state_timer = 6;
            f->vx = 0;
        } else if (pressed & INP_HEAVY) {
            f->action = ACT_STARTUP;
            f->move_id = 2;
            f->state_timer = 7;
            f->vx = f->facing * (2 * FP_ONE);
        } else if (pressed & INP_LIGHT) {
            f->action = ACT_STARTUP;
            f->move_id = 1;
            f->state_timer = 4;
            f->vx = f->facing * FP_ONE;
        } else if ((pressed & INP_DASH) && f->y == GROUND_Y) {
            f->action = ACT_DASH;
            f->state_timer = 8;
            f->vx = f->facing * (11 * FP_ONE);
        } else if (f->y == GROUND_Y) {
            int32_t dir = 0;
            if (inp & INP_LEFT) dir -= 1;
            if (inp & INP_RIGHT) dir += 1;
            if (inp & INP_UP) {
                f->action = ACT_JUMP;
                f->vy = 14 * FP_ONE;
                f->vx = dir * (5 * FP_ONE);
            } else if (dir != 0) {
                f->action = ACT_WALK;
                f->vx = dir * (4 * FP_ONE);
            } else {
                f->action = ACT_IDLE;
                f->vx = FP_MUL(f->vx, 32768);
            }
        }
    }

    /* Integrate fixed-point kinematics */
    f->x += f->vx;
    f->y += f->vy;
    if (f->y > GROUND_Y) {
        f->vy -= (FP_ONE * 3) / 4;
        if (f->y <= GROUND_Y) {
            f->y = GROUND_Y;
            f->vy = 0;
            if (f->action == ACT_JUMP) f->action = ACT_IDLE;
        }
    } else if (f->action == ACT_HITSTUN || f->action == ACT_BLOCKSTUN ||
               f->action == ACT_RECOVERY || f->action == ACT_STARTUP) {
        f->vx = FP_MUL(f->vx, 52428); /* 0.80 friction */
    }

    if (f->x < STAGE_LEFT) f->x = STAGE_LEFT;
    if (f->x > STAGE_RIGHT) f->x = STAGE_RIGHT;
}

static void apply_hit(GameState *gs, int32_t atk, int32_t def, int32_t dmg, int32_t push, uint16_t def_inp) {
    FighterState *a = &gs->p[atk];
    FighterState *d = &gs->p[def];
    int32_t holding_back = ((d->facing > 0) && (def_inp & INP_LEFT)) ||
                           ((d->facing < 0) && (def_inp & INP_RIGHT));
    if (holding_back && d->hitstun == 0 && d->y == GROUND_Y) {
        d->hp -= dmg / 5;
        d->hitstun = 8;
        d->action = ACT_BLOCKSTUN;
        d->vx = a->facing * (push / 2);
        a->meter += 35;
        d->meter += 25;
        gs->hitstop = 3;
    } else {
        int32_t scaled = dmg - (d->combo_count * 40);
        if (scaled < 120) scaled = 120;
        d->hp -= scaled;
        if (d->hp < 0) d->hp = 10000; /* Endless practice round reset on KO */
        d->combo_count++;
        d->hitstun = 14;
        d->action = ACT_HITSTUN;
        d->hitbox_active = 0;
        d->vx = a->facing * push;
        if (d->y == GROUND_Y && dmg >= 550) d->vy = 6 * FP_ONE;
        a->meter += 70;
        d->meter += 40;
        gs->hitstop = 4;
    }
    if (a->meter > 1000) a->meter = 1000;
    if (d->meter > 1000) d->meter = 1000;
}

void game_step(GameState *gs, uint16_t in0, uint16_t in1) {
    gs->frame++;
    if (gs->hitstop > 0) {
        gs->hitstop--;
        return;
    }

    step_fighter_state(gs, 0, in0);
    step_fighter_state(gs, 1, in1);

    /* Pushbox collision resolution */
    int32_t dx = gs->p[1].x - gs->p[0].x;
    int32_t dy = gs->p[1].y - gs->p[0].y;
    int32_t adx = (dx < 0) ? -dx : dx;
    int32_t ady = (dy < 0) ? -dy : dy;
    const int32_t min_sep = 42 * FP_ONE;
    if (adx < min_sep && ady < 60 * FP_ONE) {
        int32_t push = (min_sep - adx) / 2;
        if (dx >= 0) {
            gs->p[0].x -= push;
            gs->p[1].x += push;
        } else {
            gs->p[0].x += push;
            gs->p[1].x -= push;
        }
    }

    /* Update hurtboxes and resolve melee hits with SIMD AABB overlap */
    int32_t hurt[2][4];
    for (int i = 0; i < 2; i++) {
        hurt[i][0] = gs->p[i].x - 20 * FP_ONE;
        hurt[i][1] = gs->p[i].y;
        hurt[i][2] = gs->p[i].x + 20 * FP_ONE;
        hurt[i][3] = gs->p[i].y + 84 * FP_ONE;
    }

    uint16_t inps[2] = { in0, in1 };
    int32_t hit0 = gs->p[0].hitbox_active && aabb_overlap_simd(gs->p[0].hitbox, hurt[1]);
    int32_t hit1 = gs->p[1].hitbox_active && aabb_overlap_simd(gs->p[1].hitbox, hurt[0]);
    if (hit0) {
        int32_t dmg = (gs->p[0].move_id == 2) ? 620 : 340;
        apply_hit(gs, 0, 1, dmg, 5 * FP_ONE, inps[1]);
        gs->p[0].hitbox_active = 0;
    }
    if (hit1) {
        int32_t dmg = (gs->p[1].move_id == 2) ? 620 : 340;
        apply_hit(gs, 1, 0, dmg, 5 * FP_ONE, inps[0]);
        gs->p[1].hitbox_active = 0;
    }

    /* Projectiles */
    for (int i = 0; i < MAX_PROJECTILES; i++) {
        Projectile *pr = &gs->proj[i];
        if (!pr->active) continue;
        pr->x += pr->vx;
        pr->y += pr->vy;
        pr->ttl--;
        if (pr->ttl <= 0 || pr->x < STAGE_LEFT || pr->x > STAGE_RIGHT) {
            pr->active = 0;
            continue;
        }
        int32_t pbox[4] = { pr->x - 14 * FP_ONE, pr->y - 14 * FP_ONE,
                            pr->x + 14 * FP_ONE, pr->y + 14 * FP_ONE };
        int32_t def = pr->owner ^ 1;
        if (aabb_overlap_simd(pbox, hurt[def])) {
            apply_hit(gs, pr->owner, def, pr->dmg, 4 * FP_ONE, inps[def]);
            pr->active = 0;
        }
    }

    glorp_splitmix64(&gs->sim_rng);
}

uint64_t game_state_fnv(const GameState *gs) {
    uint64_t h = glorp_fnv1a64_init();
    const uint32_t *w = (const uint32_t *)gs;
    size_t nwords = sizeof(GameState) / 4;
    for (size_t i = 0; i < nwords; i++) {
        h ^= (uint64_t)w[i];
        h *= 1099511628211ULL;
    }
    return h;
}
