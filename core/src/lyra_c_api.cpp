// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include <condition_variable>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fmt/core.h>
#include <memory>
#include <mutex>
#include <nlohmann/json.hpp>
#include <shared_mutex>
#include <string>

#include "lyra_c_api.h"
#include "router.h"
#include "services/audio_sinks/audio_sink_factory.h"
#include "services/database_context.h"

using json = nlohmann::json;
using namespace lyra;

namespace {
struct EventCallbackSlot {
    LyraEventCallback borrowed_cb{nullptr};
    void *borrowed_ud{nullptr};
    LyraOwnedEventCallback owned_cb{nullptr};
    void *owned_ud{nullptr};
};

// Lock order (strict DAG to prevent deadlocks):
//   g_router_mutex -> g_callback_mutex -> AudioEngine::m_mutex
// Note: g_router_mutex is NEVER held across router->route(), event callbacks,
// g_callback_cv.wait(), or Router destruction.
std::shared_mutex g_router_mutex;
std::shared_ptr<Router> g_router;

std::mutex g_callback_mutex;
std::condition_variable g_callback_cv;
EventCallbackSlot g_callback_slot;
size_t g_active_borrowed_dispatches = 0;
size_t g_active_owned_dispatches = 0;
size_t g_drain_waiters = 0;

bool g_borrowed_draining = false;
bool g_owned_draining = false;
bool g_clear_draining = false;
uint64_t g_clear_epoch = 0;
thread_local int tl_in_borrowed_dispatch = 0;
thread_local int tl_in_owned_dispatch = 0;

constexpr char kFallbackErrorJson[] =
    R"({"code":500,"error":{"type":"InternalError","message":"Fatal error while serializing error response."}})";

char *serialize_error_response(int code, const char *type,
                               const char *message) noexcept {
    try {
        json error_res;
        error_res["code"] = code;
        error_res["error"]["type"] = type;
        error_res["error"]["message"] = message ? message : "";
        std::string dumped =
            error_res.dump(-1, ' ', false, json::error_handler_t::replace);
        char *res = strdup(dumped.c_str());
        if (res != nullptr) {
            return res;
        }
    } catch (...) {
    }
    return const_cast<char *>(kFallbackErrorJson);
}

struct DrainWaiterGuard {
    DrainWaiterGuard() { ++g_drain_waiters; }
    ~DrainWaiterGuard() { --g_drain_waiters; }
};

struct DrainFlagGuard {
    bool &flag;
    bool owned;
    DrainFlagGuard(bool &target, bool acquire) : flag(target), owned(acquire) {
        if (owned) {
            flag = true;
        }
    }
    ~DrainFlagGuard() {
        if (owned) {
            flag = false;
            g_callback_cv.notify_all();
        }
    }
};

void dispatch_registered_event(const std::string &json_event) {
    {
        LyraEventCallback borrowed_cb = nullptr;
        void *borrowed_ud = nullptr;
        {
            std::lock_guard<std::mutex> lock(g_callback_mutex);
            if (!g_clear_draining && !g_borrowed_draining && g_callback_slot.borrowed_cb != nullptr) {
                borrowed_cb = g_callback_slot.borrowed_cb;
                borrowed_ud = g_callback_slot.borrowed_ud;
                ++g_active_borrowed_dispatches;
            }
        }
        if (borrowed_cb != nullptr) {
            struct BorrowedDispatchGuard {
                ~BorrowedDispatchGuard() {
                    --tl_in_borrowed_dispatch;
                    std::lock_guard<std::mutex> lock(g_callback_mutex);
                    --g_active_borrowed_dispatches;
                    if (g_drain_waiters > 0) {
                        g_callback_cv.notify_all();
                    }
                }
            };
            ++tl_in_borrowed_dispatch;
            BorrowedDispatchGuard guard;
            borrowed_cb(json_event.c_str(), borrowed_ud);
        }
    }

    {
        LyraOwnedEventCallback owned_cb = nullptr;
        void *owned_ud = nullptr;
        {
            std::lock_guard<std::mutex> lock(g_callback_mutex);
            if (!g_clear_draining && !g_owned_draining && g_callback_slot.owned_cb != nullptr) {
                owned_cb = g_callback_slot.owned_cb;
                owned_ud = g_callback_slot.owned_ud;
                ++g_active_owned_dispatches;
            }
        }
        if (owned_cb != nullptr) {
            struct OwnedDispatchGuard {
                ~OwnedDispatchGuard() {
                    --tl_in_owned_dispatch;
                    std::lock_guard<std::mutex> lock(g_callback_mutex);
                    --g_active_owned_dispatches;
                    if (g_drain_waiters > 0) {
                        g_callback_cv.notify_all();
                    }
                }
            };
            ++tl_in_owned_dispatch;
            OwnedDispatchGuard guard;
            char *copy = strdup(json_event.c_str());
            if (copy != nullptr) {
                owned_cb(copy, owned_ud);
            }
        }
    }
}

// Caller must hold g_callback_mutex and guarantee `router` stays alive for the
// duration of this call (either via g_router_mutex or a local shared_ptr).
void update_router_event_callback_locked(Router *router) {
    if (!router) {
        return;
    }
    const bool has_callback =
        (g_callback_slot.borrowed_cb != nullptr ||
         g_callback_slot.owned_cb != nullptr);
    if (has_callback) {
        router->set_event_callback(dispatch_registered_event);
    } else {
        router->set_event_callback(nullptr);
    }
}

// Caller must NOT hold g_router_mutex (avoids deadlock if an in-flight callback
// invokes lyra_dispatch or lyra_register_* while we drain).
void clear_callbacks_and_drain(Router *router) {
    std::unique_lock<std::mutex> lock(g_callback_mutex);
    const size_t self_borrowed =
        tl_in_borrowed_dispatch > 0
            ? static_cast<size_t>(tl_in_borrowed_dispatch)
            : 0;
    const size_t self_owned =
        tl_in_owned_dispatch > 0 ? static_cast<size_t>(tl_in_owned_dispatch)
                                 : 0;
    const bool in_any_dispatch = (self_borrowed > 0 || self_owned > 0);
    DrainWaiterGuard waiter_guard;
    g_callback_cv.wait(lock, [self_borrowed, self_owned, in_any_dispatch] {
        if (g_clear_draining && in_any_dispatch) {
            return true;
        }
        const bool borrowed_busy = (self_borrowed == 0 && g_borrowed_draining);
        const bool owned_busy = (self_owned == 0 && g_owned_draining);
        const bool clear_busy = (!in_any_dispatch && g_clear_draining);
        return !borrowed_busy && !owned_busy && !clear_busy;
    });
    const bool acquired_clear = !g_clear_draining;
    DrainFlagGuard clear_guard(g_clear_draining, acquired_clear);
    DrainFlagGuard borrowed_guard(g_borrowed_draining, !g_borrowed_draining);
    DrainFlagGuard owned_guard(g_owned_draining, !g_owned_draining);
    ++g_clear_epoch;
    g_callback_slot = EventCallbackSlot{};
    update_router_event_callback_locked(router);
    if (acquired_clear && g_drain_waiters > 1) {
        g_callback_cv.notify_all();
    }
    g_callback_cv.wait(lock, [self_borrowed, self_owned] {
        return g_active_borrowed_dispatches <= self_borrowed &&
               g_active_owned_dispatches <= self_owned;
    });
}

template <typename CallbackFn>
void register_callback_slot(CallbackFn &slot_cb, void *&slot_ud,
                            size_t &active_dispatches, bool &slot_draining,
                            int tl_in_dispatch, CallbackFn callback,
                            void *user_data) {
    try {
        {
            std::unique_lock<std::mutex> lock(g_callback_mutex);
            const size_t self_dispatches =
                tl_in_dispatch > 0 ? static_cast<size_t>(tl_in_dispatch) : 0;
            const bool in_any_dispatch =
                (tl_in_borrowed_dispatch > 0 || tl_in_owned_dispatch > 0);
            DrainWaiterGuard waiter_guard;
            if (self_dispatches == 0 && !(g_clear_draining && in_any_dispatch)) {
                g_callback_cv.wait(lock, [&slot_draining, in_any_dispatch] {
                    return !slot_draining ||
                           (g_clear_draining && in_any_dispatch);
                });
            }
            if (slot_draining) {
                // Avoid deadlocking against an active same-slot drainer or a
                // dual-slot init/deinit teardown waiting for this callback
                // thread to unwind, while still draining other threads' calls.
                g_callback_cv.wait(lock, [&active_dispatches, self_dispatches] {
                    return active_dispatches <= self_dispatches;
                });
                return;
            }

            const bool same_active_registration =
                (slot_cb != nullptr && slot_cb == callback &&
                 slot_ud == user_data);
            const bool needs_drain =
                !same_active_registration &&
                (slot_cb != nullptr || active_dispatches > self_dispatches);
            if (needs_drain) {
                const uint64_t expected_clear_epoch = g_clear_epoch;
                DrainFlagGuard drain_guard(slot_draining, true);
                slot_cb = nullptr;
                slot_ud = nullptr;
                g_callback_cv.wait(lock, [&active_dispatches, self_dispatches] {
                    return active_dispatches <= self_dispatches;
                });
                if (g_clear_epoch == expected_clear_epoch) {
                    slot_cb = callback;
                    slot_ud = user_data;
                }
            } else {
                slot_cb = callback;
                slot_ud = user_data;
            }
        }
        {
            std::shared_lock<std::shared_mutex> router_lock(g_router_mutex);
            std::lock_guard<std::mutex> lock(g_callback_mutex);
            update_router_event_callback_locked(g_router.get());
        }
    } catch (...) {
    }
}
} // namespace

