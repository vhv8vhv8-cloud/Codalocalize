#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// Hàm gửi yêu cầu tự động dịch chữ qua Google Translate API miễn phí
static NSString *translateText(NSString *sourceText) {
    if (!sourceText || sourceText.length == 0) return sourceText;
    
    // Chuyển đổi chuỗi sang định dạng URL safe
    NSString *encodedText = [sourceText stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=vi&dt=t&q=%@", encodedText];
    
    NSURL *url = [NSURL URLWithString:urlString];
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (!data) return sourceText;
    
    NSError *error = nil;
    NSArray *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (error || !json || json.count == 0) return sourceText;
    
    // Lấy kết quả dịch từ mảng trả về của Google
    NSArray *sentenceArray = json[0];
    if (sentenceArray && sentenceArray.count > 0) {
        NSArray *translatedSentence = sentenceArray[0];
        if (translatedSentence && translatedSentence.count > 0) {
            return translatedSentence[0];
        }
    }
    return sourceText;
}

%hook UILabel
- (void)setText:(NSString *)text {
    // Gọi tự động dịch chữ sang tiếng Việt qua Google API
    NSString *translated = translateText(text);
    %orig(translated);
}
%end

%hook UIButton
- (void)setTitle:(NSString *)title forState:(UIControlState)state {
    NSString *translated = translateText(title);
    %orig(translated, state);
}
%end
