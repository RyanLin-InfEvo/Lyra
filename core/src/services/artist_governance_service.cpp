// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "artist_governance_service.h"

#include <SQLiteCpp/SQLiteCpp.h>
#include <algorithm>
#include <map>
#include <sqlite3.h>
#include <unordered_map>
#include <unordered_set>
#include <utility>

#include "../utils/unicode_normalizer.h"
#include "../utils/utf8_helper.h"
#include "../utils/uuid_generator.h"
#include "database_context.h"

namespace lyra {
namespace {

class ReadOnlyTransactionGuard {
  public:
    ReadOnlyTransactionGuard(SQLite::Database &db, bool already_in_tx)
        : m_db(db) {
        if (!already_in_tx) {
            m_db.exec("BEGIN DEFERRED;");
            m_active = true;
        }
    }

    ~ReadOnlyTransactionGuard() noexcept {
        if (m_active) {
            try {
                m_db.exec("ROLLBACK;");
            } catch (...) {
            }
        }
    }

    void end() {
        if (m_active) {
            m_db.exec("COMMIT;");
            m_active = false;
        }
    }

    ReadOnlyTransactionGuard(const ReadOnlyTransactionGuard &) = delete;
    ReadOnlyTransactionGuard &operator=(const ReadOnlyTransactionGuard &) = delete;

  private:
    SQLite::Database &m_db;
    bool m_active = false;
};

bool contains_nul(std::string_view s) noexcept {
    return s.find('\0') != std::string_view::npos;
}

bool is_blank_or_invalid_id(std::string_view id) {
    return contains_nul(id) || !utils::is_valid_utf8(id) ||
           utils::trim_unicode_whitespace(id).empty();
}

struct RolePosition {
    ArtistRole role = ArtistRole::Main;
    std::optional<int> position = std::nullopt;
};

bool is_better_role_position(const RolePosition &candidate, const RolePosition &existing) {
    const int cand_prio = ArtistRoleMapper::priority(candidate.role);
    const int exist_prio = ArtistRoleMapper::priority(existing.role);
    if (cand_prio != exist_prio) {
        return cand_prio < exist_prio;
    }
    if (candidate.position.has_value() && !existing.position.has_value()) {
        return true;
    }
    if (!candidate.position.has_value() && existing.position.has_value()) {
        return false;
    }
    if (candidate.position.has_value() && existing.position.has_value()) {
        return *candidate.position < *existing.position;
    }
    return false;
}

int image_role_priority(const std::optional<std::string> &role) {
    if (!role.has_value()) {
        return 16;
    }
    const std::string_view r = *role;
    if (r == "artist_avatar") return 0;
    if (r == "artist_banner") return 1;
    if (r == "artist_logo") return 2;
    if (r == "front") return 3;
    if (r == "back") return 4;
    if (r == "live") return 5;
    if (r == "studio") return 6;
    if (r == "series_logo") return 7;
    if (r == "thumbnail") return 8;
    if (r == "leaflet") return 9;
    if (r == "medium") return 10;
    if (r == "matrix") return 11;
    if (r == "spine") return 12;
    if (r == "tray") return 13;
    if (r == "sleeve") return 14;
    if (r == "other") return 15;
    return 15;
}

bool is_better_image_role(const std::optional<std::string> &cand, const std::optional<std::string> &existing) {
    const int cp = image_role_priority(cand);
    const int ep = image_role_priority(existing);
    if (cp != ep) {
        return cp < ep;
    }
    if (cand.has_value() && existing.has_value()) {
        return *cand < *existing;
    }
    return cand.has_value() && !existing.has_value();
}

int text_role_priority(std::string_view role) {
    if (role == "biography") return 0;
    if (role == "description") return 1;
    if (role == "liner_notes") return 2;
    if (role == "credits") return 3;
    if (role == "lyrics") return 4;
    if (role == "lyrics_translation") return 5;
    if (role == "lyrics_transliteration") return 6;
    if (role == "review") return 7;
    if (role == "trivia") return 8;
    if (role == "other") return 9;
    return 9;
}

bool is_better_text_role(std::string_view cand, std::string_view existing) {
    const int cp = text_role_priority(cand);
    const int ep = text_role_priority(existing);
    if (cp != ep) {
        return cp < ep;
    }
    return cand < existing;
}

bool has_any_remaining_artist_references(SQLite::Database &db, const std::string &artist_id) {
    static constexpr std::pair<const char *, const char *> kTables[] = {
        {"Track_Artist", "artist_id"},
        {"Artist_Alias", "artist_id"},
        {"Entity_Images", "entity_id"},
        {"Entity_Tag", "entity_id"},
        {"Entity_Text", "entity_id"},
    };
    for (const auto &[table, col] : kTables) {
        SQLite::Statement stmt(
            db, std::string("SELECT 1 FROM ") + table + " WHERE " + col + " = ? LIMIT 1");
        stmt.bind(1, artist_id);
        const bool exists = stmt.executeStep();
        stmt.reset();
        if (exists) {
            return true;
        }
    }
    return false;
}

tl::expected<void, Error> validate_split_target(
    const SplitArtistTarget &t,
    const std::string &source_artist_id) {
    if (t.position.has_value() && *t.position < 0) {
        return tl::unexpected(Error{ErrorType::OutOfRange, "Split target position must be >= 0."});
    }
    if (t.artist_id.has_value() && t.name.has_value()) {
        return tl::unexpected(Error{
            ErrorType::InvalidValue,
            "Artist reference must not specify both artist_id and name."});
    }
    if (!t.artist_id.has_value() && !t.name.has_value()) {
        return tl::unexpected(Error{
            ErrorType::MissingParameter,
            "Artist reference must specify either artist_id or name."});
    }
    if ((t.artist_id.has_value() && (contains_nul(*t.artist_id) || !utils::is_valid_utf8(*t.artist_id))) ||
        (t.name.has_value() && (contains_nul(*t.name) || !utils::is_valid_utf8(*t.name)))) {
        return tl::unexpected(Error{
            ErrorType::InvalidValue,
            "Split target fields must be valid UTF-8 and must not contain NUL bytes."});
    }
    if (t.artist_id.has_value()) {
        if (utils::trim_unicode_whitespace(*t.artist_id).empty()) {
            return tl::unexpected(Error{ErrorType::InvalidValue, "artist_id must not be empty."});
        }
        if (*t.artist_id == source_artist_id) {
            return tl::unexpected(Error{
                ErrorType::InvalidValue,
                "Split target cannot be the same as source_artist_id."});
        }
    }
    if (t.name.has_value()) {
        const std::string trimmed_name = utils::trim_unicode_whitespace(*t.name);
        if (trimmed_name.empty() || normalize_artist_name(trimmed_name).empty()) {
            return tl::unexpected(Error{ErrorType::InvalidValue, "Artist name must not be empty."});
        }
    }
    return {};
}

tl::expected<void, Error> validate_alias_record_input(const AliasRecordInput &alias_input) {
    if (contains_nul(alias_input.alias_name) || contains_nul(alias_input.source) ||
        !utils::is_valid_utf8(alias_input.alias_name) || !utils::is_valid_utf8(alias_input.source) ||
        (alias_input.artist_id.has_value() && (contains_nul(*alias_input.artist_id) || !utils::is_valid_utf8(*alias_input.artist_id))) ||
        (alias_input.canonical_artist_name.has_value() && (contains_nul(*alias_input.canonical_artist_name) || !utils::is_valid_utf8(*alias_input.canonical_artist_name)))) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Alias fields must be valid UTF-8 and must not contain NUL bytes."});
    }
    const std::string trimmed_alias = utils::trim_unicode_whitespace(alias_input.alias_name);
    if (trimmed_alias.empty() || normalize_artist_name(trimmed_alias).empty()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "alias_name must not be empty."});
    }
    if (!is_valid_alias_source(alias_input.source)) {
        return tl::unexpected(
            Error{ErrorType::InvalidValue, "Invalid alias source: " + alias_input.source});
    }
    if (alias_input.artist_id.has_value() && alias_input.canonical_artist_name.has_value()) {
        return tl::unexpected(Error{
            ErrorType::InvalidValue,
            "Alias record must not specify both artist_id and canonical_artist_name."});
    }
    if (!alias_input.artist_id.has_value() && !alias_input.canonical_artist_name.has_value()) {
        return tl::unexpected(Error{
            ErrorType::MissingParameter,
            "Alias record must specify either artist_id or canonical_artist_name."});
    }
    if (alias_input.artist_id.has_value() && utils::trim_unicode_whitespace(*alias_input.artist_id).empty()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "artist_id must not be empty."});
    }
    if (alias_input.canonical_artist_name.has_value()) {
        const std::string trimmed_canon = utils::trim_unicode_whitespace(*alias_input.canonical_artist_name);
        if (trimmed_canon.empty() || normalize_artist_name(trimmed_canon).empty()) {
            return tl::unexpected(Error{ErrorType::InvalidValue, "canonical_artist_name must not be empty."});
        }
    }
    return {};
}

