#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

static UIButton *floatingButton = nil;

// Hàm gọi Google Translate API dịch chữ
static NSString *translateString(NSString *text) {
    if (!text || text.length == 0 || text.length > 150) return text;
    if ([text rangeOfString:@"http"].location != NSNotFound) return text;
    
    NSString *encoded = [text stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlStr = [NSString stringWithFormat:@"https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=vi&dt=t&q=%@", encoded];
    
    NSData *data = [NSData dataWithContentsOfURL:[NSURL URLWithString:urlStr]];
    if (!data) return text;
    
    NSError *err = nil;
    NSArray *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (err || !json || json.count == 0) return text;
    
    @try {
        return json[0][0][0];
    } @catch (NSException *e) {
        return text;
    }
}

// Quét và dịch toàn bộ chữ trên màn hình (chạy ngầm để không làm đơ máy)
static void translateView(UIView *view) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UILabel class]]) {
            UILabel *label = (UILabel *)subview;
            NSString *origText = label.text;
            if (origText.length > 0) {
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    NSString *trans = translateString(origText);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        label.text = trans;
                    });
                });
            }
        } else if ([subview isKindOfClass:[UIButton class]] && subview != floatingButton) {
            UIButton *btn = (UIButton *)subview;
            NSString *currentTitle = [btn titleForState:UIControlStateNormal];
            if (currentTitle.length > 0) {
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    NSString *trans = translateString(currentTitle);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [btn setTitle:trans forState:UIControlStateNormal];
                    });
                });
            }
        }
        if (subview.subviews.count > 0) {
            translateView(subview);
        }
    }
}

@interface FloatingController : NSObject
@end

@implementation FloatingController
+ (void)handleFloatingButton:(id)sender {
    UIWindow *keyWindow = nil;
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        if (window.isKeyWindow) {
            keyWindow = window;
            break;
        }
    }
    if (keyWindow) {
        translateView(keyWindow);
    }
}
@end

// Tạo nút nổi màu xanh trên màn hình
%hook UIWindow
- (void)makeKeyAndVisible {
    %orig;
    if (!floatingButton) {
        floatingButton = [UIButton buttonWithType:UIButtonTypeCustom];
        floatingButton.frame = CGRectMake(20, 120, 46, 46);
        [floatingButton setTitle:@"Dịch" forState:UIControlStateNormal];
        floatingButton.titleLabel.font = [UIFont boldSystemFontOfSize:13];
        floatingButton.backgroundColor = [UIColor systemBlueColor];
        [floatingButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        floatingButton.layer.cornerRadius = 23;
        floatingButton.layer.shadowColor = [UIColor blackColor].CGColor;
        floatingButton.layer.shadowOffset = CGSizeMake(0, 2);
        floatingButton.layer.shadowOpacity = 0.3;
        floatingButton.layer.shadowRadius = 3;
        
        [floatingButton addTarget:[FloatingController class] action:@selector(handleFloatingButton:) forControlEvents:UIControlEventTouchUpInside];
        
        [self addSubview:floatingButton];
        [self bringSubviewToFront:floatingButton];
    }
}
%end
