#ifndef H6_WITH_CARPLAY
#include "LegacyMain.inc"
#else
// SPDX-License-Identifier: GPL-3.0-or-later
#import "CarLifeSink.h"
#import "Settings.h"
#import "WiFiCredentials.h"
#import "LaunchPolicy.h"
#import "ConnectionMode.h"
#import "AudioOutput.h"
#import "Version.h"
#ifdef H6_WITH_CARPLAY
#import "CarPlaySource.h"
#import "PreviewView.h"
#import "FullscreenPreview.h"
#import "BottomNavigation.h"
#endif

static UIColor *H6Ink(void) { return [UIColor colorWithRed:.91 green:.95 blue:1 alpha:1]; }
static UIColor *H6Muted(void) { return [UIColor colorWithRed:.59 green:.67 blue:.77 alpha:1]; }
static UIColor *H6Accent(void) { return [UIColor colorWithRed:.25 green:.88 blue:.71 alpha:1]; }
static UILabel *H6Label(NSString *text, CGFloat size, UIFontWeight weight) {
    UILabel *label=[UILabel new]; label.text=text; label.numberOfLines=0;
    label.font=[UIFont systemFontOfSize:size weight:weight]; label.textColor=H6Ink();
    label.adjustsFontForContentSizeCategory=YES;
    label.font=[[UIFontMetrics defaultMetrics] scaledFontForFont:label.font];
    return label;
}

@interface H6Controller : UIViewController {
    H6CarLifeSink *sink;
    H6CarPlaySource *carplay;
    H6ConnectionMode connectionMode;
    H6AudioOutput *localAudio;
    NSMutableArray<NSString *> *localAudioLog;
    NSString *localAudioRoute;
    H6AudioStatistics lastLocalAudio;
    BOOL stoppingConnection, localOldIdle;
    H6PreviewView *preview;
    UIView *previewHost;
    H6FullscreenPreview *fullscreen;
    UIButton *fullscreenButton;
    BOOL closingFullscreen;
    UISwitch *previewSwitch, *autoConnectSwitch;
    UILabel *wifiSaveLabel;
    NSTimer *wifiSaveTimer;
    BOOL wifiDirty, credentialsReadable;
    NSString *savedSSID, *savedPassword, *launchNotice;
    NSInteger savedChannel;
    UIStackView *wifiProfiles;
    NSMutableArray<UIControl *> *wifiProfileControls;
    H6LaunchPolicy launchPolicy;
    BOOL appBackground, previewActive;
    NSTimer *refresh;
    UIBackgroundTaskIdentifier transitionTask;
    H6BottomNavigation *navigation;
    UISegmentedControl *mode, *quality, *displayMode;
    UITextField *ssid, *password, *channel;
    UIButton *connect, *exportButton;
    UILabel *stateLabel, *usbLabel, *statsLabel, *formatLabel, *profileLabel, *hintLabel;
    UITextView *detail;
    NSArray<UIScrollView *> *pages;
    NSMutableArray<UIControl *> *configurationControls;
    NSMutableDictionary<NSString *, UISegmentedControl *> *options;
    NSInteger chosenMode;
    NSString *lastDiagnostics, *localSoundStatus;
}
- (void)stop;
- (void)enterBackground;
- (void)enterForeground;
- (void)attemptLaunchConnection;
- (void)closeFullscreenPreview;
- (BOOL)persistWiFiAddingToList:(BOOL)addToList;
- (void)reloadWiFiProfiles;
- (void)fillWiFiProfile:(NSString *)name;
- (void)deleteWiFiProfile:(NSString *)name;
@end