class ArtistNormCache {
  public:
    void load(SQLite::Database &db) {
        if (m_loaded) {
            return;
        }
        SQLite::Statement stmt(db, "SELECT id, name FROM Artist ORDER BY id ASC");
        while (stmt.executeStep()) {
            std::string id = stmt.getColumn(0).getString();
            std::string name = stmt.getColumn(1).getString();
            const std::string norm = normalize_artist_name(name);
            if (!norm.empty()) {
                m_by_norm[norm].emplace_back(std::move(id), std::move(name));
            }
        }
        stmt.reset();
        m_loaded = true;
    }

    tl::expected<std::optional<std::pair<std::string, std::string>>, Error> find_unique_by_norm(
        const std::string &norm,
        const std::string &display_name) const {
        auto it = m_by_norm.find(norm);
        if (it == m_by_norm.end() || it->second.empty()) {
            return std::optional<std::pair<std::string, std::string>>(std::nullopt);
        }
        if (it->second.size() > 1) {
            return tl::unexpected(Error{
                ErrorType::Conflict,
                "Ambiguous artist name (multiple canonical artists normalize to the same key): " + display_name});
        }
        return std::optional<std::pair<std::string, std::string>>(it->second.front());
    }

  private:
    bool m_loaded = false;
    std::unordered_map<std::string, std::vector<std::pair<std::string, std::string>>> m_by_norm;
};

std::optional<std::string> get_artist_name(SQLite::Database &db, const std::string &artist_id) {
    SQLite::Statement stmt(db, "SELECT name FROM Artist WHERE id = ?");
    stmt.bind(1, artist_id);
    std::optional<std::string> name;
    if (stmt.executeStep()) {
        name = stmt.getColumn(0).getString();
    }
    stmt.reset();
    return name;
}

bool track_exists(SQLite::Database &db, const std::string &track_id) {
    SQLite::Statement stmt(db, "SELECT 1 FROM Track WHERE id = ?");
    stmt.bind(1, track_id);
    const bool exists = stmt.executeStep();
    stmt.reset();
    return exists;
}

tl::expected<void, Error> touch_entity_updated_at(SQLite::Database &db, const std::string &entity_id) {
    SQLite::Statement stmt(db, "UPDATE Entity SET updated_at = datetime('now') WHERE id = ?");
    stmt.bind(1, entity_id);
    const int affected = stmt.exec();
    stmt.reset();
    if (affected == 0) {
        return tl::unexpected(Error{
            ErrorType::DatabaseError,
            "Failed to update Entity.updated_at; Entity row not found: " + entity_id});
    }
    return {};
}

std::vector<std::string> dedup_ids(const std::vector<std::string> &ids) {
    std::vector<std::string> out;
    std::unordered_set<std::string> seen;
    out.reserve(ids.size());
    for (const auto &id : ids) {
        if (seen.insert(id).second) {
            out.push_back(id);
        }
    }
    return out;
}

} // namespace

ArtistGovernanceService::ArtistGovernanceService(IDatabaseContext &db_context)
    : m_db_context(db_context) {}

tl::expected<std::optional<std::string>, Error> ArtistGovernanceService::find_unique_artist_id_by_name(
    SQLite::Database &db,
    const std::string &trimmed_name) {
    if (contains_nul(trimmed_name) || !utils::is_valid_utf8(trimmed_name)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Artist name must be valid UTF-8 and must not contain NUL bytes."});
    }
    // 1. Exact Artist.name match (indexed via idx_Artist_name; LIMIT 2 fast-detects exact duplicates).
    // Do not return early on a single exact match before checking normalized collisions below,
    // so canonical siblings that normalize identically (e.g. "YOASOBI" and "yoasobi") raise Conflict
    // consistently with resolve_name().
    std::optional<std::string> exact_match;
    {
        SQLite::Statement stmt(db, "SELECT id FROM Artist WHERE name = ? ORDER BY id ASC LIMIT 2");
        stmt.bind(1, trimmed_name);
        std::vector<std::string> exact_matches;
        while (stmt.executeStep()) {
            exact_matches.push_back(stmt.getColumn(0).getString());
        }
        stmt.reset();
        if (exact_matches.size() > 1) {
            return tl::unexpected(Error{
                ErrorType::Conflict,
                "Ambiguous artist name (multiple canonical artists match): " + trimmed_name});
        }
        if (exact_matches.size() == 1) {
            exact_match = std::move(exact_matches[0]);
        }
    }

    // 2. Normalized (Unicode NFC + case-folded + collapsed whitespace) Artist.name match
    const std::string norm = normalize_artist_name(trimmed_name);
    if (!norm.empty()) {
        SQLite::Statement stmt(db, "SELECT id, name FROM Artist ORDER BY id ASC");
        std::vector<std::string> norm_matches;
        while (stmt.executeStep()) {
            if (normalize_artist_name(stmt.getColumn(1).getString()) == norm) {
                norm_matches.push_back(stmt.getColumn(0).getString());
                if (norm_matches.size() >= 2) {
                    break;
                }
            }
        }
        stmt.reset();
        if (norm_matches.size() > 1) {
            return tl::unexpected(Error{
                ErrorType::Conflict,
                "Ambiguous artist name (multiple canonical artists normalize to the same key): " + trimmed_name});
        }
        if (norm_matches.size() == 1) {
            return std::optional<std::string>(std::move(norm_matches[0]));
        }
    }
    return exact_match;
}

tl::expected<std::optional<std::string>, Error> ArtistGovernanceService::resolve_existing_artist_id(
    SQLite::Database &db,
    const std::optional<std::string> &artist_id_opt,
    const std::optional<std::string> &name_opt) {
    if (artist_id_opt.has_value() && name_opt.has_value()) {
        return tl::unexpected(Error{
            ErrorType::InvalidValue,
            "Artist reference must not specify both artist_id and name."});
    }
    if (artist_id_opt.has_value()) {
        if (is_blank_or_invalid_id(*artist_id_opt)) {
            return tl::unexpected(Error{ErrorType::InvalidValue, "artist_id must not be empty, contain NUL bytes, or contain invalid UTF-8."});
        }
        if (!get_artist_name(db, *artist_id_opt).has_value()) {
            return tl::unexpected(Error{ErrorType::ArtistNotFound, "Artist not found: " + *artist_id_opt});
        }
        return std::optional<std::string>(*artist_id_opt);
    }

    if (!name_opt.has_value()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Either artist_id or name must be provided."});
    }
    if (contains_nul(*name_opt) || !utils::is_valid_utf8(*name_opt)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Artist name must be valid UTF-8 and must not contain NUL bytes."});
    }

    const std::string trimmed = utils::trim_unicode_whitespace(*name_opt);
    const std::string norm = normalize_artist_name(trimmed);
    if (trimmed.empty() || norm.empty()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Artist name must not be empty."});
    }

    // 1 & 2. Unique exact or normalized Artist.name match (propagate Conflict on ambiguous canonical name)
    auto unique_res = find_unique_artist_id_by_name(db, trimmed);
    if (!unique_res) {
        return tl::unexpected(unique_res.error());
    }
    if (unique_res->has_value()) {
        return *unique_res;
    }

    // 3. Unique Artist_Alias.alias_normalized match (propagate Conflict when multiple artists share alias)
    if (!norm.empty()) {
        SQLite::Statement stmt(
            db, "SELECT DISTINCT artist_id FROM Artist_Alias WHERE alias_normalized = ? LIMIT 2");
        stmt.bind(1, norm);
        std::vector<std::string> matches;
        while (stmt.executeStep()) {
            matches.push_back(stmt.getColumn(0).getString());
        }
        stmt.reset();
        if (matches.size() == 1) {
            return std::optional<std::string>(matches[0]);
        }
        if (matches.size() > 1) {
            return tl::unexpected(Error{
                ErrorType::Conflict,
                "Ambiguous artist alias (multiple artists share alias): " + trimmed});
        }
    }

    return std::optional<std::string>(std::nullopt);
}

namespace {

tl::expected<std::string, Error> create_artist_in_tx(
    SQLite::Database &db,
    const std::string &trimmed_name) {
    const std::string new_id = UuidGenerator::generate_v4();
    {
        SQLite::Statement ins_ent(db, "INSERT INTO Entity (id, entity_type) VALUES (?, 'artist')");
        ins_ent.bind(1, new_id);
        const int affected = ins_ent.exec();
        ins_ent.reset();
        if (affected == 0) {
            return tl::unexpected(Error{
                ErrorType::DatabaseError,
                "Failed to insert Entity row for new artist: " + new_id});
        }
    }
    {
        SQLite::Statement ins_art(db, "INSERT INTO Artist (id, name) VALUES (?, ?)");
        ins_art.bind(1, new_id);
        ins_art.bind(2, trimmed_name);
        const int affected = ins_art.exec();
        ins_art.reset();
        if (affected == 0) {
            return tl::unexpected(Error{
                ErrorType::DatabaseError,
                "Failed to insert Artist row: " + new_id});
        }
    }
    return new_id;
}

} // namespace

