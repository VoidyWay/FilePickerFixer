// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (c) 2026 VoidyWay
// FilePickerFixer - makes the Files picker work in apps re-signed with another
// app's provisioning profile while keeping their own bundle ID.
//
// The document picker identifies its host by an ID that UIKit fills in from the bundle ID
// (-[DOCConfiguration setHostIdentifier:] and friends). The system compares it to the
// signed `application-identifier` entitlement; if they differ the picker shows or returns
// nothing. Opening a file in place also hands the app a sandbox extension tied to that
// identity. So, only when the bundle ID and signed app ID differ, we:
//
//  1. Give every host-identity carrier in DocumentManagerCore the signed app ID
//     (setters, getters, the stored ivar, and FINode's current host app).
//  2. Turn "open in place" file pickers into "import a copy" ones, which need no
//     sandbox extension. Folder pickers can't be copied and stay in place.
//  3. Let -startAccessingSecurityScopedResource succeed for files inside the app's own
//     container, since those copies are not security-scoped and apps often bail out
//     when it returns NO.
//  4. Resolve the app's own custom type IDs from its Info.plist when the system doesn't
//     know them (from LiveContainer).
//
// Same idea as LiveContainer's TweakLoader/DocumentPicker.m; see src/LiveContainerFilePicker.m
// for a standalone port of that file.

#import <Foundation/Foundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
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
static NSArray<NSString *> *gContainerRoots;

static id FPFCopyApplicationIdentifier(void) {
    SecTaskRef task = SecTaskCreateFromSelf(kCFAllocatorDefault);
    if (task == NULL) return nil;
    CFTypeRef value = SecTaskCopyValueForEntitlement(task, CFSTR("application-identifier"), NULL);
    CFRelease(task);
    return CFBridgingRelease(value);
}

static inline id FPFMapID(id value) {
    return ([value isKindOfClass:[NSString class]] && [value isEqualToString:gBundleID]) ? gSignedAppID : value;
}

// The class's own method for sel, ignoring inherited ones.
static Method FPFOwnMethod(Class cls, SEL sel) {
    unsigned count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    Method found = NULL;
    for (unsigned i = 0; i < count && found == NULL; i++) {
        if (method_getName(methods[i]) == sel) found = methods[i];
    }
    free(methods);
    return found;
}

// Replaces cls's own implementation of sel (instance or class method) with the block that
// makeBlock returns, given the original IMP. Does nothing if cls doesn't implement sel itself
// or the type encoding isn't the one the block expects.
static BOOL FPFHook(Class cls, SEL sel, BOOL classMethod, const char *encoding, id (^makeBlock)(IMP original)) {
    if (cls == Nil) return NO;
    Method method = FPFOwnMethod(classMethod ? object_getClass(cls) : cls, sel);
    if (method == NULL) return NO;
    const char *actual = method_getTypeEncoding(method);
    if (encoding && (actual == NULL || strcmp(actual, encoding) != 0)) {
        FPFLog(@"%s%@ %s has encoding %s; not patching", classMethod ? "+" : "-",
               NSStringFromClass(cls), sel_getName(sel), actual);
        return NO;
    }
    IMP original = method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(makeBlock(original)));
    return YES;
}

#pragma mark - 1. Host identity

static void FPFFixHostIvar(id obj) {
    Ivar ivar = class_getInstanceVariable(object_getClass(obj), "_hostIdentifier");
    if (ivar == NULL) return;
    const char *type = ivar_getTypeEncoding(ivar);
    if (type == NULL || type[0] != '@') return;
    id value = object_getIvar(obj, ivar);
    id mapped = FPFMapID(value);
    if (mapped != value) object_setIvarWithStrongDefault(obj, ivar, mapped);
}

