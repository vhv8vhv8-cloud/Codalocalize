// Tweak.xm â CodaLocalize (Theos / Logos)
// Preferences: /var/mobile/Library/Preferences/com.codalocalize.plist
// Example plist keys: Enabled (boolean), GoogleAPIKey (string), TargetLanguage (string, e.g. "vi")
// Scans UIKit view trees only; this is NOT arbitrary RAM scanning or OCR.

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static NSString * const CLPrefsPath = @"/var/mobile/Library/Preferences/com.codalocalize.plist";
static NSInteger const CLButtonTag = 0x434C4F43;
static char CLWindowButtonKey;
static char CLTranslatedTextKey;
static char CLButtonTranslatedStatesKey;

static BOOL gEnabled = YES;
static NSString *gAPIKey = nil;
static NSString *gTargetLanguage = @"vi";
static NSMutableDictionary<NSString *, NSString *> *gCache;
static NSMutableDictionary<NSString *, NSMutableArray *> *gPending;

#define CLLog(fmt, ...) NSLog(@"[CodaLocalize] " fmt, ##__VA_ARGS__)

static void CLLoadPreferences(void) {
    NSDictionary *p = [NSDictionary dictionaryWithContentsOfFile:CLPrefsPath];
    if (![p isKindOfClass:NSDictionary.class]) return;
    if (p[@"Enabled"]) gEnabled = [p[@"Enabled"] boolValue];
    if ([p[@"GoogleAPIKey"] isKindOfClass:NSString.class]) gAPIKey = [p[@"GoogleAPIKey"] copy];
    if ([p[@"TargetLanguage"] isKindOfClass:NSString.class] && [p[@"TargetLanguage"] length])
        gTargetLanguage = [p[@"TargetLanguage"] copy];
}

static BOOL CLUsableText(NSString *s) {
    if (![s isKindOfClass:NSString.class]) return NO;
    NSString *t = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!t.length || t.length > 5000) return NO;
    return [t rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet].location != NSNotFound;
}

static BOOL CLIsMarkedTranslated(id obj, NSString *text) {
    NSString *marked = objc_getAssociatedObject(obj, &CLTranslatedTextKey);
    return [marked isKindOfClass:NSString.class] && [marked isEqualToString:text];
}

static NSString *CLKey(NSString *source) {
    return [NSString stringWithFormat:@"%@\n%@", gTargetLanguage ?: @"vi", source];
}

static void CLComplete(NSString *key, NSString *translated) {
    NSArray *callbacks = [gPending[key] copy];
    [gPending removeObjectForKey:key];
    for (id item in callbacks) {
        void (^block)(NSString *) = item;
        block(translated);
    }
}

// Google Cloud Translation v2. API key is supplied through the preferences plist.
static void CLTranslate(NSString *source, void (^completion)(NSString *)) {
    if (!completion) return;
    if (!gEnabled || !gAPIKey.length || !CLUsableText(source)) { completion(nil); return; }

    NSString *key = CLKey(source);
    NSString *cached = gCache[key];
    if (cached.length) { completion(cached); return; }
    if (gPending[key]) { [gPending[key] addObject:[completion copy]]; return; }
    gPending[key] = [NSMutableArray arrayWithObject:[completion copy]];

    NSURLComponents *components = [NSURLComponents componentsWithString:@"https://translation.googleapis.com/language/translate/v2"];
    components.queryItems = @[[NSURLQueryItem queryItemWithName:@"key" value:gAPIKey]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:components.URL
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:25.0];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"q": source,
                                                                 @"target": gTargetLanguage ?: @"vi",
                                                                 @"format": @"text"} options:0 error:nil];
    [request setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];

    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSString *result = nil;
        if (!error && data.length) {
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            id translations = [json isKindOfClass:NSDictionary.class] ? json[@"data"][@"translations"] : nil;
            id first = [translations isKindOfClass:NSArray.class] ? [translations firstObject] : nil;
            id value = [first isKindOfClass:NSDictionary.class] ? first[@"translatedText"] : nil;
            if ([value isKindOfClass:NSString.class] && [value length]) result = value;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (result.length) gCache[key] = result;
            else CLLog(@"Translation request failed: %@", error.localizedDescription ?: @"invalid response");
            CLComplete(key, result);
        });
    }] resume];
}

// The getter is checked again when the network reply arrives, preventing stale
// translations from overwriting a reused table/collection cell.
static void CLTranslateAndSet(id object, NSString *source,
                              NSString *(^getter)(void), void (^setter)(NSString *)) {
    if (!object || !getter || !setter || !CLUsableText(source) || CLIsMarkedTranslated(object, source)) return;
    __weak id weakObject = object;
    NSString *snapshot = [source copy];
    CLTranslate(snapshot, ^(NSString *translated) {
        id strongObject = weakObject;
        if (!strongObject || !translated.length) return;
        if (![getter() isEqualToString:snapshot]) return;
        setter(translated);
        objc_setAssociatedObject(strongObject, &CLTranslatedTextKey, translated, OBJC_ASSOCIATION_COPY_NONATOMIC);
    });
}