// Lyra core initialization
int lyra_init(const char *storage_root) {
    try {
        if (storage_root == nullptr) {
            throw std::invalid_argument("storage_root is null");
        }

        // Security: Limit storage_root length to prevent DoS or path overflow
        const size_t MAX_PATH_LENGTH = 4096;
        if (strnlen(storage_root, MAX_PATH_LENGTH + 1) > MAX_PATH_LENGTH) {
            throw std::length_error(
                "storage_root exceeds maximum length (4096)");
        }

        std::shared_ptr<Router> old_router;
        {
            std::unique_lock<std::shared_mutex> router_lock(g_router_mutex);
            old_router = std::move(g_router);
        }
        if (old_router) {
            // Re-initialization without prior lyra_deinit() (e.g. Flutter Hot
            // Restart): detach and drain any stale callbacks before destroying
            // the previous Router/AudioEngine so teardown events cannot invoke
            // a deleted host callback.
            clear_callbacks_and_drain(old_router.get());
            old_router.reset();
            SqliteDatabaseContext::invalidate_all_connections();
        }

        std::string db_path = std::string(storage_root) + "/lyra.db";
        auto new_router = std::make_shared<Router>(db_path);
        std::shared_ptr<Router> displaced_router;
        {
            std::unique_lock<std::shared_mutex> router_lock(g_router_mutex);
            std::lock_guard<std::mutex> lock(g_callback_mutex);
            displaced_router = std::move(g_router);
            g_router = std::move(new_router);
            update_router_event_callback_locked(g_router.get());
        }
        if (displaced_router) {
            displaced_router->set_event_callback(nullptr);
            displaced_router.reset();
        }
        return 0;

    } catch (const std::exception &) {
        return -1;
    } catch (...) {
        return -1;
    }
}

