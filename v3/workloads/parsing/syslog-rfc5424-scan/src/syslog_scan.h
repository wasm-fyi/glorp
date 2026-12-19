#ifndef SYSLOG_SCAN_H
#define SYSLOG_SCAN_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

typedef struct {
    const char *ptr;
    size_t len;
} syslog_slice_t;

typedef struct {
    syslog_slice_t key;
    char *unescaped_val;
    size_t val_len;
} syslog_sd_param_t;

typedef struct {
    syslog_slice_t sd_id;
    syslog_sd_param_t *params;
    size_t param_count;
} syslog_sd_elem_t;

typedef struct {
    uint8_t facility;
    uint8_t severity;
    uint8_t version;
    syslog_slice_t timestamp;
    syslog_slice_t hostname;
    syslog_slice_t app_name;
    syslog_slice_t procid;
    syslog_slice_t msgid;
    syslog_sd_elem_t *sd_elems;
    size_t sd_count;
    syslog_slice_t msg;
} syslog_msg_t;

int syslog_parse_rfc5424(const char *buf, size_t len, syslog_msg_t *out);

extern void syslog_exn_reset(void);
extern int32_t syslog_exn_guard(int32_t kind, int32_t arg0, int32_t arg1);
extern int32_t syslog_exn_fault_digest(void);

#endif /* SYSLOG_SCAN_H */
