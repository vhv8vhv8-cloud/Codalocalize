// Tweak.xm — CodaLocalize
// Theos / Logos — UIKit text translation + on-demand Vision OCR overlay.
//
// Preferences:
// /var/mobile/Library/Preferences/com.codalocalize.plist
// {
//   Enabled = 1;
//   GoogleAPIKey = "YOUR_GOOGLE_CLOUD_TRANSLATION_API_KEY";
//   TargetLanguage = "vi";
//   EnableOCR = 1;
// }

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <Vision/Vision.h>
#import <objc/runtime.h>

static NSString * const CLPrefsPath =
    @"/var/mobile/Library/Preferences/com.codalocalize.plist";
static NSInteger const CLButtonTag = 0x434C4F43;
static NSInteger const CLOCRContainerTag = 0x434C4F44;

static char CLWindowButtonKey;
static char CLTranslatedTextKey;
static char CLButtonTranslatedStatesKey;

static BOOL gEnabled = YES;
static BOOL gEnableOCR = YES;
static NSString *gAPIKey;
static NSString *gTargetLanguage = @"vi";
static NSCache<NSString *, NSString *> *gCache;
static NSMutableDictionary<NSString *, NSMutableArray *> *gPending;
static NSURLSession *gSession;
static NSDate *gRequestCooldownUntil;
static NSUInteger gActiveRequests = 0;
static NSMutableArray<NSDictionary *> *gRequestQueue;
static BOOL gOCRRunning = NO;

#define CLLog(fmt, ...) NSLog(@"[CodaLocalize] " fmt, ##__VA_ARGS__)

#pragma mark - Preferences and helpers

static void CLLoadPreferences(void) {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:CLPrefsPath];
    if (![prefs isKindOfClass:NSDictionary.class]) return;

    if (prefs[@"Enabled"]) gEnabled = [prefs[@"Enabled"] boolValue];
    if (prefs[@"EnableOCR"]) gEnableOCR = [prefs[@"EnableOCR"] boolValue];

    id key = prefs[@"GoogleAPIKey"];
    if ([key isKindOfClass:NSString.class]) {
        gAPIKey = [[key stringByTrimmingCharactersInSet:
                    NSCharacterSet.whitespaceAndNewlineCharacterSet] copy];
    }

    id lang = prefs[@"TargetLanguage"];
    if ([lang isKindOfClass:NSString.class] && [lang length]) {
        gTargetLanguage = [lang copy];
    }
}

static BOOL CLUsableText(NSString *text) {
    if (![text isKindOfClass:NSString.class]) return NO;
    NSString *trimmed = [text stringByTrimmingCharactersInSet:
                         NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length || trimmed.length > 5000) return NO;
    return [trimmed rangeOfCharacterFromSet:
            NSCharacterSet.alphanumericCharacterSet].location != NSNotFound;
}

static NSString *CLDecodeHTMLEntities(NSString *input) {
    if (![input isKindOfClass:NSString.class] || !input.length) return input;
    NSMutableString *s = [input mutableCopy];
    NSDictionary *entities = @{
        @"&amp;": @"&", @"&lt;": @"<", @"&gt;": @">",
        @"&quot;": @"\"", @"&#39;": @"'", @"&#x27;": @"'"
    };
    for (NSString *key in entities) {
        [s replaceOccurrencesOfString:key withString:entities[key]
                               options:NSLiteralSearch range:NSMakeRange(0, s.length)];
    }
    return s;
}

static BOOL CLIsMarkedTranslated(id object, NSString *text) {
    NSString *marked = objc_getAssociatedObject(object, &CLTranslatedTextKey);
    return [marked isKindOfClass:NSString.class] && [marked isEqualToString:text];
}

#pragma mark - Translation queue

static NSString *CLCacheKey(NSString *source) {
    return [NSString stringWithFormat:@"%@\n%@", gTargetLanguage ?: @"vi", source];
}

static void CLStartNextRequest(void);

static void CLComplete(NSString *key, NSString *translated) {
    NSArray *callbacks = [gPending[key] copy];
    [gPending removeObjectForKey:key];
    for (id item in callbacks) {
        void (^cb)(NSString *) = item;
        cb(translated);
    }
}

static void CLFinishRequest(void) {
    if (gActiveRequests > 0) gActiveRequests--;
    CLStartNextRequest();
}

