// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "cas_handlers.h"

#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "../services/cas_maintenance_service.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "../utils/utf8_helper.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

json handle_cas_stats(CasMaintenanceService &cas_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {}); err) {
        return *err;
    }
    auto res = cas_service.get_stats();
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(CasMaintenanceService::to_json(res.value()));
}

json handle_cas_verify_all(CasMaintenanceService &cas_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {}); err) {
        return *err;
    }
    auto res = cas_service.verify_all();
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(CasMaintenanceService::to_json(res.value()));
}

json handle_cas_prune_orphans(CasMaintenanceService &cas_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"dry_run", Type::Boolean, false},
                                                    {"file_hashes", Type::Array, false}});
        err) {
        return *err;
    }
    if (params.contains("dry_run") && params["dry_run"].is_null()) {
        return ApiResponse::error({ErrorType::InvalidValue, "Value of key 'dry_run' must be a boolean, not null."});
    }
    if (params.contains("file_hashes") && params["file_hashes"].is_null()) {
        return ApiResponse::error({ErrorType::InvalidValue, "Value of key 'file_hashes' must be an array, not null."});
    }

    const bool dry_run = JsonHelper::get_safe<bool>(params, "dry_run", false);

    std::optional<std::vector<std::string>> file_hashes;
    if (const json *hashes_val = JsonHelper::find_value(params, "file_hashes")) {
        std::vector<std::string> parsed_hashes;
        parsed_hashes.reserve(hashes_val->size());
        for (const auto &elem : *hashes_val) {
            if (!elem.is_string()) {
                return ApiResponse::error({ErrorType::InvalidValue,
                                           "All elements in 'file_hashes' must be non-empty strings."});
            }
            const std::string &h = elem.get_ref<const std::string &>();
            if (h.empty() || !utils::is_valid_utf8(h) || utils::contains_control_chars(h, false)) {
                return ApiResponse::error({ErrorType::InvalidValue,
                                           "All elements in 'file_hashes' must be non-empty valid single-line strings."});
            }
            parsed_hashes.push_back(h);
        }
        file_hashes = std::move(parsed_hashes);
    }

    auto res = cas_service.prune_orphans(dry_run, file_hashes);
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(CasMaintenanceService::to_json(res.value()));
}

json handle_cas_clear_waveforms(CasMaintenanceService &cas_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {}); err) {
        return *err;
    }
    auto res = cas_service.clear_waveforms();
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(CasMaintenanceService::to_json(res.value()));
}

} // namespace

void register_cas_handlers(CommandRegistry &registry, CasMaintenanceService &cas_service) {
    register_command(registry, "cas.stats", [&cas_service](const json &p) { return handle_cas_stats(cas_service, p); });
    register_command(registry, "cas.verify_all", [&cas_service](const json &p) { return handle_cas_verify_all(cas_service, p); });
    register_command(registry, "cas.prune_orphans", [&cas_service](const json &p) { return handle_cas_prune_orphans(cas_service, p); });
    register_command(registry, "cas.clear_waveforms", [&cas_service](const json &p) { return handle_cas_clear_waveforms(cas_service, p); });
}

} // namespace lyra
