// SPDX-License-Identifier: GPL-3.0-or-later
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, H6Page) {
    H6PageConnection, H6PageSettings, H6PageDiagnostics, H6PageCount
};

@interface H6BottomNavigation : UIControl
@property(nonatomic) H6Page selectedPage;
@end
