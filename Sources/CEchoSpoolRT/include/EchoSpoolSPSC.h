#ifndef ECHOSPOOL_SPSC_H
#define ECHOSPOOL_SPSC_H

#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct EchoSpoolSPSCRing EchoSpoolSPSCRing;
typedef struct EchoSpoolIOProcContext EchoSpoolIOProcContext;

/// Allocates a lock-free SPSC ring buffer. Capacity is rounded up to the next power of two.
EchoSpoolSPSCRing * _Nullable es_spsc_create(uint32_t minCapacitySamples);

/// Securely zero-fills and frees the SPSC ring buffer.
void es_spsc_destroy(EchoSpoolSPSCRing * _Nullable ring);

/// Returns the rounded power-of-two capacity in samples.
uint32_t es_spsc_capacity(const EchoSpoolSPSCRing * _Nonnull ring);

/// Returns number of Float32 samples currently available to read (consumer side).
uint32_t es_spsc_available_read(const EchoSpoolSPSCRing * _Nonnull ring);

/// Writes up to `count` Float32 samples from producer thread. Returns samples written.
/// Never blocks or allocates. Drops excess samples and increments drop counter.
uint32_t es_spsc_write(EchoSpoolSPSCRing * _Nonnull ring, const float * _Nonnull src, uint32_t count);

/// Reads up to `maxCount` Float32 samples from consumer thread. Returns samples read.
uint32_t es_spsc_read(EchoSpoolSPSCRing * _Nonnull ring, float * _Nonnull dst, uint32_t maxCount);

/// Returns total dropped samples since creation or last reset.
uint64_t es_spsc_dropped_samples(const EchoSpoolSPSCRing * _Nonnull ring);

/// Resets indices and zero-fills the backing storage. Call only when producer & consumer are stopped.
void es_spsc_reset_and_wipe(EchoSpoolSPSCRing * _Nonnull ring);

/// Allocates and initializes an IOProc context structure (opaque to Swift to avoid _Atomic header issues).
EchoSpoolIOProcContext * _Nullable es_ioproc_context_create(EchoSpoolSPSCRing * _Nonnull ring,
                                                            uint32_t expectedChannels);

/// Frees an IOProc context structure.
void es_ioproc_context_destroy(EchoSpoolIOProcContext * _Nullable ctx);

void es_ioproc_set_paused(EchoSpoolIOProcContext * _Nonnull ctx, bool paused);
bool es_ioproc_is_paused(const EchoSpoolIOProcContext * _Nonnull ctx);
void es_ioproc_set_expected_channels(EchoSpoolIOProcContext * _Nonnull ctx, uint32_t channels);
uint64_t es_ioproc_total_frames(const EchoSpoolIOProcContext * _Nonnull ctx);
uint64_t es_ioproc_consecutive_zero_frames(const EchoSpoolIOProcContext * _Nonnull ctx);
void es_ioproc_reset_counters(EchoSpoolIOProcContext * _Nonnull ctx);

/// Real-time-safe Core Audio AudioDeviceIOProc callback.
/// Zero heap allocations, zero locks, zero Objective-C or Swift calls.
OSStatus es_coreaudio_ioproc(AudioObjectID inDevice,
                             const AudioTimeStamp * _Nonnull inNow,
                             const AudioBufferList * _Nonnull inInputData,
                             const AudioTimeStamp * _Nonnull inInputTime,
                             AudioBufferList * _Nonnull outOutputData,
                             const AudioTimeStamp * _Nonnull inOutputTime,
                             void * _Nullable inClientData);

#ifdef __cplusplus
}
#endif

#endif /* ECHOSPOOL_SPSC_H */
