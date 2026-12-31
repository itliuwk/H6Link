#pragma once
// SPDX-License-Identifier: GPL-3.0-or-later
// Public API declarations reused from H6Link for the Windows ARM64 cross-build.
#if __has_include(<UIKit/UIKit.h>)
#import <UIKit/UIKit.h>
#import <ExternalAccessory/ExternalAccessory.h>
#include <dispatch/dispatch.h>
#include <dns_sd.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
#else
typedef _Bool BOOL;
typedef unsigned long NSUInteger;
typedef struct {double x,y;} CGPoint;
typedef struct {double width,height;} CGSize;
typedef struct {CGPoint origin; CGSize size;} CGRect;
typedef struct {double top,left,bottom,right;} UIEdgeInsets;
#define CGRectMake(x,y,w,h) ((CGRect){{x,y},{w,h}})
__attribute__((objc_root_class)) @interface NSObject {Class isa;}
+ (instancetype)alloc;
+ (instancetype)new;
- (instancetype)init;
@end
@interface NSString:NSObject
+ (instancetype)stringWithUTF8String:(const char *)bytes;
+ (instancetype)stringWithFormat:(NSString*)format,...;
- (BOOL)isEqualToString:(NSString*)other;
- (NSString*)stringByAppendingString:(NSString*)other;
@end
@interface NSArray:NSObject
@property(readonly) unsigned long count;
- (id)objectAtIndex:(unsigned long)i;
- (NSString*)componentsJoinedByString:(NSString*)separator;
@end
@interface NSProcessInfo:NSObject
+ (instancetype)processInfo;
@property(readonly) double systemUptime;
@end
@interface NSDate:NSObject
+ (instancetype)date;
@end
@interface NSLocale:NSObject
+ (instancetype)localeWithLocaleIdentifier:(NSString *)identifier;
@end
@interface NSTimeZone:NSObject
+ (instancetype)timeZoneForSecondsFromGMT:(long)seconds;
@end
@interface NSDateFormatter:NSObject
@property(copy) NSLocale *locale;
@property(copy) NSTimeZone *timeZone;
@property(copy) NSString *dateFormat;
- (NSString *)stringFromDate:(NSDate *)date;
@end
@interface NSMutableArray:NSArray
- (void)addObject:(id)obj;
- (void)removeObjectAtIndex:(unsigned long)i;
- (void)removeAllObjects;
@end
@interface UIPasteboard:NSObject
+ (instancetype)generalPasteboard;
@property(copy) NSString *string;
@end
@interface EAAccessoryManager:NSObject
+ (instancetype)sharedAccessoryManager;
@property(readonly) NSArray *connectedAccessories;
@end
@interface EAAccessory:NSObject
@property(readonly) NSString *name, *manufacturer;
@property(readonly) NSArray *protocolStrings;
@property(readonly) long connectionID;
@end
@interface NSError:NSObject
@property(readonly) NSString *domain;
@property(readonly) long code;
@end
@interface NSRunLoop:NSObject
+ (NSRunLoop *)currentRunLoop;
@end
extern NSString * const NSDefaultRunLoopMode;
typedef NSUInteger NSStreamEvent;
enum {
    NSStreamEventOpenCompleted = 1,
    NSStreamEventHasBytesAvailable = 2,
    NSStreamEventErrorOccurred = 8,
    NSStreamEventEndEncountered = 16
};
@class NSStream;
@protocol NSStreamDelegate
- (void)stream:(NSStream *)stream handleEvent:(NSStreamEvent)event;
@end
@interface NSStream:NSObject
@property(weak) id<NSStreamDelegate> delegate;
@property(readonly) NSError *streamError;
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode;
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode;
- (void)open;
- (void)close;
@end
@interface NSInputStream:NSStream
- (long)read:(unsigned char *)buffer maxLength:(NSUInteger)length;
@end
@interface NSOutputStream:NSStream @end
@interface EASession:NSObject
- (instancetype)initWithAccessory:(EAAccessory *)accessory forProtocol:(NSString *)protocolString;
@property(readonly) NSInputStream *inputStream;
@property(readonly) NSOutputStream *outputStream;
@end
@interface UIColor:NSObject
+ (instancetype)colorWithRed:(double)r green:(double)g blue:(double)b alpha:(double)a;
@end
@interface UIFont:NSObject
+ (instancetype)systemFontOfSize:(double)s weight:(double)weight;
@end
@interface CALayer:NSObject
@property double cornerRadius;
@end
@interface UIView:NSObject
@property CGRect frame;
@property(readonly) CGRect bounds;
@property(readonly) NSArray *subviews;
@property(readonly) UIEdgeInsets safeAreaInsets;
@property(strong) UIColor *backgroundColor;
@property(readonly) CALayer *layer;
@property BOOL hidden;
@property BOOL clipsToBounds;
- (void)addSubview:(UIView*)v;
@end
@interface UILabel:UIView
@property(copy) NSString *text;
@property(strong) UIColor *textColor;
@property(strong) UIFont *font;
@property long textAlignment, numberOfLines;
@property BOOL adjustsFontSizeToFitWidth;
@property double minimumScaleFactor;
@end
@interface UIButton:UIView
@property BOOL enabled;
@property long tag;
+ (instancetype)buttonWithType:(long)t;
- (void)setTitle:(NSString*)title forState:(unsigned long)state;
- (void)setTitleColor:(UIColor*)c forState:(unsigned long)state;
- (void)addTarget:(id)t action:(SEL)a forControlEvents:(unsigned long)e;
@property(readonly) UILabel *titleLabel;
@end
@interface UIViewController:NSObject
@property(strong) UIView *view;
- (void)viewDidLoad;
- (void)viewDidLayoutSubviews;
@end
@interface UIWindowScene:NSObject @end
@interface UIWindow:UIView
- (instancetype)initWithWindowScene:(UIWindowScene*)scene;
@property(strong) UIViewController *rootViewController;
- (void)makeKeyAndVisible;
@end
@interface NSTimer:NSObject
+ (instancetype)scheduledTimerWithTimeInterval:(double)t target:(id)target selector:(SEL)sel userInfo:(id)i repeats:(BOOL)r;
- (void)invalidate;
@end
@protocol UIApplicationDelegate @end
@protocol UIWindowSceneDelegate @end
extern int UIApplicationMain(int,char**,NSString*,NSString*);
typedef struct _DNSServiceRef_t *DNSServiceRef;
typedef unsigned int DNSServiceFlags;
typedef int DNSServiceErrorType;
typedef void (*DNSServiceRegisterReply)(DNSServiceRef, DNSServiceFlags, DNSServiceErrorType,
                                      const char *, const char *, const char *, void *);
