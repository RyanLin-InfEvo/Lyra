// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "work_handlers.h"

#include <cstdint>
#include <optional>
#include <string>

#include "../models/work.h"
#include "../services/repositories/i_work_repository.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "../utils/uuid_generator.h"
#include "handler_helpers.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

std::optional<json> validate_work_composition_years(const json &params) {
    const json *start_year = JsonHelper::find_value(params, "composition_start_year");
    const json *end_year = JsonHelper::find_value(params, "composition_end_year");
    if (start_year && start_year->is_number() && end_year && end_year->is_number()) {
        if (start_year->get<int>() > end_year->get<int>()) {
            return ApiResponse::error(
                {ErrorType::OutOfRange,
                 "composition_start_year cannot be greater than composition_end_year"});
        }
    }
    return std::nullopt;
}

template <typename T>
void populate_work_fields(T &dst, const json &params) {
    JsonHelper::assign_if_present(dst.title, params, "title");
    JsonHelper::assign_if_present(dst.composition_start_year, params, "composition_start_year");
    JsonHelper::assign_if_present(dst.composition_end_year, params, "composition_end_year");
    JsonHelper::assign_if_present(dst.composition_date_text, params, "composition_date_text");
    JsonHelper::assign_if_present(dst.iswc, params, "iswc");
    JsonHelper::assign_if_present(dst.musicbrainz_id, params, "musicbrainz_id");
}

json handle_create_work(IWorkRepository &work_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"title", Type::String, true, StringFormat::SingleLineText},
                                                    {"composition_start_year", Type::Year, false},
                                                    {"composition_end_year", Type::Year, false},
                                                    {"composition_date_text", Type::String, false, StringFormat::SingleLineText},
                                                    {"iswc", Type::String, false, StringFormat::SingleLineText},
                                                    {"musicbrainz_id", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    if (auto year_err = validate_work_composition_years(params))
        return *year_err;

    Work work;
    populate_work_fields(work, params);
    work.id = UuidGenerator::generate_v4();
    auto res = work_repo.insert(work);
    if (res) {
        json response;
        response["code"] = 201;
        response["data"] = work;
        response["message"] = "Create Work success.";
        return response;
    }
    if (res.error().find("Work not found") != std::string::npos ||
        res.error().find("Work ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::WorkNotFound, res.error()});
    }
    if (res.error().find("UNIQUE constraint failed: Work.iswc") != std::string::npos) {
        return ApiResponse::error({ErrorType::Conflict, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_work(IWorkRepository &work_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"id", Type::String, true, StringFormat::UUID}});
        err) return *err;

    auto res = work_repo.get(params["id"].get<std::string>());
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Work not found") != std::string::npos ||
        res.error().find("Work ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::WorkNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_update_work(IWorkRepository &work_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"id", Type::String, true, StringFormat::UUID},
                                                    {"title", Type::String, false, StringFormat::SingleLineText},
                                                    {"composition_start_year", Type::Year, false},
                                                    {"composition_end_year", Type::Year, false},
                                                    {"composition_date_text", Type::String, false, StringFormat::SingleLineText},
                                                    {"iswc", Type::String, false, StringFormat::SingleLineText},
                                                    {"musicbrainz_id", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    if (auto year_err = validate_work_composition_years(params))
        return *year_err;

    bool has_start = JsonHelper::has_value(params, "composition_start_year");
    if (bool has_end = JsonHelper::has_value(params, "composition_end_year");
        (has_start && !has_end) || (!has_start && has_end)) {
        auto get_res = work_repo.get(params["id"].get<std::string>());
        if (!get_res) {
            if (get_res.error().find("Work not found") != std::string::npos ||
                get_res.error().find("Work ID not found") != std::string::npos) {
                return ApiResponse::error({ErrorType::WorkNotFound, get_res.error()});
            }
            return ApiResponse::error({ErrorType::DatabaseError, get_res.error()});
        }
        const auto &existing_work = get_res.value();
        if (has_start && existing_work.composition_end_year.has_value()) {
            if (params["composition_start_year"].get<uint16_t>() > *existing_work.composition_end_year) {
                return ApiResponse::error(
                    {ErrorType::OutOfRange,
                     "composition_start_year cannot be greater than composition_end_year"});
            }
        }
        if (has_end && existing_work.composition_start_year.has_value()) {
            if (*existing_work.composition_start_year > params["composition_end_year"].get<uint16_t>()) {
                return ApiResponse::error(
                    {ErrorType::OutOfRange,
                     "composition_start_year cannot be greater than composition_end_year"});
            }
        }
    }

    WorkUpdate update_data;
    update_data.id = params["id"].get<std::string>();
    populate_work_fields(update_data, params);
    if (!update_data.has_updates()) {
        return ApiResponse::error({ErrorType::InvalidValue, "No fields provided to update."});
    }

    auto res = work_repo.update(update_data);
    if (res) {
        json response = ApiResponse::success({{"id", update_data.id}});
        response["message"] = "Update Work success.";
        return response;
    }
    if (res.error().find("Work not found") != std::string::npos ||
        res.error().find("Work ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::WorkNotFound, res.error()});
    }
    if (res.error().find("UNIQUE constraint failed: Work.iswc") != std::string::npos) {
        return ApiResponse::error({ErrorType::Conflict, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_list_works(IWorkRepository &work_repo, const json &params) {
    auto parse_res = handlers::parse_pagination(params);
    if (!parse_res) {
        return parse_res.error();
    }
    const auto &p = parse_res.value();
    auto res = work_repo.list(p.offset, p.limit, p.search);
    if (res) {
        return ApiResponse::success(res.value());
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_delete_work(IWorkRepository &work_repo, const json &params) {
    auto id_res = handlers::parse_delete_entity_id(params, "work_id");
    if (!id_res) return id_res.error();
    const std::string &target_id = *id_res;

    auto res = work_repo.delete_work(target_id);
    if (res) {
        json response = ApiResponse::success({{"id", target_id}});
        response["message"] = "Delete Work success.";
        return response;
    }
    if (res.error().find("Work not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::WorkNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_works_by_title(IWorkRepository &work_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"title", Type::String, true, StringFormat::SingleLineText}});
        err) return *err;

    auto res = work_repo.get_by_title(params["title"].get<std::string>());
    if (res) return ApiResponse::success(res.value());

    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

} // namespace

void register_work_handlers(CommandRegistry &registry, IWorkRepository &work_repo) {
    register_command(registry, "CreateWork", [&work_repo](const json &p) { return handle_create_work(work_repo, p); });
    register_command(registry, "UpdateWork", [&work_repo](const json &p) { return handle_update_work(work_repo, p); });
    register_command(registry, "GetWork", [&work_repo](const json &p) { return handle_get_work(work_repo, p); });
    register_command(registry, "ListWorks", [&work_repo](const json &p) { return handle_list_works(work_repo, p); });
    register_command(registry, "DeleteWork", [&work_repo](const json &p) { return handle_delete_work(work_repo, p); });
    register_command(registry, "GetWorksByTitle", [&work_repo](const json &p) { return handle_get_works_by_title(work_repo, p); });
}

} // namespace lyra
