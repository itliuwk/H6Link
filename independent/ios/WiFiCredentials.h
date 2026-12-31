// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#ifdef H6_WITH_CARPLAY
#import <Foundation/Foundation.h>
@interface H6WiFiCredentials : NSObject
// One local keychain record holds the SSID and password together.
+ (NSDictionary<NSString *, NSString *> *)loadWithError:(NSError **)error;
+ (BOOL)saveSSID:(NSString *)ssid password:(NSString *)password error:(NSError **)error;
@end
#endif
