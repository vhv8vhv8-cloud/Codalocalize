#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

static UIButton *floatingButton = nil;

// Hàm dịch bất đồng bộ qua Google Translate API
static void translateAndSetText(id target, NSString *text, BOOL isButton) {
    if (!text || text.length == 0 || text.length > 200) return;
    if ([text rangeOfString:@"http"].location != NSNotFound) return;
    
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *encoded = [text stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
        NSString *urlStr = [NSString stringWithFormat:@"https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=vi&dt=t&q=%@", encoded];
        
        NSData *data = [NSData dataWithContentsOfURL:[NSURL URLWithString:urlStr]];
        if (!data) return;
        
        NSError *err = nil;
        NSArray *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
        if (err || !json || json.count == 0) return;
        
        @try {
            NSString *trans = json[0][0][0];
            if (trans && trans.length > 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (isButton) {
                        [(UIButton *)target setTitle:trans forState:UIControlStateNormal];
                    } else {
                        [(UILabel *)target setText:trans];
                    }
                });
            }
        } @catch (NSException *e) {}
    });
}

// Hàm quét sâu toàn diện mọi ngóc ngách giao diện (kể cả view ẩn và cuộn)
static void deepScanAndTranslateView(UIView *view) {
    for (UIView *subview in view.subviews) {
        if (subview == floatingButton) continue;
        
        // Quét UILabel
        if ([subview isKindOfClass:[UILabel class]]) {
            UILabel *label = (UILabel *)subview;
            if (label.text.length > 0) {
                translateAndSetText(label, label.text, NO);
            }
        } 
        // Quét UIButton
        else if ([subview isKindOfClass:[UIButton class]]) {
            UIButton *btn = (UIButton *)subview;
            NSString *title = [btn titleForState:UIControlStateNormal];
            if (title.length > 0) {
                translateAndSetText(btn, title, YES);
            }
        }
        // Quét UITextField & UITextView
        else if ([subview isKindOfClass:[UITextField class]]) {
            UITextField *tf = (UITextField *)subview;
            if (tf.text.length > 0) {
                translateAndSetText(tf, tf.text, NO);
            }
            if (tf.placeholder.length > 0) {
                translateAndSetText(tf, tf.placeholder, NO);
            }
        }
        else if ([subview isKindOfClass:[UITextView class]]) {
            UITextView *tv = (UITextView *)subview;
            if (tv.text.length > 0) {
                translateAndSetText(tv, tv.text, NO);
            }
        }
        
        // Đệ quy cực mạnh vào mọi view con, bảng cuộn (ScrollView/CollectionView/TableView)
        if (subview.subviews.count > 0) {
            deepScanAndTranslateView(subview);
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
    // Quét toàn bộ các cửa sổ và cây phân cấp view của ứng dụng
    for (UIWindow *window in [[UIApplication sharedApplication] windows]) {
        deepScanAndTranslateView(window);
    }
}
@end

// Tạo bong bóng nổi di chuyển tự do trên màn hình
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
