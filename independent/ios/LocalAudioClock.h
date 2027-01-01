// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include "CarLifeOutput/Media.h"

enum { H6LocalAudioBuffers = 3 };
// AVAudioPlayerNode consumes a bounded number of chunks on the hardware clock.
// Its completions release slots. Allow filling those slots ahead of wall time,
// while preserving the common mixer's prebuffer, short cues and gap policy.
static inline int h6TakeLocalPCM(AudioMixer *mixer, FrameTime now, unsigned queued,
                                  unsigned char out[AudioChunk]) {
    if (queued >= H6LocalAudioBuffers) return 0;
    if (mixer->deadline > now) now = mixer->deadline;
    return takePCM(mixer, now, out);
}
