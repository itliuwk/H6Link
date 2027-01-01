// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include <stdio.h>
#include "../ios/ConnectionMode.h"

int main(void) {
    assert(h6ConnectionMode(99).mode == H6WiredMode);
    for (unsigned initial = 0; initial < 2; initial++) {
        H6ConnectionMode state = h6ConnectionMode(initial);
        assert(state.mode == initial && !state.running);
        for (unsigned cycle = 0; cycle < 10000; cycle++) {
            unsigned selected = cycle % 2;
            assert(h6SelectConnectionMode(&state, selected));
            assert(state.mode == selected && h6BeginConnection(&state));
            // Connecting, connected and failed sessions all retain the same lock.
            // Only completed explicit teardown calls h6EndConnection in the UI.
            for (unsigned phase = 0; phase < 4; phase++) {
                assert(!h6BeginConnection(&state));
                assert(!h6SelectConnectionMode(&state, 1 - selected));
                assert(!h6SelectConnectionMode(&state, selected));
                assert(!h6SelectConnectionMode(&state, 99));
                assert(state.mode == selected && state.running);
            }
            h6EndConnection(&state);
            h6EndConnection(&state);
            assert(!state.running && state.mode == selected);
            assert(!h6SelectConnectionMode(&state, 99));
            assert(state.mode == selected);
        }
    }
    puts("PASS: mode defaults, invalid values, duplicate starts, locked connection/failure/teardown phases and 20000 switch cycles");
}
