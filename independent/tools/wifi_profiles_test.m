// Exercises the production store using an in-memory Keychain, never real credentials.
// On macOS: clang -fobjc-arc -framework Foundation -framework Security tools/wifi_profiles_test.m -o /tmp/h6-wifi-test && /tmp/h6-wifi-test
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include <assert.h>
#include <stdio.h>

static NSData *item;
static OSStatus readFailure, writeFailure;
static NSUInteger writes;
static OSStatus fakeCopy(CFDictionaryRef query, CFTypeRef *result) {
    assert(![((__bridge NSDictionary *)query)[(__bridge id)kSecAttrSynchronizable] boolValue]);
    if(readFailure) return readFailure;
    if(!item) return errSecItemNotFound;
    *result=CFBridgingRetain(item); return errSecSuccess;
}
static OSStatus fakeUpdate(CFDictionaryRef query, CFDictionaryRef values) {
    (void)query;
    if(writeFailure) return writeFailure;
    if(!item) return errSecItemNotFound;
    NSDictionary *attributes=(__bridge NSDictionary *)values;
    assert([attributes[(__bridge id)kSecAttrAccessible] isEqual:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly]);
    item=[attributes[(__bridge id)kSecValueData] copy]; writes++; return errSecSuccess;
}
static OSStatus fakeAdd(CFDictionaryRef values, CFTypeRef *result) {
    (void)result;
    if(writeFailure) return writeFailure;
    if(item) return errSecDuplicateItem;
    NSDictionary *attributes=(__bridge NSDictionary *)values;
    assert([attributes[(__bridge id)kSecAttrAccessible] isEqual:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly]);
    item=[attributes[(__bridge id)kSecValueData] copy]; writes++; return errSecSuccess;
}
#define H6_WITH_CARPLAY 1
static NSUserDefaults *testDefaults;
@interface H6TestDefaults : NSUserDefaults
@end
@implementation H6TestDefaults
+ (NSUserDefaults *)standardUserDefaults { return testDefaults; }
@end
#define NSUserDefaults H6TestDefaults
#define SecItemCopyMatching fakeCopy
#define SecItemUpdate fakeUpdate
#define SecItemAdd fakeAdd
#include "../ios/WiFiCredentials.m"
#undef SecItemCopyMatching
#undef SecItemUpdate
#undef SecItemAdd
#undef NSUserDefaults

static void fixture(id value) {
    item=value ? [NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL] : nil;
    readFailure=writeFailure=0; writes=0;
}
static BOOL save(NSString *name, NSString *password, NSInteger channel, BOOL listed) {
    return [H6WiFiCredentials saveSSID:name password:password channel:channel addToList:listed error:NULL];
}
static NSArray *profiles(void) { return [H6WiFiCredentials savedNetworksWithError:NULL]; }
static NSDictionary *current(void) { return [H6WiFiCredentials loadWithError:NULL]; }
static NSDictionary *profile(NSString *name) { return [H6WiFiCredentials profileForSSID:name error:NULL]; }

