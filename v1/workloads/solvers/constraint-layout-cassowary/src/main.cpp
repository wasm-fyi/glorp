#include "layout_json.hpp"
#include "glorp_shim.h"
#include <string.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

static const char* IDE_LAYOUT_JSON = R"JSON({
  "boxes": [
    {"id": "win",      "min_w": 640, "min_h": 400, "pref_w": 1280, "pref_h": 760},
    {"id": "toolbar",  "min_w": 640, "min_h": 40,  "pref_h": 44},
    {"id": "explorer", "min_w": 160, "min_h": 200, "pref_w": 240},
    {"id": "editor",   "min_w": 280, "min_h": 200},
    {"id": "terminal", "min_w": 280, "min_h": 110, "pref_h": 180},
    {"id": "status",   "min_w": 640, "min_h": 22,  "pref_h": 24}
  ],
  "constraints": [
    {"terms": [["win.x", 1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["win.y", 1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["toolbar.x", 1], ["win.x", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["toolbar.y", 1], ["win.y", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["toolbar.w", 1], ["win.w", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["status.x", 1], ["win.x", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["status.w", 1], ["win.w", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["status.b", 1], ["win.b", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["explorer.x", 1], ["win.x", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["explorer.y", 1], ["toolbar.b", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["explorer.b", 1], ["status.y", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["editor.x", 1], ["explorer.r", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["editor.y", 1], ["toolbar.b", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["editor.r", 1], ["win.r", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["terminal.x", 1], ["explorer.r", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["terminal.y", 1], ["editor.b", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["terminal.r", 1], ["win.r", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["terminal.b", 1], ["status.y", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["explorer.w", 1], ["win.w", -0.22]], "const": 0, "op": "eq", "strength": "medium"},
    {"terms": [["terminal.h", 1], ["win.h", -0.28]], "const": 0, "op": "eq", "strength": "medium"}
  ],
  "edits": [
    {"target": "win.w", "frames": [1280, 1024, 800, 680, 640, 960, 1440, 1920]},
    {"target": "win.h", "frames": [760, 600, 480, 410, 720, 1080]},
    {"target": "explorer.w", "frames": [200, 320, 450, 180, 260]},
    {"target": "terminal.h", "frames": [140, 260, 380, 120, 200]}
  ]
})JSON";

static const char* MOBILE_CARD_JSON = R"JSON({
  "boxes": [
    {"id": "screen", "min_w": 320, "min_h": 480, "pref_w": 390, "pref_h": 844},
    {"id": "nav",    "min_w": 320, "min_h": 48,  "pref_h": 56},
    {"id": "hero",   "min_w": 280, "min_h": 120, "pref_h": 180},
    {"id": "col_a",  "min_w": 120, "min_h": 120},
    {"id": "col_b",  "min_w": 120, "min_h": 120},
    {"id": "cta",    "min_w": 200, "min_h": 44,  "pref_h": 52}
  ],
  "constraints": [
    {"terms": [["screen.x", 1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["screen.y", 1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["nav.x", 1], ["screen.x", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["nav.y", 1], ["screen.y", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["nav.w", 1], ["screen.w", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["hero.x", 1], ["screen.x", -1]], "const": -16, "op": "eq", "strength": "required"},
    {"terms": [["hero.r", 1], ["screen.r", -1]], "const": 16, "op": "eq", "strength": "required"},
    {"terms": [["hero.y", 1], ["nav.b", -1]], "const": -16, "op": "eq", "strength": "required"},
    {"terms": [["col_a.x", 1], ["screen.x", -1]], "const": -16, "op": "eq", "strength": "required"},
    {"terms": [["col_b.x", 1], ["col_a.r", -1]], "const": -12, "op": "eq", "strength": "required"},
    {"terms": [["col_b.r", 1], ["screen.r", -1]], "const": 16, "op": "eq", "strength": "required"},
    {"terms": [["col_a.w", 1], ["col_b.w", -1]], "const": 0, "op": "eq", "strength": "strong"},
    {"terms": [["col_a.y", 1], ["hero.b", -1]], "const": -16, "op": "eq", "strength": "required"},
    {"terms": [["col_b.y", 1], ["hero.b", -1]], "const": -16, "op": "eq", "strength": "required"},
    {"terms": [["col_a.h", 1], ["col_b.h", -1]], "const": 0, "op": "eq", "strength": "required"},
    {"terms": [["cta.x", 1], ["screen.x", -1]], "const": -24, "op": "eq", "strength": "required"},
    {"terms": [["cta.r", 1], ["screen.r", -1]], "const": 24, "op": "eq", "strength": "required"},
    {"terms": [["cta.y", 1], ["col_a.b", -1]], "const": -16, "op": "ge", "strength": "required"},
    {"terms": [["cta.b", 1], ["screen.b", -1]], "const": 20, "op": "eq", "strength": "required"},
    {"terms": [["hero.h", 1], ["screen.h", -0.25]], "const": 0, "op": "eq", "strength": "medium"}
  ],
  "edits": [
    {"target": "screen.w", "frames": [390, 360, 320, 428, 768, 375]},
    {"target": "screen.h", "frames": [844, 667, 568, 1024, 812]}
  ]
})JSON";

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    LayoutResult r1 = runJsonLayoutSpec(IDE_LAYOUT_JSON, strlen(IDE_LAYOUT_JSON));
    LayoutResult r2 = runJsonLayoutSpec(MOBILE_CARD_JSON, strlen(MOBILE_CARD_JSON));
    LayoutResult r3 = runResponsiveDashboardDragSuite();

    if (r1.verifiedChecks != 164 || r2.verifiedChecks != 86 || r3.verifiedChecks != 33 || r3.dualPivots == 0) {
        __builtin_trap();
    }

    uint64_t acc = glorp_fnv1a64_init();
    acc = glorp_fnv1a64_u64(acc, r1.hash);
    acc = glorp_fnv1a64_u64(acc, r1.pivots);
    acc = glorp_fnv1a64_u64(acc, r1.dualPivots);
    acc = glorp_fnv1a64_u64(acc, r1.verifiedChecks);

    acc = glorp_fnv1a64_u64(acc, r2.hash);
    acc = glorp_fnv1a64_u64(acc, r2.pivots);
    acc = glorp_fnv1a64_u64(acc, r2.dualPivots);
    acc = glorp_fnv1a64_u64(acc, r2.verifiedChecks);

    acc = glorp_fnv1a64_u64(acc, r3.hash);
    acc = glorp_fnv1a64_u64(acc, r3.pivots);
    acc = glorp_fnv1a64_u64(acc, r3.dualPivots);
    acc = glorp_fnv1a64_u64(acc, r3.verifiedChecks);
    return acc;
}
