// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#ifdef H6_WITH_CARPLAY
#import <UIKit/UIKit.h>
@interface H6PreviewView : UIView
@property(nonatomic, copy) BOOL (^onTouch)(unsigned action, unsigned x, unsigned y);
@property(nonatomic) BOOL controlEnabled;
@property(nonatomic) BOOL fillsBounds;
- (void)showImage:(UIImage *)image;
- (void)showPlaceholder:(NSString *)message clearImage:(BOOL)clear;
- (void)cancelInteraction;
@end
#endif