tl::expected<std::string, Error> ArtistGovernanceService::resolve_or_create_artist(
    SQLite::Database &db,
    const std::optional<std::string> &artist_id_opt,
    const std::optional<std::string> &name_opt) {
    auto existing_res = resolve_existing_artist_id(db, artist_id_opt, name_opt);
    if (!existing_res) {
        return tl::unexpected(existing_res.error());
    }
    if (existing_res->has_value()) {
        return **existing_res;
    }

    // 4. Create new Entity + Artist (name_opt is guaranteed non-empty after resolve_existing_artist_id)
    if (contains_nul(*name_opt) || !utils::is_valid_utf8(*name_opt)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Artist name must be valid UTF-8 and must not contain NUL bytes."});
    }
    const std::string trimmed = utils::trim_unicode_whitespace(*name_opt);
    if (trimmed.empty() || normalize_artist_name(trimmed).empty()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Artist name must not be empty."});
    }
    return create_artist_in_tx(db, trimmed);
}

tl::expected<std::vector<ArtistAlias>, Error> ArtistGovernanceService::list_aliases(
    const std::optional<std::string> &artist_id) {
    if (artist_id.has_value() && is_blank_or_invalid_id(*artist_id)) {
        return tl::unexpected(Error{
            ErrorType::InvalidValue,
            "artist_id must not be empty, contain NUL bytes, or contain invalid UTF-8."});
    }
    try {
        auto &db = m_db_context.get_db();
        ReadOnlyTransactionGuard read_tx(db, m_db_context.is_in_transaction());
        if (artist_id.has_value()) {
            if (!get_artist_name(db, *artist_id).has_value()) {
                return tl::unexpected(Error{ErrorType::ArtistNotFound, "Artist not found: " + *artist_id});
            }
        }

        std::string sql =
            "SELECT aa.id, aa.artist_id, a.name, aa.alias_name, aa.alias_normalized, "
            "aa.source, COALESCE(aa.created_at, '') "
            "FROM Artist_Alias aa "
            "JOIN Artist a ON a.id = aa.artist_id ";
        if (artist_id.has_value()) {
            sql += "WHERE aa.artist_id = ? ";
        }
        sql += "ORDER BY a.name ASC, aa.alias_name ASC, aa.id ASC";

        SQLite::Statement stmt(db, sql);
        if (artist_id.has_value()) {
            stmt.bind(1, *artist_id);
        }

        std::vector<ArtistAlias> aliases;
        while (stmt.executeStep()) {
            ArtistAlias item;
            item.id = stmt.getColumn(0).getString();
            item.artist_id = stmt.getColumn(1).getString();
            item.artist_name = stmt.getColumn(2).getString();
            item.alias_name = stmt.getColumn(3).getString();
            item.alias_normalized = stmt.getColumn(4).getString();
            item.source = stmt.getColumn(5).getString();
            item.created_at = stmt.getColumn(6).getString();
            aliases.push_back(std::move(item));
        }
        stmt.reset();
        read_tx.end();
        return aliases;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    }
}

tl::expected<ArtistAlias, Error> ArtistGovernanceService::add_alias(
    const std::string &artist_id,
    const std::string &alias_name,
    const std::string &source) {
    if (is_blank_or_invalid_id(artist_id) || contains_nul(alias_name) || contains_nul(source)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Alias fields must not be empty or contain NUL bytes."});
    }
    if (!utils::is_valid_utf8(alias_name) || !utils::is_valid_utf8(source)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Alias fields must be valid UTF-8."});
    }
    const std::string trimmed = utils::trim_unicode_whitespace(alias_name);
    const std::string normalized = normalize_artist_name(trimmed);
    if (trimmed.empty() || normalized.empty()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "alias_name must not be empty."});
    }
    if (!is_valid_alias_source(source)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Invalid alias source: " + source});
    }

    try {
        return m_db_context.with_transaction([&]() -> tl::expected<ArtistAlias, Error> {
            auto &db = m_db_context.get_db();
            auto artist_name = get_artist_name(db, artist_id);
            if (!artist_name.has_value()) {
                return tl::unexpected(Error{ErrorType::ArtistNotFound, "Artist not found: " + artist_id});
            }
            if (normalized == normalize_artist_name(*artist_name)) {
                return tl::unexpected(
                    Error{ErrorType::InvalidValue, "Alias name must not match canonical artist name."});
            }

            {
                SQLite::Statement dup_check(
                    db,
                    "SELECT 1 FROM Artist_Alias WHERE artist_id = ? AND alias_normalized = ? LIMIT 1");
                dup_check.bind(1, artist_id);
                dup_check.bind(2, normalized);
                const bool exists = dup_check.executeStep();
                dup_check.reset();
                if (exists) {
                    return tl::unexpected(
                        Error{ErrorType::Conflict, "Alias already exists for this artist."});
                }
            }

            const std::string new_id = UuidGenerator::generate_v4();
            {
                SQLite::Statement ins(
                    db,
                    "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
                    "VALUES (?, ?, ?, ?, ?)");
                ins.bind(1, new_id);
                ins.bind(2, artist_id);
                ins.bind(3, trimmed);
                ins.bind(4, normalized);
                ins.bind(5, source);
                const int affected = ins.exec();
                ins.reset();
                if (affected == 0) {
                    return tl::unexpected(Error{
                        ErrorType::DatabaseError,
                        "Failed to insert Artist_Alias row: " + new_id});
                }
            }

            std::string created_at;
            {
                SQLite::Statement fetch(
                    db, "SELECT COALESCE(created_at, '') FROM Artist_Alias WHERE id = ?");
                fetch.bind(1, new_id);
                if (fetch.executeStep()) {
                    created_at = fetch.getColumn(0).getString();
                }
                fetch.reset();
            }

            if (auto touch_res = touch_entity_updated_at(db, artist_id); !touch_res) {
                return tl::unexpected(touch_res.error());
            }

            ArtistAlias alias;
            alias.id = new_id;
            alias.artist_id = artist_id;
            alias.artist_name = *artist_name;
            alias.alias_name = trimmed;
            alias.alias_normalized = normalized;
            alias.source = source;
            alias.created_at = std::move(created_at);
            return alias;
        });
    } catch (const SQLite::Exception &e) {
        const int ext = e.getExtendedErrorCode();
        if (ext == SQLITE_CONSTRAINT_UNIQUE || ext == SQLITE_CONSTRAINT_PRIMARYKEY) {
            return tl::unexpected(Error{ErrorType::Conflict, "Alias already exists for this artist."});
        }
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    }
}

tl::expected<void, Error> ArtistGovernanceService::remove_alias(const std::string &alias_id) {
    if (is_blank_or_invalid_id(alias_id)) {
        return tl::unexpected(Error{
            ErrorType::InvalidValue,
            "alias_id must not be empty, contain NUL bytes, or contain invalid UTF-8."});
    }
    try {
        return m_db_context.with_transaction([&]() -> tl::expected<void, Error> {
            auto &db = m_db_context.get_db();
            std::string artist_id;
            {
                SQLite::Statement sel(db, "SELECT artist_id FROM Artist_Alias WHERE id = ?");
                sel.bind(1, alias_id);
                if (!sel.executeStep()) {
                    sel.reset();
                    return tl::unexpected(Error{ErrorType::NotFound, "Artist alias not found: " + alias_id});
                }
                artist_id = sel.getColumn(0).getString();
                sel.reset();
            }
            {
                SQLite::Statement stmt(db, "DELETE FROM Artist_Alias WHERE id = ?");
                stmt.bind(1, alias_id);
                const int affected = stmt.exec();
                stmt.reset();
                if (affected == 0) {
                    return tl::unexpected(Error{ErrorType::NotFound, "Artist alias not found: " + alias_id});
                }
            }
            if (auto touch_res = touch_entity_updated_at(db, artist_id); !touch_res) {
                return tl::unexpected(touch_res.error());
            }
            return {};
        });
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    }
}

