// SPDX-License-Identifier: GPL-3.0-or-later
#import "BottomNavigation.h"

// Public iOS 26 API, resolved at runtime so the iOS 16.4 minimum is preserved.
// https://developer.apple.com/documentation/uikit/uiglasseffect?language=objc
@protocol H6GlassMaterial <NSObject>
+ (UIVisualEffect *)effectWithStyle:(NSInteger)style;
@optional
- (void)setInteractive:(BOOL)interactive;
@end

@interface H6BottomNavigation () {
    UIVisualEffectView *glass;
    UIView *selection;
    UIStackView *items;
    NSArray<UIButton *> *buttons;
    CGSize previousItemsSize;
}
@end

@implementation H6BottomNavigation
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.accessibilityIdentifier=@"H6Navigation.Bottom";
        self.layer.shadowColor=UIColor.blackColor.CGColor; self.layer.shadowOffset=CGSizeMake(0,8);
        self.layer.shadowRadius=20; self.layer.shadowOpacity=.30;
        glass=[[UIVisualEffectView alloc] initWithEffect:nil]; glass.clipsToBounds=YES;
        glass.layer.cornerCurve=kCACornerCurveContinuous; [self addSubview:glass];
        selection=[UIView new]; selection.userInteractionEnabled=NO;
        selection.layer.cornerCurve=kCACornerCurveContinuous; [glass.contentView addSubview:selection];
        items=[UIStackView new]; items.axis=UILayoutConstraintAxisHorizontal;
        items.distribution=UIStackViewDistributionFillEqually; items.spacing=4;
        [glass.contentView addSubview:items];
        NSArray *titles=@[@"连接",@"设置",@"诊断"];
        NSArray *symbols=@[@"link",@"slider.horizontal.3",@"waveform.path.ecg"];
        NSArray *identifiers=@[@"H6Navigation.Connection",@"H6Navigation.Settings",@"H6Navigation.Diagnostics"];
        NSMutableArray *controls=[NSMutableArray new];
        for(NSInteger i=0;i<H6PageCount;i++) {
            UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem]; button.tag=i;
            UIButtonConfiguration *config=[UIButtonConfiguration plainButtonConfiguration];
            // The moving selection view owns the only background, including while pressed.
            UIBackgroundConfiguration *background=[UIBackgroundConfiguration clearConfiguration];
            background.backgroundColorTransformer=^UIColor *(UIColor *incoming) { return UIColor.clearColor; };
            config.background=background;
            config.title=titles[i]; config.image=[UIImage systemImageNamed:symbols[i]];
            config.imagePlacement=NSDirectionalRectEdgeTop; config.imagePadding=4;
            config.preferredSymbolConfigurationForImage=[UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightMedium];
            config.contentInsets=NSDirectionalEdgeInsetsMake(6,8,6,8); button.configuration=config;
            button.accessibilityLabel=titles[i]; button.accessibilityIdentifier=identifiers[i];
            button.accessibilityHint=[NSString stringWithFormat:@"第 %ld 项，共 3 项",(long)i+1];
            [button addTarget:self action:@selector(choose:) forControlEvents:UIControlEventTouchUpInside];
            [items addArrangedSubview:button]; [controls addObject:button];
        }
        buttons=controls;
        NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
        for(NSString *name in @[UIAccessibilityReduceTransparencyStatusDidChangeNotification,
             UIAccessibilityDarkerSystemColorsStatusDidChangeNotification, UIAccessibilityReduceMotionStatusDidChangeNotification,
             UIContentSizeCategoryDidChangeNotification])
            [center addObserver:self selector:@selector(refreshAppearance:) name:name object:nil];
        [self refreshAppearance:nil];
    }
    return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (UIFont *)itemFont {
    return [[UIFontMetrics metricsForTextStyle:UIFontTextStyleCaption1]
        scaledFontForFont:[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold] maximumPointSize:22];
}
- (CGSize)intrinsicContentSize {
    return CGSizeMake(UIViewNoIntrinsicMetric,MAX(72,ceil([self itemFont].lineHeight)+44));
}
- (void)refreshAppearance:(NSNotification *)notification {
    BOOL opaque=UIAccessibilityIsReduceTransparencyEnabled();
    BOOL contrast=UIAccessibilityDarkerSystemColorsEnabled();
    UIVisualEffect *effect=nil;
    if(!opaque) {
        // UIGlassEffectStyleRegular = 0. No class reference is hard-linked.
        Class<H6GlassMaterial> material=(Class<H6GlassMaterial>)NSClassFromString(@"UIGlassEffect");
        if([material respondsToSelector:@selector(effectWithStyle:)]) effect=[material effectWithStyle:0];
        if([effect respondsToSelector:@selector(setInteractive:)])
            [(id<H6GlassMaterial>)effect setInteractive:!UIAccessibilityIsReduceMotionEnabled()];
        if(![effect isKindOfClass:UIVisualEffect.class])
            effect=[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
    }
    glass.effect=effect;
    glass.backgroundColor=opaque ? [UIColor colorWithRed:.065 green:.10 blue:.15 alpha:1] : UIColor.clearColor;
    glass.layer.borderColor=[UIColor colorWithWhite:1 alpha:contrast ? .65 : .18].CGColor;
    glass.layer.borderWidth=contrast ? 1.5 : .75;
    selection.backgroundColor=[UIColor colorWithRed:.25 green:.88 blue:.71 alpha:opaque ? .24 : .17];
    UIFont *font=[self itemFont];
    for(UIButton *button in buttons) {
        UIButtonConfiguration *config=button.configuration;
        config.titleTextAttributesTransformer=^NSDictionary<NSAttributedStringKey,id> *(NSDictionary<NSAttributedStringKey,id> *incoming) {
            NSMutableDictionary *attributes=[incoming mutableCopy]; attributes[NSFontAttributeName]=font; return attributes;
        };
        button.configuration=config;
    }
    [self updateSelectionAnimated:NO]; [self invalidateIntrinsicContentSize]; [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if(CGRectIsEmpty(self.bounds)) return;
    glass.frame=self.bounds; glass.layer.cornerRadius=self.bounds.size.height/2;
    items.frame=CGRectInset(glass.bounds,6,6); [items layoutIfNeeded];
    selection.layer.cornerRadius=MAX(0,(self.bounds.size.height-12)/2);
    self.layer.shadowPath=[UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:self.bounds.size.height/2].CGPath;
    if(!CGSizeEqualToSize(previousItemsSize,items.bounds.size)) {
        previousItemsSize=items.bounds.size; [self updateSelectionAnimated:NO];
    }
}
- (void)updateSelectionAnimated:(BOOL)animated {
    for(UIButton *button in buttons) {
        BOOL selected=button.tag==_selectedPage;
        // Keep UIKit out of its selected configuration; expose selection through VoiceOver below.
        button.accessibilityTraits=UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
        UIButtonConfiguration *config=button.configuration;
        config.baseForegroundColor=selected ? [UIColor colorWithRed:.25 green:.88 blue:.71 alpha:1] :
            [UIColor colorWithWhite:UIAccessibilityDarkerSystemColorsEnabled() ? 1 : .83 alpha:1];
        button.configuration=config;
    }
    UIButton *button=buttons[_selectedPage];
    CGRect rect=[items convertRect:button.frame toView:glass.contentView];
    if(animated && !UIAccessibilityIsReduceMotionEnabled() && self.window)
        [UIView animateWithDuration:.22 delay:0 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionCurveEaseInOut
            animations:^{ self->selection.frame=rect; } completion:nil];
    else { [selection.layer removeAllAnimations]; selection.frame=rect; }
}
- (void)setSelectedPage:(H6Page)page {
    if(page<0 || page>=H6PageCount || page==_selectedPage) return;
    _selectedPage=page; [self updateSelectionAnimated:YES];
}
- (void)choose:(UIButton *)button {
    if(button.tag<0 || button.tag>=H6PageCount || button.tag==_selectedPage) return;
    self.selectedPage=(H6Page)button.tag; [self sendActionsForControlEvents:UIControlEventValueChanged];
}
@end
