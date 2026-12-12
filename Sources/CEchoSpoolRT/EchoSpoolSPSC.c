#include "EchoSpoolSPSC.h"

#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define ES_STACK_CHUNK_FRAMES 512

struct EchoSpoolSPSCRing {
    uint32_t capacity;
    uint32_t mask;
    float *buffer;

    _Alignas(64) _Atomic(uint64_t) writeIndex;
    _Alignas(64) _Atomic(uint64_t) readIndex;
    _Alignas(64) _Atomic(uint64_t) droppedSamples;
};

struct EchoSpoolIOProcContext {
    EchoSpoolSPSCRing *ring;
    _Atomic(bool) isPaused;
    _Atomic(uint64_t) totalFramesReceived;
    _Atomic(uint64_t) consecutiveZeroFrames;
    _Atomic(uint32_t) expectedChannels;
};

static uint32_t next_power_of_two(uint32_t v) {
    if (v <= 2) return 2;
    v--;
    v |= v >> 1;
    v |= v >> 2;
    v |= v >> 4;
    v |= v >> 8;
    v |= v >> 16;
    v++;
    return v;
}

static void secure_zero(void *ptr, size_t len) {
    if (!ptr || len == 0) return;
    volatile unsigned char *p = (volatile unsigned char *)ptr;
    while (len--) {
        *p++ = 0;
    }
}

EchoSpoolSPSCRing *es_spsc_create(uint32_t minCapacitySamples) {
    uint32_t cap = next_power_of_two(minCapacitySamples);
    EchoSpoolSPSCRing *ring = (EchoSpoolSPSCRing *)calloc(1, sizeof(EchoSpoolSPSCRing));
    if (!ring) return NULL;

    ring->buffer = (float *)calloc(cap, sizeof(float));
    if (!ring->buffer) {
        free(ring);
        return NULL;
    }

    ring->capacity = cap;
    ring->mask = cap - 1;
    atomic_init(&ring->writeIndex, 0);
    atomic_init(&ring->readIndex, 0);
    atomic_init(&ring->droppedSamples, 0);
    return ring;
}

void es_spsc_destroy(EchoSpoolSPSCRing *ring) {
    if (!ring) return;
    if (ring->buffer) {
        secure_zero(ring->buffer, (size_t)ring->capacity * sizeof(float));
        free(ring->buffer);
        ring->buffer = NULL;
    }
    free(ring);
}

uint32_t es_spsc_capacity(const EchoSpoolSPSCRing *ring) {
    return ring->capacity;
}

uint32_t es_spsc_available_read(const EchoSpoolSPSCRing *ring) {
    uint64_t w = atomic_load_explicit(&ring->writeIndex, memory_order_acquire);
    uint64_t r = atomic_load_explicit(&ring->readIndex, memory_order_relaxed);
    uint64_t diff = w - r;
    return diff > ring->capacity ? ring->capacity : (uint32_t)diff;
}

uint32_t es_spsc_write(EchoSpoolSPSCRing *ring, const float *src, uint32_t count) {
    if (count == 0) return 0;

    uint64_t w = atomic_load_explicit(&ring->writeIndex, memory_order_relaxed);
    uint64_t r = atomic_load_explicit(&ring->readIndex, memory_order_acquire);
    uint64_t used = w - r;
    uint64_t freeSpace = (used >= ring->capacity) ? 0 : (ring->capacity - used);

    uint32_t toWrite = (count <= freeSpace) ? count : (uint32_t)freeSpace;
    if (toWrite < count) {
        atomic_fetch_add_explicit(&ring->droppedSamples, (uint64_t)(count - toWrite), memory_order_relaxed);
    }
    if (toWrite == 0) return 0;

    uint32_t startIdx = (uint32_t)(w & ring->mask);
    uint32_t firstPart = ring->capacity - startIdx;
    if (firstPart > toWrite) firstPart = toWrite;
    uint32_t secondPart = toWrite - firstPart;

    memcpy(ring->buffer + startIdx, src, (size_t)firstPart * sizeof(float));
    if (secondPart > 0) {
        memcpy(ring->buffer, src + firstPart, (size_t)secondPart * sizeof(float));
    }

    atomic_store_explicit(&ring->writeIndex, w + toWrite, memory_order_release);
    return toWrite;
}

