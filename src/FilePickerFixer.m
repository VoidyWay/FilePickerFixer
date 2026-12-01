// FilePickerFixer - makes the Files picker work in apps re-signed with another
// app's provisioning profile while keeping their own bundle ID.
//
// The document picker identifies its host with -[DOCConfiguration setHostIdentifier:],
// which is set from the bundle ID. The system compares that to the signed
// `application-identifier` entitlement; if they differ the picker shows or returns
// nothing. We pass the signed app ID instead. Same idea as LiveContainer's
// TweakLoader/DocumentPicker.m (hook_setHostIdentifier:).

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import "FPFAppID.h"

// Exported by Security.framework on iOS but missing from the iOS SDK headers.
typedef struct CF_BRIDGED_TYPE(id) __SecTask *SecTaskRef;
extern SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

#define FPFLog(fmt, ...) NSLog(@"[FilePickerFixer] " fmt, ##__VA_ARGS__)

static NSString *gBundleID;
static NSString *gSignedAppID;
static IMP gOriginalSetHostIdentifier;

static void FPFSetHostIdentifier(id self, SEL _cmd, NSString *identifier) {
    if ([identifier isKindOfClass:[NSString class]] && [identifier isEqualToString:gBundleID]) {
        identifier = gSignedAppID;
    }
    ((void (*)(id, SEL, NSString *))gOriginalSetHostIdentifier)(self, _cmd, identifier);
}

static id FPFCopyApplicationIdentifier(void) {
    SecTaskRef task = SecTaskCreateFromSelf(kCFAllocatorDefault);
    if (task == NULL) return nil;
    CFTypeRef value = SecTaskCopyValueForEntitlement(task, CFSTR("application-identifier"), NULL);
    CFRelease(task);
    return CFBridgingRelease(value);
}

__attribute__((constructor))
static void FPFInit(void) {
    @autoreleasepool {
        NSString *bundleID = [NSBundle mainBundle].bundleIdentifier;
        NSString *signedAppID = FPFReplacementHostIdentifier(FPFCopyApplicationIdentifier(), bundleID);
        if (signedAppID == nil) return; // entitlement missing/wildcard, or already matches

        Class cls = NSClassFromString(@"DOCConfiguration");
        if (cls == Nil) {
            dlopen("/System/Library/PrivateFrameworks/DocumentManager.framework/DocumentManager", RTLD_LAZY);
            cls = NSClassFromString(@"DOCConfiguration");
        }
        if (cls == Nil) {
            FPFLog(@"DOCConfiguration not found; not patching");
            return;
        }

        SEL sel = @selector(setHostIdentifier:);
        Method method = class_getInstanceMethod(cls, sel);
        if (method == NULL) {
            FPFLog(@"-[DOCConfiguration setHostIdentifier:] not found; not patching");
            return;
        }

        gBundleID = [bundleID copy];
        gSignedAppID = [signedAppID copy];

        // If the method is inherited, add an override to DOCConfiguration rather than
        // changing the superclass's implementation.
        IMP original = method_getImplementation(method);
        gOriginalSetHostIdentifier = original;
        if (!class_addMethod(cls, sel, (IMP)FPFSetHostIdentifier, method_getTypeEncoding(method))) {
            gOriginalSetHostIdentifier = method_setImplementation(method, (IMP)FPFSetHostIdentifier);
        }
        FPFLog(@"hostIdentifier %@ -> %@", gBundleID, gSignedAppID);
    }
}
