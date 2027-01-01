// SPDX-License-Identifier: GPL-3.0-or-later
#ifdef H6_WITH_CARPLAY
#import "FullscreenPreview.h"
#import "FullscreenGeometry.h"
#import "Settings.h"

@interface H6FullscreenPreview () {
    H6PreviewView *preview;
    UIView *canvas;
    UIButton *exitButton;
    CGSize previousSize;
    CGRect previousPreviewRect;
}
@end

@implementation H6FullscreenPreview
- (instancetype)initWithPreview:(H6PreviewView *)view {
    if ((self=[super initWithNibName:nil bundle:nil])) {
        preview=view; self.modalPresentationStyle=UIModalPresentationFullScreen;
        self.modalPresentationCapturesStatusBarAppearance=YES;
    }
    return self;
}
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation { return UIInterfaceOrientationLandscapeRight; }
// Use auto-hiding rather than deferring the bottom gesture, which can retain
// a visible home indicator. System navigation stays available.
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return UIRectEdgeNone; }
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self setNeedsStatusBarAppearanceUpdate]; [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    [self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
    [self setNeedsUpdateOfSupportedInterfaceOrientations];
    UIWindowScene *scene=self.view.window.windowScene;
    if (scene) [scene requestGeometryUpdateWithPreferences:[[UIWindowSceneGeometryPreferencesIOS alloc]
        initWithInterfaceOrientations:UIInterfaceOrientationMaskLandscape] errorHandler:^(NSError *error) {
            [H6Journal append:[@"系统横屏请求失败：" stringByAppendingString:error.localizedDescription]];
        }];
    else [H6Journal append:@"全屏窗口缺少 UIWindowScene，系统横屏不可用"];
    [H6Journal append:[NSString stringWithFormat:@"进入系统全屏 · 场景 %@ · 隐藏状态栏与自动收起主屏指示条",scene ? @"已绑定" : @"未绑定"]];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor=UIColor.blackColor;
    canvas=[UIView new]; canvas.backgroundColor=UIColor.blackColor; [self.view addSubview:canvas];
    canvas.accessibilityIdentifier=@"CarPlay.FullscreenCanvas";
    [preview cancelInteraction]; [preview removeFromSuperview];
    preview.layer.cornerRadius=0; preview.translatesAutoresizingMaskIntoConstraints=YES; preview.fillsBounds=NO;
    preview.autoresizingMask=UIViewAutoresizingNone;
    [canvas addSubview:preview];
    UIButton *exit=[UIButton buttonWithType:UIButtonTypeSystem];
    exitButton=exit;
    UIButtonConfiguration *config=[UIButtonConfiguration filledButtonConfiguration];
    config.image=[UIImage systemImageNamed:@"xmark"];
    config.preferredSymbolConfigurationForImage=[UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
    config.cornerStyle=UIButtonConfigurationCornerStyleCapsule;
    config.baseBackgroundColor=[UIColor colorWithWhite:.10 alpha:.88]; config.baseForegroundColor=UIColor.whiteColor;
    config.contentInsets=NSDirectionalEdgeInsetsMake(10,10,10,10); exit.configuration=config;
    exit.accessibilityLabel=@"关闭全屏";
    exit.accessibilityIdentifier=@"CarPlay.ExitFullscreen";
    [exit addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [canvas addSubview:exit];
    UIAccessibilityCustomAction *close=[[UIAccessibilityCustomAction alloc] initWithName:@"退出全屏" target:self selector:@selector(closeAccessible:)];
    preview.accessibilityCustomActions=@[close];
}
- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange]; [self.view setNeedsLayout];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds=self.view.bounds; UIEdgeInsets safe=self.view.safeAreaInsets; H6FullscreenLayout layout;
    if (!h6FullscreenLayout(bounds.size.width,bounds.size.height,safe.top,safe.left,safe.bottom,safe.right,&layout)) return;
    H6FullscreenContent content;
    if (!h6FullscreenContent(&layout,&content)) return;
    CGRect pictureRect=CGRectMake(content.x,content.y,content.width,content.height);
    if (!CGRectEqualToRect(previousPreviewRect,pictureRect)) {
        [preview cancelInteraction]; previousPreviewRect=pictureRect;
        [H6Journal append:[NSString stringWithFormat:@"全屏等比例画面 %.0f,%.0f %.0f×%.0f · 安全区 %.0f/%.0f/%.0f/%.0f",
            content.x,content.y,content.width,content.height,layout.top,layout.left,layout.bottom,layout.right]];
    }
    if (!CGSizeEqualToSize(previousSize,bounds.size)) {
        [preview cancelInteraction]; previousSize=bounds.size;
        [H6Journal append:[NSString stringWithFormat:@"全屏窗口 %.0f×%.0f · 系统方向 %ld",bounds.size.width,bounds.size.height,(long)self.view.window.windowScene.interfaceOrientation]];
    }
    // Set bounds and center, never frame, on a transformed view. UIKit converts
    // gesture locations into preview coordinates through the rotated hierarchy.
    canvas.bounds=CGRectMake(0,0,layout.width,layout.height);
    canvas.center=CGPointMake(CGRectGetMidX(bounds),CGRectGetMidY(bounds));
    canvas.transform=layout.rotated ? CGAffineTransformMakeRotation(M_PI_2) : CGAffineTransformIdentity;
    preview.frame=pictureRect;
    exitButton.frame=CGRectMake(content.closeX,content.closeY,content.closeSize,content.closeSize);
    [canvas layoutIfNeeded];
}
- (void)close { [preview cancelInteraction]; if(self.onClose) self.onClose(); }
- (BOOL)closeAccessible:(UIAccessibilityCustomAction *)action { [self close]; return YES; }
- (BOOL)accessibilityPerformEscape { [self close]; return YES; }
@end
#endif
