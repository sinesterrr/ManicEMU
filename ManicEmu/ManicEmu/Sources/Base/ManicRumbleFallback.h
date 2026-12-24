//
//  ManicRumbleFallback.h
//  ManicEmu
//
//  Personal fork: Force iPhone rumble for controllers that advertise haptics
//  without vibration motors (e.g. GameSir X5 Lite).
//
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

#import <Foundation/Foundation.h>

/// While enabled, controller haptic engine creation is redirected to the
/// iPhone's built-in Taptic Engine and supported localities are widened so
/// native cores (SDL/Vita3K) actually request and play the rumble on the phone.
/// Libretro cores already use CoreHaptics on the phone through manic_joypad.m.
void manic_set_force_phone_rumble(BOOL enabled);
BOOL manic_force_phone_rumble(void);
