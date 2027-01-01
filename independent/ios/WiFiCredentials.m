// SPDX-License-Identifier: GPL-3.0-or-later
#ifdef H6_WITH_CARPLAY
#import "WiFiCredentials.h"
#import <Security/Security.h>

static const NSUInteger H6WiFiProfileLimit=64;
static const NSUInteger H6WiFiStoreByteLimit=65536;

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
+ (BOOL)fail:(NSString *)message error:(NSError **)error {
    if(error) *error=[NSError errorWithDomain:@"org.h6link.credentials" code:errSecParam
                                  userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}
+ (BOOL)validRecord:(id)record saved:(BOOL)saved {
    if(![record isKindOfClass:NSDictionary.class] || ![record[@"ssid"] isKindOfClass:NSString.class] ||
       ![record[@"password"] isKindOfClass:NSString.class] || ![record[@"channel"] isKindOfClass:NSNumber.class]) return NO;
    NSString *name=record[@"ssid"], *secret=record[@"password"]; NSNumber *channel=record[@"channel"];
    NSUInteger nameBytes=[name lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    NSUInteger secretBytes=[secret lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if(nameBytes>32 || secretBytes>63 || [channel doubleValue]!=[channel integerValue] ||
       [channel integerValue]<1 || [channel integerValue]>196) return NO;
    unichar zero=0; NSString *nul=[NSString stringWithCharacters:&zero length:1];
    if([name containsString:nul] || [secret containsString:nul]) return NO;
    return !saved || (nameBytes>0 && (secretBytes==0 || secretBytes>=8));
}
+ (NSDictionary *)readStoreWithError:(NSError **)error {
    if(error) *error=nil;
    NSMutableDictionary *query=[[self query] mutableCopy];
    query[(__bridge id)kSecReturnData]=@YES;
    query[(__bridge id)kSecMatchLimit]=(__bridge id)kSecMatchLimitOne;
    CFTypeRef result=NULL;
    OSStatus status=SecItemCopyMatching((__bridge CFDictionaryRef)query,&result);
    if(status==errSecItemNotFound) { if(result) CFRelease(result); return @{@"version":@2,@"profiles":@[]}; }
    if(status!=errSecSuccess) { if(result) CFRelease(result); [self report:status error:error]; return nil; }
    id value=CFBridgingRelease(result);
    if(![value isKindOfClass:NSData.class] || [value length]>H6WiFiStoreByteLimit) { [self report:errSecDecode error:error]; return nil; }
    id store=[NSPropertyListSerialization propertyListWithData:value options:NSPropertyListImmutable format:NULL error:NULL];
    if(![store isKindOfClass:NSDictionary.class]) { [self report:errSecDecode error:error]; return nil; }
    if(!store[@"version"]) {
        // Migrate in memory. A successful write replaces the legacy item atomically.
        NSInteger legacyChannel=[[NSUserDefaults standardUserDefaults] integerForKey:@"H6Channel"];
        if(legacyChannel<1 || legacyChannel>196) legacyChannel=36;
        NSDictionary *current=@{@"ssid":store[@"ssid"] ?: NSNull.null,
            @"password":store[@"password"] ?: NSNull.null,@"channel":@(legacyChannel)};
        if(![self validRecord:current saved:NO]) { [self report:errSecDecode error:error]; return nil; }
        return @{@"version":@2,@"current":current,@"profiles":[self validRecord:current saved:YES] ? @[current] : @[]};
    }
    if(![store[@"version"] isEqual:@2] || ![store[@"profiles"] isKindOfClass:NSArray.class] ||
       [store[@"profiles"] count]>H6WiFiProfileLimit ||
       (store[@"current"] && ![self validRecord:store[@"current"] saved:NO])) {
        [self report:errSecDecode error:error]; return nil;
    }
    NSMutableSet *names=[NSMutableSet new];
    for(id profile in store[@"profiles"]) {
        if(![self validRecord:profile saved:YES] || [names containsObject:profile[@"ssid"]]) {
            [self report:errSecDecode error:error]; return nil;
        }
        [names addObject:profile[@"ssid"]];
    }
    return store;
}
+ (BOOL)writeStore:(NSDictionary *)store error:(NSError **)error {
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:store
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if(!data || data.length>H6WiFiStoreByteLimit) { [self report:errSecParam error:error]; return NO; }
    NSDictionary *values=@{(__bridge id)kSecValueData:data,
                           (__bridge id)kSecAttrAccessible:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly};
    NSDictionary *query=[self query];
    // Update in place. A failed write never deletes the previous saved networks.
    OSStatus status=SecItemUpdate((__bridge CFDictionaryRef)query,(__bridge CFDictionaryRef)values);
    if(status==errSecItemNotFound) {
        NSMutableDictionary *item=[query mutableCopy]; [item addEntriesFromDictionary:values];
        status=SecItemAdd((__bridge CFDictionaryRef)item,NULL);
        if(status==errSecDuplicateItem) status=SecItemUpdate((__bridge CFDictionaryRef)query,(__bridge CFDictionaryRef)values);
    }
    if(status!=errSecSuccess) { [self report:status error:error]; return NO; }
    // Only the public draft name is mirrored for compatibility with old builds.
    [[NSUserDefaults standardUserDefaults] setObject:store[@"current"][@"ssid"] ?: @"" forKey:@"H6WiFiName"];
    return YES;
}
+ (NSDictionary<NSString *,id> *)loadWithError:(NSError **)error {
    return [self readStoreWithError:error][@"current"];
}
+ (NSArray<NSDictionary<NSString *,id> *> *)savedNetworksWithError:(NSError **)error {
    NSDictionary *store=[self readStoreWithError:error];
    if(!store) return nil;
    NSMutableArray *metadata=[NSMutableArray new];
    for(NSDictionary *profile in store[@"profiles"])
        [metadata addObject:@{@"ssid":profile[@"ssid"],@"channel":profile[@"channel"]}];
    return metadata;
}
+ (NSDictionary<NSString *,id> *)profileForSSID:(NSString *)ssid error:(NSError **)error {
    NSDictionary *store=[self readStoreWithError:error];
    if(!store) return nil;
    for(NSDictionary *profile in store[@"profiles"]) if([profile[@"ssid"] isEqualToString:ssid]) return profile;
    [self fail:@"这条 Wi-Fi 配置已不存在，请重新选择。" error:error]; return nil;
}
+ (BOOL)saveSSID:(NSString *)ssid password:(NSString *)password channel:(NSInteger)channel
     addToList:(BOOL)addToList error:(NSError **)error {
    if(error) *error=nil;
    NSDictionary *current=@{@"ssid":ssid ?: @"",@"password":password ?: @"",@"channel":@(channel)};
    if(![self validRecord:current saved:addToList]) return [self fail:addToList
        ? @"请填写 1–32 字节的 Wi-Fi 名称、8–63 字节的密码（开放网络留空）和 1–196 的信道。"
        : @"Wi-Fi 草稿无效，请检查名称、密码长度及信道。" error:error];
    NSDictionary *previous=[self readStoreWithError:error];
    if(!previous) return NO; // Never overwrite a locked or unreadable item.
    NSMutableArray *profiles=[previous[@"profiles"] mutableCopy];
    if(addToList) {
        NSUInteger found=NSNotFound;
        for(NSUInteger i=0;i<profiles.count;i++) if([profiles[i][@"ssid"] isEqualToString:ssid]) { found=i; break; }
        if(found!=NSNotFound) profiles[found]=current;
        else {
            if(profiles.count>=H6WiFiProfileLimit) return [self fail:@"已保存 64 个 Wi-Fi，请删除不用的配置后再新增。" error:error];
            [profiles addObject:current];
        }
    }
    return [self writeStore:@{@"version":@2,@"current":current,@"profiles":profiles} error:error];
}
+ (BOOL)removeSSID:(NSString *)ssid error:(NSError **)error {
    if(error) *error=nil;
    NSDictionary *previous=[self readStoreWithError:error];
    if(!previous) return NO;
    NSMutableDictionary *store=[previous mutableCopy];
    NSMutableArray *profiles=[NSMutableArray new];
    for(NSDictionary *profile in previous[@"profiles"]) if(![profile[@"ssid"] isEqualToString:ssid]) [profiles addObject:profile];
    store[@"profiles"]=profiles;
    if([store[@"current"][@"ssid"] isEqualToString:ssid])
        store[@"current"]=@{@"ssid":@"",@"password":@"",@"channel":store[@"current"][@"channel"]};
    return [self writeStore:store error:error];
}
@end
#endif