enum { kDNSServiceFlagsNoAutoRename = 0x8, kDNSServiceErr_PolicyDenied = -65570 };
extern DNSServiceErrorType DNSServiceRegister(DNSServiceRef *, DNSServiceFlags, unsigned int,
    const char *, const char *, const char *, const char *, unsigned short, unsigned short,
    const void *, DNSServiceRegisterReply, void *);
typedef struct dispatch_queue_s *dispatch_queue_t;
extern struct dispatch_queue_s _dispatch_main_q;
#define dispatch_get_main_queue() (&_dispatch_main_q)
extern DNSServiceErrorType DNSServiceSetDispatchQueue(DNSServiceRef, dispatch_queue_t);
extern void DNSServiceRefDeallocate(DNSServiceRef);
struct sockaddr { unsigned char sa_len, sa_family; char data[14]; };
struct in6_addr { unsigned char s6_addr[16]; };
struct sockaddr_in6 {
    unsigned char sin6_len, sin6_family;
    unsigned short sin6_port;
    unsigned int sin6_flowinfo;
    struct in6_addr sin6_addr;
    unsigned int sin6_scope_id;
};
struct ifaddrs {
    struct ifaddrs *ifa_next;
    char *ifa_name;
    unsigned int ifa_flags;
    struct sockaddr *ifa_addr, *ifa_netmask, *ifa_dstaddr;
    void *ifa_data;
};
extern int getifaddrs(struct ifaddrs **);
extern void freeifaddrs(struct ifaddrs *);
extern unsigned int if_nametoindex(const char *);
extern int socket(int, int, int);
extern int setsockopt(int, int, int, const void *, unsigned int);
extern int bind(int, const struct sockaddr *, unsigned int);
extern int listen(int, int);
extern int accept(int, struct sockaddr *, unsigned int *);
extern long recv(int, void *, unsigned long, int);
extern long send(int, const void *, unsigned long, int);
extern int fcntl(int, int, ...);
extern int close(int);
extern int *__error(void);
#define AF_INET 2
#define AF_INET6 30
#define IFF_UP 0x1
#define SOCK_STREAM 1
#define SOL_SOCKET 0xffff
#define SO_REUSEADDR 0x0004
#define SO_NOSIGPIPE 0x1022
#define IPPROTO_IPV6 41
#define IPV6_BOUND_IF 125
#define MSG_DONTWAIT 0x80
#define F_SETFL 4
#define O_NONBLOCK 0x4
#define EINTR 4
#define EPIPE 32
#define EAGAIN 35
#define errno (*__error())
#define htons(value) __builtin_bswap16(value)
#define memcmp __builtin_memcmp
#define memcpy __builtin_memcpy
#define strcmp __builtin_strcmp
#endif

#if !__has_include(<UIKit/UIKit.h>)
@interface NSObject (H6Introspection)
+ (Class)class;
- (BOOL)isKindOfClass:(Class)type;
@end
@interface NSData : NSObject
+ (instancetype)dataWithBytes:(const void *)bytes length:(NSUInteger)length;
+ (instancetype)dataWithContentsOfFile:(NSString *)path;
@property(readonly) const void *bytes;
@property(readonly) NSUInteger length;
@end
@interface NSMutableData : NSData
+ (instancetype)dataWithLength:(NSUInteger)length;
@property(readonly) void *mutableBytes;
@property NSUInteger length;
@end
@interface NSBundle : NSObject
+ (instancetype)mainBundle;
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)extension;
@end
@interface UIApplication : NSObject
+ (instancetype)sharedApplication;
@property(getter=isIdleTimerDisabled) BOOL idleTimerDisabled;
@end
@interface UIScreen : NSObject
+ (instancetype)mainScreen;
@property(readonly) CGRect bounds;
@end
@interface NSRunLoop (H6MainLoop)
+ (instancetype)mainRunLoop;
- (void)addTimer:(NSTimer *)timer forMode:(NSString *)mode;
@end
extern NSString *const NSRunLoopCommonModes;
@interface UITextView : UIView
@property(copy) NSString *text;
@property(strong) UIColor *textColor;
@property(strong) UIFont *font;
@property BOOL editable, selectable;
@end
extern void dispatch_async(dispatch_queue_t, void (^)(void));
#define memset __builtin_memset
#endif
