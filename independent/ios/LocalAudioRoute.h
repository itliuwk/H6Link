// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
// The same-device receiver must never render PCM into its own CarAudio/AirPlay
// output. Bound speaker override requests across route-notification storms.
typedef struct { unsigned attempts; double retryAt; int reportedLimit; } H6LocalRouteRecovery;
enum { H6LocalRouteReady, H6LocalRouteWait, H6LocalRouteTrySpeaker, H6LocalRouteLimit };
static inline int h6LocalRouteStep(H6LocalRouteRecovery *state, int remote, double now) {
    if (!remote) return H6LocalRouteReady;
    if (now < state->retryAt) return H6LocalRouteWait;
    if (state->attempts >= 3) {
        if (state->reportedLimit) return H6LocalRouteWait;
        state->reportedLimit=1; return H6LocalRouteLimit;
    }
    state->attempts++; state->retryAt=now+2;
    return H6LocalRouteTrySpeaker;
}
