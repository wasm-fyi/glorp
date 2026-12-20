#include "HsFFI.h"

__attribute__((constructor))
static void initialize_haskell(void) {
    int argc = 1;
    char program[] = "water-allocation";
    char *arguments[] = {program, 0};
    char **argv = arguments;
    hs_init(&argc, &argv);
}
