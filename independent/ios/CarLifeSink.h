// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#import "ProjectionSource.h"

@interface H6CarLifeSink : NSObject
- (instancetype)initWithSource:(id<H6ProjectionSource>)source;
- (void)start;
- (void)stop;
- (void)noteLifecycle:(NSString *)message;
@property(readonly) BOOL running;
#ifdef H6_WITH_CARPLAY
@property(readonly) NSDictionary *dashboard;
@property(readonly) NSDictionary *headUnit;
#endif
@property(readonly) NSString *summary;
@property(readonly) NSString *diagnostics;
@end
