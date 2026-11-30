// Tweak.xm â CodaLocalize
// Runtime text translation for UIKit applications (Logos / Theos).
//
// Configuration:
//   /var/mobile/Library/Preferences/com.codalocalize.plist
//   {
//     GoogleAPIKey = "YOUR_GOOGLE_CLOUD_TRANSLATION_API_KEY";
//     TargetLanguage = "vi";
//     Enabled = true;
//   }
//
// Notes:
// - Hooks UIKit text setters; this is not arbitrary process-RAM scanning.
// - Only text passed through the hooked UIKit APIs can be translated.
// - OCR for text baked into images/custom-rendered views is not implemented here.
// - A Google Cloud API key embedded on a jailbroken device can be extracted.
//   Restrict the key in Google Cloud Console and monitor its quota/billing.

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

static NSString * const kCLPrefsPath =
    @"/var/mobile/Library/Preferences/com.codalocalize.plist";

static NSString * const kCLOriginalTextKey = @"com.codalocalize.originalText";
static NSString * const kCLTranslatedTextKey = @"com.codalocalize.translatedText";
static NSString * const kCLApplyingTranslationKey = @"com.codalocalize.applyingTranslation";

static BOOL gCLEnabled = YES;
static NSString *gCLAPIKey = nil;
static NSString *gCLTargetLanguage = @"vi";

static NSMutableDictionary<NSString *, NSString *> *gCLCache;
static NSMutableSet<NSString *> *gCLInFlight;
static dispatch_queue_t gCLStateQueue;

#pragma mark - Configuration

static void CLLoadPreferences(void) {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:kCLPrefsPath];
    if (![prefs isKindOfClass:[NSDictionary class]]) return;

    id enabled = prefs[@"Enabled"];
    if (enabled) gCLEnabled = [enabled boolValue];

    NSString *key = prefs[@"GoogleAPIKey"];
    if ([key isKindOfClass:[NSString class]] && key.length > 0) {
        gCLAPIKey = [key copy];
    }

    NSString *target = prefs[@"TargetLanguage"];
    if ([target isKindOfClass:[NSString class]] && target.length > 0) {
        gCLTargetLanguage = [target copy];
    }
}

static BOOL CLShouldTranslateText(NSString *text) {
    if (!gCLEnabled || !gCLAPIKey.length) return NO;
    if (![text isKindOfClass:[NSString class]]) return NO;

    NSString *trimmed = [text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0 || trimmed.length > 5000) return NO;

    // Skip strings without letters or numbers.
    NSCharacterSet *useful = [NSCharacterSet alphanumericCharacterSet];
    if ([trimmed rangeOfCharacterFromSet:useful].location == NSNotFound) return NO;

    // Avoid repeatedly translating text already in the target language marker/cache.
    if ([text hasPrefix:@"\u2063CL:"]) return NO;
    return YES;
}

#pragma mark - Google Cloud Translation

static NSString *CLEscapeCacheKey(NSString *text) {
    return [NSString stringWithFormat:@"%@|%@", gCLTargetLanguage ?: @"vi", text];
}

static void CLTranslateText(NSString *text, void (^completion)(NSString *translated)) {
    if (!CLShouldTranslateText(text)) {
        if (completion) completion(nil);
        return;
    }

    NSString *cacheKey = CLEscapeCacheKey(text);

    dispatch_async(gCLStateQueue, ^{
        NSString *cached = gCLCache[cacheKey];
        if (cached) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(cached);
            });
            return;
        }

        if ([gCLInFlight containsObject:cacheKey]) {
            // A concurrent request is already translating this exact string.
            // The caller will be picked up by the next scan/setter invocation.
            return;
        }
        [gCLInFlight addObject:cacheKey];

        NSURLComponents *components =
            [NSURLComponents componentsWithString:
             @"https://translation.googleapis.com/language/translate/v2"];
        components.queryItems = @[
            [NSURLQueryItem queryItemWithName:@"key" value:gCLAPIKey]
        ];

        NSMutableURLRequest *request =
            [NSMutableURLRequest requestWithURL:components.URL
                                    cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                timeoutInterval:20.0];
        request.HTTPMethod = @"POST";
        request.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{
            @"q": text,
            @"target": gCLTargetLanguage ?: @"vi",
            @"format": @"text"
        } options:0 error:nil];
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];

        NSURLSessionDataTask *task =
        [[NSURLSession sharedSession] dataTaskWithRequest:request
                                        completionHandler:^(NSData *data,
                                                            NSURLResponse *response,
                                                            NSError *error) {
            NSString *translated = nil;

            if (!error && data.length > 0) {
                id json = [NSJSONSerialization JSONObjectWithData:data
                                                          options:0
                                                            error:nil];
                NSDictionary *translation =
                    json[@"data"][@"translations"] ?
                    [json[@"data"][@"translations"] firstObject] : nil;
                if ([translation[@"translatedText"] isKindOfClass:[NSString class]]) {
                    translated = translation[@"translatedText"];
                }
            }

            dispatch_async(gCLStateQueue, ^{
                [gCLInFlight removeObject:cacheKey];
                if (translated.length > 0) gCLCache[cacheKey] = translated;
            });

            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(translated);
            });
        }];
        [task resume];
    });
}