tl::expected<ArtistNameResolution, Error> ArtistGovernanceService::resolve_name(
    const std::string &name) {
    if (contains_nul(name) || !utils::is_valid_utf8(name)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "name must be valid UTF-8 and must not contain NUL bytes."});
    }
    const std::string trimmed = utils::trim_unicode_whitespace(name);
    const std::string normalized = normalize_artist_name(trimmed);
    if (trimmed.empty() || normalized.empty()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "name must not be empty."});
    }

    try {
        auto &db = m_db_context.get_db();
        ReadOnlyTransactionGuard read_tx(db, m_db_context.is_in_transaction());
        ArtistNameResolution result;
        result.normalized = normalized;
        std::unordered_set<std::string> seen_artist_ids;

        // 1. Canonical Artist.name matches (normalized: Unicode NFC, case-folded, trimmed, collapsed whitespace)
        {
            SQLite::Statement stmt(
                db, "SELECT id, name FROM Artist ORDER BY name ASC, id ASC");
            while (stmt.executeStep()) {
                std::string aid = stmt.getColumn(0).getString();
                std::string aname = stmt.getColumn(1).getString();
                if (normalize_artist_name(aname) == normalized &&
                    seen_artist_ids.insert(aid).second) {
                    result.matches.push_back(ArtistNameMatch{
                        .artist_id = std::move(aid),
                        .name = std::move(aname),
                        .matched_via = "canonical",
                        .alias_name = std::nullopt,
                    });
                }
            }
            stmt.reset();
        }

        // 2. Alias matches by alias_normalized
        {
            SQLite::Statement stmt(
                db,
                "SELECT aa.artist_id, a.name, aa.alias_name "
                "FROM Artist_Alias aa "
                "JOIN Artist a ON a.id = aa.artist_id "
                "WHERE aa.alias_normalized = ? "
                "ORDER BY a.name ASC, aa.artist_id ASC");
            stmt.bind(1, normalized);
            while (stmt.executeStep()) {
                std::string aid = stmt.getColumn(0).getString();
                std::string aname = stmt.getColumn(1).getString();
                std::string alias_name = stmt.getColumn(2).getString();
                if (seen_artist_ids.insert(aid).second) {
                    result.matches.push_back(ArtistNameMatch{
                        .artist_id = std::move(aid),
                        .name = std::move(aname),
                        .matched_via = "alias",
                        .alias_name = std::move(alias_name),
                    });
                }
            }
            stmt.reset();
        }

        read_tx.end();
        return result;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    }
}

tl::expected<MergeArtistPreviewResult, Error> ArtistGovernanceService::get_merge_preview(
    const std::string &target_artist_id,
    const std::vector<std::string> &source_artist_ids,
    bool prefer_target_role_on_conflict,
    bool record_source_names_as_aliases) {
    if (is_blank_or_invalid_id(target_artist_id)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "target_artist_id must not be empty, contain NUL bytes, or contain invalid UTF-8."});
    }
    const auto unique_sources = dedup_ids(source_artist_ids);
    if (unique_sources.empty()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "source_artist_ids must not be empty."});
    }
    for (const auto &src_id : unique_sources) {
        if (is_blank_or_invalid_id(src_id)) {
            return tl::unexpected(Error{ErrorType::InvalidValue, "source_artist_ids must not be empty, contain NUL bytes, or contain invalid UTF-8."});
        }
        if (src_id == target_artist_id) {
            return tl::unexpected(
                Error{ErrorType::InvalidValue, "target_artist_id cannot appear in source_artist_ids."});
        }
    }

    try {
        auto &db = m_db_context.get_db();
        ReadOnlyTransactionGuard read_tx(db, m_db_context.is_in_transaction());
        auto target_name_opt = get_artist_name(db, target_artist_id);
        if (!target_name_opt.has_value()) {
            return tl::unexpected(Error{ErrorType::ArtistNotFound, "Target artist not found: " + target_artist_id});
        }

        std::vector<std::pair<std::string, std::string>> source_artists;
        source_artists.reserve(unique_sources.size());
        for (const auto &src_id : unique_sources) {
            auto src_name_opt = get_artist_name(db, src_id);
            if (!src_name_opt.has_value()) {
                return tl::unexpected(Error{ErrorType::ArtistNotFound, "Source artist not found: " + src_id});
            }
            source_artists.emplace_back(src_id, *src_name_opt);
        }

        MergeArtistPreviewResult preview;

        // Target tracks: track_id -> RolePosition
        std::unordered_map<std::string, RolePosition> target_tracks;
        {
            SQLite::Statement stmt(
                db,
                "SELECT track_id, COALESCE(role, 'main'), position FROM Track_Artist WHERE artist_id = ?");
            stmt.bind(1, target_artist_id);
            while (stmt.executeStep()) {
                RolePosition rp;
                rp.role = ArtistRoleMapper::from_string(stmt.getColumn(1).getString())
                              .value_or(ArtistRole::Main);
                if (!stmt.getColumn(2).isNull()) {
                    rp.position = stmt.getColumn(2).getInt();
                }
                target_tracks.emplace(stmt.getColumn(0).getString(), rp);
            }
            stmt.reset();
        }

        struct SourceTrackRole {
            std::string source_artist_id;
            RolePosition rp;
        };
        std::map<std::string, std::vector<SourceTrackRole>> source_tracks_by_tid;
        for (const auto &[src_id, src_name] : source_artists) {
            SQLite::Statement stmt(
                db,
                "SELECT track_id, COALESCE(role, 'main'), position FROM Track_Artist WHERE artist_id = ? "
                "ORDER BY track_id ASC");
            stmt.bind(1, src_id);
            while (stmt.executeStep()) {
                const std::string tid = stmt.getColumn(0).getString();
                const std::string src_role_str = stmt.getColumn(1).getString();
                RolePosition src_rp;
                src_rp.role = ArtistRoleMapper::from_string(src_role_str).value_or(ArtistRole::Main);
                if (!stmt.getColumn(2).isNull()) {
                    src_rp.position = stmt.getColumn(2).getInt();
                }
                source_tracks_by_tid[tid].push_back(SourceTrackRole{src_id, src_rp});
            }
            stmt.reset();
        }

        for (const auto &[tid, entries] : source_tracks_by_tid) {
            auto it = target_tracks.find(tid);
            if (it == target_tracks.end()) {
                preview.migrated_track_count++;
            } else {
                const RolePosition &tgt_rp = it->second;
                RolePosition overall_winning = tgt_rp;
                if (!prefer_target_role_on_conflict) {
                    for (const auto &entry : entries) {
                        if (is_better_role_position(entry.rp, overall_winning)) {
                            overall_winning = entry.rp;
                        }
                    }
                }
                std::vector<SourceTrackRole> sorted_entries = entries;
                std::sort(sorted_entries.begin(), sorted_entries.end(),
                          [](const SourceTrackRole &a, const SourceTrackRole &b) {
                              return a.source_artist_id < b.source_artist_id;
                          });
                for (const auto &entry : sorted_entries) {
                    const bool role_diff = (tgt_rp.role != entry.rp.role);
                    const bool pos_update =
                        !prefer_target_role_on_conflict && is_better_role_position(entry.rp, tgt_rp);
                    if (role_diff || pos_update) {
                        preview.role_conflicts.push_back(MergeRoleConflict{
                            .track_id = tid,
                            .target_role = ArtistRoleMapper::to_string(tgt_rp.role),
                            .source_artist_id = entry.source_artist_id,
                            .source_role = ArtistRoleMapper::to_string(entry.rp.role),
                            .resolved_role = ArtistRoleMapper::to_string(overall_winning.role),
                            .target_position = tgt_rp.position,
                            .source_position = entry.rp.position,
                            .resolved_position = overall_winning.position,
                        });
                    }
                }
            }
        }

        // Helper to count distinct entity associations on sources not already on target
        auto count_new_entity_links = [&](const char *table, const char *col) -> int64_t {
            std::unordered_set<std::string> target_vals;
            {
                SQLite::Statement stmt(
                    db, std::string("SELECT ") + col + " FROM " + table + " WHERE entity_id = ?");
                stmt.bind(1, target_artist_id);
                while (stmt.executeStep()) {
                    target_vals.insert(stmt.getColumn(0).getString());
                }
                stmt.reset();
            }
            std::unordered_set<std::string> new_vals;
            for (const auto &[src_id, _] : source_artists) {
                SQLite::Statement stmt(
                    db, std::string("SELECT ") + col + " FROM " + table + " WHERE entity_id = ?");
                stmt.bind(1, src_id);
                while (stmt.executeStep()) {
                    std::string val = stmt.getColumn(0).getString();
                    if (target_vals.find(val) == target_vals.end()) {
                        new_vals.insert(std::move(val));
                    }
                }
                stmt.reset();
            }
            return static_cast<int64_t>(new_vals.size());
        };

        preview.merged_image_count = count_new_entity_links("Entity_Images", "image_hash");
        preview.merged_tag_count = count_new_entity_links("Entity_Tag", "tag_id");
        preview.merged_text_count = count_new_entity_links("Entity_Text", "text_hash");

        // Compute aliases_to_add
        std::unordered_set<std::string> existing_norms;
        const std::string target_norm = normalize_artist_name(*target_name_opt);
        if (!target_norm.empty()) {
            existing_norms.insert(target_norm);
        }
        {
            SQLite::Statement stmt(
                db, "SELECT alias_normalized FROM Artist_Alias WHERE artist_id = ?");
            stmt.bind(1, target_artist_id);
            while (stmt.executeStep()) {
                existing_norms.insert(stmt.getColumn(0).getString());
            }
            stmt.reset();
        }
        for (const auto &[src_id, src_name] : source_artists) {
            SQLite::Statement stmt(
                db, "SELECT alias_name, alias_normalized FROM Artist_Alias WHERE artist_id = ? ORDER BY alias_name ASC");
            stmt.bind(1, src_id);
            while (stmt.executeStep()) {
                const std::string aname = stmt.getColumn(0).getString();
                const std::string anorm = stmt.getColumn(1).getString();
                if (!anorm.empty() && existing_norms.insert(anorm).second) {
                    preview.aliases_to_add.push_back(aname);
                }
            }
            stmt.reset();
            if (record_source_names_as_aliases && !contains_nul(src_name)) {
                const std::string trimmed_src = utils::trim_unicode_whitespace(src_name);
                const std::string norm = normalize_artist_name(trimmed_src);
                if (!norm.empty() && existing_norms.insert(norm).second) {
                    preview.aliases_to_add.push_back(trimmed_src);
                }
            }
        }

        read_tx.end();
        return preview;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    }
}