static void CLStartNextRequest(void) {
    while (gActiveRequests < 3 && gRequestQueue.count) {
        NSDictionary *job = gRequestQueue.firstObject;
        [gRequestQueue removeObjectAtIndex:0];

        NSString *source = job[@"source"];
        NSString *key = job[@"key"];
        gActiveRequests++;

        NSURLComponents *components =
            [NSURLComponents componentsWithString:
             @"https://translation.googleapis.com/language/translate/v2"];
        components.queryItems = @[
            [NSURLQueryItem queryItemWithName:@"key" value:gAPIKey ?: @""]
        ];
        NSURL *url = components.URL;
        if (!url) {
            CLComplete(key, nil);
            CLFinishRequest();
            continue;
        }

        NSMutableURLRequest *request =
            [NSMutableURLRequest requestWithURL:url
                                    cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                timeoutInterval:25.0];
        request.HTTPMethod = @"POST";
        NSError *encodeError = nil;
        request.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{
            @"q": source, @"target": gTargetLanguage ?: @"vi", @"format": @"text"
        } options:0 error:&encodeError];

        if (!request.HTTPBody || encodeError) {
            CLLog(@"Request encoding failed: %@", encodeError);
            CLComplete(key, nil);
            CLFinishRequest();
            continue;
        }
        [request setValue:@"application/json; charset=utf-8"
       forHTTPHeaderField:@"Content-Type"];

        [[[gSession dataTaskWithRequest:request
                      completionHandler:^(NSData *data, NSURLResponse *response,
                                          NSError *error) {
            NSString *translated = nil;
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];

            if (!error && status >= 200 && status < 300 && data.length) {
                NSError *jsonError = nil;
                id root = [NSJSONSerialization JSONObjectWithData:data
                                                          options:0 error:&jsonError];
                id rows = [root isKindOfClass:NSDictionary.class]
                    ? root[@"data"][@"translations"] : nil;
                id first = [rows isKindOfClass:NSArray.class] ? [rows firstObject] : nil;
                id value = [first isKindOfClass:NSDictionary.class]
                    ? first[@"translatedText"] : nil;
                if ([value isKindOfClass:NSString.class] && [value length]) {
                    translated = CLDecodeHTMLEntities(value);
                } else if (jsonError) {
                    CLLog(@"Invalid API JSON: %@", jsonError);
                }
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                if (status == 429 || status >= 500) {
                    gRequestCooldownUntil =
                        [NSDate dateWithTimeIntervalSinceNow:30.0];
                }
                if (translated.length) [gCache setObject:translated forKey:key];
                else CLLog(@"Translation failed HTTP %ld: %@",
                           (long)status, error.localizedDescription ?: @"API error");
                CLComplete(key, translated);
                CLFinishRequest();
            });
        }] resume];
    }
}

static void CLTranslate(NSString *source, void (^completion)(NSString *)) {
    if (!completion) return;
    if (!gEnabled || !gAPIKey.length || !CLUsableText(source)) {
        completion(nil);
        return;
    }

    NSString *key = CLCacheKey(source);
    NSString *cached = [gCache objectForKey:key];
    if (cached.length) {
        completion(cached);
        return;
    }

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
    [gRequestQueue addObject:@{@"source": [source copy], @"key": key}];
    CLStartNextRequest();
}

#pragma mark - Safe UIKit updates

static void CLTranslateAndSet(id object, NSString *source,
                              NSString *(^getter)(void),
                              void (^setter)(NSString *)) {
    if (!object || !getter || !setter || !CLUsableText(source) ||
        CLIsMarkedTranslated(object, source)) return;

    __weak id weakObject = object;
    NSString *snapshot = [source copy];
    CLTranslate(snapshot, ^(NSString *translated) {
        id strongObject = weakObject;
        if (!strongObject || !translated.length) return;
        if (![getter() isEqualToString:snapshot]) return;
        setter(translated);
        objc_setAssociatedObject(strongObject, &CLTranslatedTextKey,
                                 translated, OBJC_ASSOCIATION_COPY_NONATOMIC);
    });
}

