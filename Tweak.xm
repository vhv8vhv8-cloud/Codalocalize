#import <UIKit/UIKit.h>

%hook UILabel
- (void)setText:(NSString *)text {
    if (!text || text.length == 0) {
        %orig(text);
        return;
    }
    
    // Từ điển dịch trực tiếp các mục trong ứng dụng CodaIOS
    NSDictionary *dict = @{
        @"设置" : @"Cài đặt",
        @"账户" : @"Tài khoản",
        @"确定" : @"Xác nhận",
        @"取消" : @"Hủy",
        @"版本" : @"Phiên bản",
        @"构建号" : @"Mã bản dựng",
        @"开发者" : @"Nhà phát triển",
        @"启动时自动检查更新" : @"Tự động kiểm tra cập nhật khi khởi động",
        @"检查更新" : @"Kiểm tra cập nhật",
        @"官网" : @"Trang chủ",
        @"GitHub 仓库" : @"Kho lưu trữ GitHub",
        @"交流群" : @"Nhóm trao đổi",
        @"问题反馈" : @"Phản hồi vấn đề",
        @"版本发布" : @"Phát hành phiên bản",
        @"开源许可与致谢" : @"Giấy phép mã nguồn mở & Lời cảm ơn",
        @"查看完整免责声明" : @"Xem tuyên bố miễn trừ trách nhiệm"
    };
    
    NSString *translated = dict[text];
    %orig(translated ? translated : text);
}
%end

%hook UIButton
- (void)setTitle:(NSString *)title forState:(UIControlState)state {
    if (!title || title.length == 0) {
        %orig(title, state);
        return;
    }
    
    NSDictionary *dict = @{
        @"设置" : @"Cài đặt",
        @"账户" : @"Tài khoản",
        @"确定" : @"Xác nhận",
        @"取消" : @"Hủy"
    };
    
    NSString *translated = dict[title];
    %orig(translated ? translated : title, state);
}
%end
