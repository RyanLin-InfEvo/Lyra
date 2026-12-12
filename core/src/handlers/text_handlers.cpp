// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "text_handlers.h"

#include <string>
#include <tl/expected.hpp>
#include <utility>

#include "../services/text_service.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

/**
 * @brief Handles 'text.save' to store UTF-8 text into CAS or attach an existing Text record to an entity.
 *
 * UI Usage Notes:
 * - Exclusive payload modes (XOR):
 *   1) Content mode: provide `entity_id`, `role`, `content` (UTF-8), `format` (`lrc|txt|srt|ttml`),
 *      and optional `language`. Core normalizes `\r\n`/`\r` -> `\n` before hashing & storing to CAS.
 *   2) Attach mode: provide `entity_id`, `role`, and `text_hash` (do NOT pass `format` or `language`).
 * - Additive semantics: Existing associations with the same `(role, language)` are preserved, not overwritten.
 * - Response includes `data.existing_same_slot_count`: if `> 0`, UI should inform the user that other text
 *   entries already exist for the same `(role, language)` and offer checkboxes to remove old ones via `text.unlink`.
 * - Control-character validation: Core rejects any C0/C1 control characters in `content` other than `\t`, `\n`, `\r`
 *   (and never silently strips them). UI should proactively detect invisible control characters when importing `.lrc`/`.txt`
 *   files or pasting from clipboard and prompt the user to clean or normalize them before calling `text.save`.
 */
json handle_text_save(TextService &text_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"entity_id", Type::String, true, StringFormat::UUID},
                                                    {"role", Type::String, true},
                                                    {"content", Type::String, false},
                                                    {"text_hash", Type::String, false},
                                                    {"format", Type::String, false},
                                                    {.key = "language", .expected_type = Type::String, .is_required = false, .allow_empty = true}});
        err) return *err;

    SaveTextRequest req;
    req.entity_id = params["entity_id"].get<std::string>();
    req.role = params["role"].get<std::string>();
    req.content = JsonHelper::get_optional<std::string>(params, "content");
    req.text_hash = JsonHelper::get_optional<std::string>(params, "text_hash");
    req.format = JsonHelper::get_optional<std::string>(params, "format");
    req.language = JsonHelper::get_optional<std::string>(params, "language");

    auto res = text_service.save_text(req);
    if (!res) {
        return ApiResponse::error(res.error());
    }

    json data = res->text;
    data["existing_same_slot_count"] = res->existing_same_slot_count;

    json response;
    response["code"] = 201;
    response["data"] = std::move(data);
    response["message"] = "Save Text success.";
    return response;
}

/**
 * @brief Handles 'text.get' to retrieve a single text payload (including UTF-8 `content`).
 *
 * UI Usage Notes:
 * - Exclusive lookup modes (XOR):
 *   1) Direct lookup: pass `text_hash` (must NOT include `role` or `language`). Always unambiguous.
 *   2) Entity lookup: pass `entity_id` with optional `role` and `language` filters.
 * - Ambiguity protection: In `entity_id` mode, if multiple matching records exist, Core returns HTTP 409 `Conflict`.
 *   When receiving `Conflict`, UI should call `text.get_entity_texts` to list metadata variants (language/role/hash)
 *   and then fetch the user's chosen variant via `text.get({ "text_hash": ... })`.
 */
json handle_text_get(TextService &text_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"text_hash", Type::String, false},
                                                    {"entity_id", Type::String, false, StringFormat::UUID},
                                                    {"role", Type::String, false},
                                                    {.key = "language", .expected_type = Type::String, .is_required = false, .allow_empty = true}});
        err) return *err;

    const bool has_hash = JsonHelper::has_value(params, "text_hash");
    const bool has_entity = JsonHelper::has_value(params, "entity_id");
    if (!has_hash && !has_entity) {
        return ApiResponse::error({ErrorType::MissingParameter, "Must provide either 'text_hash' or 'entity_id'."});
    }
    if (has_hash && has_entity) {
        return ApiResponse::error({ErrorType::InvalidValue, "Cannot provide both 'text_hash' and 'entity_id'."});
    }

    tl::expected<TextContentResult, Error> res = tl::unexpected(Error{ErrorType::DatabaseError, ""});
    if (has_hash) { // Direct lookup
        if (JsonHelper::has_value(params, "role") || JsonHelper::has_value(params, "language")) {
            return ApiResponse::error({ErrorType::InvalidValue,
                                       "Cannot specify 'role' or 'language' when querying by 'text_hash'."});
        }
        res = text_service.get_text_by_hash(params["text_hash"].get<std::string>());
    } else { // Entity lookup
        auto role = JsonHelper::get_optional<std::string>(params, "role");
        auto language = JsonHelper::get_optional<std::string>(params, "language");
        res = text_service.get_entity_text(
            params["entity_id"].get<std::string>(), role, language);
    }

    if (!res) {
        return ApiResponse::error(res.error());
    }

    json data = res->text;
    data["content"] = res->content;
    return ApiResponse::success(data);
}

/**
 * @brief Handles 'text.get_entity_texts' to list text metadata records linked to an entity (without file content).
 *
 * UI Usage Notes:
 * - Use to inspect all available text versions/languages/roles on a Track/Album/Artist/Work/Playlist before
 *   fetching specific content with `text.get({ "text_hash": ... })`, or to render a cleanup dialog after `text.save`
 *   reports `existing_same_slot_count > 0`.
 */
json handle_text_get_entity_texts(TextService &text_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"entity_id", Type::String, true, StringFormat::UUID},
                                                    {"role", Type::String, false},
                                                    {.key = "language", .expected_type = Type::String, .is_required = false, .allow_empty = true}});
        err) return *err;

    auto role = JsonHelper::get_optional<std::string>(params, "role");
    auto language = JsonHelper::get_optional<std::string>(params, "language");
    auto res = text_service.get_entity_texts(
        params["entity_id"].get<std::string>(), role, language);
    if (!res) {
        return ApiResponse::error(res.error());
    }

    json arr = json::array();
    for (const auto &item : res.value()) {
        arr.push_back(item);
    }
    return ApiResponse::success(arr);
}

/**
 * @brief Handles 'text.unlink' to remove the association between an entity and a Text record.
 *
 * UI Usage Notes:
 * - Use when the user confirms deleting an older duplicate text entry (after `text.save` reports
 *   `existing_same_slot_count > 0`) or opts to undo/remove an auto-imported embedded lyric from `ImportTrack`.
 */
json handle_text_unlink(TextService &text_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"entity_id", Type::String, true, StringFormat::UUID},
                                                    {"text_hash", Type::String, true}});
        err) return *err;

    const std::string entity_id = params["entity_id"].get<std::string>();
    const std::string text_hash = params["text_hash"].get<std::string>();
    auto res = text_service.unlink_entity_text(entity_id, text_hash);
    if (!res) {
        return ApiResponse::error(res.error());
    }

    json response = ApiResponse::success({{"entity_id", entity_id}, {"text_hash", text_hash}});
    response["message"] = "Unlink Text success.";
    return response;
}

} // namespace

void register_text_handlers(CommandRegistry &registry, TextService &text_service) {
    register_command(registry, "text.save", [&text_service](const json &p) { return handle_text_save(text_service, p); });
    register_command(registry, "text.get", [&text_service](const json &p) { return handle_text_get(text_service, p); });
    register_command(registry, "text.get_entity_texts", [&text_service](const json &p) { return handle_text_get_entity_texts(text_service, p); });
    register_command(registry, "text.unlink", [&text_service](const json &p) { return handle_text_unlink(text_service, p); });
}

} // namespace lyra
