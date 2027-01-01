// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#import "PublicAPI.h"

// Main-thread contract. Each NSData is one complete Annex B access unit.
// NSData owns its bytes until the socket write completes. Reset starts a new
// decode sequence. Discard drops queued media but keeps the session alive.
// Audio messages use the shared C mixer's type-2 PCM format.
@protocol H6ProjectionSource
@property(readonly) BOOL ready;
@property(readonly) NSString * _Nonnull name;
@property(readonly) NSString * _Nonnull detail;
@property(readonly) unsigned maxFPS;
- (void)start;
- (void)stop;
- (void)reset;
- (void)discardMedia;
- (NSData * _Nullable)nextVideo;
- (NSData * _Nullable)nextAudio;
// Set once on main before starting. Delivery runs on the audio decoder queue.
- (void)setAudioConsumer:(void (^ _Nonnull)(NSData * _Nonnull))consumer;
- (void)touchKind:(unsigned)kind action:(unsigned)action x:(unsigned)x y:(unsigned)y;
- (BOOL)hardKey:(unsigned)key;
@end

@interface H6TestSource : NSObject <H6ProjectionSource>
- (instancetype _Nonnull)init;
@end
