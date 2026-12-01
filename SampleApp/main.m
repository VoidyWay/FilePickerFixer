// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (c) 2026 VoidyWay
// FPFSample - opens the Files picker and logs the hostIdentifier the picker ends up with.
// Build with `make sample` (simulator) or `make sample-device`, then watch the log for "[FPFSample]".
// Launched with -autoOpen YES it presents the picker on its own after launch.

#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#import <dlfcn.h>

#define SampleLog(fmt, ...) NSLog(@"[FPFSample] " fmt, ##__VA_ARGS__)

static IMP gNextSetHostIdentifier;

// Wraps whatever setHostIdentifier: is installed (FilePickerFixer's, if it patched),
// then reports the value that was actually stored.
static void LoggingSetHostIdentifier(id self, SEL _cmd, NSString *identifier) {
    ((void (*)(id, SEL, NSString *))gNextSetHostIdentifier)(self, _cmd, identifier);
    NSString *stored = [self respondsToSelector:@selector(hostIdentifier)] ? [self valueForKey:@"hostIdentifier"] : @"?";
    SampleLog(@"setHostIdentifier: called with %@ -> hostIdentifier = %@ (bundle ID %@)",
              identifier, stored, NSBundle.mainBundle.bundleIdentifier);
}

static void InstallLogger(void) {
    Class cls = NSClassFromString(@"DOCConfiguration");
    if (cls == Nil) {
        dlopen("/System/Library/PrivateFrameworks/DocumentManager.framework/DocumentManager", RTLD_LAZY);
        cls = NSClassFromString(@"DOCConfiguration");
    }
    Method m = cls ? class_getInstanceMethod(cls, @selector(setHostIdentifier:)) : NULL;
    if (m == NULL) {
        SampleLog(@"DOCConfiguration/setHostIdentifier: not found");
        return;
    }
    gNextSetHostIdentifier = method_getImplementation(m);
    if (!class_addMethod(cls, @selector(setHostIdentifier:), (IMP)LoggingSetHostIdentifier, method_getTypeEncoding(m))) {
        method_setImplementation(m, (IMP)LoggingSetHostIdentifier);
    }
}

@interface PickerViewController : UIViewController <UIDocumentPickerDelegate>
@property (nonatomic, strong) UILabel *resultLabel;
@end

@implementation PickerViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:@"Open Files picker" forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
    [button addTarget:self action:@selector(openPicker) forControlEvents:UIControlEventTouchUpInside];

    self.resultLabel = [UILabel new];
    self.resultLabel.numberOfLines = 0;
    self.resultLabel.textAlignment = NSTextAlignmentCenter;
    self.resultLabel.text = [NSString stringWithFormat:@"Bundle ID: %@", NSBundle.mainBundle.bundleIdentifier];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[button, self.resultLabel]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 20;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:self.view.layoutMarginsGuide.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:self.view.layoutMarginsGuide.trailingAnchor],
    ]];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    static BOOL opened;
    if (!opened && [NSUserDefaults.standardUserDefaults boolForKey:@"autoOpen"]) {
        opened = YES;
        [self openPicker];
    }
}

- (void)openPicker {
    SampleLog(@"presenting UIDocumentPickerViewController");
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeItem]];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    SampleLog(@"picked %@", urls);
    self.resultLabel.text = [NSString stringWithFormat:@"Picked:\n%@", urls.firstObject.lastPathComponent];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    SampleLog(@"picker cancelled");
}

@end

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [PickerViewController new];
    [self.window makeKeyAndVisible];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation AppDelegate
- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)session
                                   options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *config = [[UISceneConfiguration alloc] initWithName:@"Default" sessionRole:session.role];
    config.delegateClass = [SceneDelegate class];
    return config;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        InstallLogger();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
