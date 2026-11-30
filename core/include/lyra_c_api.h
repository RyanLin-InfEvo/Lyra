/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#ifndef LYRA_C_API_H
#define LYRA_C_API_H

// Make this header file visible to C++
#ifdef __cplusplus
extern "C" {
#endif

// Initialize database
__attribute__((visibility("default"))) int lyra_init(const char *storage_root);

// Deinitialize Lyra core, tearing down router and releasing subsystem resources
__attribute__((visibility("default"))) int lyra_deinit(void);

// Dispatch JSON request to Lyra, return JSON response
__attribute__((visibility("default"))) char *
lyra_dispatch(const char *json_request);

// Clean up string in memory
__attribute__((visibility("default"))) void lyra_free_string(char *str);

// Event callback function type (borrowed pointer valid only during synchronous callback)
typedef void (*LyraEventCallback)(const char *json_event, void *user_data);

// Owned event callback function type for asynchronous FFI listeners (e.g. Dart NativeCallable.listener).
// Ownership of the heap-allocated json_event string transfers to the callback,
// which MUST release it via lyra_free_string().
typedef void (*LyraOwnedEventCallback)(char *json_event, void *user_data);

// Register event callback for synchronous push notifications
__attribute__((visibility("default"))) void
lyra_register_event_callback(LyraEventCallback callback, void *user_data);

// Register owned-string event callback for asynchronous push notifications
__attribute__((visibility("default"))) void
lyra_register_owned_event_callback(LyraOwnedEventCallback callback,
                                   void *user_data);

#ifdef __cplusplus
}
#endif

#endif // LYRA_C_API_H