int main(void) { @autoreleasepool {
    NSString *suite=[@"org.h6link.wifi-tests." stringByAppendingString:NSUUID.UUID.UUIDString];
    testDefaults=[[NSUserDefaults alloc] initWithSuiteName:suite];
    NSUserDefaults *defaults=testDefaults;
    fixture(nil); assert(!current()); assert(profiles().count==0);
    assert(save(@"Draft",@"short",6,NO)); assert(profiles().count==0);
    assert([current()[@"channel"] integerValue]==6);
    assert(!save(@"Draft",@"short",6,YES)); assert(profiles().count==0);
    assert(save(@"Home",@"test-pass-A",36,YES));
    assert(save(@"Office",@"test-pass-B",11,YES));
    assert(save(@"Home",@"updated-pass",149,YES));
    assert(profiles().count==2); assert([profiles()[0][@"ssid"] isEqual:@"Home"]);
    assert([profile(@"Home")[@"password"] isEqual:@"updated-pass"]);
    assert([profile(@"Home")[@"channel"] integerValue]==149);
    assert([profile(@"Office")[@"password"] isEqual:@"test-pass-B"]);
    for(NSDictionary *row in profiles()) assert(!row[@"password"]);
    assert(save(@"home",@"",1,YES)); assert(save(@"Home ",@"",196,YES)); assert(profiles().count==4);
    assert(save(@"Home",@"unsaved-draft",44,NO));
    assert([profile(@"Home")[@"password"] isEqual:@"updated-pass"]);
    assert([H6WiFiCredentials removeSSID:@"Office" error:NULL]); assert(profiles().count==3);
    assert([current()[@"ssid"] isEqual:@"Home"]);
    assert([H6WiFiCredentials removeSSID:@"Home" error:NULL]);
    assert([current()[@"ssid"] isEqual:@""] && [current()[@"password"] isEqual:@""]);
    assert(save(@"",@"",44,NO)); assert(profiles().count==2);
    assert(!profile(@"Home")); assert([defaults stringForKey:@"H6WiFiName"].length==0);

    // Failed reads and writes preserve every previous profile byte for byte.
    NSData *before=[item copy]; NSError *error=nil;
    writeFailure=errSecInteractionNotAllowed;
    assert(!save(@"New",@"test-pass-C",36,YES)); assert([item isEqual:before]);
    assert(![H6WiFiCredentials removeSSID:@"home" error:&error]); assert(error); assert([item isEqual:before]);
    writeFailure=0; readFailure=errSecInteractionNotAllowed;
    assert(!save(@"New",@"test-pass-C",36,YES)); assert([item isEqual:before]);
    readFailure=0;
    assert(!save(@"",@"",36,YES)); assert(!save(@"A",@"1234567",36,YES));
    assert(!save(@"A",@"",0,YES)); assert(!save(@"A",@"",197,YES)); assert([item isEqual:before]);
    assert(!save([@"网" stringByPaddingToLength:11 withString:@"网" startingAtIndex:0],@"",36,YES));

    // The old item is preserved on read and on a failed migration write.
    [defaults setInteger:11 forKey:@"H6Channel"];
    fixture(@{@"ssid":@"Legacy",@"password":@"legacy-pass"}); before=[item copy];
    assert(profiles().count==1); assert([current()[@"channel"] integerValue]==11); assert(writes==0);
    writeFailure=errSecInteractionNotAllowed; assert(!save(@"Other",@"other-pass",36,YES)); assert([item isEqual:before]);
    writeFailure=0; assert(save(@"Other",@"other-pass",36,YES)); assert(profiles().count==2);
    assert([H6WiFiCredentials removeSSID:@"Legacy" error:NULL]); assert(profiles().count==1);
    fixture(@{@"ssid":@"",@"password":@"partial"}); assert(profiles().count==0);

    // A full list still permits in-place updates. No silent eviction.
    fixture(nil);
    for(int i=0;i<64;i++) assert(save([NSString stringWithFormat:@"N%d",i],@"",36,YES));
    before=[item copy]; assert(!save(@"Overflow",@"",36,YES)); assert([item isEqual:before]);
    assert(save(@"N0",@"new-pass",6,YES)); assert(profiles().count==64);
    assert([H6WiFiCredentials removeSSID:@"N1" error:NULL]); assert(save(@"Replacement",@"",1,YES));

    // Corrupt or future-version items must not be overwritten.
    NSArray *badStores=@[@{@"version":@3,@"profiles":@[]},@{@"version":@2,@"profiles":@"bad"},
        @{@"version":@2,@"profiles":@[@{@"ssid":@"A",@"password":@"",@"channel":@1.5}]},
        @{@"version":@2,@"profiles":@[@{@"ssid":@"A",@"password":@"",@"channel":@1},
            @{@"ssid":@"A",@"password":@"",@"channel":@6}]}];
    for(id bad in badStores) { fixture(bad); before=[item copy];
        assert(![H6WiFiCredentials savedNetworksWithError:&error]); assert(error);
        assert(!save(@"New",@"",36,YES)); assert([item isEqual:before]);
    }
    [defaults removePersistentDomainForName:suite];
    puts("Wi-Fi profiles: migration, update, selection, deletion, limits and failure preservation passed");
} return 0; }
