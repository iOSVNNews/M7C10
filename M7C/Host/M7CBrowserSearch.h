// M7C10 · Folder search over the rows already loaded by the browser.
// GPL-3.0-or-later.
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, M7CSearchScope) {
    M7CSearchAll, M7CSearchNames, M7CSearchBundles
};

static inline NSString *M7CSearchText(NSString *input)
{
    // Pasted paths may contain invisible line-break opportunities. Keep real
    // spaces within file names and joiners used by non-Latin writing systems.
    NSString *text = [input stringByReplacingOccurrencesOfString:@"\u200B" withString:@""];
    text = [text stringByReplacingOccurrencesOfString:@"\uFEFF" withString:@""];
    text = [text stringByReplacingOccurrencesOfString:@"\uFF0E" withString:@"."];
    return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}

static inline BOOL M7CSearchContains(NSString *value, NSString *query)
{
    return value.length && query.length &&
        [value rangeOfString:query options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch |
                                           NSWidthInsensitiveSearch].location != NSNotFound;
}

// Preference domains are search aliases only. Never attach an inferred ID to
// the underlying file, use it for icons, or read the contents of a plist.
static inline NSString *M7CPreferenceDomain(NSString *name)
{
    if (![name.pathExtension.lowercaseString isEqualToString:@"plist"]) return nil;
    NSString *domain = name.stringByDeletingPathExtension;
    if ([domain hasPrefix:@"."]) domain = [domain substringFromIndex:1];
    if (![domain containsString:@"."] || [domain hasPrefix:@"."] ||
        [domain hasSuffix:@"."] || [domain containsString:@".."] ||
        [domain rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound)
        return nil;
    return domain;
}

static inline NSString *M7CBundleQuery(NSString *text)
{
    NSString *identifier = text.lastPathComponent;
    if ([identifier.pathExtension.lowercaseString isEqualToString:@"plist"])
        identifier = identifier.stringByDeletingPathExtension;
    return [identifier stringByReplacingOccurrencesOfString:@" " withString:@""];
}

static inline BOOL M7CSearchMatches(M7CSearchScope scope, NSString *text, NSString *bundleQuery,
                                    NSString *name, NSString *label, NSString *identifier)
{
    if (!text.length) return YES;
    if (scope != M7CSearchBundles && (M7CSearchContains(name, text) || M7CSearchContains(label, text))) return YES;
    return scope != M7CSearchNames && M7CSearchContains(identifier, bundleQuery);
}

// Optional, explicitly labelled alternatives only when there are no direct
// matches. Keep the full namespace and require a component boundary for the
// final prefix, so "com.example.io" never finds "com.example.audio".
static inline BOOL M7CRelatedBundle(NSString *identifier, NSString *query)
{
    if (!identifier.length || !query.length) return NO;
    NSRange dot = [query rangeOfString:@"." options:NSBackwardsSearch];
    if (dot.location == NSNotFound || dot.location == 0 || NSMaxRange(dot) + 2 > query.length) return NO;
    NSString *prefix = [query substringToIndex:NSMaxRange(dot)];
    if (identifier.length <= prefix.length ||
        [identifier rangeOfString:prefix options:NSAnchoredSearch | NSCaseInsensitiveSearch].location == NSNotFound)
        return NO;
    return [identifier rangeOfString:[query substringFromIndex:dot.location]
                            options:NSCaseInsensitiveSearch
                              range:NSMakeRange(prefix.length, identifier.length - prefix.length)].location != NSNotFound;
}
