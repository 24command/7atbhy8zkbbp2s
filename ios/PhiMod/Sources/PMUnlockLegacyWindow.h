#pragma once
#import <UIKit/UIKit.h>
#import "PMSongInterruption.h"

// Only after the foreground scene lookup found no key window. 4.0.4 can
// use UnityAppController without a UIWindowScene; never take an arbitrary window.
static inline UIWindow *PMUnlockLegacyUnityWindow(void) {
    if (!NSThread.isMainThread || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return nil;
    UIWindow *game = PMGameplayUnityView().window;
    if (!game || game.windowScene || !game.isKeyWindow || game.hidden || game.windowLevel != UIWindowLevelNormal ||
        !game.rootViewController || game.rootViewController.presentedViewController) return nil;
    return game;
}
