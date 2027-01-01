// SPDX-License-Identifier: GPL-3.0-or-later
#import "ProjectionSource.h"

static unsigned be32(const unsigned char *p) {
    return ((unsigned)p[0] << 24) | ((unsigned)p[1] << 16) | ((unsigned)p[2] << 8) | p[3];
}

@interface H6TestSource () {
    NSMutableArray *blue, *orange;
    unsigned frame, clicks, touchCount, pointX, pointY;
    BOOL alternate, valid;
}
@end

@implementation H6TestSource
- (NSMutableArray *)load:(NSString *)name {
    NSString *path = [[NSBundle mainBundle] pathForResource:name ofType:@"h6v"];
    NSData *asset = path ? [NSData dataWithContentsOfFile:path] : 0;
    if (!asset || asset.length < 20) return 0;
    const unsigned char *bytes = asset.bytes;
    if (memcmp(bytes, "H6V1", 4) || be32(bytes + 4) != 1280 || be32(bytes + 8) != 720 || be32(bytes + 12) != 10) return 0;
    unsigned count = be32(bytes + 16);
    if (!count || count > 300) return 0;
    NSMutableArray *frames = [NSMutableArray new];
    NSUInteger cursor = 20;
    for (unsigned i = 0; i < count; i++) {
        if (cursor + 4 > asset.length) return 0;
        unsigned length = be32(bytes + cursor);
        cursor += 4;
        if (!length || length > 2097152 || length > asset.length - cursor) return 0;
        [frames addObject:[NSData dataWithBytes:bytes + cursor length:length]];
        cursor += length;
    }
    return cursor == asset.length ? frames : 0;
}
- (instancetype)init {
    self = [super init];
    if (self) {
        blue = [self load:@"test-blue"];
        orange = [self load:@"test-orange"];
        valid = blue.count && orange.count;
    }
    return self;
}
- (BOOL)ready { return valid; }
- (unsigned)maxFPS { return 10; }
- (void)start { [self reset]; }
- (void)stop { }
- (BOOL)hardKey:(unsigned)key { return NO; }
- (NSData *)nextAudio { return 0; }
- (void)setAudioConsumer:(void (^)(NSData *))consumer { }
- (NSString *)name { return @"独立测试画面"; }
- (NSString *)detail {
    return [NSString stringWithFormat:@"%@ · 点击切换 %u 次\n触控 %u 条 · 坐标 %u, %u",
            alternate ? @"橙色画面" : @"蓝色画面", clicks, touchCount, pointX, pointY];
}
- (void)reset { frame = 0; }
- (void)discardMedia { frame = 0; }
- (NSData *)nextVideo {
    if (!valid) return 0;
    NSMutableArray *frames = alternate ? orange : blue;
    NSData *data = [frames objectAtIndex:frame % frames.count];
    frame = (frame + 1) % (unsigned)frames.count;
    return data;
}
- (void)touchKind:(unsigned)kind action:(unsigned)action x:(unsigned)x y:(unsigned)y {
    touchCount++;
    pointX = x;
    pointY = y;
    if ((kind == 0x68001 && action == 1) || kind == 0x68003 || kind == 0x68005) {
        alternate = !alternate;
        clicks++;
        frame = 0;
    }
}
@end
