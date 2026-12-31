// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
// Process-local state. Foreground activations cannot create another launch attempt.
typedef struct { unsigned consumed; } H6LaunchPolicy;
static inline void h6CancelLaunchAttempt(H6LaunchPolicy *policy) { if(policy) policy->consumed=1; }
static inline int h6ConsumeLaunchAttempt(H6LaunchPolicy *policy,int enabled,int running,int background) {
    if(!policy || policy->consumed) return 0;
    policy->consumed=1;
    return enabled && !running && !background;
}
