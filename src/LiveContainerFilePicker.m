// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) LiveContainer contributors
// Copyright (c) 2026 VoidyWay (standalone port)
//
// LiveContainerFilePicker - an unofficial standalone port of LiveContainer's file picker fix
// (https://github.com/LiveContainer/LiveContainer, TweakLoader/DocumentPicker.m), so it
// can be injected into an ordinary sideloaded app instead of running inside LiveContainer.
// Not affiliated with or endorsed by the LiveContainer project.
//
// Behaves like LiveContainer with "Fix File Picker" and "fixFilePickerNew" turned on:
//  - every Open picker becomes "any item or folder", imported as a copy;
//  - a folder-only picker gets multiple selection turned on (avoids UIKit's crash);
//  - the legacy initWithDocumentTypes:inMode: API maps to the modern initializer;
//  - UIDocumentBrowserViewController accepts any item or folder;
//  - UTType lookups fall back to the app's own exported/imported declarations;
//  - -startAccessingSecurityScopedResource always returns YES;
//  - -[DOCConfiguration setHostIdentifier:] receives the signed app ID.
//
// Changes from LiveContainer's file, needed to run outside it:
//  - No LiveContainer state: instead of LiveContainer's per-app settings, everything is
//    enabled, but only when the signed application-identifier differs from the bundle ID
//    (otherwise nothing needs fixing and the dylib does nothing).
//  - Own swizzling helpers; DOCConfiguration is hooked at runtime since it is private.
//  - setHostIdentifier: always calls the original (LiveContainer's skipped it when the
//    entitlement was missing without an error) and no longer uses the string after
//    releasing it.

#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#import <dlfcn.h>

typedef struct CF_BRIDGED_TYPE(id) __SecTask *SecTaskRef;
extern SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

#define LCFPLog(fmt, ...) NSLog(@"[LiveContainerFilePicker] " fmt, ##__VA_ARGS__)

static BOOL fixFilePicker;
static NSString *gSignedAppID;

static void swizzle(Class cls, SEL original, SEL replacement) {
    Method originalMethod = class_getInstanceMethod(cls, original);
    Method replacementMethod = class_getInstanceMethod(cls, replacement);
    if (originalMethod == NULL || replacementMethod == NULL) {
        LCFPLog(@"-[%@ %s] not found; not patching", NSStringFromClass(cls), sel_getName(original));
        return;
    }
    if (class_addMethod(cls, original, method_getImplementation(replacementMethod), method_getTypeEncoding(replacementMethod))) {
        class_replaceMethod(cls, replacement, method_getImplementation(originalMethod), method_getTypeEncoding(originalMethod));
    } else {
        method_exchangeImplementations(originalMethod, replacementMethod);
    }
}

static void swizzleClassMethod(Class cls, SEL original, SEL replacement) {
    swizzle(object_getClass(cls), original, replacement);
}

// "<TEAMID>.<appID>" -> "<appID>", or nil when missing/unusable.
static NSString *LCFPSignedAppID(void) {
    SecTaskRef task = SecTaskCreateFromSelf(kCFAllocatorDefault);
    if (task == NULL) return nil;
    id value = CFBridgingRelease(SecTaskCopyValueForEntitlement(task, CFSTR("application-identifier"), NULL));
    CFRelease(task);
    if (![value isKindOfClass:[NSString class]] || [value containsString:@"*"]) return nil;
    NSRange dot = [value rangeOfString:@"."];
    if (dot.location == NSNotFound || NSMaxRange(dot) >= [value length]) return nil;
    return [value substringFromIndex:NSMaxRange(dot)];
}

@implementation UIDocumentPickerViewController (LiveContainerFilePicker)

- (instancetype)lcfp_initForOpeningContentTypes:(NSArray<UTType *> *)contentTypes asCopy:(BOOL)asCopy {
    // prevent crash when selecting only folder
    BOOL shouldMultiselect = NO;
    if (fixFilePicker && [contentTypes count] == 1 && contentTypes[0] == UTTypeFolder) {
        shouldMultiselect = YES;
    }

    // if app is going to choose any unrecognized file type, then we replace it with @[UTTypeItem, UTTypeFolder];
    NSArray<UTType *> *contentTypesNew = @[UTTypeItem, UTTypeFolder];

    if (fixFilePicker) {
        UIDocumentPickerViewController *ans = [self lcfp_initForOpeningContentTypes:contentTypesNew asCopy:YES];
        if (shouldMultiselect) {
            [ans lcfp_setAllowsMultipleSelection:YES];
        }
        return ans;
    } else {
        return [self lcfp_initForOpeningContentTypes:contentTypesNew asCopy:asCopy];
    }
}

