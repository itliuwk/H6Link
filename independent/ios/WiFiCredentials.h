// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#ifdef H6_WITH_CARPLAY
#import <Foundation/Foundation.h>
@interface H6WiFiCredentials : NSObject
// Draft and saved profiles are updated together in one local Keychain item.
+ (NSDictionary<NSString *, id> *)loadWithError:(NSError **)error;
// List metadata deliberately excludes passwords. SSIDs are case-sensitive.
+ (NSArray<NSDictionary<NSString *, id> *> *)savedNetworksWithError:(NSError **)error;
+ (NSDictionary<NSString *, id> *)profileForSSID:(NSString *)ssid error:(NSError **)error;
+ (BOOL)saveSSID:(NSString *)ssid password:(NSString *)password channel:(NSInteger)channel
     addToList:(BOOL)addToList error:(NSError **)error;
+ (BOOL)removeSSID:(NSString *)ssid error:(NSError **)error;
@end
#endif
