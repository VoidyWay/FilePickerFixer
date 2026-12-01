// FPFAppID.h - pure ID logic for FilePickerFixer, kept separate so it can be unit tested on macOS.
#pragma once
#import <Foundation/Foundation.h>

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
