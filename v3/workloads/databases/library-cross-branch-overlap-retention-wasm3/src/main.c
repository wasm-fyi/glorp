#include "sqlite3.h"
#include "glorp_shim.h"
#include "query.h"
#include <string.h>

static int deny_open(sqlite3_vfs *vfs, const char *filename, sqlite3_file *file, int flags, int *output) {
    (void)vfs; (void)filename; (void)file; (void)flags; (void)output;
    return SQLITE_CANTOPEN;
}

static int deny_delete(sqlite3_vfs *vfs, const char *filename, int sync_directory) {
    (void)vfs; (void)filename; (void)sync_directory;
    return SQLITE_IOERR_DELETE;
}

static int absent(sqlite3_vfs *vfs, const char *filename, int flags, int *result) {
    (void)vfs; (void)filename; (void)flags;
    *result = 0;
    return SQLITE_OK;
}

static int full_path(sqlite3_vfs *vfs, const char *filename, int capacity, char *output) {
    (void)vfs;
    size_t length = strlen(filename);
    if (capacity < 1 || length >= (size_t)capacity) return SQLITE_CANTOPEN;
    memcpy(output, filename, length + 1);
    return SQLITE_OK;
}

static int fixed_random(sqlite3_vfs *vfs, int size, char *output) {
    (void)vfs;
    // This VFS exists only for deterministic, in-memory benchmark fixtures.
    for (int i = 0; i < size; ++i) output[i] = (char)(i * 73 + 17);
    return size;
}

static int fixed_time(sqlite3_vfs *vfs, double *output) {
    (void)vfs;
    *output = 2460000.0;
    return SQLITE_OK;
}

static int elapsed(sqlite3_vfs *vfs, int microseconds) {
    (void)vfs;
    return microseconds;
}

int sqlite3_os_init(void) {
    static sqlite3_vfs vfs = {
        .iVersion = 1, .szOsFile = sizeof(sqlite3_file), .mxPathname = 512,
        .zName = "glorp-in-memory", .xOpen = deny_open, .xDelete = deny_delete,
        .xAccess = absent, .xFullPathname = full_path, .xRandomness = fixed_random,
        .xSleep = elapsed, .xCurrentTime = fixed_time,
    };
    return sqlite3_vfs_register(&vfs, 1);
}

int sqlite3_os_end(void) { return SQLITE_OK; }

static void require_ok(int status) {
    if (status != SQLITE_OK) __builtin_trap();
}

static void ingest(sqlite3 *db, int trace) {
    require_ok(sqlite3_exec(db,
        "CREATE TABLE branch(id INTEGER PRIMARY KEY,parent INTEGER NOT NULL);"
        "CREATE TABLE event(id INTEGER PRIMARY KEY,day INTEGER,branch INTEGER,"
        "title INTEGER,medium INTEGER,minutes INTEGER,renewed INTEGER);"
        "WITH RECURSIVE n(x) AS (VALUES(0) UNION ALL SELECT x+1 FROM n WHERE x<47) "
        "INSERT INTO branch SELECT x,CASE WHEN x=0 THEN -1 ELSE (x-1)/3 END FROM n;"
        "BEGIN;", 0, 0, 0));
    sqlite3_stmt *insert;
    require_ok(sqlite3_prepare_v2(db, "INSERT INTO event VALUES(?,?,?,?,?,?,?)", -1, &insert, 0));
    for (int i = 0; i < 8192; ++i) {
        int day = (i / 213 + 7 * trace) % 39;
        int branch = (31 * i + 17 * (i / 13) + 11 * trace) % 48;
        int title = (73 * i + 29 * (i / 19) + 43 * trace) % 911;
        int medium = (title / 7 + trace + 11 * i) % 5;
        int minutes = 5 + (53 * title + 17 * branch + 83 * i) % 421;
        int renewed = (7 * i + title + trace) % 17 <= 5;
        require_ok(sqlite3_bind_int(insert, 1, i));
        require_ok(sqlite3_bind_int(insert, 2, day));
        require_ok(sqlite3_bind_int(insert, 3, branch));
        require_ok(sqlite3_bind_int(insert, 4, title));
        require_ok(sqlite3_bind_int(insert, 5, medium));
        require_ok(sqlite3_bind_int(insert, 6, minutes));
        require_ok(sqlite3_bind_int(insert, 7, renewed));
        if (sqlite3_step(insert) != SQLITE_DONE) __builtin_trap();
        require_ok(sqlite3_reset(insert));
    }
    require_ok(sqlite3_finalize(insert));
    require_ok(sqlite3_exec(db,
        "COMMIT; CREATE INDEX circulation_title_day ON event(title,day,id);"
        "CREATE INDEX circulation_branch_day ON event(branch,day,medium);",
        0, 0, 0));
}

int benchmark(void) {
    int digest = 17;
    for (int trace = 0; trace < 4; trace++) {
        glorp_heap_reset();
        sqlite3 *db;
        require_ok(sqlite3_open(":memory:", &db));
        ingest(db, trace);
        sqlite3_stmt *select;
        require_ok(sqlite3_prepare_v2(db, reporting_query, -1, &select, 0));
        int fields = sqlite3_column_count(select);
        int status;
        while ((status = sqlite3_step(select)) == SQLITE_ROW) {
            for (int i = 0; i < fields; ++i) {
                digest = (31 * digest + sqlite3_column_int(select, i)) % 16777213;
            }
        }
        if (status != SQLITE_DONE) __builtin_trap();
        require_ok(sqlite3_finalize(select));
        require_ok(sqlite3_close(db));
        require_ok(sqlite3_shutdown());
    }
    return digest;
}