@implementation H6Controller
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation { return UIInterfaceOrientationPortrait; }
- (UIStackView *)stack:(UIView *)parent {
    UIStackView *stack=[UIStackView new]; stack.axis=UILayoutConstraintAxisVertical; stack.spacing=14;
    stack.translatesAutoresizingMaskIntoConstraints=NO; [parent addSubview:stack];
    return stack;
}
- (UIStackView *)card:(UIStackView *)parent title:(NSString *)text caption:(NSString *)caption {
    UIStackView *card=[UIStackView new]; card.axis=UILayoutConstraintAxisVertical; card.spacing=14;
    card.backgroundColor=[UIColor colorWithRed:.065 green:.10 blue:.15 alpha:1]; card.layer.cornerRadius=20;
    card.layoutMargins=UIEdgeInsetsMake(20,20,20,20); card.layoutMarginsRelativeArrangement=YES;
    [card addArrangedSubview:H6Label(text,19,UIFontWeightSemibold)];
    if(caption.length) { UILabel *label=H6Label(caption,13,UIFontWeightRegular); label.textColor=H6Muted(); [card addArrangedSubview:label]; }
    [parent addArrangedSubview:card]; return card;
}
- (UIButton *)button:(NSString *)text action:(SEL)selector primary:(BOOL)primary {
    UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *config=primary ? [UIButtonConfiguration filledButtonConfiguration] : [UIButtonConfiguration tintedButtonConfiguration];
    config.title=text; config.cornerStyle=UIButtonConfigurationCornerStyleLarge;
    config.baseBackgroundColor=primary ? H6Accent() : [UIColor colorWithRed:.13 green:.22 blue:.29 alpha:1];
    config.baseForegroundColor=primary ? [UIColor colorWithRed:.02 green:.12 blue:.12 alpha:1] : H6Ink();
    config.contentInsets=NSDirectionalEdgeInsetsMake(16,18,16,18); button.configuration=config;
    [button addTarget:self action:selector forControlEvents:UIControlEventTouchUpInside]; return button;
}
- (UITextField *)field:(NSString *)placeholder secure:(BOOL)secure {
    UITextField *field=[UITextField new]; field.placeholder=placeholder; field.secureTextEntry=secure;
    field.textColor=H6Ink(); field.backgroundColor=[UIColor colorWithRed:.10 green:.15 blue:.21 alpha:1];
    field.layer.cornerRadius=10; field.font=[UIFont systemFontOfSize:16];
    field.leftView=[[UIView alloc] initWithFrame:CGRectMake(0,0,12,44)]; field.leftViewMode=UITextFieldViewModeAlways;
    field.autocorrectionType=UITextAutocorrectionTypeNo; field.autocapitalizationType=UITextAutocapitalizationTypeNone;
    field.returnKeyType=UIReturnKeyDone; field.clearButtonMode=UITextFieldViewModeWhileEditing;
    field.accessibilityLabel=placeholder; [field.heightAnchor constraintGreaterThanOrEqualToConstant:48].active=YES;
    [field addTarget:self action:@selector(dismissKeyboard) forControlEvents:UIControlEventEditingDidEndOnExit];
    [configurationControls addObject:field]; return field;
}
- (UISegmentedControl *)option:(UIStackView *)card title:(NSString *)name key:(NSString *)key values:(NSArray *)values labels:(NSArray *)labels {
    UILabel *label=H6Label(name,14,UIFontWeightMedium); [card addArrangedSubview:label];
    UISegmentedControl *control=[[UISegmentedControl alloc] initWithItems:labels];
    control.accessibilityLabel=name; control.accessibilityIdentifier=key;
    control.selectedSegmentIndex=[values indexOfObject:@([H6Settings integer:key])];
    control.selectedSegmentTintColor=[UIColor colorWithRed:.17 green:.38 blue:.37 alpha:1];
    [control.heightAnchor constraintGreaterThanOrEqualToConstant:36].active=YES;
    [control addTarget:self action:@selector(optionChanged:) forControlEvents:UIControlEventValueChanged];
    [card addArrangedSubview:control]; options[key]=control; [configurationControls addObject:control]; return control;
}
- (NSArray *)values:(NSString *)key {
    return @{@"H6FPS":@[@10,@15,@20],@"H6CRF":@[@18,@20,@21,@22,@24,@26],@"H6Mbps":@[@6,@8,@10,@12,@14],
             @"H6AudioBuffer":@[@60,@80,@120,@160],@"H6RightHand":@[@0,@1],@"H6KeepAwake":@[@0,@1]}[key];
}
- (void)viewDidLoad {
    [super viewDidLoad]; [H6Settings registerDefaults]; self.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;
    self.view.backgroundColor=[UIColor colorWithRed:.025 green:.045 blue:.075 alpha:1];
    configurationControls=[NSMutableArray new]; options=[NSMutableDictionary new];
    carplay=[H6CarPlaySource new]; sink=[[H6CarLifeSink alloc] initWithSource:carplay]; transitionTask=UIBackgroundTaskInvalid;
    connectionMode=h6ConnectionMode((unsigned)[H6Settings integer:@"H6DisplayMode"]);
    carplay.localDisplay=connectionMode.mode==H6LocalMode;
    UILabel *brand=H6Label(@"H6Link",32,UIFontWeightBold); brand.translatesAutoresizingMaskIntoConstraints=NO;
    UILabel *edition=H6Label(@"INDEPENDENT  /  " H6_VERSION,11,UIFontWeightSemibold); edition.textColor=H6Accent(); edition.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:brand]; [self.view addSubview:edition];
    navigation=[H6BottomNavigation new]; navigation.translatesAutoresizingMaskIntoConstraints=NO;
    [navigation addTarget:self action:@selector(selectPage) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:navigation];
    UILayoutGuide *safe=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [brand.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24], [brand.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16],
        [brand.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-24],
        [edition.topAnchor constraintEqualToAnchor:brand.bottomAnchor constant:4], [edition.leadingAnchor constraintEqualToAnchor:brand.leadingAnchor],
        [navigation.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [navigation.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],
        [navigation.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-10]]];
    NSMutableArray *scrolls=[NSMutableArray new], *stacks=[NSMutableArray new];
    for(NSInteger i=0;i<H6PageCount;i++) {
        UIScrollView *scroll=[UIScrollView new]; scroll.translatesAutoresizingMaskIntoConstraints=NO;
        scroll.delaysContentTouches=NO;
        scroll.keyboardDismissMode=UIScrollViewKeyboardDismissModeInteractive; scroll.alwaysBounceVertical=YES;
        [self.view addSubview:scroll];
        [NSLayoutConstraint activateConstraints:@[[scroll.topAnchor constraintEqualToAnchor:edition.bottomAnchor constant:16],
            [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],[scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
            [scroll.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor]]];
        UIStackView *stack=[self stack:scroll]; stack.spacing=16;
        [NSLayoutConstraint activateConstraints:@[[stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:12],
            [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:20],
            [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-20],
            [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],
            [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40]]];
        [scrolls addObject:scroll]; [stacks addObject:stack];
    }
    pages=scrolls;
    UIStackView *card=[self card:stacks[0] title:@"连接 CarPlay" caption:@"先连接 Wi-Fi。有线模式需插入 USB 并打开车机 CarLife；本机模式在手机上显示与播放。请在停车时操作。"];
    stateLabel=H6Label(@"尚未连接",23,UIFontWeightSemibold); stateLabel.textColor=H6Accent(); [card addArrangedSubview:stateLabel];
    usbLabel=H6Label(@"USB 0 / 6",14,UIFontWeightMedium); [card addArrangedSubview:usbLabel];
    connect=[self button:@"开始连接" action:@selector(toggle) primary:YES]; [card addArrangedSubview:connect];
    hintLabel=H6Label(@"连接前可在设置页调整 Wi-Fi 与画质。",13,UIFontWeightRegular); hintLabel.textColor=H6Muted(); [card addArrangedSubview:hintLabel];
    card=[self card:stacks[0] title:@"CarPlay 实时预览" caption:@"可点击、滑动和横屏全屏。本机画面 1280×720 HD，最高跟随所选帧率；有线预览最高 10 fps。请在停车时使用。"];
    UIStackView *previewRow=[UIStackView new]; previewRow.axis=UILayoutConstraintAxisHorizontal; previewRow.alignment=UIStackViewAlignmentCenter;
    [previewRow addArrangedSubview:H6Label(@"显示实时画面",14,UIFontWeightMedium)];
    previewSwitch=[UISwitch new]; previewSwitch.on=YES; previewSwitch.onTintColor=H6Accent();
    previewSwitch.accessibilityLabel=@"显示 CarPlay 实时预览";
    [previewSwitch addTarget:self action:@selector(updatePreview) forControlEvents:UIControlEventValueChanged];
    [previewRow addArrangedSubview:previewSwitch]; [card addArrangedSubview:previewRow];
    previewHost=[UIView new]; [previewHost.heightAnchor constraintEqualToAnchor:previewHost.widthAnchor multiplier:9.0/16.0].active=YES;
    [card addArrangedSubview:previewHost]; preview=[H6PreviewView new]; [self attachInlinePreview];
    fullscreenButton=[self button:@"横屏全屏" action:@selector(openFullscreenPreview) primary:NO];
    fullscreenButton.accessibilityIdentifier=@"CarPlay.EnterFullscreen"; [card addArrangedSubview:fullscreenButton];
    __weak H6Controller *previewOwner=self;
    preview.onTouch=^BOOL(unsigned action,unsigned x,unsigned y) {
        H6Controller *owner=previewOwner;
        return owner && [owner->carplay previewTouchAction:action x:x y:y];
    };
    carplay.onPreview=^(UIImage *image) {
        H6Controller *owner=previewOwner;
        if(!owner || !owner->previewActive) return;
        [owner->preview showImage:image]; owner->preview.controlEnabled=owner->carplay.previewControlReady;
    };
    card=[self card:stacks[0] title:@"音画与触控" caption:@"声音计数表示已提交的 PCM 数据，实际效果请以当前输出设备为准。"];
    formatLabel=H6Label(@"等待车机协商",16,UIFontWeightSemibold); [card addArrangedSubview:formatLabel];
    statsLabel=H6Label(@"",15,UIFontWeightRegular); [card addArrangedSubview:statsLabel];
    card=[self card:stacks[0] title:@"当前参数" caption:nil]; profileLabel=H6Label([H6Settings summary],14,UIFontWeightRegular); [card addArrangedSubview:profileLabel];

    card=[self card:stacks[1] title:@"连接模式" caption:@"默认使用有线车机。开始连接后即锁定模式，连接失败也需先点“停止连接”，清理完成后才能切换。"];
    displayMode=[[UISegmentedControl alloc] initWithItems:@[@"有线车机",@"本机 CarPlay"]];
    displayMode.selectedSegmentIndex=connectionMode.mode;
    displayMode.accessibilityLabel=@"连接模式"; displayMode.accessibilityIdentifier=@"H6DisplayMode";
    [displayMode addTarget:self action:@selector(changeDisplayMode) forControlEvents:UIControlEventValueChanged];
    [card addArrangedSubview:displayMode]; [configurationControls addObject:displayMode];
    card=[self card:stacks[1] title:@"输入与网络" caption:@"两种模式均需可用 Wi-Fi 或个人热点。本机模式直接启动 CarPlay，无需车机和 USB。Wi-Fi 密码只保存到本机钥匙串，不进入诊断日志。"];
    mode=[[UISegmentedControl alloc] initWithItems:@[@"CarPlay 音画",@"USB 测试画面"]]; mode.selectedSegmentIndex=0;
    [mode addTarget:self action:@selector(changeMode) forControlEvents:UIControlEventValueChanged]; [card addArrangedSubview:mode]; [configurationControls addObject:mode];
    ssid=[self field:@"当前 Wi-Fi 名称" secure:NO]; ssid.text=[[NSUserDefaults standardUserDefaults] stringForKey:@"H6WiFiName"];
    password=[self field:@"Wi-Fi 密码，开放网络留空" secure:YES];
    password.textContentType=UITextContentTypePassword;
    channel=[self field:@"Wi-Fi 信道（1–196）" secure:NO];
    channel.text=[NSString stringWithFormat:@"%ld",(long)[H6Settings integer:@"H6Channel"]]; channel.keyboardType=UIKeyboardTypeNumberPad;
    [card addArrangedSubview:ssid]; [card addArrangedSubview:password]; [card addArrangedSubview:channel];
    wifiSaveLabel=H6Label(@"尚未保存 Wi-Fi 配置",13,UIFontWeightRegular); wifiSaveLabel.textColor=H6Muted();
    [card addArrangedSubview:wifiSaveLabel];
    UIButton *saveWiFi=[self button:@"保存 Wi-Fi" action:@selector(saveWiFi) primary:NO];
    [card addArrangedSubview:saveWiFi]; [configurationControls addObject:saveWiFi];
    UILabel *profilesTitle=H6Label(@"已保存的 Wi-Fi",15,UIFontWeightSemibold); [card addArrangedSubview:profilesTitle];
    UILabel *profilesHint=H6Label(@"点击条目填入名称、密码和信道。点“保存 Wi-Fi”新增或覆盖同名配置；输入时仅自动保存草稿。",13,UIFontWeightRegular);
    profilesHint.textColor=H6Muted(); [card addArrangedSubview:profilesHint];
    wifiProfiles=[UIStackView new]; wifiProfiles.axis=UILayoutConstraintAxisVertical; wifiProfiles.spacing=10;
    wifiProfiles.accessibilityIdentifier=@"H6WiFi.SavedProfiles"; [card addArrangedSubview:wifiProfiles];
    wifiProfileControls=[NSMutableArray new];
    [self loadWiFi];
    for(UITextField *field in @[ssid,password,channel]) {
        [field addTarget:self action:@selector(wifiEdited) forControlEvents:UIControlEventEditingChanged];
        [field addTarget:self action:@selector(wifiEditingEnded) forControlEvents:UIControlEventEditingDidEnd];
    }
    UIStackView *autoRow=[UIStackView new]; autoRow.axis=UILayoutConstraintAxisHorizontal; autoRow.alignment=UIStackViewAlignmentCenter;
    [autoRow addArrangedSubview:H6Label(@"启动时自动开始连接",15,UIFontWeightMedium)];
    autoConnectSwitch=[UISwitch new]; autoConnectSwitch.on=[H6Settings integer:@"H6AutoConnect"]!=0; autoConnectSwitch.onTintColor=H6Accent();
    autoConnectSwitch.accessibilityLabel=@"启动时自动开始连接";
    [autoConnectSwitch addTarget:self action:@selector(autoConnectChanged) forControlEvents:UIControlEventValueChanged];
    [autoRow addArrangedSubview:autoConnectSwitch]; [card addArrangedSubview:autoRow];
    UILabel *autoHint=H6Label(@"仅在每次冷启动时尝试一次。切回前台、手动断开及连接失败后不会再次自动连接。开关修改从下次启动生效。",13,UIFontWeightRegular);
    autoHint.textColor=H6Muted(); [card addArrangedSubview:autoHint];
    card=[self card:stacks[1] title:@"画质" caption:@"有线车机输出 1280×720，CRF 与码率用于车机编码。本机模式只解码显示 1280×720 HD，跟随帧率上限，不使用 CRF 与码率。"];
    quality=[[UISegmentedControl alloc] initWithItems:@[@"流畅",@"均衡",@"高清",@"自定义"]]; quality.selectedSegmentIndex=[H6Settings integer:@"H6Quality"];
    [quality addTarget:self action:@selector(qualityChanged) forControlEvents:UIControlEventValueChanged]; [card addArrangedSubview:quality]; [configurationControls addObject:quality];
    [self option:card title:@"输出帧率上限" key:@"H6FPS" values:[self values:@"H6FPS"] labels:@[@"10 fps",@"15 fps",@"20 fps"]];
    [self option:card title:@"压缩质量 CRF · 数值越低，细节越多" key:@"H6CRF" values:[self values:@"H6CRF"] labels:@[@"18",@"20",@"21",@"22",@"24",@"26"]];
    [self option:card title:@"VBV 码率上限 · Mbps，允许短时突发" key:@"H6Mbps" values:[self values:@"H6Mbps"] labels:@[@"6",@"8",@"10",@"12",@"14"]];
    card=[self card:stacks[1] title:@"声音与使用习惯" caption:@"较大的音频预缓冲可吸收更多到达抖动，同时增加声音延迟。80 ms 沿用当前版本。"];
    [self option:card title:@"音频预缓冲" key:@"H6AudioBuffer" values:[self values:@"H6AudioBuffer"] labels:@[@"60 ms",@"80 ms",@"120 ms",@"160 ms"]];
    [self option:card title:@"CarPlay 驾驶位" key:@"H6RightHand" values:[self values:@"H6RightHand"] labels:@[@"左侧",@"右侧"]];
    [self option:card title:@"连接时前台保持亮屏" key:@"H6KeepAwake" values:[self values:@"H6KeepAwake"] labels:@[@"关闭",@"开启"]];
    UIButton *reset=[self button:@"恢复默认参数" action:@selector(resetSettings) primary:NO]; [stacks[1] addArrangedSubview:reset]; [configurationControls addObject:reset];

    card=[self card:stacks[H6PageDiagnostics] title:@"诊断与导出" caption:@"导出当前摘要、车机信息、设置及本次会话日志。最多保留 8 MiB 事件，切换页面不会清空。新建连接会开始新日志，退出应用后不保留。"];
    exportButton=[self button:@"导出诊断文件" action:@selector(exportDiagnostics) primary:YES]; [card addArrangedSubview:exportButton];
    [card addArrangedSubview:[self button:@"复制当前摘要" action:@selector(copyDiagnostics) primary:NO]];
    detail=[UITextView new]; detail.editable=NO; detail.selectable=YES; detail.backgroundColor=UIColor.clearColor;
    detail.font=[UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular]; detail.textColor=H6Muted();
    detail.accessibilityLabel=@"实时诊断摘要"; [detail.heightAnchor constraintEqualToConstant:460].active=YES; [card addArrangedSubview:detail];
    [self.view bringSubviewToFront:navigation];
    [self selectPage]; [self startRefresh]; [self update:0];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat bottom=ceil(navigation.bounds.size.height)+24;
    for(UIScrollView *page in pages) {
        UIEdgeInsets inset=page.contentInset; inset.bottom=bottom;
        if(!UIEdgeInsetsEqualToEdgeInsets(page.contentInset,inset)) page.contentInset=inset;
        UIEdgeInsets indicators=UIEdgeInsetsMake(0,0,bottom,0);
        if(!UIEdgeInsetsEqualToEdgeInsets(page.verticalScrollIndicatorInsets,indicators)) page.verticalScrollIndicatorInsets=indicators;
    }
}
- (void)loadWiFi {
    NSError *error=nil; NSDictionary *record=[H6WiFiCredentials loadWithError:&error];
    credentialsReadable=error==nil;
    if(record) {
        ssid.text=record[@"ssid"]; password.text=record[@"password"];
        channel.text=[record[@"channel"] stringValue];
        savedSSID=[ssid.text copy]; savedPassword=[password.text copy]; savedChannel=[record[@"channel"] integerValue];
        [H6Settings setInteger:savedChannel key:@"H6Channel"];
        wifiSaveLabel.text=@"已读取上次填写的 Wi-Fi 配置";
    } else if(error) {
        wifiSaveLabel.text=error.localizedDescription;
    } else {
        wifiSaveLabel.text=@"输入后自动保存草稿，点“保存 Wi-Fi”加入列表。开放网络密码留空。";
    }
    [self reloadWiFiProfiles];
}
- (BOOL)persistWiFi {
    return [self persistWiFiAddingToList:NO];
}
- (BOOL)persistWiFiAddingToList:(BOOL)addToList {
    [wifiSaveTimer invalidate]; wifiSaveTimer=nil;
    if(!wifiDirty && !addToList) return credentialsReadable;
    NSString *name=ssid.text ?: @"", *secret=password.text ?: @"";
    NSScanner *scanner=[NSScanner scannerWithString:channel.text ?: @""]; NSInteger value=0;
    if(![scanner scanInteger:&value] || !scanner.isAtEnd || value<1 || value>196) {
        wifiSaveLabel.text=@"Wi-Fi 信道应为 1–196，配置尚未保存。"; return NO;
    }
    if(!addToList && credentialsReadable && [name isEqualToString:savedSSID] &&
       [secret isEqualToString:savedPassword] && value==savedChannel) {
        wifiDirty=NO; wifiSaveLabel.text=@"Wi-Fi 草稿已保存，下次启动自动填入"; return YES;
    }
    NSError *error=nil;
    if(![H6WiFiCredentials saveSSID:name password:secret channel:value addToList:addToList error:&error]) {
        wifiSaveLabel.text=error.localizedDescription ?: @"Wi-Fi 配置保存失败，本次仍可手动连接。"; return NO;
    }
    savedSSID=[name copy]; savedPassword=[secret copy]; savedChannel=value; wifiDirty=NO; credentialsReadable=YES;
    [H6Settings setInteger:value key:@"H6Channel"];
    wifiSaveLabel.text=addToList ? @"Wi-Fi 已保存到列表，同名配置已更新" : @"Wi-Fi 草稿已保存，下次启动自动填入";
    if(addToList) [self reloadWiFiProfiles];
    return YES;
}
- (void)wifiEdited {
    wifiDirty=YES; wifiSaveLabel.text=@"正在保存 Wi-Fi 草稿…";
    [wifiSaveTimer invalidate];
    wifiSaveTimer=[NSTimer scheduledTimerWithTimeInterval:.4 target:self selector:@selector(wifiEditingEnded) userInfo:nil repeats:NO];
}
- (void)wifiEditingEnded { [self persistWiFi]; }
- (void)saveWiFi {
    if([self isRunning]) return;
    [self dismissKeyboard]; [self persistWiFiAddingToList:YES];
}
- (void)reloadWiFiProfiles {
    for(UIView *row in wifiProfiles.arrangedSubviews) { [wifiProfiles removeArrangedSubview:row]; [row removeFromSuperview]; }
    [wifiProfileControls removeAllObjects];
    NSError *error=nil; NSArray<NSDictionary *> *records=[H6WiFiCredentials savedNetworksWithError:&error];
    if(error || !records.count) {
        UILabel *empty=H6Label(error ? @"已保存的 Wi-Fi 暂时无法读取，请解锁设备后重试。" : @"暂无保存的 Wi-Fi",13,UIFontWeightRegular);
        empty.textColor=H6Muted(); [wifiProfiles addArrangedSubview:empty];
        if(error) wifiSaveLabel.text=error.localizedDescription;
        return;
    }
    __weak H6Controller *owner=self;
    for(NSDictionary *record in records) {
        NSString *name=record[@"ssid"];
        UIStackView *row=[UIStackView new]; row.axis=UILayoutConstraintAxisHorizontal; row.spacing=8; row.alignment=UIStackViewAlignmentCenter;
        UIButton *fill=[UIButton buttonWithType:UIButtonTypeSystem];
        UIButtonConfiguration *style=[UIButtonConfiguration tintedButtonConfiguration];
        style.title=name; style.subtitle=[NSString stringWithFormat:@"信道 %@ · 点击填入",record[@"channel"]];
        style.titleAlignment=UIButtonConfigurationTitleAlignmentLeading;
        style.baseForegroundColor=H6Ink(); style.baseBackgroundColor=[UIColor colorWithRed:.10 green:.18 blue:.24 alpha:1];
        style.contentInsets=NSDirectionalEdgeInsetsMake(12,12,12,12); style.cornerStyle=UIButtonConfigurationCornerStyleMedium;
        fill.configuration=style; fill.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeading;
        fill.titleLabel.numberOfLines=0;
        fill.accessibilityLabel=[NSString stringWithFormat:@"填入 Wi-Fi %@，信道 %@",name,record[@"channel"]];
        fill.accessibilityIdentifier=@"H6WiFi.FillProfile";
        [fill addAction:[UIAction actionWithHandler:^(UIAction *action) { [owner fillWiFiProfile:name]; }] forControlEvents:UIControlEventTouchUpInside];
        UIButton *remove=[UIButton buttonWithType:UIButtonTypeSystem];
        [remove setTitle:@"删除" forState:UIControlStateNormal]; [remove setTitleColor:UIColor.systemRedColor forState:UIControlStateNormal];
        remove.accessibilityLabel=[NSString stringWithFormat:@"删除 Wi-Fi %@",name]; remove.accessibilityIdentifier=@"H6WiFi.DeleteProfile";
        [remove.widthAnchor constraintGreaterThanOrEqualToConstant:52].active=YES; [remove.heightAnchor constraintGreaterThanOrEqualToConstant:44].active=YES;
        [remove setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [remove setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [remove addAction:[UIAction actionWithHandler:^(UIAction *action) { [owner deleteWiFiProfile:name]; }] forControlEvents:UIControlEventTouchUpInside];
        fill.enabled=remove.enabled=![self isRunning];
        [wifiProfileControls addObjectsFromArray:@[fill,remove]];
        [row addArrangedSubview:fill]; [row addArrangedSubview:remove]; [wifiProfiles addArrangedSubview:row];
    }
}
- (void)fillWiFiProfile:(NSString *)name {
    if([self isRunning]) return;
    [self dismissKeyboard]; [wifiSaveTimer invalidate]; wifiSaveTimer=nil;
    NSError *error=nil; NSDictionary *record=[H6WiFiCredentials profileForSSID:name error:&error];
    if(!record) { wifiSaveLabel.text=error.localizedDescription; [self reloadWiFiProfiles]; return; }
    ssid.text=record[@"ssid"]; password.text=record[@"password"]; channel.text=[record[@"channel"] stringValue];
    wifiDirty=YES;
    if([self persistWiFi]) wifiSaveLabel.text=@"已填入名称、密码和信道，可开始连接或修改后保存";
}
- (void)deleteWiFiProfile:(NSString *)name {
    if([self isRunning] || self.presentedViewController) return;
    [self dismissKeyboard]; [wifiSaveTimer invalidate]; wifiSaveTimer=nil;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"删除 Wi-Fi"
        message:[NSString stringWithFormat:@"删除“%@”保存的名称、密码和信道？",name] preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak H6Controller *owner=self;
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        H6Controller *controller=owner; if(!controller || [controller isRunning]) return;
        [controller->wifiSaveTimer invalidate]; controller->wifiSaveTimer=nil;
        NSError *error=nil;
        if(![H6WiFiCredentials removeSSID:name error:&error]) { controller->wifiSaveLabel.text=error.localizedDescription; return; }
        if([controller->ssid.text isEqualToString:name]) {
            controller->ssid.text=@""; controller->password.text=@"";
            controller->savedSSID=@""; controller->savedPassword=@"";
            controller->savedChannel=[controller->channel.text integerValue]; controller->wifiDirty=NO; controller->credentialsReadable=YES;
        }
        controller->wifiSaveLabel.text=@"已删除保存的 Wi-Fi"; [controller reloadWiFiProfiles];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)autoConnectChanged {
    [H6Settings setInteger:autoConnectSwitch.on ? 1 : 0 key:@"H6AutoConnect"];
    [self dismissKeyboard]; [self persistWiFi];
}
- (void)attemptLaunchConnection {
    [self loadViewIfNeeded];
    if(!h6ConsumeLaunchAttempt(&launchPolicy,[H6Settings integer:@"H6AutoConnect"]!=0,[self isRunning],appBackground)) return;
    if(!credentialsReadable || !savedSSID.length || !ssid.text.length) {
        launchNotice=@"本次启动未自动连接，请先在设置中保存可用的 Wi-Fi 配置，再手动连接。";
        [self update:0]; return;
    }
    [self startConnectionAutomatically:YES];
}
- (void)startRefresh {
    if(refresh) return;
    refresh=[NSTimer scheduledTimerWithTimeInterval:.5 target:self selector:@selector(update:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:refresh forMode:NSRunLoopCommonModes];
}
- (void)updatePreview {
    BOOL enabled=!appBackground && !stoppingConnection && chosenMode==0 && [self isRunning] && navigation.selectedPage==H6PageConnection && previewSwitch.on;
    previewActive=enabled;
    [carplay setPreviewEnabled:enabled];
    preview.controlEnabled=enabled && carplay.previewControlReady;
    fullscreenButton.enabled=enabled && carplay.previewControlReady && !fullscreen && !closingFullscreen;
    if(!enabled && !appBackground && fullscreen) [self closeFullscreenPreview];
    if(!enabled) {
        NSString *message=chosenMode!=0 ? @"USB 测试模式不提供 CarPlay 预览" : (!previewSwitch.on ? @"实时预览已关闭" : @"连接后显示实时 CarPlay 画面");
        [preview showPlaceholder:message clearImage:YES];
    } else if(!carplay.previewControlReady) {
        [preview showPlaceholder:@"正在等待 CarPlay 视频…" clearImage:YES];
    }
}
- (void)attachInlinePreview {
    [preview cancelInteraction]; [carplay cancelPreviewTouch]; [preview removeFromSuperview];
    preview.fillsBounds=NO; preview.layer.cornerRadius=12; preview.accessibilityCustomActions=nil; preview.translatesAutoresizingMaskIntoConstraints=NO;
    [previewHost addSubview:preview];
    [NSLayoutConstraint activateConstraints:@[
        [preview.leadingAnchor constraintEqualToAnchor:previewHost.leadingAnchor],
        [preview.trailingAnchor constraintEqualToAnchor:previewHost.trailingAnchor],
        [preview.topAnchor constraintEqualToAnchor:previewHost.topAnchor],
        [preview.bottomAnchor constraintEqualToAnchor:previewHost.bottomAnchor]]];
}
- (void)openFullscreenPreview {
    if(!previewActive || !carplay.previewControlReady || fullscreen || closingFullscreen || self.presentedViewController) return;
    [self dismissKeyboard]; [preview cancelInteraction]; [carplay cancelPreviewTouch];
    fullscreen=[[H6FullscreenPreview alloc] initWithPreview:preview];
    __weak H6Controller *owner=self;
    fullscreen.onClose=^{ [owner closeFullscreenPreview]; };
    [self presentViewController:fullscreen animated:NO completion:nil];
    [self updatePreview];
}
- (void)closeFullscreenPreview {
    if(!fullscreen || closingFullscreen) return;
    closingFullscreen=YES; [preview cancelInteraction]; [carplay cancelPreviewTouch];
    [self dismissViewControllerAnimated:NO completion:^{
        self->fullscreen.onClose=nil; self->fullscreen=nil;
        [self attachInlinePreview]; self->closingFullscreen=NO; [self updatePreview];
        [self setNeedsUpdateOfSupportedInterfaceOrientations];
        [self setNeedsStatusBarAppearanceUpdate]; [self setNeedsUpdateOfHomeIndicatorAutoHidden];
        UIWindowScene *scene=self.view.window.windowScene;
        if (scene) [scene requestGeometryUpdateWithPreferences:[[UIWindowSceneGeometryPreferencesIOS alloc]
            initWithInterfaceOrientations:UIInterfaceOrientationMaskPortrait] errorHandler:^(NSError *error) {
                [H6Journal append:[@"恢复竖屏请求失败：" stringByAppendingString:error.localizedDescription]];
            }];
    }];
}
- (void)selectPage { [self dismissKeyboard]; for(NSUInteger i=0;i<pages.count;i++) pages[i].hidden=i!=(NSUInteger)navigation.selectedPage; [self update:0]; }
- (void)dismissKeyboard { [self.view endEditing:YES]; }
- (BOOL)isRunning { return connectionMode.running!=0; }
- (void)changeDisplayMode {
    if(!h6SelectConnectionMode(&connectionMode,(unsigned)displayMode.selectedSegmentIndex)) {
        displayMode.selectedSegmentIndex=connectionMode.mode; return;
    }
    [H6Settings setInteger:connectionMode.mode key:@"H6DisplayMode"];
    if(connectionMode.mode==H6LocalMode && chosenMode!=0) {
        chosenMode=0; mode.selectedSegmentIndex=0;
        sink=[[H6CarLifeSink alloc] initWithSource:carplay];
    }
    carplay.localDisplay=connectionMode.mode==H6LocalMode;
    [self update:0];
}
- (void)changeMode {
    if([self isRunning] || connectionMode.mode==H6LocalMode) { mode.selectedSegmentIndex=chosenMode; return; }
    chosenMode=mode.selectedSegmentIndex;
    sink=[[H6CarLifeSink alloc] initWithSource:chosenMode==0 ? carplay : [H6TestSource new]]; [self update:0];
}
- (void)qualityChanged {
    if([self isRunning]) return;
    [H6Settings applyPreset:quality.selectedSegmentIndex]; [self syncOptions]; [self update:0];
}
- (void)syncOptions {
    for(NSString *key in options) options[key].selectedSegmentIndex=[[self values:key] indexOfObject:@([H6Settings integer:key])];
    quality.selectedSegmentIndex=[H6Settings integer:@"H6Quality"];
}
- (void)optionChanged:(UISegmentedControl *)control {
    if([self isRunning] || control.selectedSegmentIndex<0) return;
    NSString *key=control.accessibilityIdentifier; NSArray *values=[self values:key];
    if((NSUInteger)control.selectedSegmentIndex>=values.count) return;
    [H6Settings setInteger:[values[control.selectedSegmentIndex] integerValue] key:key];
    if([@[@"H6FPS",@"H6CRF",@"H6Mbps"] containsObject:key]) [H6Settings applyPreset:3];
    [self syncOptions]; [self update:0];
}
- (void)resetSettings {
    if([self isRunning]) return;
    displayMode.selectedSegmentIndex=H6WiredMode; [self changeDisplayMode];
    [H6Settings applyPreset:2]; [H6Settings setInteger:80 key:@"H6AudioBuffer"];
    [H6Settings setInteger:0 key:@"H6RightHand"]; [H6Settings setInteger:1 key:@"H6KeepAwake"];
    [H6Settings setInteger:0 key:@"H6AutoConnect"]; autoConnectSwitch.on=NO;
    [H6Settings setInteger:36 key:@"H6Channel"]; channel.text=@"36"; wifiDirty=YES; [self persistWiFi]; [self syncOptions]; [self update:0];
}
- (void)notice:(NSString *)message {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"H6Link" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]]; [self presentViewController:alert animated:YES completion:nil];
}
- (void)toggle {
    h6CancelLaunchAttempt(&launchPolicy); launchNotice=nil;
    [self dismissKeyboard];
    if([self isRunning]) { [self stop]; return; }
    [self startConnectionAutomatically:NO];
}
- (void)startConnectionAutomatically:(BOOL)automatic {
    if([self isRunning]) return;
    [self dismissKeyboard]; [self persistWiFi];
    if(chosenMode==0) {
        NSScanner *scanner=[NSScanner scannerWithString:channel.text ?: @""]; NSInteger value;
        if(![scanner scanInteger:&value] || !scanner.isAtEnd || value<1 || value>196) {
            if(automatic) { launchNotice=@"启动自动连接未成功，Wi-Fi 信道应为 1–196。请修正后手动连接。"; [self update:0]; }
            else [self notice:@"请在设置中输入 1–196 的 Wi-Fi 信道。"];
            return;
        }
        if(![carplay configureSSID:ssid.text ?: @"" password:password.text ?: @"" channel:(unsigned)value]) {
            if(automatic) { launchNotice=@"启动自动连接未成功，请检查 Wi-Fi 设置与网络后手动连接。本次启动不会自动重试。"; [self update:0]; }
            else [self notice:carplay.detail];
            return;
        }
        [H6Settings setInteger:value key:@"H6Channel"];
    }
    launchNotice=automatic ? @"本次启动已发起连接，停止后保持断开。" : nil;
    if(!h6BeginConnection(&connectionMode)) return;
    carplay.localDisplay=connectionMode.mode==H6LocalMode;
    if(connectionMode.mode==H6LocalMode) {
        [H6Journal begin]; [H6Journal append:[H6Settings summary]];
        memset(&lastLocalAudio,0,sizeof(lastLocalAudio));
        localOldIdle=[UIApplication sharedApplication].idleTimerDisabled;
        [UIApplication sharedApplication].idleTimerDisabled=[H6Settings integer:@"H6KeepAwake"]!=0;
        localAudio=[[H6AudioOutput alloc] initForLocalPlayback];
        localAudioLog=[NSMutableArray new]; localAudioRoute=@"本机音频路由尚未就绪";
        localSoundStatus=@"正在准备本机声音输出";
        __weak H6Controller *owner=self; __weak H6AudioOutput *current=localAudio;
        localAudio.onLog=^(NSString *message) {
            H6Controller *controller=owner;
            if(controller && controller->localAudio==current) {
                [H6Journal append:message];
                if([message hasPrefix:@"本机音频路由 "]) controller->localAudioRoute=message;
                [controller->localAudioLog addObject:message];
                if(controller->localAudioLog.count>32) [controller->localAudioLog removeObjectAtIndex:0];
                if(![message hasPrefix:@"音频状态"]) controller->localSoundStatus=message;
            }
        };
        H6AudioOutput *output=localAudio;
        [carplay setAudioConsumer:^(NSData *packet) { [output appendPCM:packet]; }];
        [localAudio startLocalWithPrebufferFrames:(unsigned)[H6Settings integer:@"H6AudioBuffer"]*48 completion:^{
            H6Controller *controller=owner; H6AudioOutput *audio=current;
            if(controller && audio && controller->localAudio==audio && !controller->stoppingConnection && [controller isRunning])
                [controller->carplay start];
        }];
    } else { [sink start]; }
    [self update:0];
}
- (NSString *)diagnostics {
    if(connectionMode.mode!=H6LocalMode) return sink.diagnostics;
    H6AudioStatistics audio=localAudio ? [localAudio snapshot] : lastLocalAudio;
    return [NSString stringWithFormat:@"H6Link Independent " H6_VERSION @"\n模式 本机 CarPlay · %@\n%@\n本机音频提交 %llu 字节 · 接收 %u 包 · 缓冲 %u ms\n本机渲染完成 %llu 字节 · 引擎恢复 %u 次\n缺粮 %u 次 · 补静音 %u ms · 裁旧 %u ms\n交接丢弃 %u 包 · 混音拒绝 %u 包\n%@\n本机输出最近记录（最多 32 条）\n%@\n%@",
            [self isRunning] ? (stoppingConnection ? @"正在断开" : carplay.localDashboard[@"state"]) : @"已断开",
            [H6Settings summary],audio.bytes,audio.received,audio.bufferedMS,audio.renderedBytes,audio.graphRecoveries,audio.underruns,
            audio.concealedMS,audio.trimmedMS,audio.ingressDrops,audio.mixDrops,
            localAudioRoute ?: @"本机音频输出尚未启动",[localAudioLog componentsJoinedByString:@"\n"] ?: @"无",carplay.detail];
}
- (void)copyDiagnostics { [UIPasteboard generalPasteboard].string=[H6Journal redacted:[self diagnostics]]; [self notice:@"当前摘要已复制。"]; }
- (void)exportDiagnostics {
    NSError *error; NSURL *url=[H6Journal exportReport:[self diagnostics] error:&error];
    if(!url) { [self notice:error.localizedDescription ?: @"诊断文件写入失败"]; return; }
    UIActivityViewController *share=[[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    share.popoverPresentationController.sourceView=exportButton; share.popoverPresentationController.sourceRect=exportButton.bounds;
    [self presentViewController:share animated:YES completion:nil];
}
- (void)update:(NSTimer *)timer {
    if(!stateLabel) return;
    [self updatePreview];
    NSDictionary *data=sink.dashboard;
    stateLabel.text=sink.running ? ([data[@"usb"] unsignedIntValue]==6 ? @"USB 已连接" : @"等待车机连接") : @"准备连接";
    hintLabel.text=[NSString stringWithFormat:@"%@\n%@",data[@"status"],data[@"sourceStatus"]];
    if(launchNotice.length) hintLabel.text=[hintLabel.text stringByAppendingFormat:@"\n%@",launchNotice];
    usbLabel.text=[NSString stringWithFormat:@"USB %@ / 6  ·  %@",data[@"usb"],chosenMode==0 ? @"CarPlay 音画" : @"USB 测试画面"];
    formatLabel.text=[NSString stringWithFormat:@"车机协商  %@",data[@"resolution"]];
    statsLabel.text=[NSString stringWithFormat:@"视频  %@ 帧\n声音  %.1f MB\n触控  %@ 条",data[@"frames"],[data[@"audioBytes"] doubleValue]/1000000.,data[@"touches"]];
    if(connectionMode.mode==H6LocalMode) {
        NSDictionary *local=carplay.localDashboard;
        H6AudioStatistics audio=localAudio ? [localAudio snapshot] : lastLocalAudio;
        stateLabel.text=[self isRunning] ? local[@"state"] : @"准备本机连接";
        hintLabel.text=[local[@"status"] stringByAppendingString:@"\n画面在本机显示，声音跟随 iOS 当前输出设备。"];
        if([self isRunning] && localSoundStatus.length) hintLabel.text=[hintLabel.text stringByAppendingFormat:@"\n%@",localSoundStatus];
        if(launchNotice.length) hintLabel.text=[hintLabel.text stringByAppendingFormat:@"\n%@",launchNotice];
        usbLabel.text=@"本机 CarPlay · 无需 USB 或车机";
        formatLabel.text=local[@"resolution"];
        statsLabel.text=[NSString stringWithFormat:@"本机显示 %@ 帧\n声音已提交 %.1f MB · 缓冲 %u ms\n触控 %@ 条",local[@"frames"],audio.bytes/1000000.,audio.bufferedMS,local[@"touches"]];
    }
    if(stoppingConnection) stateLabel.text=@"正在断开并清理会话…";
    profileLabel.text=[H6Settings summary];
    UIButtonConfiguration *config=connect.configuration; config.title=[self isRunning] ? @"停止连接" : @"开始连接"; connect.configuration=config;
    connect.enabled=!stoppingConnection;
    for(UIControl *control in configurationControls) control.enabled=![self isRunning];
    for(UIControl *control in wifiProfileControls) control.enabled=![self isRunning];
    mode.enabled=![self isRunning] && connectionMode.mode==H6WiredMode;
    options[@"H6CRF"].enabled=options[@"H6Mbps"].enabled=![self isRunning] && connectionMode.mode==H6WiredMode;
    ssid.enabled=password.enabled=channel.enabled=![self isRunning] && chosenMode==0;
    if(navigation.selectedPage==H6PageDiagnostics) {
        NSString *text=[H6Journal redacted:[self diagnostics]];
        if(![text isEqualToString:lastDiagnostics]) { CGPoint position=detail.contentOffset; detail.text=text; detail.contentOffset=position; lastDiagnostics=text; }
    }
}
- (void)stop {
    h6CancelLaunchAttempt(&launchPolicy); launchNotice=nil;
    [self persistWiFi];
    if(![self isRunning] || stoppingConnection) return;
    stoppingConnection=YES;
    [preview cancelInteraction]; [carplay cancelPreviewTouch];
    if(connectionMode.mode==H6LocalMode) {
        lastLocalAudio=[localAudio snapshot]; [localAudio stop];
        [UIApplication sharedApplication].idleTimerDisabled=localOldIdle;
    } else { [sink stop]; }
    [carplay stopWithCompletion:^{
        self->localAudio=nil;
        h6EndConnection(&self->connectionMode); self->stoppingConnection=NO;
        [self update:0];
    }];
#ifdef H6_WITH_CARPLAY
    [self endTransitionTask];
#endif
    [self update:0];
}
- (void)enterBackground {
    [self dismissKeyboard]; [self persistWiFi];
    appBackground=YES; [self updatePreview];
#ifdef H6_WITH_CARPLAY
    [refresh invalidate]; refresh = nil;
    if (chosenMode == 0 && [self isRunning] && !stoppingConnection) {
        [H6Journal append:connectionMode.mode==H6LocalMode ? @"进入后台，暂停本机画面并保留音频会话" : @"进入后台，保留 USB 与 CarPlay 会话"];
        [carplay enterBackground];
        if (transitionTask == UIBackgroundTaskInvalid) {
            __weak H6Controller *owner = self;
            transitionTask = [[UIApplication sharedApplication] beginBackgroundTaskWithName:@"H6Link media transition" expirationHandler:^{
                H6Controller *controller = owner;
                if (!controller) return;
                [controller->sink noteLifecycle:@"后台过渡时间已结束，持续运行取决于系统音频与视频资源"];
                [controller endTransitionTask];
            }];
        }
        return;
    }
#endif
    [self stop];
}
- (void)enterForeground {
    appBackground=NO;
#ifdef H6_WITH_CARPLAY
    [self endTransitionTask];
    [sink noteLifecycle:@"已返回前台"];
    [carplay enterForeground];
    [self startRefresh];
#endif
    [self update:0];
}
#ifdef H6_WITH_CARPLAY
- (void)endTransitionTask {
    if (transitionTask == UIBackgroundTaskInvalid) return;
    UIBackgroundTaskIdentifier task = transitionTask;
    transitionTask = UIBackgroundTaskInvalid;
    [[UIApplication sharedApplication] endBackgroundTask:task];
}
#endif
@end

@interface H6AppDelegate : NSObject <UIApplicationDelegate>
@property(nonatomic, strong) H6Controller *controller;
@end
@interface H6SceneDelegate : NSObject <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@property(nonatomic, strong) H6Controller *controller;
@end
@implementation H6AppDelegate
- (UIInterfaceOrientationMask)application:(UIApplication *)application supportedInterfaceOrientationsForWindow:(UIWindow *)window {
    UIViewController *top=window.rootViewController;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top=top.presentedViewController;
    return [top isKindOfClass:H6FullscreenPreview.class] ? UIInterfaceOrientationMaskLandscape : UIInterfaceOrientationMaskPortrait;
}
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(id)options {
    return YES;
}
- (void)applicationWillTerminate:(UIApplication *)application { [self.controller stop]; }
@end
@implementation H6SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    self.controller=[H6Controller new];
    ((H6AppDelegate *)UIApplication.sharedApplication.delegate).controller=self.controller;
    self.window=[[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController=self.controller;
    [self.window makeKeyAndVisible];
}
- (void)sceneDidBecomeActive:(UIScene *)scene { [self.controller attemptLaunchConnection]; }
- (void)sceneDidEnterBackground:(UIScene *)scene { [self.controller enterBackground]; }
- (void)sceneWillEnterForeground:(UIScene *)scene { [self.controller enterForeground]; }
- (void)sceneDidDisconnect:(UIScene *)scene {
    [self.controller stop];
    H6AppDelegate *app=(H6AppDelegate *)UIApplication.sharedApplication.delegate;
    if (app.controller==self.controller) app.controller=nil;
    self.window=nil; self.controller=nil;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, 0, @"H6AppDelegate"); }
}

#endif
