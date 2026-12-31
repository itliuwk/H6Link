// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

typedef enum {
    H6VideoFatal, H6VideoRetry, H6VideoWaitForeground, H6VideoRestartSession
} H6VideoRecoveryDecision;

typedef struct {
    unsigned attempts, background, suspended;
    double windowStart, nextAttempt;
} H6VideoRecoveryPolicy;

// VideoToolbox resource/session errors, using the system VTErrors.h values.
// Invalid data, unsupported formats and authorization errors remain fatal.
static inline H6VideoRecoveryDecision h6VideoRecoveryError(H6VideoRecoveryPolicy *state, int status, double now) {
    if (status != -12903 && status != -12911 && status != -12912 &&
        status != -12913 && status != -12915 && status != -17690 && status != -17691) return H6VideoFatal;
    if (!state->attempts || now - state->windowStart >= 10) {
        state->attempts = 0; state->windowStart = now;
    }
    if (state->attempts >= 3) {
        state->suspended = 1;
        return state->background ? H6VideoWaitForeground : H6VideoRestartSession;
    }
    state->attempts++;
    state->nextAttempt = now + .25 * (1u << (state->attempts - 1));
    return H6VideoRetry;
}

static inline unsigned h6VideoRecoveryReady(const H6VideoRecoveryPolicy *state, double now) {
    return !state->suspended && now >= state->nextAttempt;
}

static inline unsigned h6VideoRecoveryForeground(H6VideoRecoveryPolicy *state) {
    unsigned needed = state->attempts || state->suspended;
    *state = (H6VideoRecoveryPolicy){0};
    return needed;
}
