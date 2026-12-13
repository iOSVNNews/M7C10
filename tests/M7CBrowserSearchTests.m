// Run on macOS with Foundation only. These are synthetic file names.
#import "M7C/Host/M7CBrowserSearch.h"
#import <assert.h>
#import <stdio.h>

int main(void)
{
    @autoreleasepool {
        NSString *name = @"com.apple.IOExample.plist";
        NSString *domain = M7CPreferenceDomain(name);
        assert([domain isEqualToString:@"com.apple.IOExample"]);
        assert(!M7CPreferenceDomain(@"Info.plist"));
        assert(!M7CPreferenceDomain(@"com.apple.IOExample.txt"));
        assert(!M7CPreferenceDomain(@"com..example.plist"));
        assert([M7CPreferenceDomain(@".org.sample.App.PLIST") isEqualToString:@"org.sample.App"]);
        NSString *typed = M7CSearchText(@"\n\uFEFFcom.\u200Bapple\uFF0Eio  ");
        assert([typed isEqualToString:@"com.apple.io"]);
        assert(M7CSearchMatches(M7CSearchAll, typed, typed, name, nil, domain));
        assert(M7CSearchMatches(M7CSearchBundles, typed, typed, name, nil, domain));
        assert(M7CSearchMatches(M7CSearchBundles, typed, typed, @"UUID", @"Example", domain));
        assert(!M7CSearchMatches(M7CSearchNames, typed, typed, @"UUID", @"Example", domain));
        assert(!M7CSearchMatches(M7CSearchBundles, typed, typed, name, typed, nil));
        assert(M7CSearchMatches(M7CSearchNames, @"ca phe", nil, @"UUID", @"Cà phê", nil));
        assert(M7CSearchMatches(M7CSearchBundles, @"", @"", @"README", nil, nil));
        NSString *path = @"/Sample/com. apple.IOExample.plist";
        assert([M7CBundleQuery(path) isEqualToString:domain]);
        assert(M7CSearchMatches(M7CSearchAll, path, M7CBundleQuery(path), @"UUID", nil, domain));
        assert(!M7CSearchMatches(M7CSearchAll, typed, typed, @"org.test", nil, @"com.apple.mobile.IOExample"));
        assert(M7CRelatedBundle(@"com.apple.mobile.IOExample", typed));
        assert(!M7CRelatedBundle(@"org.apple.mobile.IOExample", typed));
        assert(!M7CRelatedBundle(@"com.apple.audio", typed));
        assert(!M7CRelatedBundle(@"com.apple.A.ioExample", @"com.apple.i"));
        assert(!M7CRelatedBundle(nil, typed));
        assert(!M7CSearchContains(nil, @"example"));
        puts("M7C10 browser search passed");
    }
    return 0;
}
