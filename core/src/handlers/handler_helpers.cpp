// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "handler_helpers.h"

#include <cstddef>

#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"

namespace lyra::handlers {

using Type = JsonFieldType;

tl::expected<PaginationParams, json> parse_pagination(const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{.key = "offset", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = kIntMax},
                     {.key = "limit", .expected_type = Type::Integer, .is_required = false, .min_int = 1, .max_int = 100},
                     {"search", Type::String, false, StringFormat::SingleLineText}});
        err) {
        return tl::unexpected(*err);
    }

    int offset = JsonHelper::get_safe<int>(params, "offset", 0);
    int limit = JsonHelper::get_safe<int>(params, "limit", 20);

    std::optional<std::string> search = std::nullopt;
    if (auto opt_s = JsonHelper::get_optional<std::string>(params, "search")) {
        size_t start = opt_s->find_first_not_of(' ');
        if (start != std::string::npos) {
            size_t end = opt_s->find_last_not_of(' ');
            search = opt_s->substr(start, end - start + 1);
        }
    }

    return PaginationParams{offset, limit, search};
}

tl::expected<std::string, json> parse_delete_entity_id(const json &params, const std::string &alias_key) {
    if (auto err = JsonValidator::validate(
            params, {{"id", Type::String, false, StringFormat::UUID},
                     {alias_key, Type::String, false, StringFormat::UUID}});
        err) {
        return tl::unexpected(*err);
    }

    auto id_opt = JsonHelper::get_optional<std::string>(params, "id");
    auto alias_opt = JsonHelper::get_optional<std::string>(params, alias_key);
    if (!id_opt && !alias_opt) {
        return tl::unexpected(ApiResponse::error(
            {ErrorType::MissingParameter, "Missing 'id' or '" + alias_key + "' parameter"}));
    }
    if (id_opt && alias_opt && *id_opt != *alias_opt) {
        return tl::unexpected(ApiResponse::error(
            {ErrorType::InvalidValue, "Conflicting 'id' and '" + alias_key + "' parameters"}));
    }
    return id_opt ? *id_opt : *alias_opt;
}

tl::expected<std::string, json> trim_required_string(std::string_view raw, std::string_view key) {
    const size_t start = raw.find_first_not_of(" \t\r\n");
    if (start == std::string_view::npos) {
        return tl::unexpected(ApiResponse::error(
            {ErrorType::InvalidValue, "Value of key '" + std::string(key) + "' should not be blank."}));
    }
    const size_t end = raw.find_last_not_of(" \t\r\n");
    return std::string(raw.substr(start, end - start + 1));
}

std::optional<json> reject_empty_string_keys(
    const json &p,
    std::initializer_list<std::pair<std::string_view, std::string_view>> key_error_labels) {
    for (const auto &[key, label] : key_error_labels) {
        if (const json *val = JsonHelper::find_value(p, key);
            val && val->is_string() && val->get_ref<const std::string &>().empty()) {
            return ApiResponse::error(
                {ErrorType::MissingParameter, std::string(label) + " cannot be empty"});
        }
    }
    return std::nullopt;
}

} // namespace lyra::handlers