- (instancetype)lcfp_initWithDocumentTypes:(NSArray<UTType *> *)contentTypes inMode:(NSUInteger)mode {
    return [self initForOpeningContentTypes:contentTypes asCopy:(mode == 1 ? NO : YES)];
}

- (void)lcfp_setAllowsMultipleSelection:(BOOL)allowsMultipleSelection {
    (void)allowsMultipleSelection; // always turned on, like LiveContainer
    if ([self allowsMultipleSelection]) {
        return;
    }
    [self lcfp_setAllowsMultipleSelection:YES];
}

@end

@implementation UIDocumentBrowserViewController (LiveContainerFilePicker)

- (instancetype)lcfp_initForOpeningContentTypes:(NSArray<UTType *> *)contentTypes {
    (void)contentTypes; // replaced, like LiveContainer
    NSArray<UTType *> *contentTypesNew = @[UTTypeItem, UTTypeFolder];
    return [self lcfp_initForOpeningContentTypes:contentTypesNew];
}

@end

@implementation NSURL (LiveContainerFilePicker)

- (BOOL)lcfp_startAccessingSecurityScopedResource {
    [self lcfp_startAccessingSecurityScopedResource];
    return YES;
}

@end

@implementation UTType (LiveContainerFilePicker)

+ (instancetype)lcfp_typeWithIdentifier:(NSString *)identifier {
    UTType *ans = [UTType lcfp_typeWithIdentifier:identifier];
    // imported / exported TypeWithIdentifier calls ___UTGetDeclarationStatusFromInfoPlist which directly creates types without tags from Info.plist
    if (ans) {
        return ans;
    } else if ((ans = [UTType exportedTypeWithIdentifier:identifier])) {
        return ans;
    } else {
        return [UTType importedTypeWithIdentifier:identifier];
    }
}

@end

// -[DOCConfiguration setHostIdentifier:] (private class, hooked at runtime).
static IMP gOriginalSetHostIdentifier;

static void LCFPSetHostIdentifier(id self, SEL _cmd, NSString *ignored) {
    ((void (*)(id, SEL, NSString *))gOriginalSetHostIdentifier)(self, _cmd, gSignedAppID ?: ignored);
}

static void LCFPHookDOCConfiguration(void) {
    Class cls = NSClassFromString(@"DOCConfiguration");
    if (cls == Nil) {
        dlopen("/System/Library/PrivateFrameworks/DocumentManager.framework/DocumentManager", RTLD_LAZY);
        cls = NSClassFromString(@"DOCConfiguration");
    }
    Method method = cls ? class_getInstanceMethod(cls, @selector(setHostIdentifier:)) : NULL;
    if (method == NULL) {
        LCFPLog(@"-[DOCConfiguration setHostIdentifier:] not found; not patching");
        return;
    }
    gOriginalSetHostIdentifier = method_getImplementation(method);
    if (!class_addMethod(cls, @selector(setHostIdentifier:), (IMP)LCFPSetHostIdentifier, method_getTypeEncoding(method))) {
        gOriginalSetHostIdentifier = method_setImplementation(method, (IMP)LCFPSetHostIdentifier);
    }
}

__attribute__((constructor))
static void LCFPInit(void) {
    @autoreleasepool {
        NSString *bundleID = [NSBundle mainBundle].bundleIdentifier;
        NSString *signedAppID = LCFPSignedAppID();
        if (signedAppID == nil || bundleID.length == 0 || [signedAppID isEqualToString:bundleID]) return;
        gSignedAppID = [signedAppID copy];
        fixFilePicker = YES;

        swizzle(UIDocumentPickerViewController.class, @selector(initForOpeningContentTypes:asCopy:), @selector(lcfp_initForOpeningContentTypes:asCopy:));
        swizzle(UIDocumentPickerViewController.class, @selector(initWithDocumentTypes:inMode:), @selector(lcfp_initWithDocumentTypes:inMode:));
        swizzle(UIDocumentBrowserViewController.class, @selector(initForOpeningContentTypes:), @selector(lcfp_initForOpeningContentTypes:));
        swizzleClassMethod(UTType.class, @selector(typeWithIdentifier:), @selector(lcfp_typeWithIdentifier:));
        if (fixFilePicker) {
            swizzle(NSURL.class, @selector(startAccessingSecurityScopedResource), @selector(lcfp_startAccessingSecurityScopedResource));
            swizzle(UIDocumentPickerViewController.class, @selector(setAllowsMultipleSelection:), @selector(lcfp_setAllowsMultipleSelection:));
        }
        LCFPHookDOCConfiguration();
        LCFPLog(@"hostIdentifier %@ -> %@", bundleID, gSignedAppID);
    }
}