tl::expected<MergeArtistResult, Error> ArtistGovernanceService::merge_artist(
    const MergeArtistRequest &request) {
    if (is_blank_or_invalid_id(request.target_artist_id)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "target_artist_id must not be empty, contain NUL bytes, or contain invalid UTF-8."});
    }
    const auto unique_sources = dedup_ids(request.source_artist_ids);
    if (unique_sources.empty()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "source_artist_ids must not be empty."});
    }
    for (const auto &src_id : unique_sources) {
        if (is_blank_or_invalid_id(src_id)) {
            return tl::unexpected(Error{ErrorType::InvalidValue, "source_artist_ids must not be empty, contain NUL bytes, or contain invalid UTF-8."});
        }
        if (src_id == request.target_artist_id) {
            return tl::unexpected(
                Error{ErrorType::InvalidValue, "target_artist_id cannot appear in source_artist_ids."});
        }
    }

    try {
        return m_db_context.with_transaction([&]() -> tl::expected<MergeArtistResult, Error> {
            auto &db = m_db_context.get_db();
            auto target_name_opt = get_artist_name(db, request.target_artist_id);
            if (!target_name_opt.has_value()) {
                return tl::unexpected(
                    Error{ErrorType::ArtistNotFound, "Target artist not found: " + request.target_artist_id});
            }

            std::vector<std::pair<std::string, std::string>> source_artists;
            source_artists.reserve(unique_sources.size());
            for (const auto &src_id : unique_sources) {
                auto src_name_opt = get_artist_name(db, src_id);
                if (!src_name_opt.has_value()) {
                    return tl::unexpected(
                        Error{ErrorType::ArtistNotFound, "Source artist not found: " + src_id});
                }
                source_artists.emplace_back(src_id, *src_name_opt);
            }

            MergeArtistResult result;
            result.target_artist_id = request.target_artist_id;
            result.merged_source_artist_ids = unique_sources;

            // 1. Load target's existing Track_Artist rows
            std::unordered_map<std::string, RolePosition> target_tracks;
            {
                SQLite::Statement stmt(
                    db,
                    "SELECT track_id, COALESCE(role, 'main'), position FROM Track_Artist WHERE artist_id = ?");
                stmt.bind(1, request.target_artist_id);
                while (stmt.executeStep()) {
                    RolePosition rp;
                    rp.role = ArtistRoleMapper::from_string(stmt.getColumn(1).getString())
                                  .value_or(ArtistRole::Main);
                    if (!stmt.getColumn(2).isNull()) {
                        rp.position = stmt.getColumn(2).getInt();
                    }
                    target_tracks.emplace(stmt.getColumn(0).getString(), rp);
                }
                stmt.reset();
            }

            // 2. Collect all source Track_Artist rows grouped by track_id
            std::unordered_map<std::string, std::vector<RolePosition>> source_tracks;
            for (const auto &[src_id, _] : source_artists) {
                SQLite::Statement stmt(
                    db,
                    "SELECT track_id, COALESCE(role, 'main'), position FROM Track_Artist WHERE artist_id = ?");
                stmt.bind(1, src_id);
                while (stmt.executeStep()) {
                    const std::string tid = stmt.getColumn(0).getString();
                    RolePosition rp;
                    rp.role = ArtistRoleMapper::from_string(stmt.getColumn(1).getString())
                                  .value_or(ArtistRole::Main);
                    if (!stmt.getColumn(2).isNull()) {
                        rp.position = stmt.getColumn(2).getInt();
                    }
                    source_tracks[tid].push_back(rp);
                }
                stmt.reset();
            }

            // 3. Migrate Track_Artist rows with role-weight conflict resolution
            for (const auto &[tid, src_rps] : source_tracks) {
                auto tgt_it = target_tracks.find(tid);
                if (tgt_it == target_tracks.end()) {
                    RolePosition best = src_rps[0];
                    for (size_t i = 1; i < src_rps.size(); ++i) {
                        if (is_better_role_position(src_rps[i], best)) {
                            best = src_rps[i];
                        }
                    }
                    SQLite::Statement ins(
                        db,
                        "INSERT INTO Track_Artist (track_id, artist_id, role, position) VALUES (?, ?, ?, ?)");
                    ins.bind(1, tid);
                    ins.bind(2, request.target_artist_id);
                    ins.bind(3, ArtistRoleMapper::to_string(best.role));
                    if (best.position.has_value()) {
                        ins.bind(4, *best.position);
                    } else {
                        ins.bind(4);
                    }
                    const int inserted = ins.exec();
                    ins.reset();
                    if (inserted == 0) {
                        return tl::unexpected(Error{
                            ErrorType::DatabaseError,
                            "Failed to insert migrated Track_Artist row for track: " + tid});
                    }
                    result.migrated_track_count++;
                } else if (!request.prefer_target_role_on_conflict) {
                    RolePosition best = tgt_it->second;
                    bool changed = false;
                    for (const auto &cand : src_rps) {
                        if (is_better_role_position(cand, best)) {
                            best = cand;
                            changed = true;
                        }
                    }
                    if (changed) {
                        SQLite::Statement upd(
                            db,
                            "UPDATE Track_Artist SET role = ?, position = ? "
                            "WHERE track_id = ? AND artist_id = ?");
                        upd.bind(1, ArtistRoleMapper::to_string(best.role));
                        if (best.position.has_value()) {
                            upd.bind(2, *best.position);
                        } else {
                            upd.bind(2);
                        }
                        upd.bind(3, tid);
                        upd.bind(4, request.target_artist_id);
                        const int affected = upd.exec();
                        upd.reset();
                        if (affected == 0) {
                            return tl::unexpected(Error{
                                ErrorType::DatabaseError,
                                "Failed to update Track_Artist row during merge for track: " + tid});
                        }
                    }
                }
                if (auto touch_res = touch_entity_updated_at(db, tid); !touch_res) {
                    return tl::unexpected(touch_res.error());
                }
            }

            // 4. Merge Entity_Images (deterministic role priority), Entity_Text (deterministic role priority),
            //    Entity_Tag, and Artist_Alias
            {
                std::unordered_set<std::string> target_images;
                {
                    SQLite::Statement stmt(
                        db, "SELECT image_hash FROM Entity_Images WHERE entity_id = ?");
                    stmt.bind(1, request.target_artist_id);
                    while (stmt.executeStep()) {
                        target_images.insert(stmt.getColumn(0).getString());
                    }
                    stmt.reset();
                }
                std::map<std::string, std::optional<std::string>> best_source_images;
                for (const auto &[src_id, _] : source_artists) {
                    SQLite::Statement stmt(
                        db, "SELECT image_hash, role FROM Entity_Images WHERE entity_id = ?");
                    stmt.bind(1, src_id);
                    while (stmt.executeStep()) {
                        std::string hash = stmt.getColumn(0).getString();
                        if (target_images.find(hash) != target_images.end()) {
                            continue;
                        }
                        std::optional<std::string> role;
                        if (!stmt.getColumn(1).isNull()) {
                            role = stmt.getColumn(1).getString();
                        }
                        auto it = best_source_images.find(hash);
                        if (it == best_source_images.end()) {
                            best_source_images.emplace(std::move(hash), std::move(role));
                        } else if (is_better_image_role(role, it->second)) {
                            it->second = std::move(role);
                        }
                    }
                    stmt.reset();
                }
                for (const auto &[hash, role] : best_source_images) {
                    SQLite::Statement ins(
                        db, "INSERT INTO Entity_Images (entity_id, image_hash, role) VALUES (?, ?, ?)");
                    ins.bind(1, request.target_artist_id);
                    ins.bind(2, hash);
                    if (role.has_value()) {
                        ins.bind(3, *role);
                    } else {
                        ins.bind(3);
                    }
                    const int inserted = ins.exec();
                    ins.reset();
                    if (inserted == 0) {
                        return tl::unexpected(Error{
                            ErrorType::DatabaseError,
                            "Failed to insert merged Entity_Images row for image: " + hash});
                    }
                    result.merged_image_count += inserted;
                }
            }
            {
                std::unordered_set<std::string> target_texts;
                {
                    SQLite::Statement stmt(
                        db, "SELECT text_hash FROM Entity_Text WHERE entity_id = ?");
                    stmt.bind(1, request.target_artist_id);
                    while (stmt.executeStep()) {
                        target_texts.insert(stmt.getColumn(0).getString());
                    }
                    stmt.reset();
                }
                std::map<std::string, std::string> best_source_texts;
                for (const auto &[src_id, _] : source_artists) {
                    SQLite::Statement stmt(
                        db, "SELECT text_hash, role FROM Entity_Text WHERE entity_id = ?");
                    stmt.bind(1, src_id);
                    while (stmt.executeStep()) {
                        std::string hash = stmt.getColumn(0).getString();
                        if (target_texts.find(hash) != target_texts.end()) {
                            continue;
                        }
                        std::string role = stmt.getColumn(1).getString();
                        auto it = best_source_texts.find(hash);
                        if (it == best_source_texts.end()) {
                            best_source_texts.emplace(std::move(hash), std::move(role));
                        } else if (is_better_text_role(role, it->second)) {
                            it->second = std::move(role);
                        }
                    }
                    stmt.reset();
                }
                for (const auto &[hash, role] : best_source_texts) {
                    SQLite::Statement ins(
                        db, "INSERT INTO Entity_Text (entity_id, text_hash, role) VALUES (?, ?, ?)");
                    ins.bind(1, request.target_artist_id);
                    ins.bind(2, hash);
                    ins.bind(3, role);
                    const int inserted = ins.exec();
                    ins.reset();
                    if (inserted == 0) {
                        return tl::unexpected(Error{
                            ErrorType::DatabaseError,
                            "Failed to insert merged Entity_Text row for text: " + hash});
                    }
                    result.merged_text_count += inserted;
                }
            }

            const std::string tgt_norm = normalize_artist_name(*target_name_opt);
            for (const auto &[src_id, src_name] : source_artists) {
                {
                    SQLite::Statement stmt(
                        db,
                        "INSERT OR IGNORE INTO Entity_Tag (entity_id, tag_id) "
                        "SELECT ?, tag_id FROM Entity_Tag WHERE entity_id = ?");
                    stmt.bind(1, request.target_artist_id);
                    stmt.bind(2, src_id);
                    result.merged_tag_count += stmt.exec();
                    stmt.reset();
                }

                // Transfer existing Artist_Alias rows from source to target
                {
                    SQLite::Statement sel(
                        db,
                        "SELECT alias_name, alias_normalized, source, created_at "
                        "FROM Artist_Alias WHERE artist_id = ? ORDER BY alias_name ASC");
                    sel.bind(1, src_id);
                    struct AliasRow {
                        std::string alias_name;
                        std::string alias_normalized;
                        std::string source;
                        std::string created_at;
                    };
                    std::vector<AliasRow> rows;
                    while (sel.executeStep()) {
                        rows.push_back(AliasRow{
                            sel.getColumn(0).getString(),
                            sel.getColumn(1).getString(),
                            sel.getColumn(2).getString(),
                            sel.getColumn(3).isNull() ? "" : sel.getColumn(3).getString(),
                        });
                    }
                    sel.reset();

                    for (const auto &row : rows) {
                        if (row.alias_normalized.empty() || row.alias_normalized == tgt_norm) {
                            continue;
                        }
                        SQLite::Statement ins(
                            db,
                            "INSERT OR IGNORE INTO Artist_Alias "
                            "(id, artist_id, alias_name, alias_normalized, source, created_at) "
                            "VALUES (?, ?, ?, ?, ?, COALESCE(NULLIF(?, ''), datetime('now')))");
                        ins.bind(1, UuidGenerator::generate_v4());
                        ins.bind(2, request.target_artist_id);
                        ins.bind(3, row.alias_name);
                        ins.bind(4, row.alias_normalized);
                        ins.bind(5, row.source);
                        ins.bind(6, row.created_at);
                        if (ins.exec() > 0) {
                            result.aliases_added.push_back(row.alias_name);
                        }
                        ins.reset();
                    }
                }

                // Record source artist canonical name as 'merge' alias if enabled
                if (request.record_source_names_as_aliases && !contains_nul(src_name)) {
                    const std::string trimmed_src = utils::trim_unicode_whitespace(src_name);
                    const std::string src_norm = normalize_artist_name(trimmed_src);
                    if (!src_norm.empty() && src_norm != tgt_norm) {
                        SQLite::Statement ins(
                            db,
                            "INSERT OR IGNORE INTO Artist_Alias "
                            "(id, artist_id, alias_name, alias_normalized, source) "
                            "VALUES (?, ?, ?, ?, 'merge')");
                        ins.bind(1, UuidGenerator::generate_v4());
                        ins.bind(2, request.target_artist_id);
                        ins.bind(3, trimmed_src);
                        ins.bind(4, src_norm);
                        if (ins.exec() > 0) {
                            result.aliases_added.push_back(trimmed_src);
                        }
                        ins.reset();
                    }
                }
            }

            // 5. Delete source Artist & Entity rows (cascades Track_Artist, Artist_Alias, Entity_*)
            for (const auto &[src_id, _] : source_artists) {
                {
                    SQLite::Statement del_art(db, "DELETE FROM Artist WHERE id = ?");
                    del_art.bind(1, src_id);
                    const int affected = del_art.exec();
                    del_art.reset();
                    if (affected == 0) {
                        return tl::unexpected(Error{
                            ErrorType::DatabaseError,
                            "Failed to delete source Artist row during merge: " + src_id});
                    }
                }
                {
                    SQLite::Statement del_ent(
                        db, "DELETE FROM Entity WHERE id = ? AND entity_type = 'artist'");
                    del_ent.bind(1, src_id);
                    const int affected = del_ent.exec();
                    del_ent.reset();
                    if (affected == 0) {
                        return tl::unexpected(Error{
                            ErrorType::DatabaseError,
                            "Failed to delete source Entity row during merge: " + src_id});
                    }
                }
            }

            if (auto touch_res = touch_entity_updated_at(db, request.target_artist_id); !touch_res) {
                return tl::unexpected(touch_res.error());
            }
            return result;
        });
    } catch (const SQLite::Exception &e) {
        const int ext = e.getExtendedErrorCode();
        if (ext == SQLITE_CONSTRAINT_UNIQUE || ext == SQLITE_CONSTRAINT_PRIMARYKEY) {
            return tl::unexpected(Error{ErrorType::Conflict, e.what()});
        }
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    }
}

