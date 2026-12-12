// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "system_handlers.h"

#include "../services/configuration_service.h"
#include "../utils/make_error.h"

namespace lyra {
namespace {

json handle_system_get_config(ConfigurationService &configuration_service, [[maybe_unused]] const json &p) {
    return ApiResponse::success(configuration_service.get_config_json());
}

json handle_system_set_config(ConfigurationService &configuration_service, const json &p) {
    auto res = configuration_service.update_config(p);
    if (!res) {
        return res.error();
    }
    return ApiResponse::success(*res);
}

} // namespace

void register_system_handlers(CommandRegistry &registry, ConfigurationService &configuration_service) {
    register_command(registry, "system.get_config", [&configuration_service](const json &p) {
        return handle_system_get_config(configuration_service, p);
    });
    register_command(registry, "system.set_config", [&configuration_service](const json &p) {
        return handle_system_set_config(configuration_service, p);
    });
}

} // namespace lyra
