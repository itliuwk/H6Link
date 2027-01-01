// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#import "PublicAPI.h"
NS_ASSUME_NONNULL_BEGIN
// Serialize local audio-session activation and teardown across mode changes.
dispatch_queue_t _Nonnull h6AudioSessionQueue(void);

typedef struct {
    unsigned long long bytes;
    unsigned received, ingressDrops, mixDrops, underruns, rebases;
    unsigned concealedMS, trimmedMS, bufferedMS, ingressMS, blocked, maxLateMS;
    unsigned targetMS, maxArrivalGapMS, graphRecoveries;
    unsigned long long inputFrames, renderedBytes;
} H6AudioStatistics;

// Control methods run on main; appendPCM may run on the decoder queue.
// The worker owns a duplicate socket and is the only writer to port 9240.
@interface H6AudioOutput : NSObject
@property(nullable, copy) void (^onLog)(NSString *message);
- (instancetype)initForLocalPlayback;
- (void)startLocalWithPrebufferFrames:(unsigned)frames completion:(void (^)(void))completion;
- (void)beginWithPrebufferFrames:(unsigned)frames;
- (void)setSocket:(int)socket playing:(BOOL)playing;
- (void)appendPCM:(NSData *)packet;
- (H6AudioStatistics)snapshot;
- (void)stop;
@end
NS_ASSUME_NONNULL_END
