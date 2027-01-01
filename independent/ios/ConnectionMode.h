// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
enum { H6WiredMode = 0, H6LocalMode = 1 };
typedef struct { unsigned mode, running; } H6ConnectionMode;
static inline H6ConnectionMode h6ConnectionMode(unsigned selected) {
    H6ConnectionMode state = {selected == H6LocalMode ? H6LocalMode : H6WiredMode, 0};
    return state;
}
static inline int h6SelectConnectionMode(H6ConnectionMode *state, unsigned selected) {
    if (state->running || selected > H6LocalMode) return 0;
    state->mode = selected; return 1;
}
static inline int h6BeginConnection(H6ConnectionMode *state) {
    if (state->running) return 0;
    state->running = 1; return 1;
}
static inline void h6EndConnection(H6ConnectionMode *state) { state->running = 0; }
