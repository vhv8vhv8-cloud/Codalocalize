Mày nghĩ sao. 
// Tweak.xm — CodaLocalize
// Theos / Logos, UIKit view-tree translation.
//
// Preferences:
// /var/mobile/Library/Preferences/com.codalocalize.plist
// {
//     Enabled = 1;
//     GoogleAPIKey = "YOUR_GOOGLE_CLOUD_TRANSLATION_API_KEY";
//     TargetLanguage = vi;
// }
//
// Scope and limitations:
// - Scans instantiated UIKit views in the current UIWindow only.
// - Supports UILabel, UIButton titles, UITextField placeholders and
//   non-editable UITextView text.
// - Does not read arbitrary process memory and does not OCR image/custom-drawn text.
// - Off-screen/recycled cells are scanned only after they are instantiated;
//   tap the floating button again after scrolling.
// - Uses Google Cloud Translation API v2. API usage may incur charges.
// - Restrict the API key in Google Cloud Console. A key stored on-device is extractable.

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>

static NSString * const CLPrefsPath =
    @"/var/mobile/Library/Preferences/com.codalocalize.plist";
static NSInteger const CLButtonTag = 0x434C4F43;

static char CLWindowButtonKey;
static char CLTranslatedTextKey;
static char CLButtonTranslatedStatesKey;

static BOOL gEnabled = YES;
static NSString *gAPIKey = nil;
static NSString *gTargetLanguage = @"vi";

static NSCache<NSString *, NSString *> *gCache;
static NSMutableDictionary<NSString *, NSMutableArray *> *gPending;
static NSURLSession *gSession;
static NSDate *gRequestCooldownUntil;

#define CLLog(fmt, ...) NSLog(@"[CodaLocalize] " fmt, ##__VA_ARGS__)

#pragma mark - Preferences

static void CLLoadPreferences(void) {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:CLPrefsPath];
    if (![prefs isKindOfClass:NSDictionary.class]) {
        CLLog(@"Preferences not found at %@", CLPrefsPath);
        return;
    }

    if (prefs[@"Enabled"]) gEnabled = [prefs[@"Enabled"] boolValue];

    id key = prefs[@"GoogleAPIKey"];
    if ([key isKindOfClass:NSString.class]) {
        gAPIKey = [[key stringByTrimmingCharactersInSet:
                    NSCharacterSet.whitespaceAndNewlineCharacterSet] copy];
    }

    id language = prefs[@"TargetLanguage"];
    if ([language isKindOfClass:NSString.class] && [language length] > 0) {
        gTargetLanguage = [language copy];
    }
}

#pragma mark - Text helpers

static BOOL CLUsableText(NSString *text) {
    if (![text isKindOfClass:NSString.class]) return NO;

    NSString *trimmed = [text stringByTrimmingCharactersInSet:
                         NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0 || trimmed.length > 5000) return NO;

    return [trimmed rangeOfCharacterFromSet:
            NSCharacterSet.alphanumericCharacterSet].location != NSNotFound;
}

// Google may return HTML entities in translatedText (for example &amp;).
static NSString *CLDecodeHTMLEntities(NSString *input) {
    if (![input isKindOfClass:NSString.class] || input.length == 0) return input;

    CFStringRef decoded = CFXMLCreateStringByUnescapingEntities(
        kCFAllocatorDefault, (__bridge CFStringRef)input, NULL);
    if (!decoded) return input;

    NSString *result = [(__bridge NSString *)decoded copy];
    CFRelease(decoded);
    return result ?: input;
}

static BOOL CLIsMarkedTranslated(id object, NSString *currentText) {
    NSString *marked = objc_getAssociatedObject(object, &CLTranslatedTextKey);
    return [marked isKindOfClass:NSString.class] &&
           [marked isEqualToString:currentText];
}

#pragma mark - Translation engine

static NSString *CLCacheKey(NSString *source) {
    return [NSString stringWithFormat:@"%@\n%@", gTargetLanguage ?: @"vi", source];
}

static void CLComplete(NSString *key, NSString *translated) {
    NSArray *callbacks = [gPending[key] copy];
    [gPending removeObjectForKey:key];

    for (id item in callbacks) {
        void (^callback)(NSString *) = item;
        callback(translated);
    }
}

