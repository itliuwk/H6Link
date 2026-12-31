#ifndef H6_WITH_CARPLAY
#include "LegacyMain.inc"
#else
// SPDX-License-Identifier: GPL-3.0-or-later
#import "CarLifeSink.h"
#import "Settings.h"
#import "WiFiCredentials.h"
#import "LaunchPolicy.h"
#import "Version.h"
#ifdef H6_WITH_CARPLAY
#import "CarPlaySource.h"
#import "PreviewView.h"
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
    H6PreviewView *preview;
    UISwitch *previewSwitch, *autoConnectSwitch;
    UILabel *wifiSaveLabel;
    NSTimer *wifiSaveTimer;
    BOOL wifiDirty, credentialsReadable;
    NSString *savedSSID, *savedPassword, *launchNotice;
    H6LaunchPolicy launchPolicy;
    BOOL appBackground, previewActive;
    NSTimer *refresh;
    UIBackgroundTaskIdentifier transitionTask;
    UISegmentedControl *tabs, *mode, *quality;
    UITextField *ssid, *password, *channel;
    UIButton *connect, *exportButton;
    UILabel *stateLabel, *usbLabel, *statsLabel, *formatLabel, *profileLabel, *hintLabel, *deviceHint, *deviceVideoLabel;
    UITextView *detail;
    NSArray<UIScrollView *> *pages;
    NSMutableArray<UIControl *> *configurationControls;
    NSMutableDictionary<NSString *, UISegmentedControl *> *options;
    NSMutableDictionary<NSString *, UILabel *> *deviceLabels;
    NSInteger chosenMode;
    NSString *lastDiagnostics;
}
- (void)stop;
- (void)enterBackground;
- (void)enterForeground;
- (void)attemptLaunchConnection;
@end