static int FPFPatchHostIdentityClass(Class cls) {
    int patched = 0;
    SEL setSel = @selector(setHostIdentifier:);
    patched += FPFHook(cls, setSel, NO, NULL, ^id(IMP original) {
        return ^(id self, id identifier) {
            ((void (*)(id, SEL, id))original)(self, setSel, FPFMapID(identifier));
            FPFFixHostIvar(self);
        };
    });
    SEL getSel = @selector(hostIdentifier);
    patched += FPFHook(cls, getSel, NO, NULL, ^id(IMP original) {
        return ^id(id self) {
            return FPFMapID(((id (*)(id, SEL))original)(self, getSel));
        };
    });
    // Archiving reads the ivar directly, so make sure it holds the right value first.
    if (class_getInstanceVariable(cls, "_hostIdentifier") != NULL) {
        SEL encSel = @selector(encodeWithCoder:);
        patched += FPFHook(cls, encSel, NO, "v24@0:8@16", ^id(IMP original) {
            return ^(id self, id coder) {
                FPFFixHostIvar(self);
                ((void (*)(id, SEL, id))original)(self, encSel, coder);
            };
        });
    }
    // DOCEnumerationProperties stores the ID from its initializer without the setter.
    SEL initSel = NSSelectorFromString(@"initWithHostIdentifier:maximumNumberOfItems:allowedContentTypes:excludedContentTypes:tags:");
    patched += FPFHook(cls, initSel, NO, "@56@0:8@16q24@32@40@48", ^id(IMP original) {
        return ^id(id self, id host, long long max, id allowed, id excluded, id tags) {
            return ((id (*)(id, SEL, id, long long, id, id, id))original)(self, initSel, FPFMapID(host), max, allowed, excluded, tags);
        };
    });
    // Picker configuration built for a given app.
    SEL cfgSel = NSSelectorFromString(@"configurationForOpeningDocumentsOfApplicationWithBundleIdentifier:");
    patched += FPFHook(cls, cfgSel, YES, NULL, ^id(IMP original) {
        return ^id(id self, id bundleID) {
            return ((id (*)(id, SEL, id))original)(self, cfgSel, FPFMapID(bundleID));
        };
    });
    return patched;
}

static void FPFPatchHostIdentity(void) {
    Class anchor = NSClassFromString(@"DOCConfiguration");
    if (anchor == Nil) {
        dlopen("/System/Library/PrivateFrameworks/DocumentManager.framework/DocumentManager", RTLD_LAZY);
        anchor = NSClassFromString(@"DOCConfiguration");
    }
    if (anchor == Nil) {
        FPFLog(@"DOCConfiguration not found; host identity not patched");
    } else {
        // Every class in DOCConfiguration's framework (DocumentManagerCore on recent iOS,
        // DocumentManager on older ones) that carries a host identifier.
        int classes = 0;
        const char *image = class_getImageName(anchor);
        unsigned count = 0;
        const char **names = image ? objc_copyClassNamesForImage(image, &count) : NULL;
        for (unsigned i = 0; i < count; i++) {
            Class cls = objc_getClass(names[i]);
            if (cls && FPFPatchHostIdentityClass(cls) > 0) {
                classes++;
                FPFLog(@"patched host identity in %s", names[i]);
            }
        }
        free(names);
        if (classes == 0) FPFLog(@"no host identity methods found in %s", image ?: "?");
    }

    Class node = NSClassFromString(@"FINode");
    SEL nodeSel = NSSelectorFromString(@"setCurrentHostAppIdentifier:");
    FPFHook(node, nodeSel, YES, NULL, ^id(IMP original) {
        return ^(id self, id identifier) {
            ((void (*)(id, SEL, id))original)(self, nodeSel, FPFMapID(identifier));
        };
    });
}

#pragma mark - 2. Open in place -> import a copy