static void CLTranslate(NSString *source, void (^completion)(NSString *)) {
    if (!completion) return;

    if (!gEnabled || gAPIKey.length == 0 || !CLUsableText(source)) {
        completion(nil);
        return;
    }

    NSString *key = CLCacheKey(source);
    NSString *cached = [gCache objectForKey:key];
    if (cached.length) {
        completion(cached);
        return;
    }

    // All calls are initiated from the main thread by CLScanView.
    if (gPending[key]) {
        [gPending[key] addObject:[completion copy]];
        return;
    }

    if (gRequestCooldownUntil &&
        [gRequestCooldownUntil timeIntervalSinceNow] > 0) {
        completion(nil);
        return;
    }

    gPending[key] = [NSMutableArray arrayWithObject:[completion copy]];

    NSURLComponents *components =
        [NSURLComponents componentsWithString:
         @"https://translation.googleapis.com/language/translate/v2"];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"key" value:gAPIKey]
    ];

    NSURL *url = components.URL;
    if (!url) {
        CLComplete(key, nil);
        return;
    }

    NSMutableURLRequest *request =
        [NSMutableURLRequest requestWithURL:url
                                cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                            timeoutInterval:25.0];
    request.HTTPMethod = @"POST";

    NSError *serializationError = nil;
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{
        @"q": source,
        @"target": gTargetLanguage ?: @"vi",
        @"format": @"text"
    } options:0 error:&serializationError];

    if (!request.HTTPBody || serializationError) {
        CLLog(@"Could not encode request: %@", serializationError);
        CLComplete(key, nil);
        return;
    }

    [request setValue:@"application/json; charset=utf-8"
   forHTTPHeaderField:@"Content-Type"];

    [[[gSession dataTaskWithRequest:request
                  completionHandler:^(NSData *data,
                                      NSURLResponse *response,
                                      NSError *error) {
        NSString *translated = nil;
        NSInteger statusCode = [(NSHTTPURLResponse *)response statusCode];

        if (!error && statusCode >= 200 && statusCode < 300 && data.length > 0) {
            NSError *jsonError = nil;
            id json = [NSJSONSerialization JSONObjectWithData:data
                                                      options:0
                                                        error:&jsonError];
            id translations = [json isKindOfClass:NSDictionary.class]
                ? json[@"data"][@"translations"] : nil;
            id first = [translations isKindOfClass:NSArray.class]
                ? [translations firstObject] : nil;
            id value = [first isKindOfClass:NSDictionary.class]
                ? first[@"translatedText"] : nil;

            if ([value isKindOfClass:NSString.class] && [value length] > 0) {
                translated = CLDecodeHTMLEntities(value);
            } else if (jsonError) {
                CLLog(@"Invalid JSON response: %@", jsonError);
            }
        }

        // Avoid hammering the service after quota/rate-limit/server failures.
        if (statusCode == 429 || statusCode >= 500) {
            dispatch_async(dispatch_get_main_queue(), ^{
                gRequestCooldownUntil = [NSDate dateWithTimeIntervalSinceNow:30.0];
            });
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (translated.length > 0) {
                [gCache setObject:translated forKey:key];
            } else {
                CLLog(@"Translation failed (HTTP %ld): %@",
                      (long)statusCode,
                      error.localizedDescription ?: @"API error or invalid response");
            }
            CLComplete(key, translated);
        });
    }] resume];
}

#pragma mark - Safe object updates

static void CLTranslateAndSet(id object,
                              NSString *source,
                              NSString *(^getter)(void),
                              void (^setter)(NSString *)) {
    if (!object || !getter || !setter ||
        !CLUsableText(source) || CLIsMarkedTranslated(object, source)) return;

    __weak id weakObject = object;
    NSString *snapshot = [source copy];

    CLTranslate(snapshot, ^(NSString *translated) {
        id strongObject = weakObject;
        if (!strongObject || translated.length == 0) return;

        // A reused cell/view may now contain different text. Never overwrite it.
        if (![getter() isEqualToString:snapshot]) return;

        setter(translated);
        objc_setAssociatedObject(strongObject, &CLTranslatedTextKey,
                                 translated, OBJC_ASSOCIATION_COPY_NONATOMIC);
    });
}

#pragma mark - UIKit scanner

