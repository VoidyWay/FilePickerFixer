// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (c) 2026 VoidyWay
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

static void expectBool(NSString *name, BOOL got, BOOL want) {
    printf("%s %s (got %d, want %d)\n", got == want ? "PASS" : "FAIL", name.UTF8String, got, want);
    if (got != want) failures++;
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

        // FPFCanOpenAsCopy
        expectBool(@"item can be copied", FPFCanOpenAsCopy(@[UTTypeItem]), YES);
        expectBool(@"files can be copied", FPFCanOpenAsCopy(@[UTTypePDF, UTTypeMovie, UTTypeData]), YES);
        expectBool(@"epub can be copied", FPFCanOpenAsCopy(@[[UTType typeWithIdentifier:@"org.idpf.epub-container"]]), YES);
        expectBool(@"folder stays in place", FPFCanOpenAsCopy(@[UTTypeFolder]), NO);
        expectBool(@"directory stays in place", FPFCanOpenAsCopy(@[UTTypeDirectory]), NO);
        expectBool(@"package stays in place", FPFCanOpenAsCopy(@[UTTypePackage]), NO);
        expectBool(@"files + folder stays in place", FPFCanOpenAsCopy(@[UTTypePDF, UTTypeFolder]), NO);
        expectBool(@"empty stays in place", FPFCanOpenAsCopy(@[]), NO);
        expectBool(@"nil stays in place", FPFCanOpenAsCopy(nil), NO);
        expectBool(@"non-UTType stays in place", FPFCanOpenAsCopy(@[@"public.item"]), NO);

        // FPFPathIsInside
        expectBool(@"inside root", FPFPathIsInside(@"/var/app/tmp/a.pdf", @"/var/app"), YES);
        expectBool(@"root itself", FPFPathIsInside(@"/var/app", @"/var/app"), YES);
        expectBool(@"root with trailing slash", FPFPathIsInside(@"/var/app/x", @"/var/app/"), YES);
        expectBool(@"sibling prefix rejected", FPFPathIsInside(@"/var/app2/x", @"/var/app"), NO);
        expectBool(@"outside rejected", FPFPathIsInside(@"/private/var/mobile/x", @"/var/app"), NO);
        expectBool(@"empty rejected", FPFPathIsInside(@"", @"/var/app"), NO);
    }
    printf(failures ? "\n%d test(s) failed\n" : "\nall tests passed\n", failures);
    return failures ? 1 : 0;
}
