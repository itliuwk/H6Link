// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include "CarLifeOutput/Command.h"

typedef void (*H6InputCallback)(void *context, const CommandFrame *frame, int complete);

// Header bytes 2 and 3 are opaque and do not participate in version matching.
// Share the receive loop between the iOS transport and portable regression tests.
// A callback must not reset or append to this frame.
static void h6FeedInput(CommandFrame *frame, const unsigned char *bytes, unsigned length,
                        H6InputCallback callback, void *context) {
    for (unsigned i = 0; i < length; i++) {
        int complete = appendCommandByte(frame, bytes[i]);
        if (frame->used == sizeof(frame->header)) callback(context, frame, 0);
        if (!complete) continue;
        callback(context, frame, 1);
        *frame = (CommandFrame){0};
    }
}
