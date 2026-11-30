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

// Đệ quy quét toàn bộ màn hình để dịch nhãn và nút
static void translateView(UIView *view) {
    for (UIView *subview in view.subviews) {
        if (subview == floatingButton) continue;
        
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
        } else if ([subview isKindOfClass:[UIButton class]]) {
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
+ (void)handlePan:(UIPanGestureRecognizer *)recognizer {
    UIView *btn = recognizer.view;
    CGPoint translation = [recognizer translationInView:btn.superview];
    
    btn.center = CGPointMake(btn.center.x + translation.x, btn.center.y + translation.y);
    [recognizer setTranslation:CGPointZero inView:btn.superview];
    
    if (recognizer.state == UIGestureRecognizerStateEnded) {
        // Tự động căn chỉnh sát mép màn hình khi thả tay ra
        CGFloat screenWidth = [UIScreen mainScreen].bounds.size.width;
        CGFloat targetX = (btn.center.x < screenWidth / 2) ? 35 : (screenWidth - 35);
        [UIView animateWithDuration:0.3 animations:^{
            btn.center = CGPointMake(targetX, MAX(50, MIN([UIScreen mainScreen].bounds.size.height - 50, btn.center.y)));
        }];
    }
}

+ (void)handleTap:(id)sender {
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

// Tạo bong bóng nổi di chuyển được trên mọi màn hình
%hook UIWindow
- (void)makeKeyAndVisible {
    %orig;
    if (!floatingButton) {
        floatingButton = [UIButton buttonWithType:UIButtonTypeCustom];
        floatingButton.frame = CGRectMake(20, 150, 50, 50);
        [floatingButton setTitle:@"Dịch" forState:UIControlStateNormal];
        floatingButton.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        floatingButton.backgroundColor = [UIColor systemBlueColor];
        [floatingButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        floatingButton.layer.cornerRadius = 25;
        floatingButton.layer.shadowColor = [UIColor blackColor].CGColor;
        floatingButton.layer.shadowOffset = CGSizeMake(0, 3);
        floatingButton.layer.shadowOpacity = 0.4;
        floatingButton.layer.shadowRadius = 4;
        
        // Thêm sự kiện bấm để dịch
        [floatingButton addTarget:[FloatingController class] action:@selector(handleTap:) forControlEvents:UIControlEventTouchUpInside];
        
        // Thêm cử chỉ kéo thả di chuyển như bong bóng chat
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:[FloatingController class] action:@selector(handlePan:)];
        [floatingButton addGestureRecognizer:pan];
        
        [self addSubview:floatingButton];
        [self bringSubviewToFront:floatingButton];
    }
}
%end