static void CLScanView(UIView *view) {
    if (!view || view.tag == CLButtonTag || view.tag == CLOCRContainerTag) return;

    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        NSString *source = label.text;
        if (source.length) {
            __weak UILabel *weakLabel = label;
            CLTranslateAndSet(label, source, ^NSString *{ return weakLabel.text; },
                              ^(NSString *s) { weakLabel.text = s; });
        }
    } else if ([view isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)view;
        UIControlState states[] = { UIControlStateNormal, UIControlStateHighlighted,
                                    UIControlStateDisabled, UIControlStateSelected };
        NSMutableDictionary *marks =
            objc_getAssociatedObject(button, &CLButtonTranslatedStatesKey);
        if (!marks) {
            marks = [NSMutableDictionary dictionary];
            objc_setAssociatedObject(button, &CLButtonTranslatedStatesKey,
                                     marks, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (NSUInteger i = 0; i < sizeof(states)/sizeof(states[0]); i++) {
            UIControlState state = states[i];
            NSString *source = [button titleForState:state];
            if (!CLUsableText(source) || [marks[@(state)] isEqualToString:source]) continue;
            __weak UIButton *weakButton = button;
            NSString *snapshot = [source copy];
            CLTranslate(snapshot, ^(NSString *translated) {
                UIButton *b = weakButton;
                if (!b || !translated.length ||
                    ![[b titleForState:state] isEqualToString:snapshot]) return;
                [b setTitle:translated forState:state];
                NSMutableDictionary *m =
                    objc_getAssociatedObject(b, &CLButtonTranslatedStatesKey);
                if (m) m[@(state)] = translated;
            });
        }
    } else if ([view isKindOfClass:UITextField.class]) {
        UITextField *field = (UITextField *)view;
        NSString *source = field.placeholder;
        if (source.length) {
            __weak UITextField *weakField = field;
            CLTranslateAndSet(field, source,
                ^NSString *{ return weakField.placeholder; },
                ^(NSString *s) { weakField.placeholder = s; });
        }
    } else if ([view isKindOfClass:UITextView.class]) {
        UITextView *tv = (UITextView *)view;
        if (!tv.isEditable && tv.text.length) {
            NSString *source = tv.text;
            __weak UITextView *weakTV = tv;
            CLTranslateAndSet(tv, source, ^NSString *{ return weakTV.text; },
                              ^(NSString *s) { weakTV.text = s; });
        }
    }

    for (UIView *child in [view.subviews copy]) CLScanView(child);
}

#pragma mark - OCR capture and overlay

static UIView *CLOCRContainerForWindow(UIWindow *window) {
    UIView *container = [window viewWithTag:CLOCRContainerTag];
    if (!container) {
        container = [[UIView alloc] initWithFrame:window.bounds];
        container.tag = CLOCRContainerTag;
        container.userInteractionEnabled = NO;
        container.backgroundColor = UIColor.clearColor;
        container.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                     UIViewAutoresizingFlexibleHeight;
        [window addSubview:container];
    }
    return container;
}

static void CLOCRClearOverlay(UIWindow *window) {
    UIView *container = [window viewWithTag:CLOCRContainerTag];
    [container.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
}

static UIImage *CLCaptureWindow(UIWindow *window, UIView *button,
                                UIView *ocrContainer) {
    BOOL oldButtonHidden = button.hidden;
    BOOL oldOCRHidden = ocrContainer.hidden;
    button.hidden = YES;
    ocrContainer.hidden = YES;

    UIGraphicsBeginImageContextWithOptions(window.bounds.size, NO, 0);
    BOOL rendered = [window drawViewHierarchyInRect:window.bounds
                                 afterScreenUpdates:YES];
    UIImage *image = rendered ? UIGraphicsGetImageFromCurrentImageContext() : nil;
    UIGraphicsEndImageContext();

    button.hidden = oldButtonHidden;
    ocrContainer.hidden = oldOCRHidden;
    return image;
}

static void CLOCRRecognize(UIWindow *window, UIImage *image) {
    if (!window || !image.CGImage || gOCRRunning) return;
    gOCRRunning = YES;

    VNRecognizeTextRequest *request = [VNRecognizeTextRequest new];
    request.recognitionLevel = VNRecognizeTextRequestLevelAccurate;
    request.usesLanguageCorrection = YES;
    // Hỗ trợ nhận diện cả tiếng Trung (zh-Hans/zh-Hant) lẫn tiếng Anh để tối ưu dịch app Trung
    request.recognitionLanguages = @[@"zh-Hans", @"zh-Hant", @"en-US"];

    VNImageRequestHandler *handler =
        [[VNImageRequestHandler alloc] initWithCGImage:image.CGImage options:@{}];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        BOOL ok = [handler performRequests:@[request] error:&error];
        NSArray<VNRecognizedTextObservation *> *observations =
            [request.results isKindOfClass:NSArray.class] ? request.results : @[];

        dispatch_async(dispatch_get_main_queue(), ^{
            gOCRRunning = NO;
            if (!ok) {
                CLLog(@"Vision OCR failed: %@", error);
                return;
            }

            UIView *container = [window viewWithTag:CLOCRContainerTag];
            if (!container) return;
            CLOCRClearOverlay(window);

            CGSize imageSize = image.size;
            CGFloat scaleX = CGRectGetWidth(window.bounds) / imageSize.width;
            CGFloat scaleY = CGRectGetHeight(window.bounds) / imageSize.height;

            for (VNRecognizedTextObservation *observation in observations) {
                VNRecognizedText *candidate =
                    [[observation topCandidates:1] firstObject];
                NSString *source = candidate.string;
                if (!CLUsableText(source)) continue;

                CGRect box = observation.boundingBox;
                CGRect rect = CGRectMake(box.origin.x * imageSize.width * scaleX,
                    (1.0 - CGRectGetMaxY(box)) * imageSize.height * scaleY,
                    box.size.width * imageSize.width * scaleX,
                    box.size.height * imageSize.height * scaleY);
                rect = CGRectInset(rect, -2.0, -2.0);
                rect = CGRectIntersection(rect, window.bounds);
                if (CGRectIsNull(rect) || CGRectIsEmpty(rect)) continue;

                UILabel *label = [[UILabel alloc] initWithFrame:rect];
                label.numberOfLines = 0;
                label.adjustsFontSizeToFitWidth = YES;
                label.minimumScaleFactor = 0.65;
                label.font = [UIFont systemFontOfSize:
                    MAX(10.0, MIN(20.0, CGRectGetHeight(rect) * 0.75))
                    weight:UIFontWeightSemibold];
                label.textColor = UIColor.whiteColor;
                label.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.82];
                label.layer.cornerRadius = 3.0;
                label.clipsToBounds = YES;
                label.textAlignment = NSTextAlignmentCenter;
                label.text = @"…";
                [container addSubview:label];

                __weak UILabel *weakLabel = label;
                CLTranslate(source, ^(NSString *translated) {
                    UILabel *strongLabel = weakLabel;
                    if (!strongLabel || !translated.length) return;
                    strongLabel.text = translated;
                });
            }
            [window bringSubviewToFront:container];
            UIButton *floating = objc_getAssociatedObject(window, &CLWindowButtonKey);
            if (floating) [window bringSubviewToFront:floating];
        });
    });
}

