// Unit tests for the ID-stripping logic. Runs on the macOS host: `make test`.
#import <Foundation/Foundation.h>
#import "../src/FPFAppID.h"

static int failures = 0;

static void expect(NSString *name, NSString *got, NSString *want) {
    BOOL ok = (got == nil && want == nil) || [got isEqualToString:want];
    printf("%s %s (got %s, want %s)\n", ok ? "PASS" : "FAIL", name.UTF8String,
           got ? got.UTF8String : "nil", want ? want.UTF8String : "nil");
    if (!ok) failures++;
}

int main(void) {
    @autoreleasepool {
        // FPFAppIDFromApplicationIdentifier
        expect(@"strips team prefix", FPFAppIDFromApplicationIdentifier(@"ABCDE12345.com.other.app"), @"com.other.app");
        expect(@"strips only up to first dot", FPFAppIDFromApplicationIdentifier(@"T.a.b.c"), @"a.b.c");
        expect(@"wildcard rejected", FPFAppIDFromApplicationIdentifier(@"ABCDE12345.*"), nil);
        expect(@"partial wildcard rejected", FPFAppIDFromApplicationIdentifier(@"ABCDE12345.com.foo.*"), nil);
        expect(@"nil rejected", FPFAppIDFromApplicationIdentifier(nil), nil);
        expect(@"empty rejected", FPFAppIDFromApplicationIdentifier(@""), nil);
        expect(@"non-string rejected", FPFAppIDFromApplicationIdentifier(@42), nil);
        expect(@"no dot rejected", FPFAppIDFromApplicationIdentifier(@"ABCDE12345"), nil);
        expect(@"trailing dot rejected", FPFAppIDFromApplicationIdentifier(@"ABCDE12345."), nil);

        // FPFReplacementHostIdentifier
        expect(@"replacement when IDs differ",
               FPFReplacementHostIdentifier(@"ABCDE12345.com.other.app", @"com.mine.app"), @"com.other.app");
        expect(@"no replacement when IDs match",
               FPFReplacementHostIdentifier(@"ABCDE12345.com.mine.app", @"com.mine.app"), nil);
        expect(@"no replacement when entitlement missing",
               FPFReplacementHostIdentifier(nil, @"com.mine.app"), nil);
        expect(@"no replacement for wildcard",
               FPFReplacementHostIdentifier(@"ABCDE12345.*", @"com.mine.app"), nil);
        expect(@"no replacement without bundle ID",
               FPFReplacementHostIdentifier(@"ABCDE12345.com.other.app", nil), nil);
    }
    printf(failures ? "\n%d test(s) failed\n" : "\nall tests passed\n", failures);
    return failures ? 1 : 0;
}
