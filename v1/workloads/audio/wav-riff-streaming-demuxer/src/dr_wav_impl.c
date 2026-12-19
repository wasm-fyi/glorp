#include "glorp_shim.h"

#define DR_WAV_NO_STDIO
#define DR_WAV_IMPLEMENTATION
#define DRWAV_MALLOC(sz) glorp_malloc(sz)
#define DRWAV_REALLOC(p, sz) glorp_realloc(p, sz)
#define DRWAV_FREE(p) glorp_free(p)
#define DRWAV_ASSERT(expression) ((void)0)

#include "dr_wav.h"