uint32_t es_spsc_read(EchoSpoolSPSCRing *ring, float *dst, uint32_t maxCount) {
    if (maxCount == 0) return 0;

    uint64_t r = atomic_load_explicit(&ring->readIndex, memory_order_relaxed);
    uint64_t w = atomic_load_explicit(&ring->writeIndex, memory_order_acquire);
    uint64_t avail = w - r;
    if (avail == 0) return 0;

    uint32_t toRead = (avail < maxCount) ? (uint32_t)avail : maxCount;
    uint32_t startIdx = (uint32_t)(r & ring->mask);
    uint32_t firstPart = ring->capacity - startIdx;
    if (firstPart > toRead) firstPart = toRead;
    uint32_t secondPart = toRead - firstPart;

    memcpy(dst, ring->buffer + startIdx, (size_t)firstPart * sizeof(float));
    if (secondPart > 0) {
        memcpy(dst + firstPart, ring->buffer, (size_t)secondPart * sizeof(float));
    }

    atomic_store_explicit(&ring->readIndex, r + toRead, memory_order_release);
    return toRead;
}

uint64_t es_spsc_dropped_samples(const EchoSpoolSPSCRing *ring) {
    return atomic_load_explicit(&ring->droppedSamples, memory_order_relaxed);
}

void es_spsc_reset_and_wipe(EchoSpoolSPSCRing *ring) {
    atomic_store_explicit(&ring->writeIndex, 0, memory_order_release);
    atomic_store_explicit(&ring->readIndex, 0, memory_order_release);
    atomic_store_explicit(&ring->droppedSamples, 0, memory_order_release);
    secure_zero(ring->buffer, (size_t)ring->capacity * sizeof(float));
}

EchoSpoolIOProcContext *es_ioproc_context_create(EchoSpoolSPSCRing *ring,
                                                 uint32_t expectedChannels) {
    EchoSpoolIOProcContext *ctx = (EchoSpoolIOProcContext *)calloc(1, sizeof(EchoSpoolIOProcContext));
    if (!ctx) return NULL;
    ctx->ring = ring;
    atomic_init(&ctx->isPaused, false);
    atomic_init(&ctx->totalFramesReceived, 0);
    atomic_init(&ctx->consecutiveZeroFrames, 0);
    atomic_init(&ctx->expectedChannels, expectedChannels > 0 ? expectedChannels : 2);
    return ctx;
}

void es_ioproc_context_destroy(EchoSpoolIOProcContext *ctx) {
    if (ctx) {
        free(ctx);
    }
}

void es_ioproc_set_paused(EchoSpoolIOProcContext *ctx, bool paused) {
    atomic_store_explicit(&ctx->isPaused, paused, memory_order_relaxed);
}

bool es_ioproc_is_paused(const EchoSpoolIOProcContext *ctx) {
    return atomic_load_explicit(&ctx->isPaused, memory_order_relaxed);
}

void es_ioproc_set_expected_channels(EchoSpoolIOProcContext *ctx, uint32_t channels) {
    atomic_store_explicit(&ctx->expectedChannels, channels > 0 ? channels : 1, memory_order_relaxed);
}

uint64_t es_ioproc_total_frames(const EchoSpoolIOProcContext *ctx) {
    return atomic_load_explicit(&ctx->totalFramesReceived, memory_order_relaxed);
}

uint64_t es_ioproc_consecutive_zero_frames(const EchoSpoolIOProcContext *ctx) {
    return atomic_load_explicit(&ctx->consecutiveZeroFrames, memory_order_relaxed);
}

void es_ioproc_reset_counters(EchoSpoolIOProcContext *ctx) {
    atomic_store_explicit(&ctx->totalFramesReceived, 0, memory_order_relaxed);
    atomic_store_explicit(&ctx->consecutiveZeroFrames, 0, memory_order_relaxed);
}

