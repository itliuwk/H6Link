// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#import "ProjectionSource.h"
#import <UIKit/UIKit.h>

@interface H6CarPlaySource : NSObject <H6ProjectionSource>
- (BOOL)configureSSID:(NSString *)ssid password:(NSString *)password channel:(unsigned)channel;
@property(nonatomic, copy) void (^onPreview)(UIImage *image);
@property(nonatomic, readonly) BOOL previewControlReady;
@property(nonatomic) BOOL localDisplay;
@property(nonatomic, readonly) NSDictionary *localDashboard;
- (void)setPreviewEnabled:(BOOL)enabled;
- (BOOL)previewTouchAction:(unsigned)action x:(unsigned)x y:(unsigned)y;
- (void)cancelPreviewTouch;
- (void)start;
- (void)stop;
- (void)stopWithCompletion:(void (^)(void))completion;
- (void)enterBackground;
- (void)enterForeground;
@end
