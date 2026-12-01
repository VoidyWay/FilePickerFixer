// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (c) 2026 VoidyWay
// FPFAppID.h - pure logic for FilePickerFixer, kept separate so it can be unit tested on macOS.
#pragma once
#import <Foundation/Foundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// "<TEAMID>.<appID>" -> "<appID>". Returns nil when the value is unusable:
// not a string, empty, contains a wildcard, has no team prefix, or nothing after the prefix.
static inline NSString *FPFAppIDFromApplicationIdentifier(id applicationIdentifier) {
    if (![applicationIdentifier isKindOfClass:[NSString class]]) return nil;
    NSString *value = applicationIdentifier;
    if (value.length == 0 || [value containsString:@"*"]) return nil;
    NSRange dot = [value rangeOfString:@"."];
    if (dot.location == NSNotFound || NSMaxRange(dot) >= value.length) return nil;
    return [value substringFromIndex:NSMaxRange(dot)];
}

// The ID the picker should be given instead of bundleID, or nil when no fix is needed.
static inline NSString *FPFReplacementHostIdentifier(id applicationIdentifier, NSString *bundleID) {
    NSString *appID = FPFAppIDFromApplicationIdentifier(applicationIdentifier);
    if (appID == nil || bundleID.length == 0) return nil;
    if ([appID isEqualToString:bundleID]) return nil;
    return appID;
}

// Whether an "open" picker for these content types can be switched to importing a copy.
// Folders can't be copied, so a picker that may return a folder is left opening in place.
static inline BOOL FPFCanOpenAsCopy(NSArray *contentTypes) {
    if (![contentTypes isKindOfClass:[NSArray class]] || contentTypes.count == 0) return NO;
    UTType *directory = [UTType typeWithIdentifier:@"public.directory"];
    for (id type in contentTypes) {
        if (![type isKindOfClass:[UTType class]]) return NO;
        if (directory && [(UTType *)type conformsToType:directory]) return NO;
    }
    return YES;
}

// Whether path is root itself or inside it. Both should already be resolved/standardized.
static inline BOOL FPFPathIsInside(NSString *path, NSString *root) {
    if (path.length == 0 || root.length == 0) return NO;
    if ([root hasSuffix:@"/"] && root.length > 1) root = [root substringToIndex:root.length - 1];
    if ([path isEqualToString:root]) return YES;
    return [path hasPrefix:[root stringByAppendingString:@"/"]];
}
