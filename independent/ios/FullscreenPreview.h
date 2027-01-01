// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#ifdef H6_WITH_CARPLAY
#import "PreviewView.h"

@interface H6FullscreenPreview : UIViewController
@property(nonatomic, copy) void (^onClose)(void);
- (instancetype)initWithPreview:(H6PreviewView *)preview;
@end
#endif
