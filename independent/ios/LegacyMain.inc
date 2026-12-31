// Legacy USB-only SDK-free test utility. The full app uses the implementation in Main.m.
// SPDX-License-Identifier: GPL-3.0-or-later
#import "CarLifeSink.h"
#import "Version.h"
#ifdef H6_WITH_CARPLAY
#import "CarPlaySource.h"
#endif

@interface H6Controller : UIViewController {
    H6CarLifeSink *sink;
    UILabel *title, *subtitle;
    UITextView *detail;
    UIButton *connect, *copy;
    NSTimer *refresh;
#ifdef H6_WITH_CARPLAY
    H6CarPlaySource *carplay;
    UITextField *ssid, *password, *channel;
    UISegmentedControl *mode;
    NSInteger chosenMode;
    UIBackgroundTaskIdentifier transitionTask;
#endif
}
- (void)stop;
- (void)enterBackground;
- (void)enterForeground;
@end

@implementation H6Controller
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:.04 green:.07 blue:.12 alpha:1];
    sink = [[H6CarLifeSink alloc] initWithSource:[H6TestSource new]];
#ifdef H6_WITH_CARPLAY
    carplay = [H6CarPlaySource new];
    transitionTask = UIBackgroundTaskInvalid;
    chosenMode = 0;
    sink = [[H6CarLifeSink alloc] initWithSource:carplay];
    mode = [[UISegmentedControl alloc] initWithItems:@[@"CarPlay 音画", @"USB 测试画面"]];
    mode.selectedSegmentIndex = 0;
    [mode addTarget:self action:@selector(changeMode) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:mode];
    ssid = [UITextField new]; password = [UITextField new]; channel = [UITextField new];
    ssid.placeholder = @"当前 Wi-Fi 名称";
    ssid.text = [[NSUserDefaults standardUserDefaults] stringForKey:@"H6WiFiName"];
    password.placeholder = @"Wi-Fi 密码，开放网络留空";
    password.secureTextEntry = YES;
    channel.placeholder = @"信道"; channel.text = @"36";
    channel.keyboardType = UIKeyboardTypeNumberPad;
    for (UITextField *field in @[ssid, password, channel]) {
        field.borderStyle = UITextBorderStyleRoundedRect;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        field.returnKeyType = UIReturnKeyDone;
        [field addTarget:self action:@selector(dismissKeyboard) forControlEvents:UIControlEventEditingDidEndOnExit];
        [self.view addSubview:field];
    }
#endif
    title = [UILabel new];
    title.text = @"H6Link";
    title.font = [UIFont systemFontOfSize:34 weight:.7];
    title.textColor = [UIColor colorWithRed:.95 green:.97 blue:1 alpha:1];
    [self.view addSubview:title];
    subtitle = [UILabel new];
    subtitle.text = @H6_VERSION @" · 独立有线 CarLife 实验版\n停车测试 · 点击车机画面可切换颜色\n本版验证画面与触控，尚未接入 CarPlay 音画";
#ifdef H6_WITH_CARPLAY
    subtitle.text = @H6_VERSION @" · CarPlay 接入测试版\n先连接 Wi-Fi，再插 USB 打开车机 CarLife\n仅停车测试 · 需接受系统 CarPlay 提示";
