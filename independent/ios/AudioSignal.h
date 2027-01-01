// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <math.h>

// Diagnostics only: samples are never modified or retained. Count samples above
// one signed-16-bit quantization step; this is not a perceptual loudness meter.
typedef struct {
    uint64_t samples, nonzero, invalid;
    float peak;
} H6AudioSignal;

static inline void h6SignalFloat(H6AudioSignal *signal, const float *samples,
                                 unsigned frames, unsigned stride) {
    for (unsigned i = 0; i < frames; i++) {
        float value = samples[(size_t)i * stride];
        signal->samples++;
        if (!isfinite(value)) { signal->invalid++; continue; }
        float magnitude = fabsf(value);
        if (magnitude > signal->peak) signal->peak = magnitude;
        if (magnitude >= 1.0f / 32768.0f) signal->nonzero++;
    }
}

static inline void h6SignalS16LE(H6AudioSignal *signal, const unsigned char *bytes,
                                 unsigned length) {
    for (unsigned i = 0; i + 1 < length; i += 2) {
        int value = (int16_t)((unsigned)bytes[i] | ((unsigned)bytes[i + 1] << 8));
        float magnitude = (value < 0 ? -value : value) / 32768.0f;
        signal->samples++;
        if (value) signal->nonzero++;
        if (magnitude > signal->peak) signal->peak = magnitude;
    }
}