static void CLScanView(UIView *view) {
    if (!view || view.tag == CLButtonTag) return;

    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        NSString *source = label.text;
        if (source.length) {
            __weak UILabel *weakLabel = label;
            CLTranslateAndSet(label, source, ^NSString *{
                return weakLabel.text;
            }, ^(NSString *translated) {
                weakLabel.text = translated;
            });
        }
    }
    else if ([view isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)view;
        UIControlState states[] = {
            UIControlStateNormal,
            UIControlStateHighlighted,
            UIControlStateDisabled,
            UIControlStateSelected
        };

        NSMutableDictionary *marks =
            objc_getAssociatedObject(button, &CLButtonTranslatedStatesKey);
        if (!marks) {
            marks = [NSMutableDictionary dictionary];
            objc_setAssociatedObject(button, &CLButtonTranslatedStatesKey,
                                     marks, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        for (NSUInteger i = 0; i < sizeof(states) / sizeof(states[0]); i++) {
            UIControlState state = states[i];
            NSString *source = [button titleForState:state];
            if (!CLUsableText(source)) continue;

            NSString *alreadyTranslated = marks[@(state)];
            if ([alreadyTranslated isEqualToString:source]) continue;

            __weak UIButton *weakButton = button;
            NSString *snapshot = [source copy];

            CLTranslate(snapshot, ^(NSString *translated) {
                UIButton *strongButton = weakButton;
                if (!strongButton || translated.length == 0) return;

                if (![[strongButton titleForState:state] isEqualToString:snapshot]) {
                    return;
                }

                [strongButton setTitle:translated forState:state];

                NSMutableDictionary *currentMarks =
                    objc_getAssociatedObject(strongButton, &CLButtonTranslatedStatesKey);
                if (!currentMarks) {
                    currentMarks = [NSMutableDictionary dictionary];
                    objc_setAssociatedObject(strongButton, &CLButtonTranslatedStatesKey,
                                             currentMarks, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                currentMarks[@(state)] = translated;
            });
        }
    }
    else if ([view isKindOfClass:UITextField.class]) {
        UITextField *field = (UITextField *)view;
        NSString *source = field.placeholder;
        if (source.length) {
            __weak UITextField *weakField = field;
            CLTranslateAndSet(field, source, ^NSString *{
                return weakField.placeholder;
            }, ^(NSString *translated) {
                weakField.placeholder = translated;
            });
        }
    }
    else if ([view isKindOfClass:UITextView.class]) {
        UITextView *textView = (UITextView *)view;
        if (!textView.isEditable && textView.text.length) {
            NSString *source = textView.text;
            __weak UITextView *weakTextView = textView;
            CLTranslateAndSet(textView, source, ^NSString *{
                return weakTextView.text;
            }, ^(NSString *translated) {
                textView.text = translated;
            });
        }
    }

    for (UIView *child in [view.subviews copy]) {
        CLScanView(child);
    }
}

#pragma mark - Floating translate button

@interface CLFloatingController : NSObject
+ (void)tap:(UIButton *)sender;
+ (void)pan:(UIPanGestureRecognizer *)recognizer;
@end

@implementation CLFloatingController

+ (void)tap:(UIButton *)sender {
    if (!gEnabled) {
        CLLog(@"Translation is disabled in preferences.");
        return;
    }

    if (gAPIKey.length == 0) {
        [sender setTitle:@"API?" forState:UIControlStateNormal];
        CLLog(@"Missing GoogleAPIKey in %@", CLPrefsPath);
        return;
    }

    [sender setTitle:@"..." forState:UIControlStateNormal];

    CLScanView(sender.window);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (sender.window) {
            [sender setTitle:@"Dịch" forState:UIControlStateNormal];
        }
    });
}

+ (void)pan:(UIPanGestureRecognizer *)recognizer {
    UIView *button = recognizer.view;
    UIView *parent = button.superview;
    if (!button || !parent) return;

    CGPoint delta = [recognizer translationInView:parent];
    button.center = CGPointMake(button.center.x + delta.x,
                                button.center.y + delta.y);
    [recognizer setTranslation:CGPointZero inView:parent];

    if (recognizer.state == UIGestureRecognizerStateEnded ||
        recognizer.state == UIGestureRecognizerStateCancelled) {
        CGFloat width = CGRectGetWidth(parent.bounds);
        CGFloat height = CGRectGetHeight(parent.bounds);
        CGFloat x = button.center.x < width / 2.0 ? 30.0 : width - 30.0;
        CGFloat y = MIN(MAX(button.center.y, 70.0), MAX(70.0, height - 70.0));

        [UIView animateWithDuration:0.22 animations:^{
            button.center = CGPointMake(x, y);
        }];
    }
}

@end

static void CLInstallButton(UIWindow *window) {
    if (!window || window.hidden || CGRectGetWidth(window.bounds) <= 0) return;

    UIButton *existing = objc_getAssociatedObject(window, &CLWindowButtonKey);
    if (existing && existing.superview == window) {
        [window bringSubviewToFront:existing];
        return;
    }

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.tag = CLButtonTag;
    button.frame = CGRectMake(20.0, 150.0, 54.0, 54.0);
    [button setTitle:@"Dịch" forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:14.0];
    button.backgroundColor =
        [UIColor colorWithRed:0.10 green:0.45 blue:0.95 alpha:0.96];
    button.layer.cornerRadius = 27.0;
    button.layer.shadowColor = UIColor.blackColor.CGColor;
    button.layer.shadowOffset = CGSizeMake(0.0, 2.0);
    button.layer.shadowOpacity = 0.30;
    button.layer.shadowRadius = 4.0;

    [button addTarget:CLFloatingController.class
               action:@selector(tap:)
     forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:CLFloatingController.class
                                                action:@selector(pan:)];
    pan.cancelsTouchesInView = NO;
    [button addGestureRecognizer:pan];

    [window addSubview:button];
    [window bringSubviewToFront:button];
    objc_setAssociatedObject(window, &CLWindowButtonKey,
                             button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - Logos hooks

%hook UIWindow

- (void)makeKeyAndVisible {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        CLInstallButton(self);
    });
}

%end

#pragma mark - Initialization

%ctor {
    @autoreleasepool {
        gCache = [NSCache new];
        gCache.countLimit = 1000;
        gCache.totalCostLimit = 4 * 1024 * 1024;

        gPending = [NSMutableDictionary dictionary];

        NSURLSessionConfiguration *configuration =
            [NSURLSessionConfiguration ephemeralSessionConfiguration];
        configuration.timeoutIntervalForRequest = 25.0;
        configuration.HTTPMaximumConnectionsPerHost = 4;
        gSession = [NSURLSession sessionWithConfiguration:configuration];

        CLLoadPreferences();
        CLLog(@"Loaded (enabled=%d, target=%@)", gEnabled, gTargetLanguage);
    }
}