int lyra_deinit(void) {
    try {
        std::shared_ptr<Router> old_router;
        {
            std::unique_lock<std::shared_mutex> router_lock(g_router_mutex);
            old_router = std::move(g_router);
        }
        clear_callbacks_and_drain(old_router.get());
        old_router.reset();
        shutdown_local_audio_context();
        SqliteDatabaseContext::invalidate_all_connections();
        return 0;
    } catch (...) {
        return -1;
    }
}

char *lyra_dispatch(const char *json_request) {
    try {
        if (json_request == nullptr) {
            throw std::invalid_argument("JSON request is null");
        }

        // Security: Limit JSON length to prevent DoS (10MB)
        const size_t MAX_JSON_LENGTH = 10 * 1024 * 1024;
        if (strnlen(json_request, MAX_JSON_LENGTH + 1) > MAX_JSON_LENGTH) {
            throw std::runtime_error(
                "JSON request exceeds maximum length (10MB)");
        }

        // Security: Limit JSON depth to prevent stack overflow (max 64 levels)
        const int MAX_JSON_DEPTH = 64;
        json request = json::parse(
            json_request,
            [](int depth, json::parse_event_t event, json &parsed) {
                (void)event;
                (void)parsed;
                if (depth > MAX_JSON_DEPTH) {
                    throw std::runtime_error(
                        "JSON exceeds maximum nesting depth (64)");
                }
                return true;
            });

        std::shared_ptr<Router> router;
        {
            std::shared_lock<std::shared_mutex> router_lock(g_router_mutex);
            router = g_router;
        }
        if (!router) {
            throw std::runtime_error(
                "Lyra not initialized. Call lyra_init first.");
        }

        json response = router->route(request);

        // Convert JSON object to string safely (replace any invalid UTF-8 bytes)
        std::string response_str =
            response.dump(-1, ' ', false, json::error_handler_t::replace);

        char *result = strdup(response_str.c_str());
        if (result == nullptr) {
            return const_cast<char *>(kFallbackErrorJson);
        }
        return result;

    } catch (const std::exception &e) {
        return serialize_error_response(400, "InvalidCommandFormat", e.what());
    } catch (...) {
        return serialize_error_response(
            500, "DatabaseError",
            "UNKNOWN_FATAL_ERROR: An unknown error bypassed all exception "
            "handlers.");
    }
}

// Free memory
void lyra_free_string(char *str) {
    try {
        if (str != nullptr && str != kFallbackErrorJson) {
            free(str);
        }
    } catch (...) {
    }
}

void lyra_register_event_callback(LyraEventCallback callback, void *user_data) {
    register_callback_slot(g_callback_slot.borrowed_cb,
                           g_callback_slot.borrowed_ud,
                           g_active_borrowed_dispatches, g_borrowed_draining,
                           tl_in_borrowed_dispatch, callback, user_data);
}

void lyra_register_owned_event_callback(LyraOwnedEventCallback callback,
                                        void *user_data) {
    register_callback_slot(g_callback_slot.owned_cb, g_callback_slot.owned_ud,
                           g_active_owned_dispatches, g_owned_draining,
                           tl_in_owned_dispatch, callback, user_data);
}
