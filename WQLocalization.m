//
//  WQLocalization.m
//  WQ Files
//

#import "WQLocalization.h"

// An immutable string that the lookup helpers recognize and pass through.
@interface WQVerbatimString : NSString
@end

@implementation WQVerbatimString {
    NSString *_text;
}

- (instancetype)initWithText:(NSString *)text
{
    if ((self = [super init])) _text = [text copy];
    return self;
}

- (NSUInteger)length { return _text.length; }
- (unichar)characterAtIndex:(NSUInteger)index { return [_text characterAtIndex:index]; }
- (void)getCharacters:(unichar *)buffer range:(NSRange)range { [_text getCharacters:buffer range:range]; }
- (id)copyWithZone:(NSZone *)__unused zone { return self; }

@end

NSString *WQVerbatim(NSString *text)
{
    if (!text || [text isKindOfClass:WQVerbatimString.class]) return text;
    return [[WQVerbatimString alloc] initWithText:text];
}

BOOL WQIsVerbatim(NSString *text)
{
    return [text isKindOfClass:WQVerbatimString.class];
}

NSString *const WQLanguageDefaultsKey = @"WQLanguage";
NSNotificationName const WQLanguageDidChangeNotification = @"WQLanguageDidChangeNotification";

static NSLock *gLocalizationLock;
static NSBundle *gStringsBundle;
static NSString *gLaunchedLanguage;
static NSString *gLanguageInUse;

static void wq_ensure_localization_init(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gLocalizationLock = [NSLock new];
        gLaunchedLanguage = [NSBundle.mainBundle.preferredLocalizations.firstObject copy] ?: @"en";
    });
}

static NSBundle *wq_bundle_for_code(NSBundle *main, NSString *code)
{
    if (!code.length || [code containsString:@"/"] || [code hasPrefix:@"."]) return nil;
    NSString *path = [main pathForResource:code ofType:@"lproj"]
        ?: [main.resourcePath stringByAppendingPathComponent:[code stringByAppendingPathExtension:@"lproj"]];
    NSBundle *picked = path ? [NSBundle bundleWithPath:path] : nil;
    if (![picked pathForResource:@"Localizable" ofType:@"strings"]) return nil;
    return picked;
}

static void wq_resolve_strings_bundle_locked(void)
{
    NSBundle *main = NSBundle.mainBundle;
    NSString *code = [NSUserDefaults.standardUserDefaults stringForKey:WQLanguageDefaultsKey];
    NSBundle *picked = wq_bundle_for_code(main, code);
    if (picked) {
        gStringsBundle = picked;
        gLanguageInUse = [code copy];
        return;
    }
    NSBundle *launched = wq_bundle_for_code(main, gLaunchedLanguage);
    gStringsBundle = launched ?: main;
    gLanguageInUse = gLaunchedLanguage;
}

// The bundle the strings come from: the picked language's .lproj, or the main
// bundle, which answers in the language iOS launched the app in.
static NSBundle *wq_strings_bundle(void)
{
    wq_ensure_localization_init();
    [gLocalizationLock lock];
    if (!gStringsBundle) wq_resolve_strings_bundle_locked();
    NSBundle *bundle = gStringsBundle;
    [gLocalizationLock unlock];
    return bundle;
}

void WQReloadLanguage(void)
{
    wq_ensure_localization_init();
    [gLocalizationLock lock];
    wq_resolve_strings_bundle_locked();
    [gLocalizationLock unlock];
    if (NSThread.isMainThread) {
        [NSNotificationCenter.defaultCenter postNotificationName:WQLanguageDidChangeNotification object:nil];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:WQLanguageDidChangeNotification object:nil];
        });
    }
}

NSString *WQLanguageInUse(void)
{
    wq_ensure_localization_init();
    [gLocalizationLock lock];
    if (!gStringsBundle) wq_resolve_strings_bundle_locked();
    NSString *lang = gLanguageInUse;
    [gLocalizationLock unlock];
    return lang;
}

NSString *WQLocalized(NSString *key)
{
    if (!key.length || WQIsVerbatim(key)) return key;
    return [wq_strings_bundle() localizedStringForKey:key value:nil table:nil];
}

NSString *WQLocalizedNullable(NSString *text)
{
    return text ? WQLocalized(text) : nil;
}

NSString *WQLocalizedFormat(NSString *key, ...)
{
    va_list args;
    va_start(args, key);
    NSString *format = WQLocalized(key);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    return text;
}
