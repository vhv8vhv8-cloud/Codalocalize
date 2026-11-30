#import <UIKit/UIKit.h>

static NSString *__localize(NSString *input) {
    if (!input || input.length == 0) return input;
    NSDictionary *translationDict = @{
        @"设置" : @"Cài đặt",
        @"账户" : @"Tài khoản",
        @"确定" : @"Xác nhận",
        @"取消" : @"Hủy"
    };
    NSString *translated = translationDict[input];
    return translated ? translated : input;
}

%hook UILabel
- (void)setText:(NSString *__nullable)text {
    %orig(__localize(text));
}
%end

%hook UIButton
- (void)setTitle:(NSString *__nullable)title forState:(UIControlState)state {
    %orig(__localize(title), state);
}
%end