static void FPFPatchOpenInPlace(void) {
    Class picker = NSClassFromString(@"UIDocumentPickerViewController");
    if (picker == Nil) return; // no UIKit in this process

    SEL openSel = NSSelectorFromString(@"initForOpeningContentTypes:asCopy:");
    BOOL ok = FPFHook(picker, openSel, NO, "@28@0:8@16B24", ^id(IMP original) {
        return ^id(id self, NSArray *types, BOOL asCopy) {
            if (!asCopy && FPFCanOpenAsCopy(types)) {
                FPFLog(@"opening %@ as a copy instead of in place", [[types valueForKey:@"identifier"] componentsJoinedByString:@", "]);
                asCopy = YES;
            }
            return ((id (*)(id, SEL, NSArray *, BOOL))original)(self, openSel, types, asCopy);
        };
    });

    // Deprecated API: UIDocumentPickerModeOpen (1) -> UIDocumentPickerModeImport (0).
    SEL legacySel = NSSelectorFromString(@"initWithDocumentTypes:inMode:");
    FPFHook(picker, legacySel, NO, "@32@0:8@16Q24", ^id(IMP original) {
        return ^id(id self, NSArray *typeIDs, NSUInteger mode) {
            if (mode == 1) {
                NSMutableArray *types = [NSMutableArray array];
                for (id identifier in typeIDs) {
                    UTType *type = [identifier isKindOfClass:[NSString class]] ? [UTType typeWithIdentifier:identifier] : nil;
                    if (type) [types addObject:type];
                }
                if (types.count == [typeIDs count] && FPFCanOpenAsCopy(types)) {
                    FPFLog(@"opening %@ as a copy instead of in place", [typeIDs componentsJoinedByString:@", "]);
                    mode = 0;
                }
            }
            return ((id (*)(id, SEL, NSArray *, NSUInteger))original)(self, legacySel, typeIDs, mode);
        };
    });

    if (!ok) FPFLog(@"-[UIDocumentPickerViewController initForOpeningContentTypes:asCopy:] not patched");
}

#pragma mark - 4. Custom types declared by the app (from LiveContainer)

// From LiveContainer: if a type ID isn't registered with the system, fall back to the
// app's own exported/imported declarations in Info.plist, so pickers for the app's
// custom types don't get a nil type.
static void FPFPatchTypeLookup(void) {
    SEL typeSel = @selector(typeWithIdentifier:);
    FPFHook([UTType class], typeSel, YES, NULL, ^id(IMP original) {
        return ^id(id self, NSString *identifier) {
            UTType *type = ((id (*)(id, SEL, NSString *))original)(self, typeSel, identifier);
            if (type != nil || ![identifier isKindOfClass:[NSString class]]) return type;
            return [UTType exportedTypeWithIdentifier:identifier] ?: [UTType importedTypeWithIdentifier:identifier];
        };
    });
}

#pragma mark - 3. Security-scoped access to our own copies

static NSString *FPFResolvedPath(NSString *path) {
    if (path.length == 0) return nil;
    return [[path stringByResolvingSymlinksInPath] stringByStandardizingPath];
}

static BOOL FPFIsInOwnContainer(NSURL *url) {
    if (!url.isFileURL) return NO;
    NSString *path = FPFResolvedPath(url.path);
    for (NSString *root in gContainerRoots) {
        if (FPFPathIsInside(path, root)) return YES;
    }
    return NO;
}

static void FPFPatchSecurityScope(void) {
    NSMutableArray *roots = [NSMutableArray array];
    for (NSString *dir in @[NSHomeDirectory() ?: @"", NSTemporaryDirectory() ?: @""]) {
        NSString *resolved = FPFResolvedPath(dir);
        if (resolved.length > 1 && ![roots containsObject:resolved]) [roots addObject:resolved];
    }
    gContainerRoots = [roots copy];

    SEL startSel = @selector(startAccessingSecurityScopedResource);
    FPFHook([NSURL class], startSel, NO, NULL, ^id(IMP original) {
        return ^BOOL(NSURL *self) {
            BOOL ok = ((BOOL (*)(id, SEL))original)(self, startSel);
            return ok || FPFIsInOwnContainer(self);
        };
    });
}

__attribute__((constructor))
static void FPFInit(void) {
    @autoreleasepool {
        NSString *bundleID = [NSBundle mainBundle].bundleIdentifier;
        NSString *signedAppID = FPFReplacementHostIdentifier(FPFCopyApplicationIdentifier(), bundleID);
        if (signedAppID == nil) return; // entitlement missing/wildcard, or already matches

        gBundleID = [bundleID copy];
        gSignedAppID = [signedAppID copy];

        FPFPatchHostIdentity();
        FPFPatchTypeLookup();
        FPFPatchOpenInPlace();
        FPFPatchSecurityScope();
        FPFLog(@"hostIdentifier %@ -> %@", gBundleID, gSignedAppID);
    }
}