#pragma mark - Floating button

@interface CLFloatingController : NSObject
+ (void)tap:(UIButton *)sender;
+ (void)pan:(UIPanGestureRecognizer *)recognizer;
@end

@implementation CLFloatingController

+ (void)tap:(UIButton *)sender {
    if (!gEnabled) return;
    UIWindow *window = sender.window;
    if (!window) return;

    if (!gAPIKey.length) {
        [sender setTitle:@"API?" forState:UIControlStateNormal];
        CLLog(@"Missing GoogleAPIKey in %@", CLPrefsPath);
        return;
    }

    [sender setTitle:@"..." forState:UIControlStateNormal];

    CLScanView(window);

    if (gEnableOCR && !gOCRRunning) {
        UIView *container = CLOCRContainerForWindow(window);
        UIImage *snapshot = CLCaptureWindow(window, sender, container);
        if (snapshot) CLOCRRecognize(window, snapshot);
        else CLLog(@"Could not capture this window for OCR.");
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (sender.window) [sender setTitle:@"Dịch" forState:UIControlStateNormal];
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
        CGFloat w = CGRectGetWidth(parent.bounds);
        CGFloat h = CGRectGetHeight(parent.bounds);
        CGFloat x = button.center.x < w/2.0 ? 30.0 : w - 30.0;
        CGFloat y = MIN(MAX(button.center.y, 70.0), MAX(70.0, h - 70.0));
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
    button.frame = CGRectMake(20, 150, 56, 56);
    [button setTitle:@"Dịch" forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIColor.whiteColor];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    button.backgroundColor = [UIColor colorWithRed:0.10 green:0.45 blue:0.95 alpha:0.96];
    button.layer.cornerRadius = 28;
    button.layer.shadowColor = UIColor.blackColor.CGColor;
    button.layer.shadowOffset = CGSizeMake(0, 2);
    button.layer.shadowOpacity = 0.30;
    button.layer.shadowRadius = 4;

    [button addTarget:CLFloatingController.class action:@selector(tap:)
     forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:CLFloatingController.class
                                                action:@selector(pan:)];
    pan.cancelsTouchesInView = NO;
    [button addGestureRecognizer:pan];

    [window addSubview:button];
    [window bringSubviewToFront:button];
    objc_setAssociatedObject(window, &CLWindowButtonKey, button,
                              OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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
        gCache.countLimit = 1500;
        gCache.totalCostLimit = 6 * 1024 * 1024;
        gPending = [NSMutableDictionary dictionary];
        gRequestQueue = [NSMutableArray array];

        NSURLSessionConfiguration *configuration =
            [NSURLSessionConfiguration ephemeralSessionConfiguration];
        configuration.timeoutIntervalForRequest = 25.0;
        configuration.HTTPMaximumConnectionsPerHost = 3;
        gSession = [NSURLSession sessionWithConfiguration:configuration];

        CLLoadPreferences();
        CLLog(@"Loaded enabled=%d OCR=%d language=%@", gEnabled,
              gEnableOCR, gTargetLanguage);
    }
}
