// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#import "PublicAPI.h"
@interface H6Settings : NSObject
+ (void)registerDefaults;
+ (NSInteger)integer:(NSString *)key;
+ (void)setInteger:(NSInteger)value key:(NSString *)key;
+ (void)applyPreset:(NSInteger)preset;
+ (NSString *)summary;
@end
@interface H6Journal : NSObject
+ (void)begin;
+ (void)append:(NSString *)message;
+ (NSString *)redacted:(NSString *)text;
+ (NSURL *)exportReport:(NSString *)report error:(NSError **)error;
@end
