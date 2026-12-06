// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include <condition_variable>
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
std::shared_mutex g_router_mutex;
std::unique_ptr<Router> g_router;

std::mutex g_callback_mutex;
std::condition_variable g_callback_cv;
EventCallbackSlot g_callback_slot;
size_t g_active_borrowed_dispatches = 0;
size_t g_active_owned_dispatches = 0;

thread_local int tl_in_borrowed_dispatch = 0;
thread_local int tl_in_owned_dispatch = 0;

void dispatch_registered_event(const std::string &json_event) {
    {
        LyraEventCallback borrowed_cb = nullptr;
        void *borrowed_ud = nullptr;
        {
            std::lock_guard<std::mutex> lock(g_callback_mutex);
            borrowed_cb = g_callback_slot.borrowed_cb;
            borrowed_ud = g_callback_slot.borrowed_ud;
            if (borrowed_cb != nullptr) {
                ++g_active_borrowed_dispatches;
            }
        }
        if (borrowed_cb != nullptr) {
            struct BorrowedDispatchGuard {
                ~BorrowedDispatchGuard() {
                    --tl_in_borrowed_dispatch;
                    std::lock_guard<std::mutex> lock(g_callback_mutex);
                    if (--g_active_borrowed_dispatches == 0) {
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
            owned_cb = g_callback_slot.owned_cb;
            owned_ud = g_callback_slot.owned_ud;
            if (owned_cb != nullptr) {
                ++g_active_owned_dispatches;
            }
        }
        if (owned_cb != nullptr) {
            struct OwnedDispatchGuard {
                ~OwnedDispatchGuard() {
                    --tl_in_owned_dispatch;
                    std::lock_guard<std::mutex> lock(g_callback_mutex);
                    if (--g_active_owned_dispatches == 0) {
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

// Caller must hold g_router_mutex (shared or unique) AND g_callback_mutex.
void update_router_event_callback_locked() {
    if (!g_router) {
        return;
    }
    const bool has_callback =
        (g_callback_slot.borrowed_cb != nullptr ||
         g_callback_slot.owned_cb != nullptr);
    if (has_callback) {
        g_router->set_event_callback(dispatch_registered_event);
    } else {
        g_router->set_event_callback(nullptr);
    }
}
// Caller must hold g_router_mutex (unique).
void clear_callbacks_and_drain_locked() {
    std::unique_lock<std::mutex> lock(g_callback_mutex);
    g_callback_slot = EventCallbackSlot{};
    update_router_event_callback_locked();
    if (tl_in_borrowed_dispatch == 0 && tl_in_owned_dispatch == 0) {
        g_callback_cv.wait(lock, [] {
            return g_active_borrowed_dispatches == 0 &&
                   g_active_owned_dispatches == 0;
        });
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

        std::unique_lock<std::shared_mutex> router_lock(g_router_mutex);
        if (g_router) {
            // Re-initialization without prior lyra_deinit() (e.g. Flutter Hot
            // Restart): detach and drain any stale callbacks before destroying
            // the previous Router/AudioEngine so teardown events cannot invoke
            // a deleted host callback.
            clear_callbacks_and_drain_locked();
            g_router.reset();
        }
        std::string db_path = std::string(storage_root) + "/lyra.db";
        g_router = std::make_unique<Router>(db_path);
        {
            std::lock_guard<std::mutex> lock(g_callback_mutex);
            update_router_event_callback_locked();
        }
        return 0;

    } catch (const std::exception &e) {
        return -1;
    }
}

int lyra_deinit(void) {
    try {
        std::unique_lock<std::shared_mutex> router_lock(g_router_mutex);
        clear_callbacks_and_drain_locked();
        g_router.reset();
        shutdown_local_audio_context();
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
                if (depth > MAX_JSON_DEPTH) {
                    throw std::runtime_error(
                        "JSON exceeds maximum nesting depth (64)");
                }
                return true;
            });

        std::shared_lock<std::shared_mutex> router_lock(g_router_mutex);
        if (!g_router) {
            throw std::runtime_error(
                "Lyra not initialized. Call lyra_init first.");
        }

        json response = g_router->route(request);

        // Convert JSON object to string
        std::string response_str = response.dump();

        // Return response string
        return strdup(response_str.c_str());

    } catch (const std::exception &e) {

        json error_res;
        error_res["code"] = 400;
        error_res["error"]["type"] = "InvalidCommandFormat";
        error_res["error"]["message"] = e.what();
        return strdup(error_res.dump().c_str());
    } catch (...) {
        json error_res;
        error_res["code"] = 500;
        error_res["error"]["type"] = "DatabaseError";
        error_res["error"]["message"] =
            "UNKNOWN_FATAL_ERROR: An unknown error bypassed all exception "
            "handlers.";
        return strdup(error_res.dump().c_str());
    }
}

// Free memory
void lyra_free_string(char *str) {
    if (str != nullptr) {
        free(str);
    }
}

void lyra_register_event_callback(LyraEventCallback callback, void *user_data) {
    std::shared_lock<std::shared_mutex> router_lock(g_router_mutex);
    std::unique_lock<std::mutex> lock(g_callback_mutex);
    const bool replacing_active =
        (g_callback_slot.borrowed_cb != nullptr &&
         (g_callback_slot.borrowed_cb != callback ||
          g_callback_slot.borrowed_ud != user_data));
    if (replacing_active && tl_in_borrowed_dispatch == 0) {
        g_callback_slot.borrowed_cb = nullptr;
        g_callback_slot.borrowed_ud = nullptr;
        g_callback_cv.wait(
            lock, [] { return g_active_borrowed_dispatches == 0; });
    }
    g_callback_slot.borrowed_cb = callback;
    g_callback_slot.borrowed_ud = user_data;
    update_router_event_callback_locked();
}

void lyra_register_owned_event_callback(LyraOwnedEventCallback callback,
                                        void *user_data) {
    std::shared_lock<std::shared_mutex> router_lock(g_router_mutex);
    std::unique_lock<std::mutex> lock(g_callback_mutex);
    const bool replacing_active =
        (g_callback_slot.owned_cb != nullptr &&
         (g_callback_slot.owned_cb != callback ||
          g_callback_slot.owned_ud != user_data));
    if (replacing_active && tl_in_owned_dispatch == 0) {
        g_callback_slot.owned_cb = nullptr;
        g_callback_slot.owned_ud = nullptr;
        g_callback_cv.wait(
            lock, [] { return g_active_owned_dispatches == 0; });
    }
    g_callback_slot.owned_cb = callback;
    g_callback_slot.owned_ud = user_data;
    update_router_event_callback_locked();
}
