// SPDX-License-Identifier: GPL-3.0-or-later
#ifdef H6_WITH_CARPLAY
#import "PreviewView.h"
#import "PreviewGeometry.h"
#import <UIKit/UIGestureRecognizerSubclass.h>

// Recognize immediately so the page scroll view cannot steal a CarPlay drag.
@interface H6PreviewGesture : UIGestureRecognizer
@property(nonatomic, strong) UITouch *finger;
@property(nonatomic) CGPoint point;
@end
@implementation H6PreviewGesture
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if(self.finger) { for(UITouch *touch in touches) [self ignoreTouch:touch forEvent:event]; return; }
    self.finger=touches.anyObject; self.point=[self.finger locationInView:self.view]; self.state=UIGestureRecognizerStateBegan;
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if([touches containsObject:self.finger]) { self.point=[self.finger locationInView:self.view]; self.state=UIGestureRecognizerStateChanged; }
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if([touches containsObject:self.finger]) { self.point=[self.finger locationInView:self.view]; self.state=UIGestureRecognizerStateEnded; }
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    self.state=UIGestureRecognizerStateCancelled;
}
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
- (void)reset { [super reset]; self.finger=nil; }
@end

@interface H6PreviewView () <UIGestureRecognizerDelegate> {
    UIImageView *picture;
    UILabel *placeholder;
    H6PreviewGesture *gesture;
    BOOL sending;
}
@end
@implementation H6PreviewView
- (instancetype)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])) {
        self.backgroundColor=UIColor.blackColor; self.layer.cornerRadius=12; self.clipsToBounds=YES;
        self.accessibilityIdentifier=@"CarPlay.LivePreview";
        picture=[UIImageView new]; picture.contentMode=UIViewContentModeScaleAspectFit;
        picture.translatesAutoresizingMaskIntoConstraints=NO; [self addSubview:picture];
        placeholder=[UILabel new]; placeholder.numberOfLines=0; placeholder.textAlignment=NSTextAlignmentCenter;
        placeholder.font=[UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        placeholder.textColor=[UIColor colorWithWhite:.65 alpha:1]; placeholder.translatesAutoresizingMaskIntoConstraints=NO;
        [self addSubview:placeholder];
        [NSLayoutConstraint activateConstraints:@[
            [picture.leadingAnchor constraintEqualToAnchor:self.leadingAnchor], [picture.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [picture.topAnchor constraintEqualToAnchor:self.topAnchor], [picture.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [placeholder.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [placeholder.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16],
            [placeholder.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16]]];
        gesture=[[H6PreviewGesture alloc] initWithTarget:self action:@selector(handleGesture:)];
        gesture.delegate=self; gesture.cancelsTouchesInView=YES; [self addGestureRecognizer:gesture];
        [self showPlaceholder:@"连接后显示实时 CarPlay 画面" clearImage:YES];
    }
    return self;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    unsigned x,y; CGPoint p=[touch locationInView:self];
    return self.controlEnabled && picture.image && h6PreviewPointWithMode(self.bounds.size.width,self.bounds.size.height,p.x,p.y,0,self.fillsBounds,&x,&y);
}
- (void)handleGesture:(H6PreviewGesture *)recognizer {
    UIGestureRecognizerState state=recognizer.state;
    if(state==UIGestureRecognizerStateCancelled || state==UIGestureRecognizerStateFailed) { [self cancelInteraction]; return; }
    unsigned x,y;
    if(!h6PreviewPointWithMode(self.bounds.size.width,self.bounds.size.height,recognizer.point.x,recognizer.point.y,1,self.fillsBounds,&x,&y)) { [self cancelInteraction]; return; }
    if(state==UIGestureRecognizerStateBegan) sending=self.onTouch && self.onTouch(0,x,y);
    else if(sending && state==UIGestureRecognizerStateChanged) {
        if(!self.onTouch || !self.onTouch(2,x,y)) [self cancelInteraction];
    } else if(state==UIGestureRecognizerStateEnded && sending) {
        sending=NO; if(self.onTouch) self.onTouch(1,x,y);
    }
}
- (void)setControlEnabled:(BOOL)enabled {
    if(_controlEnabled==enabled) return;
    _controlEnabled=enabled;
    if(!enabled) { [self cancelInteraction]; gesture.enabled=NO; } else gesture.enabled=YES;
}
- (void)setFillsBounds:(BOOL)fills {
    if(_fillsBounds==fills) return;
    [self cancelInteraction]; _fillsBounds=fills;
    picture.contentMode=fills ? UIViewContentModeScaleToFill : UIViewContentModeScaleAspectFit;
}
- (void)cancelInteraction {
    if(sending) { sending=NO; if(self.onTouch) self.onTouch(3,0,0); }
}
- (void)showImage:(UIImage *)image { picture.image=image; placeholder.hidden=YES; }
- (void)showPlaceholder:(NSString *)message clearImage:(BOOL)clear {
    [self cancelInteraction]; if(clear) picture.image=nil;
    placeholder.text=message; placeholder.hidden=NO;
}
- (void)didMoveToWindow { [super didMoveToWindow]; if(!self.window) [self cancelInteraction]; }
@end
#endif
