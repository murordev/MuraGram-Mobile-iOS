#import <UIKit/UIKit.h>
#import "MGAppDelegate.h"

static void MGGlobalUncaughtExceptionHandler(NSException *exception) {
    NSLog(@"[CRASH] Uncaught Exception: %@, reason: %@, callStack:\n%@",
          exception.name, exception.reason, exception.callStackSymbols);
}

int main(int argc, char *argv[]) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSSetUncaughtExceptionHandler(&MGGlobalUncaughtExceptionHandler);
    int status = UIApplicationMain(argc, argv, nil, NSStringFromClass([MGAppDelegate class]));
    [pool release];
    return status;
}