@implementation H6Controller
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
    configurationControls=[NSMutableArray new]; options=[NSMutableDictionary new]; deviceLabels=[NSMutableDictionary new];
    carplay=[H6CarPlaySource new]; sink=[[H6CarLifeSink alloc] initWithSource:carplay]; transitionTask=UIBackgroundTaskInvalid;
    UILabel *brand=H6Label(@"H6Link",32,UIFontWeightBold); brand.translatesAutoresizingMaskIntoConstraints=NO;
    UILabel *edition=H6Label(@"INDEPENDENT  /  " H6_VERSION,11,UIFontWeightSemibold); edition.textColor=H6Accent(); edition.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:brand]; [self.view addSubview:edition];
    tabs=[[UISegmentedControl alloc] initWithItems:@[@"连接",@"设置",@"车机",@"诊断"]];
    tabs.translatesAutoresizingMaskIntoConstraints=NO; tabs.selectedSegmentIndex=0;
    tabs.selectedSegmentTintColor=[UIColor colorWithRed:.14 green:.28 blue:.31 alpha:1];
    [tabs addTarget:self action:@selector(selectPage) forControlEvents:UIControlEventValueChanged]; [self.view addSubview:tabs];
    UILayoutGuide *safe=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [brand.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24], [brand.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16],
        [brand.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-24],
        [edition.topAnchor constraintEqualToAnchor:brand.bottomAnchor constant:4], [edition.leadingAnchor constraintEqualToAnchor:brand.leadingAnchor],
        [tabs.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],[tabs.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],
        [tabs.topAnchor constraintEqualToAnchor:edition.bottomAnchor constant:20],[tabs.heightAnchor constraintGreaterThanOrEqualToConstant:38]]];
    NSMutableArray *scrolls=[NSMutableArray new], *stacks=[NSMutableArray new];
    for(NSInteger i=0;i<4;i++) {
        UIScrollView *scroll=[UIScrollView new]; scroll.translatesAutoresizingMaskIntoConstraints=NO;
        scroll.delaysContentTouches=NO;
        scroll.keyboardDismissMode=UIScrollViewKeyboardDismissModeInteractive; scroll.alwaysBounceVertical=YES;
        [self.view addSubview:scroll];
        [NSLayoutConstraint activateConstraints:@[[scroll.topAnchor constraintEqualToAnchor:tabs.bottomAnchor constant:8],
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
    UIStackView *card=[self card:stacks[0] title:@"准备出发前，连接 H6" caption:@"先连接 Wi-Fi，再插入 USB，并打开车机 CarLife。请在停车时操作。"];
    stateLabel=H6Label(@"尚未连接",23,UIFontWeightSemibold); stateLabel.textColor=H6Accent(); [card addArrangedSubview:stateLabel];
    usbLabel=H6Label(@"USB 0 / 6",14,UIFontWeightMedium); [card addArrangedSubview:usbLabel];
    connect=[self button:@"开始连接" action:@selector(toggle) primary:YES]; [card addArrangedSubview:connect];
    hintLabel=H6Label(@"连接前可在设置页调整 Wi-Fi 与画质。",13,UIFontWeightRegular); hintLabel.textColor=H6Muted(); [card addArrangedSubview:hintLabel];
    card=[self card:stacks[0] title:@"CarPlay 实时预览" caption:@"可直接点击、滑动操作。预览最高 10 fps，车机输出参数保持不变。请在停车时使用。"];
    UIStackView *previewRow=[UIStackView new]; previewRow.axis=UILayoutConstraintAxisHorizontal; previewRow.alignment=UIStackViewAlignmentCenter;
    [previewRow addArrangedSubview:H6Label(@"显示实时画面",14,UIFontWeightMedium)];
    previewSwitch=[UISwitch new]; previewSwitch.on=YES; previewSwitch.onTintColor=H6Accent();
    previewSwitch.accessibilityLabel=@"显示 CarPlay 实时预览";
    [previewSwitch addTarget:self action:@selector(updatePreview) forControlEvents:UIControlEventValueChanged];
    [previewRow addArrangedSubview:previewSwitch]; [card addArrangedSubview:previewRow];
    preview=[H6PreviewView new]; [preview.heightAnchor constraintEqualToAnchor:preview.widthAnchor multiplier:9.0/16.0].active=YES;
    [card addArrangedSubview:preview];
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
    card=[self card:stacks[0] title:@"音画与触控" caption:@"以下计数表示数据已发送，显示与声音效果请以车机为准。"];
    formatLabel=H6Label(@"等待车机协商",16,UIFontWeightSemibold); [card addArrangedSubview:formatLabel];
    statsLabel=H6Label(@"",15,UIFontWeightRegular); [card addArrangedSubview:statsLabel];
    card=[self card:stacks[0] title:@"当前参数" caption:nil]; profileLabel=H6Label([H6Settings summary],14,UIFontWeightRegular); [card addArrangedSubview:profileLabel];

    card=[self card:stacks[1] title:@"输入与网络" caption:@"Wi-Fi 名称与密码会保存并在下次启动自动填入。密码仅保存到本机钥匙串，不进入诊断日志。参数在下次连接生效。"];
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
    [self loadWiFi];
    for(UITextField *field in @[ssid,password]) {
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
    card=[self card:stacks[1] title:@"画质" caption:@"高清沿用 0.3.9 参数。输出固定 1280×720，帧率为上限。更高画质会增加运算量与带宽。"];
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

    card=[self card:stacks[2] title:@"我的车机" caption:@"信息来自 CarLife 握手，只展示车机实际返回的公开字段。系统字段可能是平台名称，具体厂商系统名称需在车机“关于”页面核对。"];
    deviceHint=H6Label(@"连接车机后自动读取",14,UIFontWeightMedium); deviceHint.textColor=H6Accent(); [card addArrangedSubview:deviceHint];
    for (NSString *key in @[@"系统",@"系统版本",@"品牌",@"制造商",@"型号",@"产品",@"主板",@"硬件",@"CPU ABI",@"CPU ABI 2",@"设备代号",@"系统构建",@"引导版本",@"版本代号",@"增量版本",@"SDK",@"SDK 数值",@"读取时间"]) {
        UIStackView *row=[UIStackView new]; row.axis=UILayoutConstraintAxisVertical; row.spacing=4;
        UILabel *name=H6Label(key,12,UIFontWeightMedium); name.textColor=H6Muted(); [row addArrangedSubview:name];
        UILabel *value=H6Label(@"车机未上报",16,UIFontWeightRegular); [row addArrangedSubview:value];
        value.accessibilityIdentifier=[@"HeadUnit." stringByAppendingString:key]; deviceLabels[key]=value; [card addArrangedSubview:row];
    }
    card=[self card:stacks[2] title:@"连接能力" caption:@"以下为 CarLife 协商参数，不代表液晶面板的原生分辨率。"];
    deviceVideoLabel=H6Label(@"等待协商",15,UIFontWeightRegular); [card addArrangedSubview:deviceVideoLabel];
    card=[self card:stacks[3] title:@"诊断与导出" caption:@"导出当前摘要、车机信息、设置及本次会话日志。最多保留 8 MiB 事件，切换页面不会清空。新建连接会开始新日志，退出应用后不保留。"];
    exportButton=[self button:@"导出诊断文件" action:@selector(exportDiagnostics) primary:YES]; [card addArrangedSubview:exportButton];
    [card addArrangedSubview:[self button:@"复制当前摘要" action:@selector(copyDiagnostics) primary:NO]];
    detail=[UITextView new]; detail.editable=NO; detail.selectable=YES; detail.backgroundColor=UIColor.clearColor;
    detail.font=[UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular]; detail.textColor=H6Muted();
    detail.accessibilityLabel=@"实时诊断摘要"; [detail.heightAnchor constraintEqualToConstant:460].active=YES; [card addArrangedSubview:detail];
    [self selectPage]; [self startRefresh]; [self update:0];
}
- (void)loadWiFi {
    NSError *error=nil; NSDictionary *record=[H6WiFiCredentials loadWithError:&error];
    credentialsReadable=error==nil;
    if(record) {
        ssid.text=record[@"ssid"]; password.text=record[@"password"];
        savedSSID=[ssid.text copy]; savedPassword=[password.text copy];
        wifiSaveLabel.text=@"已读取保存的 Wi-Fi 配置";
    } else if(error) {
        wifiSaveLabel.text=error.localizedDescription;
    } else {
        wifiSaveLabel.text=@"输入后自动保存，也可点击“保存 Wi-Fi”。开放网络密码留空。";
    }
}
- (BOOL)persistWiFi {
    [wifiSaveTimer invalidate]; wifiSaveTimer=nil;
    if(!wifiDirty) return credentialsReadable;
    NSString *name=ssid.text ?: @"", *secret=password.text ?: @"";
    if(credentialsReadable && [name isEqualToString:savedSSID] && [secret isEqualToString:savedPassword]) {
        wifiDirty=NO; wifiSaveLabel.text=@"Wi-Fi 配置已保存，下次启动自动填入"; return YES;
    }
    NSError *error=nil;
    if(![H6WiFiCredentials saveSSID:name password:secret error:&error]) {
        wifiSaveLabel.text=error.localizedDescription ?: @"Wi-Fi 配置保存失败，本次仍可手动连接。"; return NO;
    }
    savedSSID=[name copy]; savedPassword=[secret copy]; wifiDirty=NO; credentialsReadable=YES;
    wifiSaveLabel.text=@"Wi-Fi 配置已保存，下次启动自动填入"; return YES;
}
- (void)wifiEdited {
    wifiDirty=YES; wifiSaveLabel.text=@"正在保存 Wi-Fi 配置…";
    [wifiSaveTimer invalidate];
    wifiSaveTimer=[NSTimer scheduledTimerWithTimeInterval:.4 target:self selector:@selector(wifiEditingEnded) userInfo:nil repeats:NO];
}
- (void)wifiEditingEnded { [self persistWiFi]; }
- (void)saveWiFi { [self dismissKeyboard]; wifiDirty=YES; [self persistWiFi]; }
- (void)autoConnectChanged {
    [H6Settings setInteger:autoConnectSwitch.on ? 1 : 0 key:@"H6AutoConnect"];
    [self dismissKeyboard]; [self persistWiFi];
}
- (void)attemptLaunchConnection {
    [self loadViewIfNeeded];
    if(!h6ConsumeLaunchAttempt(&launchPolicy,[H6Settings integer:@"H6AutoConnect"]!=0,sink.running,appBackground)) return;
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
    BOOL enabled=!appBackground && chosenMode==0 && sink.running && tabs.selectedSegmentIndex==0 && previewSwitch.on;
    previewActive=enabled;
    [carplay setPreviewEnabled:enabled];
    preview.controlEnabled=enabled && carplay.previewControlReady;
    if(!enabled) {
        NSString *message=chosenMode!=0 ? @"USB 测试模式不提供 CarPlay 预览" : (!previewSwitch.on ? @"实时预览已关闭" : @"连接后显示实时 CarPlay 画面");
        [preview showPlaceholder:message clearImage:YES];
    } else if(!carplay.previewControlReady) {
        [preview showPlaceholder:@"正在等待 CarPlay 视频…" clearImage:YES];
    }
}
- (void)selectPage { [self dismissKeyboard]; for(NSUInteger i=0;i<pages.count;i++) pages[i].hidden=i!=(NSUInteger)tabs.selectedSegmentIndex; [self update:0]; }
- (void)dismissKeyboard { [self.view endEditing:YES]; }
- (void)changeMode {
    if(sink.running) { mode.selectedSegmentIndex=chosenMode; return; }
    chosenMode=mode.selectedSegmentIndex;
    sink=[[H6CarLifeSink alloc] initWithSource:chosenMode==0 ? carplay : [H6TestSource new]]; [self update:0];
}
- (void)qualityChanged {
    if(sink.running) return;
    [H6Settings applyPreset:quality.selectedSegmentIndex]; [self syncOptions]; [self update:0];
}
- (void)syncOptions {
    for(NSString *key in options) options[key].selectedSegmentIndex=[[self values:key] indexOfObject:@([H6Settings integer:key])];
    quality.selectedSegmentIndex=[H6Settings integer:@"H6Quality"];
}
- (void)optionChanged:(UISegmentedControl *)control {
    if(sink.running || control.selectedSegmentIndex<0) return;
    NSString *key=control.accessibilityIdentifier; NSArray *values=[self values:key];
    if((NSUInteger)control.selectedSegmentIndex>=values.count) return;
    [H6Settings setInteger:[values[control.selectedSegmentIndex] integerValue] key:key];
    if([@[@"H6FPS",@"H6CRF",@"H6Mbps"] containsObject:key]) [H6Settings applyPreset:3];
    [self syncOptions]; [self update:0];
}
- (void)resetSettings {
    if(sink.running) return;
    [H6Settings applyPreset:2]; [H6Settings setInteger:80 key:@"H6AudioBuffer"];
    [H6Settings setInteger:0 key:@"H6RightHand"]; [H6Settings setInteger:1 key:@"H6KeepAwake"];
    [H6Settings setInteger:0 key:@"H6AutoConnect"]; autoConnectSwitch.on=NO;
    [H6Settings setInteger:36 key:@"H6Channel"]; channel.text=@"36"; [self syncOptions]; [self update:0];
}
- (void)notice:(NSString *)message {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"H6Link" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]]; [self presentViewController:alert animated:YES completion:nil];
}
- (void)toggle {
    h6CancelLaunchAttempt(&launchPolicy); launchNotice=nil;
    [self dismissKeyboard];
    if(sink.running) { [self stop]; return; }
    [self startConnectionAutomatically:NO];
}
- (void)startConnectionAutomatically:(BOOL)automatic {
    if(sink.running) return;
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
    [sink start]; [self update:0];
}
- (void)copyDiagnostics { [UIPasteboard generalPasteboard].string=[H6Journal redacted:sink.diagnostics]; [self notice:@"当前摘要已复制。"]; }
- (void)exportDiagnostics {
    NSError *error; NSURL *url=[H6Journal exportReport:sink.diagnostics error:&error];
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
    profileLabel.text=[H6Settings summary];
    UIButtonConfiguration *config=connect.configuration; config.title=sink.running ? @"停止连接" : @"开始连接"; connect.configuration=config;
    for(UIControl *control in configurationControls) control.enabled=!sink.running;
    ssid.enabled=password.enabled=channel.enabled=!sink.running && chosenMode==0;
    if(tabs.selectedSegmentIndex==2) {
        NSDictionary *info=sink.headUnit;
        deviceHint.text=[data[@"currentDevice"] boolValue] ? @"本次连接已读取" : (info.count ? @"上次读取的信息 · 等待本次连接确认" : @"等待车机上报，尚未识别系统与版本");
        for(NSString *key in deviceLabels) {
            deviceLabels[key].text=info[key] ?: @"车机未上报";
            deviceLabels[key].superview.hidden=!info[key] && ![@[@"系统",@"系统版本",@"品牌",@"制造商",@"型号",@"读取时间"] containsObject:key];
        }
        deviceVideoLabel.text=[NSString stringWithFormat:@"协议  %@\n视频  %@\nUSB  %@ / 6", [data[@"protocolReady"] boolValue] ? @"CarLife 1.0" : @"等待版本匹配", data[@"resolution"],data[@"usb"]];
    }
    if(tabs.selectedSegmentIndex==3) {
        NSString *text=[H6Journal redacted:sink.diagnostics];
        if(![text isEqualToString:lastDiagnostics]) { CGPoint position=detail.contentOffset; detail.text=text; detail.contentOffset=position; lastDiagnostics=text; }
    }
}
- (void)stop {
    h6CancelLaunchAttempt(&launchPolicy); launchNotice=nil;
    [self persistWiFi];
    [sink stop];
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
    if (chosenMode == 0 && sink.running) {
        [sink noteLifecycle:@"已进入后台，保留 USB 与 CarPlay 会话"];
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
@property(nonatomic, strong) UIWindow *window;
@property(nonatomic, strong) H6Controller *controller;
@end
@implementation H6AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(id)options {
    self.controller = [H6Controller new];
    self.window = [UIWindow new];
    self.window.frame = [UIScreen mainScreen].bounds;
    self.window.rootViewController = self.controller;
    [self.window makeKeyAndVisible];
    return 1;
}
- (void)applicationDidBecomeActive:(UIApplication *)application { [self.controller attemptLaunchConnection]; }
- (void)applicationDidEnterBackground:(UIApplication *)application { [self.controller enterBackground]; }
- (void)applicationWillEnterForeground:(UIApplication *)application { [self.controller enterForeground]; }
- (void)applicationWillTerminate:(UIApplication *)application { [self.controller stop]; }
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, 0, @"H6AppDelegate"); }
}

#endif