#pragma mark - Associated state

static void CLSetApplying(id object, BOOL applying) {
    objc_setAssociatedObject(object, (__bridge const void *)(kCLApplyingTranslationKey),
                             @(applying), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL CLIsApplying(id object) {
    return [objc_getAssociatedObject(object,
        (__bridge const void *)(kCLApplyingTranslationKey)) boolValue];
}

static void CLStoreOriginal(id object, NSString *text) {
    if (!object || !text) return;
    objc_setAssociatedObject(object, (__bridge const void *)(kCLOriginalTextKey),
                             text, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static NSString *CLOriginal(id object) {
    return objc_getAssociatedObject(object,
        (__bridge const void *)(kCLOriginalTextKey));
}

#pragma mark - UIKit hooks

%group CodaLocalizeHooks

%hook UILabel

- (void)setText:(NSString *)text {
    %orig(text);

    if (CLIsApplying(self) || !CLShouldTranslateText(text)) return;
    CLStoreOriginal(self, text);

    __weak UILabel *weakLabel = self;
    CLTranslateText(text, ^(NSString *translated) {
        UILabel *label = weakLabel;
        if (!label || !translated.length) return;

        // Do not overwrite a label that has since received different content.
        if (![label.text isEqualToString:text]) return;

        CLSetApplying(label, YES);
        label.text = translated;
        CLSetApplying(label, NO);
    });
}

%end

%hook UIButton

- (void)setTitle:(NSString *)title forState:(UIControlState)state {
    %orig(title, state);

    if (CLIsApplying(self) || !CLShouldTranslateText(title)) return;

    __weak UIButton *weakButton = self;
    CLTranslateText(title, ^(NSString *translated) {
        UIButton *button = weakButton;
        if (!button || !translated.length) return;
        if (![[button titleForState:state] isEqualToString:title]) return;

        CLSetApplying(button, YES);
        [button setTitle:translated forState:state];
        CLSetApplying(button, NO);
    });
}

%end

%hook UITextView

- (void)setText:(NSString *)text {
    %orig(text);

    if (CLIsApplying(self) || !CLShouldTranslateText(text)) return;
    CLStoreOriginal(self, text);

    __weak UITextView *weakView = self;
    CLTranslateText(text, ^(NSString *translated) {
        UITextView *view = weakView;
        if (!view || !translated.length || ![view.text isEqualToString:text]) return;

        CLSetApplying(view, YES);
        view.text = translated;
        CLSetApplying(view, NO);
    });
}

%end

%hook UITextField

- (void)setPlaceholder:(NSString *)placeholder {
    %orig(placeholder);

    if (CLIsApplying(self) || !CLShouldTranslateText(placeholder)) return;
    CLStoreOriginal(self, placeholder);

    __weak UITextField *weakField = self;
    CLTranslateText(placeholder, ^(NSString *translated) {
        UITextField *field = weakField;
        if (!field || !translated.length ||
            ![field.placeholder isEqualToString:placeholder]) return;

        CLSetApplying(field, YES);
        field.placeholder = translated;
        CLSetApplying(field, NO);
    });
}

%end

%end // CodaLocalizeHooks

#pragma mark - Startup

%ctor {
    @autoreleasepool {
        gCLCache = [NSMutableDictionary dictionary];
        gCLInFlight = [NSMutableSet set];
        gCLStateQueue = dispatch_queue_create("com.codalocalize.state",
                                               DISPATCH_QUEUE_SERIAL);

        CLLoadPreferences();

        if (gCLEnabled && gCLAPIKey.length > 0) {
            %init(CodaLocalizeHooks);
            NSLog(@"[CodaLocalize] UIKit text hooks enabled. Target=%@", gCLTargetLanguage);
        } else {
            NSLog(@"[CodaLocalize] Disabled or missing GoogleAPIKey in %@",
                  kCLPrefsPath);
        }
    }
}