tl::expected<SplitArtistResult, Error> ArtistGovernanceService::split_artist(
    const SplitArtistRequest &request) {
    if (is_blank_or_invalid_id(request.source_artist_id)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "source_artist_id must not be empty, contain NUL bytes, or contain invalid UTF-8."});
    }
    if (request.targets.empty()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "targets must not be empty."});
    }
    if (request.track_ids.has_value()) {
        if (request.track_ids->empty()) {
            return tl::unexpected(Error{
                ErrorType::InvalidValue,
                "track_ids must not be empty when provided."});
        }
        for (const auto &tid : *request.track_ids) {
            if (is_blank_or_invalid_id(tid)) {
                return tl::unexpected(Error{
                    ErrorType::InvalidValue,
                    "track_ids must not be empty, contain NUL bytes, or contain invalid UTF-8."});
            }
        }
    }

    for (const auto &t : request.targets) {
        if (auto err = validate_split_target(t, request.source_artist_id); !err) {
            return tl::unexpected(err.error());
        }
    }
    for (const auto &alias_input : request.aliases_to_record) {
        if (auto err = validate_alias_record_input(alias_input); !err) {
            return tl::unexpected(err.error());
        }
    }

    try {
        return m_db_context.with_transaction([&]() -> tl::expected<SplitArtistResult, Error> {
            auto &db = m_db_context.get_db();
            auto source_name_opt = get_artist_name(db, request.source_artist_id);
            if (!source_name_opt.has_value()) {
                return tl::unexpected(
                    Error{ErrorType::ArtistNotFound, "Source artist not found: " + request.source_artist_id});
            }
            const std::string source_norm = normalize_artist_name(*source_name_opt);

            std::unordered_set<std::string> track_filter;
            if (request.track_ids.has_value()) {
                for (const auto &tid : *request.track_ids) {
                    if (!track_exists(db, tid)) {
                        return tl::unexpected(Error{ErrorType::TrackNotFound, "Track not found: " + tid});
                    }
                    track_filter.insert(tid);
                }
            }

            // Collect affected Track_Artist rows BEFORE resolving/creating any target artists
            struct SourceTrackRow {
                std::string track_id;
                ArtistRole role;
                std::optional<int> position;
            };
            std::vector<SourceTrackRow> affected_rows;
            {
                SQLite::Statement stmt(
                    db,
                    "SELECT track_id, COALESCE(role, 'main'), position "
                    "FROM Track_Artist WHERE artist_id = ? ORDER BY track_id ASC");
                stmt.bind(1, request.source_artist_id);
                while (stmt.executeStep()) {
                    std::string tid = stmt.getColumn(0).getString();
                    if (request.track_ids.has_value() &&
                        track_filter.find(tid) == track_filter.end()) {
                        continue;
                    }
                    ArtistRole role = ArtistRoleMapper::from_string(stmt.getColumn(1).getString())
                                          .value_or(ArtistRole::Main);
                    std::optional<int> pos;
                    if (!stmt.getColumn(2).isNull()) {
                        pos = stmt.getColumn(2).getInt();
                    }
                    affected_rows.push_back(SourceTrackRow{std::move(tid), role, pos});
                }
                stmt.reset();
            }

            // Load normalized Artist index ONCE if any target or alias looks up by name,
            // avoiding O(K * N) full-table scans while holding the SQLite write lock.
            ArtistNormCache artist_cache;
            bool need_name_cache = false;
            for (const auto &t : request.targets) {
                if (t.name.has_value()) {
                    need_name_cache = true;
                    break;
                }
            }
            if (!need_name_cache) {
                for (const auto &a : request.aliases_to_record) {
                    if (a.canonical_artist_name.has_value()) {
                        need_name_cache = true;
                        break;
                    }
                }
            }
            if (need_name_cache) {
                artist_cache.load(db);
            }

            // Pre-validate all targets without mutating DB, rejecting any self-target (by ID, name, or alias)
            // and propagating 409 Conflict when a target name matches multiple canonical artists.
            std::vector<std::optional<std::string>> pre_resolved_ids;
            pre_resolved_ids.reserve(request.targets.size());
            for (const auto &t : request.targets) {
                std::optional<std::string> resolved_id;
                if (t.artist_id.has_value()) {
                    if (!get_artist_name(db, *t.artist_id).has_value()) {
                        return tl::unexpected(Error{ErrorType::ArtistNotFound, "Artist not found: " + *t.artist_id});
                    }
                    resolved_id = *t.artist_id;
                } else {
                    const std::string trimmed_name = utils::trim_unicode_whitespace(*t.name);
                    const std::string target_norm = normalize_artist_name(trimmed_name);
                    if (!source_norm.empty() && target_norm == source_norm) {
                        return tl::unexpected(Error{
                            ErrorType::InvalidValue,
                            "Split target cannot be the same as source_artist_id."});
                    }
                    auto unique_res = artist_cache.find_unique_by_norm(target_norm, trimmed_name);
                    if (!unique_res) {
                        return tl::unexpected(unique_res.error());
                    }
                    if (unique_res->has_value()) {
                        resolved_id = (*unique_res)->first;
                    } else {
                        SQLite::Statement stmt(
                            db, "SELECT DISTINCT artist_id FROM Artist_Alias WHERE alias_normalized = ? LIMIT 2");
                        stmt.bind(1, target_norm);
                        std::vector<std::string> matches;
                        while (stmt.executeStep()) {
                            matches.push_back(stmt.getColumn(0).getString());
                        }
                        stmt.reset();
                        if (matches.size() == 1) {
                            resolved_id = matches[0];
                        } else if (matches.size() > 1) {
                            return tl::unexpected(Error{
                                ErrorType::Conflict,
                                "Ambiguous artist alias (multiple artists share alias): " + trimmed_name});
                        }
                    }
                }
                if (resolved_id.has_value() && *resolved_id == request.source_artist_id) {
                    return tl::unexpected(Error{
                        ErrorType::InvalidValue,
                        "Split target cannot be the same as source_artist_id."});
                }
                pre_resolved_ids.push_back(std::move(resolved_id));
            }

            // Pre-validate and cache aliases_to_record before any DB mutation.
            // Planned target names are only accepted when affected_rows is non-empty (so new targets
            // will actually be created); on zero-match split, nonexistent targets fail with ArtistNotFound.
            std::unordered_map<std::string, std::string> planned_target_names_by_norm;
            if (!affected_rows.empty()) {
                for (size_t i = 0; i < request.targets.size(); ++i) {
                    if (!pre_resolved_ids[i].has_value() && request.targets[i].name.has_value()) {
                        const std::string trimmed = utils::trim_unicode_whitespace(*request.targets[i].name);
                        const std::string norm = normalize_artist_name(trimmed);
                        if (!norm.empty()) {
                            planned_target_names_by_norm.emplace(norm, trimmed);
                        }
                    }
                }
            }

            struct PreResolvedAlias {
                std::string alias_name;
                std::string alias_norm;
                std::string source;
                std::optional<std::string> existing_artist_id;
                std::string target_norm; // canonical norm of target artist (for self-alias check & planned lookup)
            };
            std::vector<PreResolvedAlias> pre_resolved_aliases;
            pre_resolved_aliases.reserve(request.aliases_to_record.size());

            for (const auto &alias_input : request.aliases_to_record) {
                const std::string trimmed_alias = utils::trim_unicode_whitespace(alias_input.alias_name);
                const std::string alias_norm = normalize_artist_name(trimmed_alias);

                PreResolvedAlias entry;
                entry.alias_name = trimmed_alias;
                entry.alias_norm = alias_norm;
                entry.source = alias_input.source;

                if (alias_input.artist_id.has_value()) {
                    auto name_opt = get_artist_name(db, *alias_input.artist_id);
                    if (!name_opt.has_value()) {
                        return tl::unexpected(Error{ErrorType::ArtistNotFound, "Artist not found: " + *alias_input.artist_id});
                    }
                    entry.existing_artist_id = *alias_input.artist_id;
                    entry.target_norm = normalize_artist_name(*name_opt);
                } else {
                    const std::string trimmed_canon = utils::trim_unicode_whitespace(*alias_input.canonical_artist_name);
                    const std::string canon_norm = normalize_artist_name(trimmed_canon);
                    auto unique_res = artist_cache.find_unique_by_norm(canon_norm, trimmed_canon);
                    if (!unique_res) {
                        return tl::unexpected(unique_res.error());
                    }
                    if (unique_res->has_value()) {
                        entry.existing_artist_id = (*unique_res)->first;
                        entry.target_norm = normalize_artist_name((*unique_res)->second);
                    } else if (planned_target_names_by_norm.find(canon_norm) != planned_target_names_by_norm.end()) {
                        entry.target_norm = canon_norm;
                    } else {
                        return tl::unexpected(Error{
                            ErrorType::ArtistNotFound,
                            "Artist not found for canonical name: " + trimmed_canon});
                    }
                }

                if (!entry.target_norm.empty() && entry.alias_norm == entry.target_norm) {
                    return tl::unexpected(Error{
                        ErrorType::InvalidValue,
                        "Alias name must not match canonical artist name."});
                }
                pre_resolved_aliases.push_back(std::move(entry));
            }

            auto record_aliases_in_tx = [&](
                                            const std::unordered_map<std::string, std::string> &created_by_norm,
                                            bool source_was_deleted,
                                            SplitArtistResult &out_result) -> tl::expected<void, Error> {
                for (const auto &entry : pre_resolved_aliases) {
                    std::string target_id;
                    if (entry.existing_artist_id.has_value()) {
                        target_id = *entry.existing_artist_id;
                        if (source_was_deleted && target_id == request.source_artist_id) {
                            return tl::unexpected(Error{
                                ErrorType::ArtistNotFound,
                                "Artist not found: " + target_id});
                        }
                    } else {
                        auto it = created_by_norm.find(entry.target_norm);
                        if (it == created_by_norm.end()) {
                            return tl::unexpected(Error{
                                ErrorType::ArtistNotFound,
                                "Artist not found for alias target."});
                        }
                        target_id = it->second;
                    }

                    SQLite::Statement ins(
                        db,
                        "INSERT OR IGNORE INTO Artist_Alias "
                        "(id, artist_id, alias_name, alias_normalized, source) "
                        "VALUES (?, ?, ?, ?, ?)");
                    ins.bind(1, UuidGenerator::generate_v4());
                    ins.bind(2, target_id);
                    ins.bind(3, entry.alias_name);
                    ins.bind(4, entry.alias_norm);
                    ins.bind(5, entry.source);
                    const int inserted = ins.exec();
                    ins.reset();
                    if (inserted > 0) {
                        out_result.aliases_added.push_back(entry.alias_name);
                        if (auto touch_res = touch_entity_updated_at(db, target_id); !touch_res) {
                            return tl::unexpected(touch_res.error());
                        }
                    }
                }
                return {};
            };

            // When no tracks match source_artist_id (or track_ids filter), return early without
            // creating orphaned target artists or deleting the source artist, while still
            // recording any validated aliases_to_record pointing to existing artists.
            if (affected_rows.empty()) {
                SplitArtistResult result;
                result.source_artist_id = request.source_artist_id;
                result.source_deleted = false;
                result.affected_track_count = 0;
                std::unordered_set<std::string> seen_existing;
                for (const auto &existing_id : pre_resolved_ids) {
                    if (existing_id.has_value() && seen_existing.insert(*existing_id).second) {
                        result.target_artist_ids.push_back(*existing_id);
                    }
                }
                std::unordered_map<std::string, std::string> no_created;
                if (auto rec_res = record_aliases_in_tx(no_created, false, result); !rec_res) {
                    return tl::unexpected(rec_res.error());
                }
                return result;
            }

            struct ResolvedTarget {
                std::string artist_id;
                std::optional<ArtistRole> role;
                std::optional<int> position;
            };
            std::vector<ResolvedTarget> resolved_targets;
            resolved_targets.reserve(request.targets.size());
            std::vector<std::string> unique_target_ids;
            std::unordered_set<std::string> seen_target_ids;

            std::unordered_map<std::string, std::string> created_target_by_norm;
            for (size_t i = 0; i < request.targets.size(); ++i) {
                const auto &t = request.targets[i];
                std::string resolved_id;
                if (pre_resolved_ids[i].has_value()) {
                    resolved_id = *pre_resolved_ids[i];
                } else {
                    const std::string trimmed = utils::trim_unicode_whitespace(*t.name);
                    const std::string norm = normalize_artist_name(trimmed);
                    if (auto it = created_target_by_norm.find(norm); it != created_target_by_norm.end()) {
                        resolved_id = it->second;
                    } else {
                        auto aid_res = create_artist_in_tx(db, trimmed);
                        if (!aid_res) {
                            return tl::unexpected(aid_res.error());
                        }
                        resolved_id = std::move(*aid_res);
                        created_target_by_norm.emplace(norm, resolved_id);
                    }
                }
                if (seen_target_ids.insert(resolved_id).second) {
                    unique_target_ids.push_back(resolved_id);
                }
                resolved_targets.push_back(ResolvedTarget{std::move(resolved_id), t.role, t.position});
            }

            SplitArtistResult result;
            result.source_artist_id = request.source_artist_id;
            result.target_artist_ids = std::move(unique_target_ids);
            result.affected_track_count = static_cast<int64_t>(affected_rows.size());

            for (const auto &row : affected_rows) {
                // Remove source link
                {
                    SQLite::Statement del(
                        db, "DELETE FROM Track_Artist WHERE track_id = ? AND artist_id = ?");
                    del.bind(1, row.track_id);
                    del.bind(2, request.source_artist_id);
                    const int affected = del.exec();
                    del.reset();
                    if (affected == 0) {
                        return tl::unexpected(Error{
                            ErrorType::DatabaseError,
                            "Failed to delete source Track_Artist row during split for track: " + row.track_id});
                    }
                }

                // Load any other existing artists on this track for conflict dedup
                std::unordered_map<std::string, RolePosition> track_map;
                {
                    SQLite::Statement sel(
                        db,
                        "SELECT artist_id, COALESCE(role, 'main'), position "
                        "FROM Track_Artist WHERE track_id = ?");
                    sel.bind(1, row.track_id);
                    while (sel.executeStep()) {
                        RolePosition rp;
                        rp.role = ArtistRoleMapper::from_string(sel.getColumn(1).getString())
                                      .value_or(ArtistRole::Main);
                        if (!sel.getColumn(2).isNull()) {
                            rp.position = sel.getColumn(2).getInt();
                        }
                        track_map.emplace(sel.getColumn(0).getString(), rp);
                    }
                    sel.reset();
                }

                // Merge resolved targets into track_map with role-weight dedup
                std::unordered_set<std::string> dirty_artists;
                for (const auto &target : resolved_targets) {
                    RolePosition cand{
                        target.role.value_or(row.role),
                        target.position.has_value() ? target.position : row.position,
                    };
                    auto it = track_map.find(target.artist_id);
                    if (it == track_map.end()) {
                        track_map.emplace(target.artist_id, cand);
                        dirty_artists.insert(target.artist_id);
                    } else if (is_better_role_position(cand, it->second)) {
                        it->second = cand;
                        dirty_artists.insert(target.artist_id);
                    }
                }

                for (const auto &aid : dirty_artists) {
                    const auto &rp = track_map.at(aid);
                    SQLite::Statement ins(
                        db,
                        "INSERT INTO Track_Artist (track_id, artist_id, role, position) "
                        "VALUES (?, ?, ?, ?) "
                        "ON CONFLICT(track_id, artist_id) DO UPDATE SET "
                        "role = excluded.role, position = excluded.position");
                    ins.bind(1, row.track_id);
                    ins.bind(2, aid);
                    ins.bind(3, ArtistRoleMapper::to_string(rp.role));
                    if (rp.position.has_value()) {
                        ins.bind(4, *rp.position);
                    } else {
                        ins.bind(4);
                    }
                    const int inserted = ins.exec();
                    ins.reset();
                    if (inserted == 0) {
                        return tl::unexpected(Error{
                            ErrorType::DatabaseError,
                            "Failed to upsert Track_Artist row during split for track: " + row.track_id});
                    }
                }

                if (auto touch_res = touch_entity_updated_at(db, row.track_id); !touch_res) {
                    return tl::unexpected(touch_res.error());
                }
            }

            // Delete source only if ALL associations (tracks, aliases, images, tags, text) are empty
            // BEFORE recording aliases so any alias targeting the deleted source fails cleanly with
            // ArtistNotFound and rolls back.
            if (request.delete_source_if_empty &&
                !has_any_remaining_artist_references(db, request.source_artist_id)) {
                {
                    SQLite::Statement del_art(db, "DELETE FROM Artist WHERE id = ?");
                    del_art.bind(1, request.source_artist_id);
                    const int affected = del_art.exec();
                    del_art.reset();
                    if (affected == 0) {
                        return tl::unexpected(Error{
                            ErrorType::DatabaseError,
                            "Failed to delete source Artist row during split: " + request.source_artist_id});
                    }
                }
                {
                    SQLite::Statement del_ent(
                        db, "DELETE FROM Entity WHERE id = ? AND entity_type = 'artist'");
                    del_ent.bind(1, request.source_artist_id);
                    const int affected = del_ent.exec();
                    del_ent.reset();
                    if (affected == 0) {
                        return tl::unexpected(Error{
                            ErrorType::DatabaseError,
                            "Failed to delete source Entity row during split: " + request.source_artist_id});
                    }
                }
                result.source_deleted = true;
            }

            if (auto rec_res = record_aliases_in_tx(created_target_by_norm, result.source_deleted, result);
                !rec_res) {
                return tl::unexpected(rec_res.error());
            }

            return result;
        });
    } catch (const SQLite::Exception &e) {
        const int ext = e.getExtendedErrorCode();
        if (ext == SQLITE_CONSTRAINT_UNIQUE || ext == SQLITE_CONSTRAINT_PRIMARYKEY) {
            return tl::unexpected(Error{ErrorType::Conflict, e.what()});
        }
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    }
}

