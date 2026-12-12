// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "tag_handlers.h"

#include <optional>
#include <string>
#include <tl/expected.hpp>
#include <utility>

#include "../models/tag.h"
#include "../services/repositories/i_tag_repository.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "../utils/uuid_generator.h"
#include "handler_helpers.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

tl::expected<std::optional<std::string>, json> parse_optional_tag_entity_type(const json &params) {
    auto opt_type = JsonHelper::get_optional<std::string>(params, "entity_type");
    if (opt_type.has_value()) {
        if (*opt_type != "track" && *opt_type != "album" && *opt_type != "artist" &&
            *opt_type != "work" && *opt_type != "playlist") {
            return tl::unexpected(ApiResponse::error({ErrorType::InvalidValue, "Invalid entity_type: " + *opt_type}));
        }
    }
    return opt_type;
}

json handle_tag_list(ITagRepository &tag_repo, const json &params) {
    auto parse_res = handlers::parse_pagination(params);
    if (!parse_res) {
        return parse_res.error();
    }
    if (auto cat_err = JsonValidator::validate(params, {{"category", Type::String, false, StringFormat::SingleLineText}});
        cat_err) {
        return *cat_err;
    }

    std::optional<std::string> category = std::nullopt;
    if (auto opt_cat = JsonHelper::get_optional<std::string>(params, "category")) {
        auto trimmed = handlers::trim_required_string(*opt_cat, "category");
        if (!trimmed) return trimmed.error();
        category = std::move(*trimmed);
    }

    const auto &p = parse_res.value();
    auto res = tag_repo.list(p.offset, p.limit, p.search, category);
    if (res) {
        return ApiResponse::success(res.value());
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_tag_create(ITagRepository &tag_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"name", Type::String, true, StringFormat::SingleLineText},
                                                    {"category", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    auto trimmed_name = handlers::trim_required_string(params["name"].get_ref<const std::string &>(), "name");
    if (!trimmed_name) return trimmed_name.error();

    Tag tag;
    tag.id = UuidGenerator::generate_v4();
    tag.name = std::move(*trimmed_name);
    if (auto opt_cat = JsonHelper::get_optional<std::string>(params, "category")) {
        auto trimmed_cat = handlers::trim_required_string(*opt_cat, "category");
        if (!trimmed_cat) return trimmed_cat.error();
        tag.category = std::move(*trimmed_cat);
    } else {
        tag.category = "general";
    }

    auto res = tag_repo.insert(tag);
    if (res) {
        if (auto created = tag_repo.get(tag.id); created) {
            tag = *created;
        }
        json response;
        response["code"] = 201;
        response["data"] = tag;
        response["message"] = "Create Tag success.";
        return response;
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_tag_update(ITagRepository &tag_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"id", Type::String, true, StringFormat::UUID},
                                                    {"name", Type::String, false, StringFormat::SingleLineText},
                                                    {"category", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    if (params.contains("name") && params["name"].is_null()) {
        return ApiResponse::error({ErrorType::InvalidValue, "Value of key 'name' must be a string, not null."});
    }
    if (params.contains("category") && params["category"].is_null()) {
        return ApiResponse::error({ErrorType::InvalidValue, "Value of key 'category' must be a string, not null."});
    }

    TagUpdate update_data;
    update_data.id = params["id"].get<std::string>();

    if (auto opt_name = JsonHelper::get_optional<std::string>(params, "name")) {
        auto trimmed_name = handlers::trim_required_string(*opt_name, "name");
        if (!trimmed_name) return trimmed_name.error();
        update_data.name = std::move(*trimmed_name);
    }

    if (auto opt_cat = JsonHelper::get_optional<std::string>(params, "category")) {
        auto trimmed_cat = handlers::trim_required_string(*opt_cat, "category");
        if (!trimmed_cat) return trimmed_cat.error();
        update_data.category = std::move(*trimmed_cat);
    }

    if (!update_data.has_updates()) {
        return ApiResponse::error({ErrorType::InvalidValue, "At least one of 'name' or 'category' must be provided."});
    }

    tl::expected<Tag, std::string> res;
    if (auto update_res = tag_repo.update(update_data); !update_res) {
        res = tl::unexpected(update_res.error());
    } else {
        res = tag_repo.get(update_data.id);
    }

    if (res) {
        json response = ApiResponse::success(res.value());
        response["message"] = "Update Tag success.";
        return response;
    }
    if (res.error().find("Tag ID not found") != std::string::npos ||
        res.error().find("Tag not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::TagNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_tag_delete(ITagRepository &tag_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"id", Type::String, true, StringFormat::UUID}});
        err) return *err;

    std::string id = params["id"].get<std::string>();
    auto res = tag_repo.delete_tag(id);
    if (res) {
        json response = ApiResponse::success({{"id", id}});
        response["message"] = "Delete Tag success.";
        return response;
    }
    if (res.error().find("Tag not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::TagNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_tag_assign(ITagRepository &tag_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"entity_id", Type::String, true, StringFormat::UUID},
                                                    {"tag_id", Type::String, true, StringFormat::UUID},
                                                    {"entity_type", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    auto entity_type = parse_optional_tag_entity_type(params);
    if (!entity_type) return entity_type.error();

    std::string entity_id = params["entity_id"].get<std::string>();
    std::string tag_id = params["tag_id"].get<std::string>();
    auto res = tag_repo.assign_to_entity(entity_id, tag_id, *entity_type);
    if (res) {
        json response;
        response["code"] = 201;
        response["data"] = {{"entity_id", entity_id}, {"tag_id", tag_id}};
        response["message"] = "Assign Tag success.";
        return response;
    }
    std::string err_msg = res.error();
    if (err_msg.find("Entity not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::NotFound, err_msg});
    }
    if (err_msg.find("Tag not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::TagNotFound, err_msg});
    }
    return ApiResponse::error({ErrorType::DatabaseError, err_msg});
}

json handle_tag_remove(ITagRepository &tag_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"entity_id", Type::String, true, StringFormat::UUID},
                                                    {"tag_id", Type::String, true, StringFormat::UUID},
                                                    {"entity_type", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    auto entity_type = parse_optional_tag_entity_type(params);
    if (!entity_type) return entity_type.error();

    std::string entity_id = params["entity_id"].get<std::string>();
    std::string tag_id = params["tag_id"].get<std::string>();
    auto res = tag_repo.remove_from_entity(entity_id, tag_id, *entity_type);
    if (res) {
        json response = ApiResponse::success({{"entity_id", entity_id}, {"tag_id", tag_id}});
        response["message"] = "Remove Tag success.";
        return response;
    }
    std::string err_msg = res.error();
    if (err_msg.find("Entity not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::NotFound, err_msg});
    }
    if (err_msg.find("Relation not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::RelationNotFound, "Relation between Entity and Tag not found."});
    }
    return ApiResponse::error({ErrorType::DatabaseError, err_msg});
}

json handle_tag_get_entity_tags(ITagRepository &tag_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"entity_id", Type::String, true, StringFormat::UUID},
                                                    {"entity_type", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    auto entity_type = parse_optional_tag_entity_type(params);
    if (!entity_type) return entity_type.error();

    std::string entity_id = params["entity_id"].get<std::string>();
    auto res = tag_repo.get_entity_tags(entity_id, *entity_type);
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Entity not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::NotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_tag_get_entities(ITagRepository &tag_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"tag_id", Type::String, true, StringFormat::UUID},
                                                    {"entity_type", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    auto entity_type = parse_optional_tag_entity_type(params);
    if (!entity_type) return entity_type.error();

    std::string tag_id = params["tag_id"].get<std::string>();
    auto res = tag_repo.get_tag_entities(tag_id, *entity_type);
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Tag not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::TagNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

} // namespace

void register_tag_handlers(CommandRegistry &registry, ITagRepository &tag_repo) {
    register_command(registry, "tag.list", [&tag_repo](const json &p) { return handle_tag_list(tag_repo, p); });
    register_command(registry, "tag.create", [&tag_repo](const json &p) { return handle_tag_create(tag_repo, p); });
    register_command(registry, "tag.update", [&tag_repo](const json &p) { return handle_tag_update(tag_repo, p); });
    register_command(registry, "tag.delete", [&tag_repo](const json &p) { return handle_tag_delete(tag_repo, p); });
    register_command(registry, "tag.assign", [&tag_repo](const json &p) { return handle_tag_assign(tag_repo, p); });
    register_command(registry, "tag.remove", [&tag_repo](const json &p) { return handle_tag_remove(tag_repo, p); });
    register_command(registry, "tag.get_entity_tags", [&tag_repo](const json &p) { return handle_tag_get_entity_tags(tag_repo, p); });
    register_command(registry, "tag.get_entities", [&tag_repo](const json &p) { return handle_tag_get_entities(tag_repo, p); });
}

} // namespace lyra
