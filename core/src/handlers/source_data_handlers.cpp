// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "source_data_handlers.h"

#include <string>
#include <tl/expected.hpp>
#include <utility>

#include "../models/source_data.h"
#include "../services/repositories/i_source_data_repository.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "../utils/uuid_generator.h"
#include "handler_helpers.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

json handle_source_data_get_by_asset(ISourceDataRepository &source_data_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"file_hash", Type::String, true, StringFormat::SingleLineText}});
        err) return *err;

    auto trimmed_hash = handlers::trim_required_string(params["file_hash"].get_ref<const std::string &>(), "file_hash");
    if (!trimmed_hash) return trimmed_hash.error();

    auto res = source_data_repo.get_by_asset(*trimmed_hash);
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Asset not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AssetNotFound, res.error()});
    }
    if (res.error().find("SourceData not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::NotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_source_data_create(ISourceDataRepository &source_data_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params,
            {{"file_hash", Type::String, true, StringFormat::SingleLineText},
             {.key = "source_type", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
             {.key = "original_path", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
             {.key = "note", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::MultilineText, .allow_empty = true}});
        err) return *err;

    auto trimmed_hash = handlers::trim_required_string(params["file_hash"].get_ref<const std::string &>(), "file_hash");
    if (!trimmed_hash) return trimmed_hash.error();

    SourceData source_data;
    source_data.id = UuidGenerator::generate_v4();
    source_data.file_hash = std::move(*trimmed_hash);
    source_data.source_type = JsonHelper::get_safe<std::string>(params, "source_type", "");
    source_data.original_path = JsonHelper::get_safe<std::string>(params, "original_path", "");
    source_data.note = JsonHelper::get_safe<std::string>(params, "note", "");

    tl::expected<SourceData, std::string> res;
    if (auto insert_res = source_data_repo.insert(source_data); !insert_res) {
        res = tl::unexpected(insert_res.error());
    } else {
        res = source_data_repo.get(source_data.id);
    }

    if (res) {
        json response;
        response["code"] = 201;
        response["data"] = *res;
        response["message"] = "Create SourceData success.";
        return response;
    }
    if (res.error().find("Asset not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AssetNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

} // namespace

void register_source_data_handlers(CommandRegistry &registry, ISourceDataRepository &source_data_repo) {
    register_command(registry, "source_data.get_by_asset", [&source_data_repo](const json &p) {
        return handle_source_data_get_by_asset(source_data_repo, p);
    });
    register_command(registry, "source_data.create", [&source_data_repo](const json &p) {
        return handle_source_data_create(source_data_repo, p);
    });
}

} // namespace lyra