json ArtistGovernanceService::to_json(const ArtistAlias &alias) {
    return json{
        {"id", alias.id},
        {"artist_id", alias.artist_id},
        {"artist_name", alias.artist_name},
        {"alias_name", alias.alias_name},
        {"alias_normalized", alias.alias_normalized},
        {"source", alias.source},
        {"created_at", alias.created_at},
    };
}

json ArtistGovernanceService::to_json(const ArtistNameResolution &res) {
    json matches = json::array();
    for (const auto &m : res.matches) {
        json entry{
            {"artist_id", m.artist_id},
            {"name", m.name},
            {"matched_via", m.matched_via},
        };
        if (m.alias_name.has_value()) {
            entry["alias_name"] = *m.alias_name;
        }
        matches.push_back(std::move(entry));
    }
    return json{
        {"normalized", res.normalized},
        {"matches", std::move(matches)},
    };
}

json ArtistGovernanceService::to_json(const MergeArtistPreviewResult &res) {
    json conflicts = json::array();
    for (const auto &c : res.role_conflicts) {
        json entry{
            {"track_id", c.track_id},
            {"target_role", c.target_role},
            {"source_artist_id", c.source_artist_id},
            {"source_role", c.source_role},
            {"resolved_role", c.resolved_role},
        };
        if (c.target_position.has_value()) {
            entry["target_position"] = *c.target_position;
        }
        if (c.source_position.has_value()) {
            entry["source_position"] = *c.source_position;
        }
        if (c.resolved_position.has_value()) {
            entry["resolved_position"] = *c.resolved_position;
        }
        conflicts.push_back(std::move(entry));
    }
    return json{
        {"migrated_track_count", res.migrated_track_count},
        {"role_conflicts", std::move(conflicts)},
        {"merged_image_count", res.merged_image_count},
        {"merged_tag_count", res.merged_tag_count},
        {"merged_text_count", res.merged_text_count},
        {"aliases_to_add", res.aliases_to_add},
    };
}

json ArtistGovernanceService::to_json(const MergeArtistResult &res) {
    return json{
        {"target_artist_id", res.target_artist_id},
        {"merged_source_artist_ids", res.merged_source_artist_ids},
        {"migrated_track_count", res.migrated_track_count},
        {"merged_image_count", res.merged_image_count},
        {"merged_tag_count", res.merged_tag_count},
        {"merged_text_count", res.merged_text_count},
        {"aliases_added", res.aliases_added},
    };
}

json ArtistGovernanceService::to_json(const SplitArtistResult &res) {
    return json{
        {"source_artist_id", res.source_artist_id},
        {"source_deleted", res.source_deleted},
        {"affected_track_count", res.affected_track_count},
        {"target_artist_ids", res.target_artist_ids},
        {"aliases_added", res.aliases_added},
    };
}

} // namespace lyra
