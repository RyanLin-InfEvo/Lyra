// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "handler_helpers.h"
#include "../utils/unicode_normalizer.h"

#include <algorithm>
#include <cstddef>

#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"

namespace lyra::handlers {

using Type = JsonFieldType;

tl::expected<PaginationParams, json> parse_pagination(const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{.key = "offset", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = kIntMax, .allow_null = false},
                     {.key = "limit", .expected_type = Type::Integer, .is_required = false, .min_int = 1, .max_int = 100, .allow_null = false},
                     {.key = "search", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = kMaxSingleLineFieldLength, .allow_null = false}});
        err) {
        return tl::unexpected(*err);
    }

    int offset = JsonHelper::get_safe<int>(params, "offset", 0);
    int limit = JsonHelper::get_safe<int>(params, "limit", 20);

    std::optional<std::string> search = std::nullopt;
    if (auto opt_s = JsonHelper::get_optional<std::string>(params, "search")) {
        std::string trimmed = lyra::utils::trim_unicode_whitespace(*opt_s);
        if (!trimmed.empty()) {
            search = std::move(trimmed);
        }
    }

    return PaginationParams{offset, limit, search};
}

tl::expected<std::string, json> parse_delete_entity_id(const json &params, const std::string &alias_key) {
    if (auto err = JsonValidator::validate(
            params, {{.key = "id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_null = false},
                     {.key = alias_key, .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_null = false}});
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
    std::string trimmed = lyra::utils::trim_unicode_whitespace(raw);
    if (trimmed.empty()) {
        return tl::unexpected(ApiResponse::error(
            {ErrorType::InvalidValue, "Value of key '" + std::string(key) + "' should not be blank."}));
    }
    return trimmed;
}

std::string truncate_for_error(std::string_view value, size_t max_bytes) {
    if (max_bytes == 0) {
        return {};
    }

    std::string out;
    out.reserve(std::min(value.size(), max_bytes) + 3);

    size_t i = 0;
    const size_t n = value.size();
    bool truncated = false;

    while (i < n) {
        const unsigned char b0 = static_cast<unsigned char>(value[i]);
        size_t seq_len = 0;
        bool valid_seq = false;
        bool is_ctrl = false;

        if (b0 <= 0x7F) {
            seq_len = 1;
            valid_seq = true;
            is_ctrl = (b0 <= 0x1F || b0 == 0x7F);
        } else if (b0 >= 0xC2 && b0 <= 0xDF && i + 1 < n) {
            const unsigned char b1 = static_cast<unsigned char>(value[i + 1]);
            if ((b1 & 0xC0) == 0x80) {
                seq_len = 2;
                valid_seq = true;
                // C1 control characters: U+0080..U+009F -> 0xC2 0x80..0x9F
                is_ctrl = (b0 == 0xC2 && b1 >= 0x80 && b1 <= 0x9F);
            }
        } else if (b0 >= 0xE0 && b0 <= 0xEF && i + 2 < n) {
            const unsigned char b1 = static_cast<unsigned char>(value[i + 1]);
            const unsigned char b2 = static_cast<unsigned char>(value[i + 2]);
            if ((b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80) {
                const bool overlong = (b0 == 0xE0 && b1 < 0xA0);
                const bool surrogate = (b0 == 0xED && b1 >= 0xA0);
                if (!overlong && !surrogate) {
                    seq_len = 3;
                    valid_seq = true;
                }
            }
        } else if (b0 >= 0xF0 && b0 <= 0xF4 && i + 3 < n) {
            const unsigned char b1 = static_cast<unsigned char>(value[i + 1]);
            const unsigned char b2 = static_cast<unsigned char>(value[i + 2]);
            const unsigned char b3 = static_cast<unsigned char>(value[i + 3]);
            if ((b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80) {
                const bool overlong = (b0 == 0xF0 && b1 < 0x90);
                const bool above_max = (b0 == 0xF4 && b1 > 0x8F);
                if (!overlong && !above_max) {
                    seq_len = 4;
                    valid_seq = true;
                }
            }
        }

        if (!valid_seq) {
            // Replace single invalid byte with '?'
            if (out.size() + 1 > max_bytes) {
                truncated = true;
                break;
            }
            out.push_back('?');
            i += 1;
        } else if (is_ctrl) {
            if (out.size() + 1 > max_bytes) {
                truncated = true;
                break;
            }
            out.push_back('?');
            i += seq_len;
        } else {
            if (out.size() + seq_len > max_bytes) {
                truncated = true;
                break;
            }
            out.append(value.data() + i, seq_len);
            i += seq_len;
        }
    }

    if (truncated) {
        out.append("...");
    }
    return out;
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
