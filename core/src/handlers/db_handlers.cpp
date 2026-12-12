// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "db_handlers.h"

#include <cstddef>
#include <optional>
#include <string>

#include "../services/database_maintenance_service.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "handler_helpers.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

json handle_db_stats(DatabaseMaintenanceService &db_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {}); err) {
        return *err;
    }
    auto res = db_service.get_stats();
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(DatabaseMaintenanceService::to_json(res.value()));
}

json handle_db_browse_table(DatabaseMaintenanceService &db_service, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"table", Type::String, true, StringFormat::SingleLineText},
                     {.key = "offset", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = handlers::kIntMax},
                     {.key = "limit",
                      .expected_type = Type::Integer,
                      .is_required = false,
                      .min_int = DatabaseMaintenanceService::MIN_BROWSE_LIMIT,
                      .max_int = DatabaseMaintenanceService::MAX_BROWSE_LIMIT},
                     {.key = "search", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true}});
        err) {
        return *err;
    }
    if (params.contains("offset") && params["offset"].is_null()) {
        return ApiResponse::error({ErrorType::InvalidValue, "Value of key 'offset' must be an integer, not null."});
    }
    if (params.contains("limit") && params["limit"].is_null()) {
        return ApiResponse::error({ErrorType::InvalidValue, "Value of key 'limit' must be an integer, not null."});
    }

    const std::string table = params["table"].get<std::string>();
    const int offset = JsonHelper::get_safe<int>(params, "offset", 0);
    const int limit = JsonHelper::get_safe<int>(
        params, "limit", DatabaseMaintenanceService::DEFAULT_BROWSE_LIMIT);

    std::optional<std::string> search;
    if (auto opt_s = JsonHelper::get_optional<std::string>(params, "search")) {
        const size_t start = opt_s->find_first_not_of(' ');
        if (start != std::string::npos) {
            const size_t end = opt_s->find_last_not_of(' ');
            search = opt_s->substr(start, end - start + 1);
        }
    }

    auto res = db_service.browse_table(table, offset, limit, search);
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(DatabaseMaintenanceService::to_json(res.value()));
}

json handle_db_checkpoint(DatabaseMaintenanceService &db_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {}); err) {
        return *err;
    }
    auto res = db_service.checkpoint();
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(DatabaseMaintenanceService::to_json(res.value()));
}

json handle_db_vacuum(DatabaseMaintenanceService &db_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {}); err) {
        return *err;
    }
    auto res = db_service.vacuum();
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(DatabaseMaintenanceService::to_json(res.value()));
}

json handle_db_integrity_check(DatabaseMaintenanceService &db_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {}); err) {
        return *err;
    }
    auto res = db_service.integrity_check();
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(DatabaseMaintenanceService::to_json(res.value()));
}

} // namespace

void register_db_handlers(CommandRegistry &registry, DatabaseMaintenanceService &db_service) {
    register_command(registry, "db.stats", [&db_service](const json &p) { return handle_db_stats(db_service, p); });
    register_command(registry, "db.browse_table", [&db_service](const json &p) { return handle_db_browse_table(db_service, p); });
    register_command(registry, "db.checkpoint", [&db_service](const json &p) { return handle_db_checkpoint(db_service, p); });
    register_command(registry, "db.vacuum", [&db_service](const json &p) { return handle_db_vacuum(db_service, p); });
    register_command(registry, "db.integrity_check", [&db_service](const json &p) { return handle_db_integrity_check(db_service, p); });
}

} // namespace lyra