#endif
    subtitle.numberOfLines = 0;
    subtitle.font = [UIFont systemFontOfSize:15 weight:0];
    subtitle.textColor = [UIColor colorWithRed:.65 green:.75 blue:.85 alpha:1];
    [self.view addSubview:subtitle];
    connect = [UIButton buttonWithType:0];
    connect.backgroundColor = [UIColor colorWithRed:.12 green:.45 blue:.95 alpha:1];
    connect.layer.cornerRadius = 12;
    connect.titleLabel.font = [UIFont systemFontOfSize:18 weight:.5];
    [connect addTarget:self action:@selector(toggle) forControlEvents:1UL<<6];
    [self.view addSubview:connect];
    copy = [UIButton buttonWithType:0];
    copy.backgroundColor = [UIColor colorWithRed:.15 green:.21 blue:.3 alpha:1];
    copy.layer.cornerRadius = 12;
    [copy setTitle:@"复制诊断" forState:0];
    [copy addTarget:self action:@selector(copyDiagnostics) forControlEvents:1UL<<6];
    [self.view addSubview:copy];
    detail = [UITextView new];
    detail.backgroundColor = self.view.backgroundColor;
    detail.textColor = [UIColor colorWithRed:.8 green:.88 blue:.96 alpha:1];
    detail.font = [UIFont systemFontOfSize:15 weight:0];
    detail.editable = 0;
    detail.selectable = 1;
    [self.view addSubview:detail];
    refresh = [NSTimer scheduledTimerWithTimeInterval:.5 target:self selector:@selector(update:) userInfo:0 repeats:1];
    [[NSRunLoop mainRunLoop] addTimer:refresh forMode:NSRunLoopCommonModes];
    [self update:0];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    double width = self.view.bounds.size.width, height = self.view.bounds.size.height;
    double top = self.view.safeAreaInsets.top + 20;
    title.frame = CGRectMake(24, top, width-48, 44);
    subtitle.frame = CGRectMake(24, top+50, width-48, 86);
    connect.frame = CGRectMake(24, top+150, (width-60)*.62, 52);
    copy.frame = CGRectMake(36+(width-60)*.62, top+150, (width-60)*.38, 52);
    detail.frame = CGRectMake(20, top+216, width-40, height-top-230-self.view.safeAreaInsets.bottom);
#ifdef H6_WITH_CARPLAY
    mode.frame = CGRectMake(24, top+144, width-48, 32);
    ssid.frame = CGRectMake(24, top+184, width-132, 38);
    channel.frame = CGRectMake(width-100, top+184, 76, 38);
    password.frame = CGRectMake(24, top+230, width-48, 38);
    connect.frame = CGRectMake(24, top+280, (width-60)*.62, 48);
    copy.frame = CGRectMake(36+(width-60)*.62, top+280, (width-60)*.38, 48);
    detail.frame = CGRectMake(20, top+340, width-40, MAX(80, height-top-350-self.view.safeAreaInsets.bottom));
#endif
}
#ifdef H6_WITH_CARPLAY
- (void)dismissKeyboard { [self.view endEditing:YES]; }
- (void)changeMode {
    if (sink.running) { mode.selectedSegmentIndex = chosenMode; return; }
    chosenMode = mode.selectedSegmentIndex;
    sink = [[H6CarLifeSink alloc] initWithSource:chosenMode == 0 ? carplay : [H6TestSource new]];
    ssid.enabled = password.enabled = channel.enabled = chosenMode == 0;
    [self update:0];
}
#endif
- (void)toggle {
#ifdef H6_WITH_CARPLAY
    [self dismissKeyboard];
    if (!sink.running && chosenMode == 0) {
        if (![carplay configureSSID:ssid.text ?: @"" password:password.text ?: @"" channel:(unsigned)channel.text.integerValue]) {
            detail.text = carplay.detail; return;
        }
        [[NSUserDefaults standardUserDefaults] setObject:ssid.text forKey:@"H6WiFiName"];
    }
#endif
    if (sink.running) [sink stop]; else [sink start];
    [self update:0];
}
- (void)stop {
    [sink stop];
#ifdef H6_WITH_CARPLAY
    [self endTransitionTask];
#endif
    [self update:0];
}
- (void)enterBackground {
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
#ifdef H6_WITH_CARPLAY
    [self endTransitionTask];
    [sink noteLifecycle:@"已返回前台"];
    [carplay enterForeground];
    if (!refresh) {
        refresh = [NSTimer scheduledTimerWithTimeInterval:.5 target:self selector:@selector(update:) userInfo:0 repeats:1];
        [[NSRunLoop mainRunLoop] addTimer:refresh forMode:NSRunLoopCommonModes];
    }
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
- (void)copyDiagnostics { [UIPasteboard generalPasteboard].string = sink.diagnostics; }
- (void)update:(NSTimer *)timer {
    [connect setTitle:sink.running ? @"停止连接" : @"开始连接 H6" forState:0];
    detail.text = sink.diagnostics;
#ifdef H6_WITH_CARPLAY
    mode.enabled = !sink.running;
    ssid.enabled = password.enabled = channel.enabled = !sink.running && chosenMode == 0;
#endif
}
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
- (void)applicationDidEnterBackground:(UIApplication *)application { [self.controller enterBackground]; }
- (void)applicationWillEnterForeground:(UIApplication *)application { [self.controller enterForeground]; }
- (void)applicationWillTerminate:(UIApplication *)application { [self.controller stop]; }
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, 0, @"H6AppDelegate"); }
}
