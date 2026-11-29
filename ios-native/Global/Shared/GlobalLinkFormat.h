#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#define GLOBAL_LINK_MAGIC UINT64_C(0x455043474c303031)
#define GLOBAL_LINK_HEADER_BYTES 12
#define GLOBAL_LINK_MAX_SAMPLES 4096
#define GLOBAL_LINK_RATE 48000
#define GLOBAL_LINK_CHANNELS 2

// The wire uses the native little-endian format of iPhoneOS. Each record is
// framed independently because recv() can split it at any byte.
static inline void globalLinkWriteHeader(uint8_t *output, uint32_t count) {
    const uint64_t magic = GLOBAL_LINK_MAGIC;
    memcpy(output, &magic, sizeof(magic));
    memcpy(output + sizeof(magic), &count, sizeof(count));
}

enum GlobalLinkRecord { GlobalLinkIncomplete, GlobalLinkInvalid, GlobalLinkReady };

static inline enum GlobalLinkRecord globalLinkReadHeader(const uint8_t *bytes, size_t length, uint32_t *samples) {
    if (length < GLOBAL_LINK_HEADER_BYTES) return GlobalLinkIncomplete;
    uint64_t magic;
    uint32_t count;
    memcpy(&magic, bytes, sizeof(magic));
    memcpy(&count, bytes + sizeof(magic), sizeof(count));
    if (magic != GLOBAL_LINK_MAGIC || !count || (count % GLOBAL_LINK_CHANNELS) || count > GLOBAL_LINK_MAX_SAMPLES)
        return GlobalLinkInvalid;
    if (length < GLOBAL_LINK_HEADER_BYTES + count * sizeof(float)) return GlobalLinkIncomplete;
    *samples = count;
    return GlobalLinkReady;
}

static inline uint32_t globalLinkFreeSamples(uint64_t written, uint64_t read, uint32_t capacity) {
    const uint64_t buffered = written - read;
    return buffered < capacity ? (uint32_t)(capacity - buffered) : 0;
}
