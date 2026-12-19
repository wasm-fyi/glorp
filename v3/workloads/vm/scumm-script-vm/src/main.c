#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "scumm_vm.h"

uint32_t benchmark(void) {
    glorp_heap_reset();
    scumm_init();

    int32_t boot_arg = 1;
    scumm_start_script(0, 5, &boot_arg, 1);
    scumm_run_ticks(180);

    uint32_t summary[6];
    summary[0] = (uint32_t)room_checksum();
    summary[1] = (uint32_t)room_var_get(1);
    summary[2] = (uint32_t)room_obj_get(10);
    summary[3] = scumm_get_ops();
    summary[4] = scumm_get_switches();
    summary[5] = scumm_get_cutscenes();

    return XXH32(summary, sizeof(summary), 0x5343554Du);
}
