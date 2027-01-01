#ifdef H6_WITH_CARPLAY
// SPDX-License-Identifier: GPL-3.0-or-later
#import "Settings.h"
#import "Version.h"
@implementation H6Settings
+ (void)registerDefaults {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ [[NSUserDefaults standardUserDefaults] registerDefaults:@{
        @"H6Quality":@2, @"H6FPS":@20, @"H6CRF":@18, @"H6Mbps":@14,
        @"H6AudioBuffer":@80, @"H6RightHand":@0, @"H6KeepAwake":@1, @"H6Channel":@36, @"H6AutoConnect":@0, @"H6DisplayMode":@0}]; });
}
+ (NSInteger)integer:(NSString *)key {
    [self registerDefaults];
    NSInteger v = [[NSUserDefaults standardUserDefaults] integerForKey:key];
    NSArray *allowed = @{ @"H6Quality":@[@0,@1,@2,@3], @"H6FPS":@[@10,@15,@20],
        @"H6CRF":@[@18,@20,@21,@22,@24,@26], @"H6Mbps":@[@6,@8,@10,@12,@14],
        @"H6AudioBuffer":@[@60,@80,@120,@160], @"H6RightHand":@[@0,@1],
        @"H6KeepAwake":@[@0,@1], @"H6AutoConnect":@[@0,@1], @"H6DisplayMode":@[@0,@1] }[key];
    if (allowed && ![allowed containsObject:@(v)]) {
        NSDictionary *fallback = @{@"H6Quality":@2,@"H6FPS":@20,@"H6CRF":@18,@"H6Mbps":@14,@"H6AudioBuffer":@80,@"H6RightHand":@0,@"H6KeepAwake":@1,@"H6AutoConnect":@0,@"H6DisplayMode":@0};
        return [fallback[key] integerValue];
    }
    if ([key isEqualToString:@"H6Channel"] && (v<1 || v>196)) return 36;
    return v;
}
+ (void)setInteger:(NSInteger)value key:(NSString *)key { [[NSUserDefaults standardUserDefaults] setInteger:value forKey:key]; }
+ (void)applyPreset:(NSInteger)preset {
    if (preset < 0 || preset > 3) return;
    [self setInteger:preset key:@"H6Quality"];
    if (preset == 3) return;
    NSArray *fps = @[@15,@20,@20], *crf = @[@24,@21,@18], *mbps = @[@8,@10,@14];
    [self setInteger:[fps[preset] integerValue] key:@"H6FPS"];
    [self setInteger:[crf[preset] integerValue] key:@"H6CRF"];
    [self setInteger:[mbps[preset] integerValue] key:@"H6Mbps"];
}
+ (NSString *)summary {
    if([self integer:@"H6DisplayMode"]==1) {
        return [NSString stringWithFormat:@"本机 CarPlay · 1280×720 HD · 最高 %ld fps · 仅解码显示\n音频预缓冲 %ld ms · %@驾驶位 · 前台保持亮屏 %@",
                (long)[self integer:@"H6FPS"],(long)[self integer:@"H6AudioBuffer"],
                [self integer:@"H6RightHand"] ? @"右侧" : @"左侧",[self integer:@"H6KeepAwake"] ? @"开启" : @"关闭"];
    }
    return [NSString stringWithFormat:@"有线车机 · %@ · 1280×720 · %ld fps · CRF %ld · VBV %ld Mbps\n音频预缓冲 %ld ms · %@驾驶位 · 前台保持亮屏 %@",
        @[@"流畅",@"均衡",@"高清",@"自定义"][[self integer:@"H6Quality"]],
        (long)[self integer:@"H6FPS"], (long)[self integer:@"H6CRF"], (long)[self integer:@"H6Mbps"],
        (long)[self integer:@"H6AudioBuffer"], [self integer:@"H6RightHand"] ? @"右侧" : @"左侧",
        [self integer:@"H6KeepAwake"] ? @"开启" : @"关闭"];
}
@end

@implementation H6Journal
static NSMutableData *journal;
static BOOL truncated;
+ (void)begin { @synchronized(self) { journal = [NSMutableData new]; truncated = NO;
    NSString *start=[NSString stringWithFormat:@"会话开始 %@\n",[NSDate date]];
    [journal appendData:[start dataUsingEncoding:NSUTF8StringEncoding]]; } }
+ (NSString *)redacted:(NSString *)text {
    NSString *result = text ?: @"";
    for (NSString *pattern in @[@"(?i)(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}", @"(?<![0-9])(?:[0-9]{1,3}[.]){3}[0-9]{1,3}(?![0-9])"]) {
        NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
        result = [regex stringByReplacingMatchesInString:result options:0 range:NSMakeRange(0,result.length) withTemplate:@"[地址已隐藏]"];
    }
    return result;
}
+ (void)append:(NSString *)message {
    // Only metadata reaches this journal. Never append media, configuration credentials or identity files.
    NSData *entry = [[[self redacted:message] stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    @synchronized(self) {
        if (!journal) return;
        if (journal.length + entry.length > 8*1024*1024) { truncated = YES; return; }
        [journal appendData:entry];
    }
}
+ (NSURL *)exportReport:(NSString *)report error:(NSError **)error {
    NSMutableData *data = [NSMutableData new];
    NSString *header = [NSString stringWithFormat:@"H6Link 诊断报告 %@\n导出时间 %@\n系统 %@\n参数 %@\n地址已脱敏，Wi-Fi 密码、身份文件及音视频内容不导出。\n\n%@\n\n会话日志（最多 8 MiB）\n",
        @H6_VERSION, [NSDate date], [NSProcessInfo processInfo].operatingSystemVersionString, [H6Settings summary], [self redacted:report]];
    [data appendData:[header dataUsingEncoding:NSUTF8StringEncoding]];
    @synchronized(self) {
        if (journal) [data appendData:journal];
        if (truncated) [data appendData:[@"\n日志已达 8 MiB 上限，后续事件未保留。\n" dataUsingEncoding:NSUTF8StringEncoding]];
    }
    // A unique snapshot keeps files already handed to the share sheet immutable.
    NSURL *directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"H6Link-Reports"] isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:error];
    NSArray *old = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:directory includingPropertiesForKeys:@[NSURLContentModificationDateKey] options:0 error:NULL];
    for (NSURL *url in old) {
        NSDate *date; [url getResourceValue:&date forKey:NSURLContentModificationDateKey error:NULL];
        if (date && -date.timeIntervalSinceNow > 86400) [[NSFileManager defaultManager] removeItemAtURL:url error:NULL];
    }
    NSURL *url = [directory URLByAppendingPathComponent:[NSString stringWithFormat:@"H6Link-%@-%@.txt", @H6_VERSION, [NSUUID UUID].UUIDString]];
    return [data writeToURL:url options:NSDataWritingAtomic error:error] ? url : nil;
}
@end

#endif
