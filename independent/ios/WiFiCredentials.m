// SPDX-License-Identifier: GPL-3.0-or-later
#ifdef H6_WITH_CARPLAY
#import "WiFiCredentials.h"
#import <Security/Security.h>

@implementation H6WiFiCredentials
+ (NSDictionary *)query {
    return @{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService:@"org.h6link.independent.wifi",
             (__bridge id)kSecAttrAccount:@"saved-network",
             (__bridge id)kSecAttrSynchronizable:@NO};
}
+ (void)report:(OSStatus)status error:(NSError **)error {
    if(error) *error=[NSError errorWithDomain:@"org.h6link.credentials" code:status userInfo:@{
        NSLocalizedDescriptionKey:[NSString stringWithFormat:@"Wi-Fi 配置无法存取（钥匙串错误 %d）。请确认设备已解锁，并使用相同签名环境重试。",(int)status]}];
}
+ (NSDictionary<NSString *,NSString *> *)loadWithError:(NSError **)error {
    if(error) *error=nil;
    NSMutableDictionary *query=[[self query] mutableCopy];
    query[(__bridge id)kSecReturnData]=@YES;
    query[(__bridge id)kSecMatchLimit]=(__bridge id)kSecMatchLimitOne;
    CFTypeRef result=NULL;
    OSStatus status=SecItemCopyMatching((__bridge CFDictionaryRef)query,&result);
    if(status==errSecItemNotFound) { if(result) CFRelease(result); return nil; }
    if(status!=errSecSuccess) { if(result) CFRelease(result); [self report:status error:error]; return nil; }
    id value=CFBridgingRelease(result);
    if(![value isKindOfClass:NSData.class] || [value length]>8192) { [self report:errSecDecode error:error]; return nil; }
    id record=[NSPropertyListSerialization propertyListWithData:value options:NSPropertyListImmutable format:NULL error:NULL];
    if(![record isKindOfClass:NSDictionary.class] || ![record[@"ssid"] isKindOfClass:NSString.class] ||
       ![record[@"password"] isKindOfClass:NSString.class]) { [self report:errSecDecode error:error]; return nil; }
    return @{@"ssid":record[@"ssid"],@"password":record[@"password"]};
}
+ (BOOL)saveSSID:(NSString *)ssid password:(NSString *)password error:(NSError **)error {
    if(error) *error=nil;
    if(!ssid || !password) { [self report:errSecParam error:error]; return NO; }
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"ssid":ssid,@"password":password}
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if(!data || data.length>8192) { [self report:errSecParam error:error]; return NO; }
    NSDictionary *values=@{(__bridge id)kSecValueData:data,
                           (__bridge id)kSecAttrAccessible:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly};
    NSDictionary *query=[self query];
    // Update in place. A failed write never deletes the previous saved network.
    OSStatus status=SecItemUpdate((__bridge CFDictionaryRef)query,(__bridge CFDictionaryRef)values);
    if(status==errSecItemNotFound) {
        NSMutableDictionary *item=[query mutableCopy]; [item addEntriesFromDictionary:values];
        status=SecItemAdd((__bridge CFDictionaryRef)item,NULL);
        if(status==errSecDuplicateItem) status=SecItemUpdate((__bridge CFDictionaryRef)query,(__bridge CFDictionaryRef)values);
    }
    if(status!=errSecSuccess) { [self report:status error:error]; return NO; }
    // Preserve the existing public name preference for compatibility with old builds.
    [[NSUserDefaults standardUserDefaults] setObject:ssid forKey:@"H6WiFiName"];
    return YES;
}
@end
#endif