OSStatus es_coreaudio_ioproc(AudioObjectID inDevice,
                             const AudioTimeStamp *inNow,
                             const AudioBufferList *inInputData,
                             const AudioTimeStamp *inInputTime,
                             AudioBufferList *outOutputData,
                             const AudioTimeStamp *inOutputTime,
                             void *inClientData) {
    (void)inDevice;
    (void)inNow;
    (void)inInputTime;
    (void)outOutputData;
    (void)inOutputTime;

    if (!inClientData || !inInputData || inInputData->mNumberBuffers == 0) {
        return noErr;
    }

    EchoSpoolIOProcContext *ctx = (EchoSpoolIOProcContext *)inClientData;
    if (atomic_load_explicit(&ctx->isPaused, memory_order_relaxed)) {
        return noErr;
    }

    float monoChunk[ES_STACK_CHUNK_FRAMES];
    uint32_t numBuffers = inInputData->mNumberBuffers;

    if (numBuffers == 1) {
        const AudioBuffer *buf = &inInputData->mBuffers[0];
        if (!buf->mData || buf->mDataByteSize == 0) return noErr;
        uint32_t ch = buf->mNumberChannels > 0 ? buf->mNumberChannels : atomic_load_explicit(&ctx->expectedChannels, memory_order_relaxed);
        if (ch == 0) ch = 1;
        uint32_t totalFloatSamples = buf->mDataByteSize / sizeof(float);
        uint32_t totalFrames = totalFloatSamples / ch;
        const float *src = (const float *)buf->mData;

        uint32_t offset = 0;
        const float invCh = 1.0f / (float)ch;
        bool allZero = true;

        while (offset < totalFrames) {
            uint32_t batch = totalFrames - offset;
            if (batch > ES_STACK_CHUNK_FRAMES) batch = ES_STACK_CHUNK_FRAMES;

            for (uint32_t i = 0; i < batch; i++) {
                float sum = 0.0f;
                const uint32_t base = (offset + i) * ch;
                for (uint32_t c = 0; c < ch; c++) {
                    sum += src[base + c];
                }
                float sample = sum * invCh;
                if (sample != 0.0f) {
                    allZero = false;
                }
                monoChunk[i] = sample;
            }
            es_spsc_write(ctx->ring, monoChunk, batch);
            offset += batch;
        }

        atomic_fetch_add_explicit(&ctx->totalFramesReceived, totalFrames, memory_order_relaxed);
        if (allZero) {
            atomic_fetch_add_explicit(&ctx->consecutiveZeroFrames, totalFrames, memory_order_relaxed);
        } else {
            atomic_store_explicit(&ctx->consecutiveZeroFrames, 0, memory_order_relaxed);
        }
    } else {
        const AudioBuffer *first = &inInputData->mBuffers[0];
        if (!first->mData || first->mDataByteSize == 0) return noErr;
        uint32_t totalFrames = first->mDataByteSize / sizeof(float);
        const float invBuffers = 1.0f / (float)numBuffers;
        bool allZero = true;
        uint32_t offset = 0;

        while (offset < totalFrames) {
            uint32_t batch = totalFrames - offset;
            if (batch > ES_STACK_CHUNK_FRAMES) batch = ES_STACK_CHUNK_FRAMES;

            for (uint32_t i = 0; i < batch; i++) {
                float sum = 0.0f;
                for (uint32_t b = 0; b < numBuffers; b++) {
                    const AudioBuffer *ab = &inInputData->mBuffers[b];
                    if (ab->mData && (offset + i) * sizeof(float) < ab->mDataByteSize) {
                        const float *p = (const float *)ab->mData;
                        sum += p[offset + i];
                    }
                }
                float sample = sum * invBuffers;
                if (sample != 0.0f) {
                    allZero = false;
                }
                monoChunk[i] = sample;
            }
            es_spsc_write(ctx->ring, monoChunk, batch);
            offset += batch;
        }

        atomic_fetch_add_explicit(&ctx->totalFramesReceived, totalFrames, memory_order_relaxed);
        if (allZero) {
            atomic_fetch_add_explicit(&ctx->consecutiveZeroFrames, totalFrames, memory_order_relaxed);
        } else {
            atomic_store_explicit(&ctx->consecutiveZeroFrames, 0, memory_order_relaxed);
        }
    }

    return noErr;
}
