//
//  ManicRumbleFallback.m
//  ManicEmu
//
//  Personal fork: Force iPhone rumble for controllers that advertise haptics
//  without vibration motors (e.g. GameSir X5 Lite).
//
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

#import "ManicRumbleFallback.h"
#import <TargetConditionals.h>

#if TARGET_OS_IOS

#import <CoreHaptics/CoreHaptics.h>
#import <GameController/GameController.h>
#import <objc/runtime.h>
#import <stdatomic.h>

static _Atomic(BOOL) gForcePhoneRumble;
static IMP gOriginalCreateEngine;
static IMP gOriginalSupportedLocalities;
static BOOL gInstalled;

typedef CHHapticEngine *(*ManicCreateEngineFn)(id, SEL, GCHapticsLocality);
typedef NSSet *(*ManicSupportedLocalitiesFn)(id, SEL);

static CHHapticEngine *dm_phone_haptic_engine(void) {
    NSError *error = nil;
    CHHapticEngine *engine = [[CHHapticEngine alloc] initAndReturnError:&error];
    if (error) return nil;
    return engine;
}

/// Swizzled -[GCDeviceHaptics createEngineWithLocality:]: return an iPhone Taptic
/// Engine instead of the controller engine while Force iPhone rumble is enabled.
/// SDL (used by the Vita3K core) calls this for LeftHandle/RightHandle and then
/// starts a continuous haptic pattern on the returned engine, so the phone vibrates.
static CHHapticEngine *dm_force_phone_createEngine_withLocality(id self, SEL _cmd, GCHapticsLocality locality) {
    if (atomic_load_explicit(&gForcePhoneRumble, memory_order_relaxed)) {
        return dm_phone_haptic_engine();
    }
    ManicCreateEngineFn original = (ManicCreateEngineFn)gOriginalCreateEngine;
    return original ? original(self, _cmd, locality) : nil;
}

/// Swizzled -[GCDeviceHaptics supportedLocalities]: report Handles/Triggers/Default
/// while forcing phone rumble so SDL sets its rumble capability and creates engines.
static NSSet *dm_force_phone_supportedLocalities(id self, SEL _cmd) {
    ManicSupportedLocalitiesFn original = (ManicSupportedLocalitiesFn)gOriginalSupportedLocalities;
    NSSet *base = original ? original(self, _cmd) : nil;
    if (!atomic_load_explicit(&gForcePhoneRumble, memory_order_relaxed)) {
        return base ?: [NSSet set];
    }
    NSMutableSet *localities = [NSMutableSet setWithSet:base ?: [NSSet set]];
    [localities addObject:GCHapticsLocalityDefault];
    [localities addObject:GCHapticsLocalityHandles];
    [localities addObject:GCHapticsLocalityTriggers];
    return [localities copy];
}

static void dm_install_rumble_swizzles(void) {
    if (gInstalled) return;
    Class hapticsClass = NSClassFromString(@"GCDeviceHaptics");
    if (!hapticsClass) return;
    Method createMethod = class_getInstanceMethod(hapticsClass, sel_registerName("createEngineWithLocality:"));
    Method localitiesMethod = class_getInstanceMethod(hapticsClass, sel_registerName("supportedLocalities"));
    if (!createMethod || !localitiesMethod) return;
    gOriginalCreateEngine = method_setImplementation(createMethod, (IMP)dm_force_phone_createEngine_withLocality);
    gOriginalSupportedLocalities = method_setImplementation(localitiesMethod, (IMP)dm_force_phone_supportedLocalities);
    gInstalled = YES;
}

void manic_set_force_phone_rumble(BOOL enabled) {
    if (enabled) dm_install_rumble_swizzles();
    atomic_store_explicit(&gForcePhoneRumble, enabled ? YES : NO, memory_order_relaxed);
}

BOOL manic_force_phone_rumble(void) {
    return atomic_load_explicit(&gForcePhoneRumble, memory_order_relaxed) ? YES : NO;
}

#else

void manic_set_force_phone_rumble(BOOL enabled) {
    (void)enabled;
}

BOOL manic_force_phone_rumble(void) {
    return NO;
}

#endif
