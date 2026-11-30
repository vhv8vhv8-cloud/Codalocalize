#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

static UIButton *floatingButton = nil;

// Hàm gọi Google Translate API dịch chữ tự động
static NSString *translateString(NSString *text) {
    if (!text || text.length == 0 || text.length > 200) return text;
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

// Hàm quét sâu vào bộ nhớ giao diện để moi toàn bộ chữ hiển thị và biến động
static void deepScanAndTranslate(UIView *view) {
    for (UIView *subview in view.subviews) {
        if (subview == floatingButton) continue;
        
        // 1. Quét UILabel
        if ([subview isKindOfClass:[UILabel class]]) {
            UILabel *label = (UILabel *)subview;
            if (label.text.length > 0) {
                NSString *orig = label.text;
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    NSString *trans = translateString(orig);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        label.text = trans;
                    });
                });
            }
            if (label.attributedText.string.length > 0) {
                NSString *origAttr = label.attributedText.string;
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    NSString *trans = translateString(origAttr);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        label.text = trans;
                    });
                });
            }
        } 
        // 2. Quét UIButton
        else if ([subview isKindOfClass:[UIButton class]]) {
            UIButton *btn = (UIButton *)subview;
            NSString *title = [btn titleForState:UIControlStateNormal];
            if (title.length > 0) {
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    NSString *trans = translateString(title);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [btn setTitle:trans forState:UIControlStateNormal];
                    });
                });
            }
        } 
        // 3. Quét UITextField & UITextView
        else if ([subview isKindOfClass:[UITextField class]]) {
            UITextField *tf = (UITextField *)subview;
            if (tf.text.length > 0) {
                NSString *orig = tf.text;
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    NSString *trans = translateString(orig);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        tf.text = trans;
                    });
                });
            }
            if (tf.placeholder.length > 0) {
                NSString *origPl = tf.placeholder;
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    NSString *trans = translateString(origPl);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        tf.placeholder = trans;
                    });
                });
            }
        } else if ([subview isKindOfClass:[UITextView class]]) {
            UITextView *tv = (UITextView *)subview;
            if (tv.text.length > 0) {
                NSString *orig = tv.text;
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    NSString *trans = translateString(orig);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        tv.text = trans;
                    });
                });
            }
        }
        
        // Quét đệ quy xuống các tầng con bên trong bộ nhớ
        if (subview.subviews.count > 0) {
            deepScanAndTranslate(subview);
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
        CGFloat screenWidth = [UIScreen mainScreen].bounds.size.width;
        CGFloat targetX = (btn.center.x < screenWidth / 2) ? 35 : (screenWidth - 35);
        [UIView animateWithDuration:0.3 animations:^{
            btn.center = CGPointMake(targetX, MAX(50, MIN([UIScreen mainScreen].bounds.size.height - 50, btn.center.y)));
        }];
    }
}

+ (void)handleTap:(id)sender {
    // Quét toàn bộ các cửa sổ đang hoạt động trong RAM của ứng dụng
    NSArray *windows = [[UIApplication sharedApplication] windows];
    for (UIWindow *window in windows) {
        deepScanAndTranslate(window);
    }
}
@end

// Khởi tạo bong bóng nổi di chuyển tự do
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
        
        [floatingButton addTarget:[FloatingController class] action:@selector(handleTap:) forControlEvents:UIControlEventTouchUpInside];
        
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:[FloatingController class] action:@selector(handlePan:)];
        [floatingButton addGestureRecognizer:pan];
        
        [self addSubview:floatingButton];
        [self bringSubviewToFront:floatingButton];
    }
}
%end