static void CLScanView(UIView *view) {
    if (!view || view.tag == CLButtonTag) return;

    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        NSString *source = label.text;
        if (source.length) {
            __weak UILabel *weakLabel = label;
            CLTranslateAndSet(label, source, ^NSString *{ return weakLabel.text; }, ^(NSString *s) { weakLabel.text = s; });
        }
    } else if ([view isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)view;
        UIControlState states[] = { UIControlStateNormal, UIControlStateHighlighted, UIControlStateDisabled, UIControlStateSelected };
        for (NSUInteger i = 0; i < sizeof(states) / sizeof(states[0]); i++) {
            UIControlState state = states[i];
            NSString *source = [button titleForState:state];
            if (!source.length) continue;
            NSMutableDictionary *markedStates = objc_getAssociatedObject(button, &CLButtonTranslatedStatesKey);
            if ([markedStates[@(state)] isEqualToString:source]) continue;
            __weak UIButton *weakButton = button;
            CLTranslate(source, ^(NSString *translated) {
                UIButton *b = weakButton;
                if (!b || !translated.length || ![[b titleForState:state] isEqualToString:source]) return;
                [b setTitle:translated forState:state];
                NSMutableDictionary *marks = objc_getAssociatedObject(b, &CLButtonTranslatedStatesKey);
                if (!marks) {
                    marks = [NSMutableDictionary dictionary];
                    objc_setAssociatedObject(b, &CLButtonTranslatedStatesKey, marks, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                marks[@(state)] = translated;
            });
        }
    } else if ([view isKindOfClass:UITextField.class]) {
        // Translate placeholder only; never overwrite text typed by the user.
        UITextField *field = (UITextField *)view;
        NSString *source = field.placeholder;
        if (source.length) {
            __weak UITextField *weakField = field;
            CLTranslateAndSet(field, source, ^NSString *{ return weakField.placeholder; }, ^(NSString *s) { weakField.placeholder = s; });
        }
    } else if ([view isKindOfClass:UITextView.class]) {
        // Do not modify editable text views because they may contain user input.
        UITextView *textView = (UITextView *)view;
        if (!textView.editable && textView.text.length) {
            NSString *source = textView.text;
            __weak UITextView *weakTextView = textView;
            CLTranslateAndSet(textView, source, ^NSString *{ return weakTextView.text; }, ^(NSString *s) { weakTextView.text = s; });
        }
    }

    for (UIView *child in [view.subviews copy]) CLScanView(child);
}

@interface CLFloatingController : NSObject
+ (void)tap:(UIButton *)sender;
+ (void)pan:(UIPanGestureRecognizer *)recognizer;
@end

@implementation CLFloatingController
+ (void)tap:(UIButton *)sender {
    if (!gEnabled) { CLLog(@"Disabled in preferences"); return; }
    if (!gAPIKey.length) { [sender setTitle:@"API?" forState:UIControlStateNormal]; CLLog(@"Missing GoogleAPIKey in %@", CLPrefsPath); return; }
    [sender setTitle:@"..." forState:UIControlStateNormal];
    CLScanView(sender.window);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (sender.window) [sender setTitle:@"Dá»ch" forState:UIControlStateNormal];
    });
}
+ (void)pan:(UIPanGestureRecognizer *)recognizer {
    UIView *button = recognizer.view;
    UIView *parent = button.superview;
    if (!button || !parent) return;
    CGPoint delta = [recognizer translationInView:parent];
    button.center = CGPointMake(button.center.x + delta.x, button.center.y + delta.y);
    [recognizer setTranslation:CGPointZero inView:parent];
    if (recognizer.state == UIGestureRecognizerStateEnded || recognizer.state == UIGestureRecognizerStateCancelled) {
        CGFloat w = CGRectGetWidth(parent.bounds), h = CGRectGetHeight(parent.bounds);
        CGFloat x = button.center.x < w / 2.0 ? 30.0 : w - 30.0;
        CGFloat y = MIN(MAX(button.center.y, 70.0), h - 70.0);
        [UIView animateWithDuration:0.22 animations:^{ button.center = CGPointMake(x, y); }];
    }
}
@end

static void CLInstallButton(UIWindow *window) {
    if (!window || window.hidden || CGRectGetWidth(window.bounds) <= 0) return;
    UIButton *old = objc_getAssociatedObject(window, &CLWindowButtonKey);
    if (old && old.superview == window) { [window bringSubviewToFront:old]; return; }

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.tag = CLButtonTag;
    button.frame = CGRectMake(20, 150, 54, 54);
    [button setTitle:@"Dá»ch" forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    button.backgroundColor = [UIColor colorWithRed:0.10 green:0.45 blue:0.95 alpha:0.96];
    button.layer.cornerRadius = 27;
    button.layer.shadowColor = UIColor.blackColor.CGColor;
    button.layer.shadowOffset = CGSizeMake(0, 2);
    button.layer.shadowOpacity = 0.30;
    button.layer.shadowRadius = 4;
    [button addTarget:CLFloatingController.class action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:CLFloatingController.class action:@selector(pan:)];
    pan.cancelsTouchesInView = NO;
    [button addGestureRecognizer:pan];
    [window addSubview:button];
    [window bringSubviewToFront:button];
    objc_setAssociatedObject(window, &CLWindowButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%hook UIWindow
- (void)makeKeyAndVisible {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{ CLInstallButton(self); });
}
%end

%ctor {
    @autoreleasepool {
        gCache = [NSMutableDictionary dictionary];
        gPending = [NSMutableDictionary dictionary];
        CLLoadPreferences();
        CLLog(@"Loaded (enabled=%d, target=%@)", gEnabled, gTargetLanguage);
    }
}
