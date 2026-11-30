#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// Hàm gửi chữ tiếng Trung lên Google Translate để dịch tự động sang tiếng Việt
static NSString *autoTranslate(NSString *text) {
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

// Tự động bắt và dịch tất cả các nhãn chữ trên giao diện
%hook UILabel
- (void)setText:(NSString *)text {
    %orig(autoTranslate(text));
}
%end

%hook UIButton
- (void)setTitle:(NSString *)title forState:(UIControlState)state {
    %orig(autoTranslate(title), state);
}
%end

%hook UITextField
- (void)setPlaceholder:(NSString *)placeholder {
    %orig(autoTranslate(placeholder));
}
%end
