#ifndef KAFKA_CRC32C_H
#define KAFKA_CRC32C_H

#include <stddef.h>
#include <stdint.h>

void crc32c_init(void);
uint32_t crc32c_update(uint32_t crc, const uint8_t* data, size_t len);
uint32_t crc32c_compute(const uint8_t* data, size_t len);

#endif
