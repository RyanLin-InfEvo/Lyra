// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include <SQLiteCpp/SQLiteCpp.h>
#include <sqlite3.h>
#include <algorithm>
#include <nlohmann/json.hpp>
#include <cstdint>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <set>
#include <string>
#include <unordered_map>
#include <vector>

#include "../src/models/artist.h"
#include "../src/models/artist_alias.h"
#include "../src/models/audio.h"
#include "../src/models/relation_types.h"
#include "../src/models/track.h"
#include "../src/services/artist_governance_service.h"
#include "../src/services/database_context.h"
#include "../src/services/ingestion_service.h"
#include "../src/services/repositories/sqlite/sqlite_album_repository.h"
#include "../src/services/repositories/sqlite/sqlite_artist_repository.h"
#include "../src/services/repositories/sqlite/sqlite_asset_repository.h"
#include "../src/services/repositories/sqlite/sqlite_audio_repository.h"
#include "../src/services/repositories/sqlite/sqlite_track_repository.h"
#include "../src/utils/audio_helper.h"
#include "../src/utils/uuid_generator.h"

namespace fs = std::filesystem;
using namespace lyra;

namespace {

// Non-strippable check macro: evaluates `cond` unconditionally even under -DNDEBUG.
#define LYRA_CHECK(cond)                                                                         \
    do {                                                                                         \
        if (!(cond)) {                                                                           \
            std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " (" << __func__            \
                      << "): check failed: " << #cond << "\n";                                   \
            std::abort();                                                                        \
        }                                                                                        \
    } while (0)

void remove_db_files(const std::string &db_path) {
    std::error_code ec;
    fs::remove(db_path, ec);
    fs::remove(db_path + "-wal", ec);
    fs::remove(db_path + "-shm", ec);
}

std::string make_temp_db(const std::string &tag) {
    auto p = fs::temp_directory_path() / ("lyra_" + tag + "_" + UuidGenerator::generate_v4() + ".db");
    return p.string();
}

struct TempDbGuard {
    std::string path;

    explicit TempDbGuard(const std::string &tag) : path(make_temp_db(tag)) {
        SqliteDatabaseContext::invalidate_all_connections();
        remove_db_files(path);
    }

    ~TempDbGuard() {
        SqliteDatabaseContext::invalidate_all_connections();
        remove_db_files(path);
    }

    TempDbGuard(const TempDbGuard &) = delete;
    TempDbGuard &operator=(const TempDbGuard &) = delete;
};

struct TempDirGuard {
    fs::path path;

    explicit TempDirGuard(fs::path dir_path) : path(std::move(dir_path)) {}

    ~TempDirGuard() {
        std::error_code ec;
        fs::remove_all(path, ec);
    }

    TempDirGuard(const TempDirGuard &) = delete;
    TempDirGuard &operator=(const TempDirGuard &) = delete;
};

struct SqliteTraceGuard {
    sqlite3 *handle = nullptr;

    SqliteTraceGuard(sqlite3 *db, unsigned mask, int (*cb)(unsigned, void *, void *, void *), void *ctx)
        : handle(db) {
        LYRA_CHECK(handle != nullptr);
        sqlite3_trace_v2(handle, mask, cb, ctx);
    }

    ~SqliteTraceGuard() {
        if (handle) {
            sqlite3_trace_v2(handle, 0, nullptr, nullptr);
        }
    }

    SqliteTraceGuard(const SqliteTraceGuard &) = delete;
    SqliteTraceGuard &operator=(const SqliteTraceGuard &) = delete;
};

void write_tiny_wav(const fs::path &wav_path) {
    // 0.1s of 16-bit mono 44100Hz silence (4410 samples = 8820 bytes)
    const uint32_t sample_rate = 44100;
    const uint16_t num_channels = 1;
    const uint16_t bits_per_sample = 16;
    const uint32_t num_samples = 4410;
    const uint32_t data_bytes = num_samples * num_channels * (bits_per_sample / 8);
    const uint32_t riff_size = 36 + data_bytes;
    const uint32_t byte_rate = sample_rate * num_channels * (bits_per_sample / 8);
    const uint16_t block_align = num_channels * (bits_per_sample / 8);

    std::ofstream out(wav_path, std::ios::binary);
    LYRA_CHECK(out.is_open());
    auto write_u16 = [&](uint16_t v) { out.write(reinterpret_cast<const char *>(&v), 2); };
    auto write_u32 = [&](uint32_t v) { out.write(reinterpret_cast<const char *>(&v), 4); };

    out.write("RIFF", 4);
    write_u32(riff_size);
    out.write("WAVE", 4);
    out.write("fmt ", 4);
    write_u32(16); // PCM chunk size
    write_u16(1);  // PCM format
    write_u16(num_channels);
    write_u32(sample_rate);
    write_u32(byte_rate);
    write_u16(block_align);
    write_u16(bits_per_sample);
    out.write("data", 4);
    write_u32(data_bytes);
    std::vector<char> silence(data_bytes, 0);
    out.write(silence.data(), static_cast<std::streamsize>(silence.size()));
    out.flush();
    LYRA_CHECK(out.good());
    out.close();
    LYRA_CHECK(!out.fail());
}

void seed_image_for_entity(
    SQLite::Database &db,
    const std::string &entity_id,
    const std::string &image_hash,
    const std::string &role) {
    {
        SQLite::Statement ins_asset(
            db,
            "INSERT OR IGNORE INTO Asset (file_hash, mime_type, asset_type, file_size) "
            "VALUES (?, 'image/png', 'image', 128)");
        ins_asset.bind(1, image_hash);
        ins_asset.exec();
        ins_asset.reset();
    }
    {
        SQLite::Statement ins_img(
            db,
            "INSERT OR IGNORE INTO Image (image_hash, file_hash, width, height) "
            "VALUES (?, ?, 64, 64)");
        ins_img.bind(1, image_hash);
        ins_img.bind(2, image_hash);
        ins_img.exec();
        ins_img.reset();
    }
    {
        SQLite::Statement ins_link(
            db,
            "INSERT OR IGNORE INTO Entity_Images (entity_id, image_hash, role) VALUES (?, ?, ?)");
        ins_link.bind(1, entity_id);
        ins_link.bind(2, image_hash);
        ins_link.bind(3, role);
        ins_link.exec();
        ins_link.reset();
    }
}

void test_normalize_artist_name() {
    LYRA_CHECK(normalize_artist_name("  YOASOBI  ") == "yoasobi");
    LYRA_CHECK(normalize_artist_name("  Kenshi   \t\n  Yonezu  ") == "kenshi yonezu");
    LYRA_CHECK(normalize_artist_name("A\r\n\v\f   B   C") == "a b c");
    LYRA_CHECK(normalize_artist_name("   \t  ") == "");
    LYRA_CHECK(normalize_artist_name("米津  玄師") == "米津 玄師");
    std::cout << "[PASS] test_normalize_artist_name\n";
}

void test_ffprobe_flat_parsing() {
    // 1. Duplicate format.tags.ARTIST lines (preserving multi-value keys)
    const std::string flat_dup =
        "format.tags.TITLE=\"Idol \\\"Live\\\"\"\n"
        "format.tags.ARTIST=\"YOASOBI\"\n"
        "format.tags.ARTIST=\"Ayase\"\n"
        "format.tags.ARTIST=\"ikura\"\n"
        "format.tags.ALBUM_ARTIST=\"YOASOBI\"\n"
        "format.tags.COMPOSER=\"Ayase\"\n"
        "format.tags.ALBUM=\"THE BOOK 3\"\n"
        "format.tags.TRACKNUMBER=\"1/10\"\n";

    auto parsed = utils::AudioHelper::parse_ffprobe_flat_tags(flat_dup);
    LYRA_CHECK(parsed.title.has_value() && *parsed.title == "Idol \"Live\"");
    LYRA_CHECK(parsed.raw_artist.has_value() && *parsed.raw_artist == "YOASOBI");
    LYRA_CHECK(parsed.album_artist.has_value() && *parsed.album_artist == "YOASOBI");
    LYRA_CHECK(parsed.composer.has_value() && *parsed.composer == "Ayase");
    LYRA_CHECK(parsed.album.has_value() && *parsed.album == "THE BOOK 3");
    LYRA_CHECK(parsed.track.has_value() && *parsed.track == "1/10");
    LYRA_CHECK(parsed.raw_artists.size() == 3);
    LYRA_CHECK(parsed.raw_artists[0] == "YOASOBI");
    LYRA_CHECK(parsed.raw_artists[1] == "Ayase");
    LYRA_CHECK(parsed.raw_artists[2] == "ikura");

    // 2. FFmpeg Vorbis semicolon-joined ARTIST + audio stream tags + case-insensitive dedup
    const std::string flat_semi =
        "streams.stream.0.codec_type=\"audio\"\n"
        "streams.stream.0.tags.ARTIST=\"Artist A; Artist B; artist a;  ARTIST   B \"\n"
        "streams.stream.0.tags.composer=\"Bach\"\n";
    auto parsed2 = utils::AudioHelper::parse_ffprobe_flat_tags(flat_semi);
    LYRA_CHECK(parsed2.raw_artist.has_value() &&
           *parsed2.raw_artist == "Artist A; Artist B; artist a;  ARTIST   B");
    LYRA_CHECK(parsed2.raw_artists.size() == 2);
    LYRA_CHECK(parsed2.raw_artists[0] == "Artist A");
    LYRA_CHECK(parsed2.raw_artists[1] == "Artist B");
    LYRA_CHECK(parsed2.composer.has_value() && *parsed2.composer == "Bach");

    // 3. ID3v2.4 NUL-separated values (\x00 and literal \0)
    const std::string flat_nul = "format.tags.artist=\"Alpha\\x00Beta\\0Gamma\"\n";
    auto parsed3 = utils::AudioHelper::parse_ffprobe_flat_tags(flat_nul);
    LYRA_CHECK(parsed3.raw_artists.size() == 3);
    LYRA_CHECK(parsed3.raw_artists[0] == "Alpha");
    LYRA_CHECK(parsed3.raw_artists[1] == "Beta");
    LYRA_CHECK(parsed3.raw_artists[2] == "Gamma");

    // 4. Plural ARTISTS tag preferred over singular display ARTIST
    const std::string flat_plural =
        "format.tags.ARTIST=\"A feat. B\"\n"
        "format.tags.ARTISTS=\"A\"\n"
        "format.tags.ARTISTS=\"B\"\n";
    auto parsed4 = utils::AudioHelper::parse_ffprobe_flat_tags(flat_plural);
    LYRA_CHECK(parsed4.raw_artist.has_value() && *parsed4.raw_artist == "A feat. B");
    LYRA_CHECK(parsed4.raw_artists.size() == 2);
    LYRA_CHECK(parsed4.raw_artists[0] == "A");
    LYRA_CHECK(parsed4.raw_artists[1] == "B");

    // 5. Regression (Finding 1): Non-audio streams (e.g. video attached_pic) must be ignored
    const std::string flat_video_stream =
        "streams.stream.0.tags.ARTIST=\"Cover Art Designer\"\n"
        "streams.stream.0.tags.TITLE=\"Front Cover\"\n"
        "streams.stream.0.codec_type=\"video\"\n"
        "streams.stream.0.disposition.attached_pic=1\n"
        "streams.stream.1.codec_type=\"audio\"\n"
        "streams.stream.1.tags.ARTIST=\"Actual Performer\"\n"
        "streams.stream.1.tags.TITLE=\"Actual Track\"\n";
    auto parsed5 = utils::AudioHelper::parse_ffprobe_flat_tags(flat_video_stream);
    LYRA_CHECK(parsed5.title.has_value() && *parsed5.title == "Actual Track");
    LYRA_CHECK(parsed5.raw_artist.has_value() && *parsed5.raw_artist == "Actual Performer");
    LYRA_CHECK(parsed5.raw_artists.size() == 1);
    LYRA_CHECK(parsed5.raw_artists[0] == "Actual Performer");

    // Also verify video-only stream tags yield empty results
    const std::string flat_video_only =
        "streams.stream.0.codec_type=\"video\"\n"
        "streams.stream.0.tags.ARTIST=\"Cover Only\"\n"
        "streams.stream.0.tags.TITLE=\"Cover Title\"\n";
    auto parsed6 = utils::AudioHelper::parse_ffprobe_flat_tags(flat_video_only);
    LYRA_CHECK(!parsed6.title.has_value());
    LYRA_CHECK(!parsed6.raw_artist.has_value());
    LYRA_CHECK(parsed6.raw_artists.empty());

    // 6. \b and \f unescape tests
    const std::string flat_escapes =
        "format.tags.TITLE=\"Part1\\bPart2\\fPart3\"\n"
        "format.tags.ALBUM=\"Line1\\nLine2\\tTab\\rCR\"\n";
    auto parsed7 = utils::AudioHelper::parse_ffprobe_flat_tags(flat_escapes);
    LYRA_CHECK(parsed7.title.has_value() && *parsed7.title == "Part1\bPart2\fPart3");
    LYRA_CHECK(parsed7.album.has_value() && *parsed7.album == "Line1\nLine2\tTab\rCR");

    // 7. Separated format vs audio-stream tag pools (format takes precedence without mixing)
    const std::string flat_separated_pools =
        "format.tags.ARTIST=\"Format Artist 1\"\n"
        "format.tags.ARTIST=\"format artist 1\"\n"
        "format.tags.TITLE=\"Format Title\"\n"
        "streams.stream.0.codec_type=\"audio\"\n"
        "streams.stream.0.tags.ARTIST=\"Stream Artist A\"\n"
        "streams.stream.0.tags.ARTIST=\"Stream Artist B\"\n"
        "streams.stream.0.tags.TITLE=\"Stream Title\"\n"
        "streams.stream.0.tags.COMPOSER=\"Stream Composer\"\n"
        "streams.stream.1.codec_type=\"video\"\n"
        "streams.stream.1.tags.ARTIST=\"Attached Pic Artist\"\n"
        "streams.stream.1.tags.COMPOSER=\"Attached Pic Composer\"\n";
    auto parsed8 = utils::AudioHelper::parse_ffprobe_flat_tags(flat_separated_pools);
    LYRA_CHECK(parsed8.title.has_value() && *parsed8.title == "Format Title");
    LYRA_CHECK(parsed8.raw_artist.has_value() && *parsed8.raw_artist == "Format Artist 1");
    LYRA_CHECK(parsed8.raw_artists.size() == 1 && parsed8.raw_artists[0] == "Format Artist 1");
    // Composer absent from format pool -> falls back to audio stream pool (ignoring video stream)
    LYRA_CHECK(parsed8.composer.has_value() && *parsed8.composer == "Stream Composer");

    // 8. When format pool has no artists, fallback cleanly to audio stream pool
    const std::string flat_stream_fallback =
        "format.tags.TITLE=\"Format Only Title\"\n"
        "streams.stream.0.codec_type=\"audio\"\n"
        "streams.stream.0.tags.ARTIST=\"Fallback Audio Artist\"\n"
        "streams.stream.1.codec_type=\"video\"\n"
        "streams.stream.1.tags.ARTIST=\"Video Cover Artist\"\n";
    auto parsed9 = utils::AudioHelper::parse_ffprobe_flat_tags(flat_stream_fallback);
    LYRA_CHECK(parsed9.title.has_value() && *parsed9.title == "Format Only Title");
    LYRA_CHECK(parsed9.raw_artist.has_value() && *parsed9.raw_artist == "Fallback Audio Artist");
    LYRA_CHECK(parsed9.raw_artists.size() == 1 && parsed9.raw_artists[0] == "Fallback Audio Artist");

    std::cout << "[PASS] test_ffprobe_flat_parsing\n";
}

void test_v2_to_v3_migration_and_schema() {
    TempDbGuard db_guard("v2_to_v3");
    const std::string &db_path = db_guard.path;

    const std::string existing_artist_id = "11111111-1111-4111-8111-111111111111";
    const std::string second_artist_id = "22222222-2222-4222-8222-222222222222";

    // Seed a v2 database without Artist_Alias
    {
        SQLite::Database raw(db_path, SQLite::OPEN_READWRITE | SQLite::OPEN_CREATE);
        raw.exec("CREATE TABLE Entity (id TEXT PRIMARY KEY, entity_type TEXT);");
        raw.exec("CREATE TABLE Artist (id TEXT PRIMARY KEY REFERENCES Entity(id) ON DELETE CASCADE, name TEXT NOT NULL);");
        raw.exec("CREATE TABLE Track_Album (track_id TEXT NOT NULL, album_id TEXT NOT NULL, position INTEGER, disc_number INTEGER, PRIMARY KEY (track_id, album_id));");
        raw.exec("INSERT INTO Entity (id, entity_type) VALUES ('" + existing_artist_id + "', 'artist');");
        raw.exec("INSERT INTO Artist (id, name) VALUES ('" + existing_artist_id + "', 'Existing Artist');");
        raw.exec("INSERT INTO Entity (id, entity_type) VALUES ('" + second_artist_id + "', 'artist');");
        raw.exec("INSERT INTO Artist (id, name) VALUES ('" + second_artist_id + "', 'Second Artist');");
        raw.exec("INSERT INTO Track_Album (track_id, album_id, position, disc_number) VALUES ('t-keep', 'a-keep', 3, 2);");
        raw.exec("PRAGMA user_version = 2;");
    }

    {
        SqliteDatabaseContext ctx(db_path);
        auto &db = ctx.get_db();
        SQLite::Statement uv(db, "PRAGMA user_version;");
        LYRA_CHECK(uv.executeStep() && uv.getColumn(0).getInt() == 3);
        uv.reset();

        SQLite::Statement tbl(
            db, "SELECT 1 FROM sqlite_master WHERE type='table' AND name='Artist_Alias';");
        LYRA_CHECK(tbl.executeStep());
        tbl.reset();

        SQLite::Statement idx1(
            db, "SELECT 1 FROM sqlite_master WHERE type='index' AND name='idx_ArtistAlias_artist_id';");
        LYRA_CHECK(!idx1.executeStep());
        idx1.reset();

        SQLite::Statement idx2(
            db, "SELECT 1 FROM sqlite_master WHERE type='index' AND name='idx_ArtistAlias_normalized';");
        LYRA_CHECK(idx2.executeStep());
        idx2.reset();

        // Confirm Artist does NOT have is_verified column
        SQLite::Statement cols(db, "PRAGMA table_info(Artist);");
        while (cols.executeStep()) {
            LYRA_CHECK(cols.getColumn(1).getString() != "is_verified");
        }
        cols.reset();

        // Verify data retention across v2 -> v3 migration
        {
            SQLite::Statement sel_a(db, "SELECT name FROM Artist WHERE id = ?");
            sel_a.bind(1, existing_artist_id);
            LYRA_CHECK(sel_a.executeStep() && sel_a.getColumn(0).getString() == "Existing Artist");
            sel_a.reset();

            SQLite::Statement sel_ta(
                db, "SELECT position, disc_number FROM Track_Album WHERE track_id = 't-keep' AND album_id = 'a-keep'");
            LYRA_CHECK(sel_ta.executeStep() && sel_ta.getColumn(0).getInt() == 3 &&
                   sel_ta.getColumn(1).getInt() == 2);
            sel_ta.reset();
        }

        // Verify UNIQUE(artist_id, alias_normalized) constraint
        db.exec(
            "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
            "VALUES ('al-1', '" +
            existing_artist_id + "', 'Legacy Name', 'legacy name', 'manual');");

        bool unique_violated = false;
        try {
            db.exec(
                "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
                "VALUES ('al-dup', '" +
                existing_artist_id + "', 'LEGACY NAME', 'legacy name', 'import');");
        } catch (const SQLite::Exception &e) {
            LYRA_CHECK(e.getExtendedErrorCode() == SQLITE_CONSTRAINT_UNIQUE);
            unique_violated = true;
        }
        LYRA_CHECK(unique_violated);

        // Same alias_normalized on a different artist MUST be allowed
        db.exec(
            "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
            "VALUES ('al-2', '" +
            second_artist_id + "', 'Legacy Name', 'legacy name', 'llm_confirmed');");

        // Verify source CHECK constraint
        bool check_violated = false;
        try {
            db.exec(
                "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
                "VALUES ('al-bad-src', '" +
                existing_artist_id + "', 'Other Alias', 'other alias', 'invalid_source');");
        } catch (const SQLite::Exception &e) {
            LYRA_CHECK(e.getExtendedErrorCode() == SQLITE_CONSTRAINT_CHECK);
            check_violated = true;
        }
        LYRA_CHECK(check_violated);

        // Verify ON DELETE CASCADE on Artist_Alias when deleting parent Artist
        db.exec("DELETE FROM Artist WHERE id = '" + existing_artist_id + "';");
        {
            SQLite::Statement cnt_deleted(
                db, "SELECT COUNT(*) FROM Artist_Alias WHERE artist_id = ?");
            cnt_deleted.bind(1, existing_artist_id);
            LYRA_CHECK(cnt_deleted.executeStep() && cnt_deleted.getColumn(0).getInt() == 0);
            cnt_deleted.reset();

            SQLite::Statement cnt_remaining(
                db, "SELECT COUNT(*) FROM Artist_Alias WHERE artist_id = ?");
            cnt_remaining.bind(1, second_artist_id);
            LYRA_CHECK(cnt_remaining.executeStep() && cnt_remaining.getColumn(0).getInt() == 1);
            cnt_remaining.reset();
        }
    }

    std::cout << "[PASS] test_v2_to_v3_migration_and_schema\n";
}

void test_alias_crud_shared_alias_and_governance() {
    TempDbGuard db_guard("artist_gov");
    const std::string &db_path = db_guard.path;

    {
        SqliteDatabaseContext ctx(db_path);
        SqliteArtistRepository artist_repo(ctx);
        SqliteAudioRepository audio_repo(ctx);
        SqliteTrackRepository track_repo(ctx);
        ArtistGovernanceService gov(ctx);

        Artist a1{.id = UuidGenerator::generate_v4(), .name = "Artist One"};
        Artist a2{.id = UuidGenerator::generate_v4(), .name = "Artist Two"};
        Artist a3{.id = UuidGenerator::generate_v4(), .name = "Artist Three"};
        LYRA_CHECK(artist_repo.insert(a1).has_value());
        LYRA_CHECK(artist_repo.insert(a2).has_value());
        LYRA_CHECK(artist_repo.insert(a3).has_value());

        // Self-alias rejection (exact, case-insensitive, collapsed internal whitespace)
        auto self_exact = gov.add_alias(a1.id, "Artist One", "manual");
        LYRA_CHECK(!self_exact.has_value() && self_exact.error().type == ErrorType::InvalidValue);
        auto self_norm = gov.add_alias(a1.id, "  ARTIST   \t  ONE  ", "manual");
        LYRA_CHECK(!self_norm.has_value() && self_norm.error().type == ErrorType::InvalidValue);

        // Add alias to a1 (internal whitespace collapsed in alias_normalized)
        auto al1 = gov.add_alias(a1.id, "  Shared   Stage\tName  ", "manual");
        LYRA_CHECK(al1.has_value());
        LYRA_CHECK(al1->alias_name == "Shared   Stage\tName");
        LYRA_CHECK(al1->alias_normalized == "shared stage name");

        // Duplicate on SAME artist (different case/whitespace) -> 409 Conflict
        auto dup = gov.add_alias(a1.id, "SHARED STAGE NAME", "import");
        LYRA_CHECK(!dup.has_value());
        LYRA_CHECK(dup.error().type == ErrorType::Conflict);

        // Same normalized alias on DIFFERENT artist -> ALLOWED!
        auto al2 = gov.add_alias(a2.id, "shared stage name", "llm_confirmed");
        LYRA_CHECK(al2.has_value());
        LYRA_CHECK(al2->artist_id == a2.id);

        // resolve_name returns 2 matches (ambiguous) even with extra internal whitespace
        auto res_ambig = gov.resolve_name("  SHARED    STAGE   NAME ");
        LYRA_CHECK(res_ambig.has_value());
        LYRA_CHECK(res_ambig->normalized == "shared stage name");
        LYRA_CHECK(res_ambig->matches.size() == 2);

        // Verify remove_alias updates parent artist Entity.updated_at
        {
            SQLite::Statement set_old(
                ctx.get_db(), "UPDATE Entity SET updated_at = '2000-01-01 00:00:00' WHERE id = ?");
            set_old.bind(1, a2.id);
            set_old.exec();
            set_old.reset();
        }
        LYRA_CHECK(gov.remove_alias(al2->id).has_value());
        {
            SQLite::Statement chk_ts(ctx.get_db(), "SELECT updated_at FROM Entity WHERE id = ?");
            chk_ts.bind(1, a2.id);
            LYRA_CHECK(chk_ts.executeStep() &&
                   chk_ts.getColumn(0).getString() != "2000-01-01 00:00:00");
            chk_ts.reset();
        }

        auto rem_again = gov.remove_alias(al2->id);
        LYRA_CHECK(!rem_again.has_value() && rem_again.error().type == ErrorType::NotFound);

        auto res_unique = gov.resolve_name("shared stage name");
        LYRA_CHECK(res_unique.has_value());
        LYRA_CHECK(res_unique->matches.size() == 1);
        LYRA_CHECK(res_unique->matches[0].artist_id == a1.id);
        LYRA_CHECK(res_unique->matches[0].matched_via == "alias");

        // Create audio + 2 tracks to test role-weight conflict resolution in MergeArtist
        Audio audio;
        audio.pcm_hash = std::string(64, 'a');
        LYRA_CHECK(audio_repo.insert(audio).has_value());

        Track t1{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "Track 1"};
        Track t2{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "Track 2"};
        LYRA_CHECK(track_repo.insert(t1).has_value());
        LYRA_CHECK(track_repo.insert(t2).has_value());

        // On t1: a1 is featured, a2 is main
        LYRA_CHECK(track_repo.add_artist({t1.id, a1.id, ArtistRole::Featured, 2}).has_value());
        LYRA_CHECK(track_repo.add_artist({t1.id, a2.id, ArtistRole::Main, 1}).has_value());
        // On t2: only a2 is producer -> migrated to a1
        LYRA_CHECK(track_repo.add_artist({t2.id, a2.id, ArtistRole::Producer, 1}).has_value());

        // Default get_merge_preview prefers target role on conflict (prefer_target_role_on_conflict = true)
        auto preview_default = gov.get_merge_preview(a1.id, {a2.id});
        LYRA_CHECK(preview_default.has_value());
        LYRA_CHECK(preview_default->migrated_track_count == 1);
        LYRA_CHECK(preview_default->role_conflicts.size() == 1);
        LYRA_CHECK(preview_default->role_conflicts[0].track_id == t1.id);
        LYRA_CHECK(preview_default->role_conflicts[0].target_role == "featured");
        LYRA_CHECK(preview_default->role_conflicts[0].source_role == "main");
        LYRA_CHECK(preview_default->role_conflicts[0].resolved_role == "featured");

        // With prefer_target_role_on_conflict = false -> source's higher-priority 'main' wins
        auto preview_upgrade = gov.get_merge_preview(a1.id, {a2.id}, false);
        LYRA_CHECK(preview_upgrade.has_value());
        LYRA_CHECK(preview_upgrade->role_conflicts.size() == 1);
        LYRA_CHECK(preview_upgrade->role_conflicts[0].resolved_role == "main");

        MergeArtistRequest mreq;
        mreq.target_artist_id = a1.id;
        mreq.source_artist_ids = {a2.id};
        mreq.record_source_names_as_aliases = true;
        mreq.prefer_target_role_on_conflict = false;
        auto mres = gov.merge_artist(mreq);
        LYRA_CHECK(mres.has_value());
        LYRA_CHECK(mres->migrated_track_count == 1);
        LYRA_CHECK(mres->aliases_added.size() == 1);
        LYRA_CHECK(mres->aliases_added[0] == "Artist Two");

        // Source a2 is deleted
        LYRA_CHECK(!artist_repo.get(a2.id).has_value());

        // Track 1 now has a1 as main
        auto t1_artists = track_repo.get_artists(t1.id);
        LYRA_CHECK(t1_artists.has_value() && t1_artists->size() == 1);
        LYRA_CHECK((*t1_artists)[0].artist_id == a1.id);
        LYRA_CHECK((*t1_artists)[0].role == "main");

        // Artist Two is now recorded as 'merge' alias of a1
        auto res_merged_alias = gov.resolve_name("Artist Two");
        LYRA_CHECK(res_merged_alias.has_value() && res_merged_alias->matches.size() == 1);
        LYRA_CHECK(res_merged_alias->matches[0].artist_id == a1.id);

        // Split a1 on t2 into a3 + new artist "Brand New Artist" (keep a1 because t1 still references a1)
        SplitArtistRequest sreq;
        sreq.source_artist_id = a1.id;
        sreq.targets = {
            SplitArtistTarget{.artist_id = a3.id, .role = ArtistRole::Main, .position = 1},
            SplitArtistTarget{.name = "Brand New Artist", .role = ArtistRole::Featured, .position = 2},
        };
        sreq.track_ids = std::vector<std::string>{t2.id};
        sreq.delete_source_if_empty = true;
        auto sres = gov.split_artist(sreq);
        LYRA_CHECK(sres.has_value());
        LYRA_CHECK(sres->affected_track_count == 1);
        LYRA_CHECK(!sres->source_deleted); // t1 still uses a1
        LYRA_CHECK(sres->target_artist_ids.size() == 2);
        LYRA_CHECK(sres->aliases_added.empty());

        auto t2_artists = track_repo.get_artists(t2.id);
        LYRA_CHECK(t2_artists.has_value() && t2_artists->size() == 2);
        LYRA_CHECK((*t2_artists)[0].artist_id == a3.id && (*t2_artists)[0].role == "main");
        LYRA_CHECK((*t2_artists)[1].name == "Brand New Artist" && (*t2_artists)[1].role == "featured");
    }

    std::cout << "[PASS] test_alias_crud_shared_alias_and_governance\n";
}

// Regression (Finding 2): Forced SQLite failure during import_track with overrides must not throw
// uncaught SQLite::Exception and must return a "Database error: ..." unexpected result + rollback.
void test_import_track_db_failure_caught_and_rolled_back() {
    TempDbGuard db_guard("import_db_fail");
    const std::string &db_path = db_guard.path;
    TempDirGuard work_dir_guard(fs::temp_directory_path() / ("lyra_import_fail_" + UuidGenerator::generate_v4()));
    const fs::path &work_dir = work_dir_guard.path;
    const fs::path storage_dir = work_dir / "storage";
    const fs::path wav_path = work_dir / "sample.wav";
    fs::create_directories(storage_dir);
    write_tiny_wav(wav_path);

    {
        SqliteDatabaseContext ctx(db_path);
        SqliteAssetRepository asset_repo(ctx);
        SqliteAudioRepository audio_repo(ctx);
        SqliteArtistRepository artist_repo(ctx);
        SqliteAlbumRepository album_repo(ctx);
        SqliteTrackRepository track_repo(ctx);
        IngestionService ingestion(
            ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, storage_dir.string());

        // Install trigger that aborts INSERT INTO Work inside import_track's transaction
        ctx.get_db().exec(
            "CREATE TRIGGER fail_work_insert BEFORE INSERT ON Work "
            "BEGIN SELECT RAISE(ABORT, 'forced_work_db_error'); END;");

        TrackImportRequest req;
        req.source_path = wav_path.string();
        req.work_override = "Triggered Work";
        req.title_override = "Should Rollback";

        auto res = ingestion.import_track(req);
        LYRA_CHECK(!res.has_value());
        LYRA_CHECK(res.error().type == ErrorType::DatabaseError);
        LYRA_CHECK(res.error().message.find("Database error") != std::string::npos);

        // Verify transaction rolled back cleanly across all tables and CAS storage
        for (const char *tbl : {"Track", "Asset", "Audio", "Work", "Entity"}) {
            SQLite::Statement cnt(ctx.get_db(), std::string("SELECT COUNT(*) FROM ") + tbl);
            LYRA_CHECK(cnt.executeStep() && cnt.getColumn(0).getInt() == 0);
            cnt.reset();
        }
        bool has_persisted_files = false;
        for (const auto &entry : fs::recursive_directory_iterator(storage_dir)) {
            if (entry.is_regular_file()) {
                has_persisted_files = true;
                break;
            }
        }
        LYRA_CHECK(!has_persisted_files);
    }

    std::cout << "[PASS] test_import_track_db_failure_caught_and_rolled_back\n";
}

// Regression (Findings 3, 4, 6): Merge self-alias parity, Split empty track_ids & deleted-source
// alias guard, and multi-source GetMergeArtistPreview resolved_role consistency.
void test_audit_regressions_merge_and_split() {
    TempDbGuard db_guard("audit_reg");
    const std::string &db_path = db_guard.path;

    {
        SqliteDatabaseContext ctx(db_path);
        SqliteArtistRepository artist_repo(ctx);
        SqliteAudioRepository audio_repo(ctx);
        SqliteTrackRepository track_repo(ctx);
        ArtistGovernanceService gov(ctx);

        // Finding 3: Source artist has an alias matching target's canonical name -> must be skipped
        Artist tgt{.id = UuidGenerator::generate_v4(), .name = "YOASOBI"};
        Artist src{.id = UuidGenerator::generate_v4(), .name = "Yoasobi JP"};
        LYRA_CHECK(artist_repo.insert(tgt).has_value());
        LYRA_CHECK(artist_repo.insert(src).has_value());
        LYRA_CHECK(gov.add_alias(src.id, "yoasobi", "manual").has_value());
        LYRA_CHECK(gov.add_alias(src.id, "Yoa Legacy", "manual").has_value());

        auto prev = gov.get_merge_preview(tgt.id, {src.id});
        LYRA_CHECK(prev.has_value());
        // Expected aliases_to_add: "Yoa Legacy" + "Yoasobi JP" (NOT "yoasobi")
        LYRA_CHECK(prev->aliases_to_add.size() == 2);

        MergeArtistRequest mreq;
        mreq.target_artist_id = tgt.id;
        mreq.source_artist_ids = {src.id};
        mreq.record_source_names_as_aliases = true;
        auto mres = gov.merge_artist(mreq);
        LYRA_CHECK(mres.has_value());
        LYRA_CHECK(mres->aliases_added.size() == prev->aliases_to_add.size());
        std::set<std::string> added_set(mres->aliases_added.begin(), mres->aliases_added.end());
        std::set<std::string> preview_set(prev->aliases_to_add.begin(), prev->aliases_to_add.end());
        LYRA_CHECK(added_set == preview_set);

        auto tgt_aliases = gov.list_aliases(tgt.id);
        LYRA_CHECK(tgt_aliases.has_value());
        LYRA_CHECK(tgt_aliases->size() == 2);
        for (const auto &al : *tgt_aliases) {
            LYRA_CHECK(al.alias_normalized != "yoasobi");
        }

        // Finding 6: Multi-source conflict preview must report overall winning resolved_role
        // under both prefer_target_role_on_conflict=true (default) and false.
        Artist mtgt{.id = UuidGenerator::generate_v4(), .name = "Multi Target"};
        Artist msrc1{.id = UuidGenerator::generate_v4(), .name = "Multi Src 1"};
        Artist msrc2{.id = UuidGenerator::generate_v4(), .name = "Multi Src 2"};
        LYRA_CHECK(artist_repo.insert(mtgt).has_value());
        LYRA_CHECK(artist_repo.insert(msrc1).has_value());
        LYRA_CHECK(artist_repo.insert(msrc2).has_value());

        Audio audio;
        audio.pcm_hash = std::string(64, 'b');
        LYRA_CHECK(audio_repo.insert(audio).has_value());
        Track mt{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "Multi Conflict Track"};
        LYRA_CHECK(track_repo.insert(mt).has_value());
        LYRA_CHECK(track_repo.add_artist({mt.id, mtgt.id, ArtistRole::Engineer, 3}).has_value());
        LYRA_CHECK(track_repo.add_artist({mt.id, msrc1.id, ArtistRole::Featured, 2}).has_value());
        LYRA_CHECK(track_repo.add_artist({mt.id, msrc2.id, ArtistRole::Main, 1}).has_value());

        auto mprev_default = gov.get_merge_preview(mtgt.id, {msrc1.id, msrc2.id});
        LYRA_CHECK(mprev_default.has_value());
        LYRA_CHECK(mprev_default->role_conflicts.size() == 2);
        for (const auto &c : mprev_default->role_conflicts) {
            LYRA_CHECK(c.track_id == mt.id);
            LYRA_CHECK(c.resolved_role == "engineer");
        }

        auto mprev_upgrade = gov.get_merge_preview(mtgt.id, {msrc1.id, msrc2.id}, false);
        LYRA_CHECK(mprev_upgrade.has_value());
        LYRA_CHECK(mprev_upgrade->role_conflicts.size() == 2);
        for (const auto &c : mprev_upgrade->role_conflicts) {
            LYRA_CHECK(c.track_id == mt.id);
            LYRA_CHECK(c.resolved_role == "main");
        }

        // Finding 4a: SplitArtist rejects empty track_ids array with InvalidValue
        Artist s_src{.id = UuidGenerator::generate_v4(), .name = "Split Joint"};
        LYRA_CHECK(artist_repo.insert(s_src).has_value());
        Track st{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "Split Track"};
        LYRA_CHECK(track_repo.insert(st).has_value());
        LYRA_CHECK(track_repo.add_artist({st.id, s_src.id, ArtistRole::Main, 1}).has_value());

        SplitArtistRequest empty_tids_req;
        empty_tids_req.source_artist_id = s_src.id;
        empty_tids_req.targets = {SplitArtistTarget{.name = "Member A", .role = ArtistRole::Main}};
        empty_tids_req.track_ids = std::vector<std::string>{};
        auto empty_tids_res = gov.split_artist(empty_tids_req);
        LYRA_CHECK(!empty_tids_res.has_value());
        LYRA_CHECK(empty_tids_res.error().type == ErrorType::InvalidValue);

        // Finding 4b: SplitArtist with alias targeting source_artist_id when source is deleted
        // must fail cleanly (ArtistNotFound) and roll back atomically (no ghost alias)
        SplitArtistRequest ghost_alias_req;
        ghost_alias_req.source_artist_id = s_src.id;
        ghost_alias_req.targets = {SplitArtistTarget{.name = "Member B", .role = ArtistRole::Main}};
        ghost_alias_req.delete_source_if_empty = true;
        ghost_alias_req.aliases_to_record = {
            AliasRecordInput{.alias_name = "Ghost Alias", .artist_id = s_src.id, .source = "manual"},
        };
        auto ghost_res = gov.split_artist(ghost_alias_req);
        LYRA_CHECK(!ghost_res.has_value());
        LYRA_CHECK(ghost_res.error().type == ErrorType::ArtistNotFound);
        // Verify rollback: source artist still exists, stays linked to st, and neither
        // "Member B" nor "Ghost Alias" persisted.
        LYRA_CHECK(artist_repo.get(s_src.id).has_value());
        auto member_b = artist_repo.get_by_name("Member B");
        LYRA_CHECK(member_b.has_value() && member_b->empty());
        auto ghost_alias_res = gov.resolve_name("Ghost Alias");
        LYRA_CHECK(ghost_alias_res.has_value() && ghost_alias_res->matches.empty());
        auto st_artists = track_repo.get_artists(st.id);
        LYRA_CHECK(st_artists.has_value() && st_artists->size() == 1 && (*st_artists)[0].artist_id == s_src.id);
    }

    std::cout << "[PASS] test_audit_regressions_merge_and_split\n";
}

void test_merge_and_split_extended_branches() {
    TempDbGuard db_guard("merge_split_ext");
    const std::string &db_path = db_guard.path;

    {
        SqliteDatabaseContext ctx(db_path);
        SqliteArtistRepository artist_repo(ctx);
        SqliteAudioRepository audio_repo(ctx);
        SqliteTrackRepository track_repo(ctx);
        ArtistGovernanceService gov(ctx);

        Audio audio;
        audio.pcm_hash = std::string(64, 'c');
        LYRA_CHECK(audio_repo.insert(audio).has_value());

        // 1. Missing target_artist_id -> ArtistNotFound on both preview and merge
        Artist orphan_src{.id = UuidGenerator::generate_v4(), .name = "Orphan Source"};
        LYRA_CHECK(artist_repo.insert(orphan_src).has_value());
        const std::string missing_tgt_id = UuidGenerator::generate_v4();
        auto miss_prev = gov.get_merge_preview(missing_tgt_id, {orphan_src.id});
        LYRA_CHECK(!miss_prev.has_value() && miss_prev.error().type == ErrorType::ArtistNotFound);
        MergeArtistRequest miss_mreq;
        miss_mreq.target_artist_id = missing_tgt_id;
        miss_mreq.source_artist_ids = {orphan_src.id};
        auto miss_merge = gov.merge_artist(miss_mreq);
        LYRA_CHECK(!miss_merge.has_value() && miss_merge.error().type == ErrorType::ArtistNotFound);

        // 2. Merge with Entity_Images count & preservation, alias collision,
        //    record_source_names_as_aliases=false, prefer_target_role_on_conflict=true,
        //    and multi-source conflict when target is NOT on the track.
        Artist tgt{.id = UuidGenerator::generate_v4(), .name = "Canonical Target"};
        Artist s1{.id = UuidGenerator::generate_v4(), .name = "Source One"};
        Artist s2{.id = UuidGenerator::generate_v4(), .name = "Source Two"};
        LYRA_CHECK(artist_repo.insert(tgt).has_value());
        LYRA_CHECK(artist_repo.insert(s1).has_value());
        LYRA_CHECK(artist_repo.insert(s2).has_value());

        // Seed Entity_Images: 1 shared image, 1 unique image on s1, 1 unique image on s2
        const std::string img_shared = std::string(64, '1');
        const std::string img_s1 = std::string(64, '2');
        const std::string img_s2 = std::string(64, '3');
        seed_image_for_entity(ctx.get_db(), tgt.id, img_shared, "artist_avatar");
        seed_image_for_entity(ctx.get_db(), s1.id, img_shared, "artist_avatar");
        seed_image_for_entity(ctx.get_db(), s1.id, img_s1, "artist_banner");
        seed_image_for_entity(ctx.get_db(), s2.id, img_s2, "artist_logo");

        // Alias collision: target already has "Shared Alias", s1 also has "shared alias" + "Unique Alias"
        LYRA_CHECK(gov.add_alias(tgt.id, "Shared Alias", "manual").has_value());
        LYRA_CHECK(gov.add_alias(s1.id, "shared alias", "import").has_value());
        LYRA_CHECK(gov.add_alias(s1.id, "Unique Alias", "manual").has_value());

        // Track A: target is featured, s1 is main -> prefer_target_role_on_conflict=true keeps featured
        Track ta{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "Conflict Keep Target"};
        // Track B: target is NOT on track; s1 is featured(pos=2) and s2 is main(pos=1) -> migrated once as main(pos=1)
        Track tb{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "Multi Source No Target"};
        LYRA_CHECK(track_repo.insert(ta).has_value());
        LYRA_CHECK(track_repo.insert(tb).has_value());
        LYRA_CHECK(track_repo.add_artist({ta.id, tgt.id, ArtistRole::Featured, 2}).has_value());
        LYRA_CHECK(track_repo.add_artist({ta.id, s1.id, ArtistRole::Main, 1}).has_value());
        LYRA_CHECK(track_repo.add_artist({tb.id, s1.id, ArtistRole::Featured, 2}).has_value());
        LYRA_CHECK(track_repo.add_artist({tb.id, s2.id, ArtistRole::Main, 1}).has_value());

        auto prev_keep = gov.get_merge_preview(tgt.id, {s1.id, s2.id}, true);
        LYRA_CHECK(prev_keep.has_value());
        LYRA_CHECK(prev_keep->migrated_track_count == 1);
        LYRA_CHECK(prev_keep->merged_image_count == 2);
        LYRA_CHECK(prev_keep->role_conflicts.size() == 1);
        LYRA_CHECK(prev_keep->role_conflicts[0].track_id == ta.id);
        LYRA_CHECK(prev_keep->role_conflicts[0].resolved_role == "featured");
        LYRA_CHECK(prev_keep->aliases_to_add.size() == 3);

        auto prev_keep_no_src_alias = gov.get_merge_preview(tgt.id, {s1.id, s2.id}, true, false);
        LYRA_CHECK(prev_keep_no_src_alias.has_value());
        LYRA_CHECK(prev_keep_no_src_alias->aliases_to_add.size() == 1);
        LYRA_CHECK(prev_keep_no_src_alias->aliases_to_add[0] == "Unique Alias");

        MergeArtistRequest mreq_keep;
        mreq_keep.target_artist_id = tgt.id;
        mreq_keep.source_artist_ids = {s1.id, s2.id};
        mreq_keep.record_source_names_as_aliases = false;
        mreq_keep.prefer_target_role_on_conflict = true;
        auto mres_keep = gov.merge_artist(mreq_keep);
        LYRA_CHECK(mres_keep.has_value());
        LYRA_CHECK(mres_keep->migrated_track_count == 1);
        LYRA_CHECK(mres_keep->merged_image_count == 2);
        // Only "Unique Alias" added (source names NOT recorded, "shared alias" collided)
        LYRA_CHECK(mres_keep->aliases_added.size() == 1);
        LYRA_CHECK(mres_keep->aliases_added[0] == "Unique Alias");

        // Verify Entity_Images preserved on target (all 3 images)
        {
            SQLite::Statement img_cnt(
                ctx.get_db(), "SELECT COUNT(*) FROM Entity_Images WHERE entity_id = ?");
            img_cnt.bind(1, tgt.id);
            LYRA_CHECK(img_cnt.executeStep() && img_cnt.getColumn(0).getInt() == 3);
            img_cnt.reset();
        }

        // Verify Track A kept target's 'featured' role (matching preview)
        auto ta_art = track_repo.get_artists(ta.id);
        LYRA_CHECK(ta_art.has_value() && ta_art->size() == 1);
        LYRA_CHECK((*ta_art)[0].artist_id == tgt.id && (*ta_art)[0].role == "featured");

        // Verify Track B migrated once with higher-priority 'main' role from s2
        auto tb_art = track_repo.get_artists(tb.id);
        LYRA_CHECK(tb_art.has_value() && tb_art->size() == 1);
        LYRA_CHECK((*tb_art)[0].artist_id == tgt.id && (*tb_art)[0].role == "main" &&
               (*tb_art)[0].position == 1);

        // 3. SplitArtist: delete_source_if_empty=false, omitted role/position inheritance,
        //    duplicate target dedup, canonical_artist_name resolution, and 404 rollback.
        Artist sp_src{.id = UuidGenerator::generate_v4(), .name = "Split Duo"};
        Artist sp_existing{.id = UuidGenerator::generate_v4(), .name = "Existing Member"};
        LYRA_CHECK(artist_repo.insert(sp_src).has_value());
        LYRA_CHECK(artist_repo.insert(sp_existing).has_value());

        Track t_sp{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "Inherit Track"};
        LYRA_CHECK(track_repo.insert(t_sp).has_value());
        LYRA_CHECK(track_repo.add_artist({t_sp.id, sp_src.id, ArtistRole::Producer, 4}).has_value());

        // 3a. 404 rollback via missing canonical_artist_name: DB state completely unchanged
        SplitArtistRequest bad_canon;
        bad_canon.source_artist_id = sp_src.id;
        bad_canon.targets = {
            SplitArtistTarget{.name = "Rollback Ghost Member", .role = ArtistRole::Main, .position = 1},
        };
        bad_canon.delete_source_if_empty = true;
        bad_canon.aliases_to_record = {
            AliasRecordInput{
                .alias_name = "Should Not Persist",
                .canonical_artist_name = "No Such Canonical Artist",
                .source = "manual",
            },
        };
        auto bad_canon_res = gov.split_artist(bad_canon);
        LYRA_CHECK(!bad_canon_res.has_value() &&
               bad_canon_res.error().type == ErrorType::ArtistNotFound);
        LYRA_CHECK(artist_repo.get(sp_src.id).has_value());
        {
            auto rb_member = artist_repo.get_by_name("Rollback Ghost Member");
            LYRA_CHECK(rb_member.has_value() && rb_member->empty());
            auto rb_alias = gov.resolve_name("Should Not Persist");
            LYRA_CHECK(rb_alias.has_value() && rb_alias->matches.empty());
        }
        auto t_sp_after_rb = track_repo.get_artists(t_sp.id);
        LYRA_CHECK(t_sp_after_rb.has_value() && t_sp_after_rb->size() == 1 &&
               (*t_sp_after_rb)[0].artist_id == sp_src.id &&
               (*t_sp_after_rb)[0].role == "producer" &&
               (*t_sp_after_rb)[0].position == 4);

        // 3b. delete_source_if_empty=false + omitted role/position inheritance + duplicate target dedup
        //     + canonical_artist_name alias resolution
        SplitArtistRequest sp_req;
        sp_req.source_artist_id = sp_src.id;
        sp_req.delete_source_if_empty = false;
        sp_req.targets = {
            // Inherit role='producer', position=4 from sp_src
            SplitArtistTarget{.name = "Inherited Member"},
            // Duplicate targets for sp_existing: engineer(pos=5) vs main(pos=1) -> main(pos=1) wins, deduped to 1 id
            SplitArtistTarget{.artist_id = sp_existing.id, .role = ArtistRole::Engineer, .position = 5},
            SplitArtistTarget{.name = "existing member", .role = ArtistRole::Main, .position = 1},
        };
        sp_req.aliases_to_record = {
            AliasRecordInput{
                .alias_name = "Inherited Alt",
                .canonical_artist_name = "Inherited Member",
                .source = "llm_confirmed",
            },
        };
        auto sp_res = gov.split_artist(sp_req);
        LYRA_CHECK(sp_res.has_value());
        LYRA_CHECK(!sp_res->source_deleted);
        LYRA_CHECK(artist_repo.get(sp_src.id).has_value()); // kept because delete_source_if_empty=false
        LYRA_CHECK(sp_res->affected_track_count == 1);
        LYRA_CHECK(sp_res->target_artist_ids.size() == 2); // deduped!
        LYRA_CHECK(sp_res->aliases_added.size() == 1 && sp_res->aliases_added[0] == "Inherited Alt");

        auto t_sp_artists = track_repo.get_artists(t_sp.id);
        LYRA_CHECK(t_sp_artists.has_value() && t_sp_artists->size() == 2);
        // Ordered by role weight: main (sp_existing, pos=1), then producer (Inherited Member, pos=4)
        LYRA_CHECK((*t_sp_artists)[0].artist_id == sp_existing.id &&
               (*t_sp_artists)[0].role == "main" && (*t_sp_artists)[0].position == 1);
        LYRA_CHECK((*t_sp_artists)[1].name == "Inherited Member" &&
               (*t_sp_artists)[1].role == "producer" && (*t_sp_artists)[1].position == 4);

        auto res_inh_alias = gov.resolve_name("Inherited Alt");
        LYRA_CHECK(res_inh_alias.has_value() && res_inh_alias->matches.size() == 1 &&
               res_inh_alias->matches[0].name == "Inherited Member");
    }

    std::cout << "[PASS] test_merge_and_split_extended_branches\n";
}


// Regression (High #4, #5, #6): Unified canonical-then-alias resolution (with alias-hijack prevention),
// split_artist self-target rejection & zero-match no-orphan guard, and set_artists/import_track
// missing artist_id+name MissingParameter mapping.
void test_high_severity_regressions_resolution_split_and_errors() {
    TempDbGuard db_guard("high_sev_reg");
    const std::string &db_path = db_guard.path;
    TempDirGuard work_dir_guard(fs::temp_directory_path() / ("lyra_high_sev_" + UuidGenerator::generate_v4()));
    const fs::path &work_dir = work_dir_guard.path;
    const fs::path storage_dir = work_dir / "storage";
    const fs::path wav_path = work_dir / "sample_err.wav";
    fs::create_directories(storage_dir);
    write_tiny_wav(wav_path);

    {
        SqliteDatabaseContext ctx(db_path);
        SqliteAssetRepository asset_repo(ctx);
        SqliteAudioRepository audio_repo(ctx);
        SqliteArtistRepository artist_repo(ctx);
        SqliteAlbumRepository album_repo(ctx);
        SqliteTrackRepository track_repo(ctx);
        ArtistGovernanceService gov(ctx);
        IngestionService ingestion(
            ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, storage_dir.string());

        // High #4: Canonical normalized match MUST take precedence over alias on another artist (no alias hijack)
        Artist canon_artist{.id = UuidGenerator::generate_v4(), .name = "Kenshi Yonezu"};
        Artist alias_owner{.id = UuidGenerator::generate_v4(), .name = "Other Producer"};
        LYRA_CHECK(artist_repo.insert(canon_artist).has_value());
        LYRA_CHECK(artist_repo.insert(alias_owner).has_value());
        LYRA_CHECK(gov.add_alias(alias_owner.id, "kenshi yonezu", "manual").has_value());

        Audio audio;
        audio.pcm_hash = std::string(64, 'd');
        LYRA_CHECK(audio_repo.insert(audio).has_value());
        Track trk{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "Canonical Precedence Track"};
        LYRA_CHECK(track_repo.insert(trk).has_value());

        auto set_res = track_repo.set_artists(trk.id, {
                                                          SetTrackArtistInput{.name = "  KENSHI    YONEZU  ", .role = ArtistRole::Main, .position = 1},
                                                      });
        LYRA_CHECK(set_res.has_value());
        LYRA_CHECK(set_res->size() == 1);
        LYRA_CHECK((*set_res)[0].artist_id == canon_artist.id);
        LYRA_CHECK((*set_res)[0].name == "Kenshi Yonezu");

        // High #6: Missing both artist_id and name returns ErrorType::MissingParameter (not DatabaseError)
        auto invalid_set = track_repo.set_artists(trk.id, {
                                                              SetTrackArtistInput{.artist_id = std::nullopt, .name = std::nullopt, .role = ArtistRole::Main},
                                                          });
        LYRA_CHECK(!invalid_set.has_value());
        LYRA_CHECK(invalid_set.error().type == ErrorType::MissingParameter);

        TrackImportRequest bad_imp_req;
        bad_imp_req.source_path = wav_path.string();
        bad_imp_req.artists_override = std::vector<SetTrackArtistInput>{
            SetTrackArtistInput{.artist_id = std::nullopt, .name = std::nullopt, .role = ArtistRole::Main},
        };
        auto bad_imp_res = ingestion.import_track(bad_imp_req);
        LYRA_CHECK(!bad_imp_res.has_value());
        LYRA_CHECK(bad_imp_res.error().type == ErrorType::MissingParameter);
        LYRA_CHECK(bad_imp_res.error().message.find("must be provided") != std::string::npos);

        // High #5a: split_artist rejects self-target via explicit artist_id, canonical/normalized name, or unique alias
        Artist split_src{.id = UuidGenerator::generate_v4(), .name = "Joint Source"};
        Artist other_member{.id = UuidGenerator::generate_v4(), .name = "Other Member"};
        LYRA_CHECK(artist_repo.insert(split_src).has_value());
        LYRA_CHECK(artist_repo.insert(other_member).has_value());
        LYRA_CHECK(gov.add_alias(split_src.id, "Joint Alias", "manual").has_value());

        Track split_trk{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "Self Target Track"};
        LYRA_CHECK(track_repo.insert(split_trk).has_value());
        LYRA_CHECK(track_repo.add_artist({split_trk.id, split_src.id, ArtistRole::Main, 1}).has_value());

        auto count_artists = [&]() -> int {
            SQLite::Statement c(ctx.get_db(), "SELECT COUNT(*) FROM Artist");
            LYRA_CHECK(c.executeStep());
            int n = c.getColumn(0).getInt();
            c.reset();
            return n;
        };
        const int artists_before = count_artists();

        // Explicit self artist_id
        {
            SplitArtistRequest req;
            req.source_artist_id = split_src.id;
            req.targets = {
                SplitArtistTarget{.name = "Should Not Be Created 1", .role = ArtistRole::Main},
                SplitArtistTarget{.artist_id = split_src.id, .role = ArtistRole::Featured},
            };
            auto res = gov.split_artist(req);
            LYRA_CHECK(!res.has_value() && res.error().type == ErrorType::InvalidValue);
            LYRA_CHECK(count_artists() == artists_before);
        }
        // Normalized canonical name matching source_artist_id
        {
            SplitArtistRequest req;
            req.source_artist_id = split_src.id;
            req.targets = {
                SplitArtistTarget{.name = "Should Not Be Created 2", .role = ArtistRole::Main},
                SplitArtistTarget{.name = "  JOINT   SOURCE  ", .role = ArtistRole::Featured},
            };
            auto res = gov.split_artist(req);
            LYRA_CHECK(!res.has_value() && res.error().type == ErrorType::InvalidValue);
            LYRA_CHECK(count_artists() == artists_before);
        }
        // Unique alias resolving to source_artist_id
        {
            SplitArtistRequest req;
            req.source_artist_id = split_src.id;
            req.targets = {
                SplitArtistTarget{.name = "Should Not Be Created 3", .role = ArtistRole::Main},
                SplitArtistTarget{.name = "joint alias", .role = ArtistRole::Featured},
            };
            auto res = gov.split_artist(req);
            LYRA_CHECK(!res.has_value() && res.error().type == ErrorType::InvalidValue);
            LYRA_CHECK(count_artists() == artists_before);
        }

        // High #5b: Zero-match split (source has 0 matching tracks) creates 0 orphaned target artists
        {
            SplitArtistRequest req;
            req.source_artist_id = split_src.id;
            req.track_ids = std::vector<std::string>{trk.id}; // trk does NOT have split_src
            req.targets = {
                SplitArtistTarget{.artist_id = other_member.id, .role = ArtistRole::Main},
                SplitArtistTarget{.name = "Orphan Target Must Not Exist", .role = ArtistRole::Featured},
            };
            req.delete_source_if_empty = true;
            auto res = gov.split_artist(req);
            LYRA_CHECK(res.has_value());
            LYRA_CHECK(res->affected_track_count == 0);
            LYRA_CHECK(!res->source_deleted);
            LYRA_CHECK(res->target_artist_ids.size() == 1 && res->target_artist_ids[0] == other_member.id);
            LYRA_CHECK(count_artists() == artists_before);
            { auto r_chk = artist_repo.get_by_name("Orphan Target Must Not Exist"); LYRA_CHECK(r_chk.has_value() && r_chk->empty()); }
        }

        // [M1] Zero-match split must still validate aliases_to_record before early return
        {
            // Empty/whitespace alias_name -> InvalidValue
            SplitArtistRequest req;
            req.source_artist_id = split_src.id;
            req.track_ids = std::vector<std::string>{trk.id};
            req.targets = {SplitArtistTarget{.artist_id = other_member.id, .role = ArtistRole::Main}};
            req.aliases_to_record = {
                AliasRecordInput{.alias_name = "   ", .artist_id = other_member.id, .source = "manual"},
            };
            auto res = gov.split_artist(req);
            LYRA_CHECK(!res.has_value() && res.error().type == ErrorType::InvalidValue);
        }
        {
            // Invalid alias source -> InvalidValue
            SplitArtistRequest req;
            req.source_artist_id = split_src.id;
            req.track_ids = std::vector<std::string>{trk.id};
            req.targets = {SplitArtistTarget{.artist_id = other_member.id, .role = ArtistRole::Main}};
            req.aliases_to_record = {
                AliasRecordInput{.alias_name = "Valid Alias", .artist_id = other_member.id, .source = "bogus"},
            };
            auto res = gov.split_artist(req);
            LYRA_CHECK(!res.has_value() && res.error().type == ErrorType::InvalidValue);
        }
        {
            // Nonexistent artist_id -> ArtistNotFound
            SplitArtistRequest req;
            req.source_artist_id = split_src.id;
            req.track_ids = std::vector<std::string>{trk.id};
            req.targets = {SplitArtistTarget{.artist_id = other_member.id, .role = ArtistRole::Main}};
            req.aliases_to_record = {
                AliasRecordInput{.alias_name = "Valid Alias", .artist_id = UuidGenerator::generate_v4(), .source = "manual"},
            };
            auto res = gov.split_artist(req);
            LYRA_CHECK(!res.has_value() && res.error().type == ErrorType::ArtistNotFound);
        }
        {
            // canonical_artist_name targeting uncreated planned target -> ArtistNotFound on zero-match
            SplitArtistRequest req;
            req.source_artist_id = split_src.id;
            req.track_ids = std::vector<std::string>{trk.id};
            req.targets = {SplitArtistTarget{.name = "Uncreated Zero Match Target", .role = ArtistRole::Main}};
            req.aliases_to_record = {
                AliasRecordInput{
                    .alias_name = "Zero Match Alias",
                    .canonical_artist_name = "Uncreated Zero Match Target",
                    .source = "manual",
                },
            };
            auto res = gov.split_artist(req);
            LYRA_CHECK(!res.has_value() && res.error().type == ErrorType::ArtistNotFound);
            LYRA_CHECK(count_artists() == artists_before);
            { auto r_chk = artist_repo.get_by_name("Uncreated Zero Match Target"); LYRA_CHECK(r_chk.has_value() && r_chk->empty()); }
        }
        {
            // Valid existing artist in aliases_to_record -> succeeds early with 0 affected tracks,
            // creating 0 orphaned target artists while still recording validated aliases on existing artists.
            SplitArtistRequest req;
            req.source_artist_id = split_src.id;
            req.track_ids = std::vector<std::string>{trk.id};
            req.targets = {SplitArtistTarget{.artist_id = other_member.id, .role = ArtistRole::Main}};
            req.aliases_to_record = {
                AliasRecordInput{.alias_name = "Existing Target Alias", .artist_id = other_member.id, .source = "manual"},
            };
            auto res = gov.split_artist(req);
            LYRA_CHECK(res.has_value());
            LYRA_CHECK(res->affected_track_count == 0);
            LYRA_CHECK(!res->source_deleted);
            LYRA_CHECK(res->aliases_added.size() == 1);
            LYRA_CHECK(res->aliases_added[0] == "Existing Target Alias");
            auto resolved_existing = gov.resolve_name("Existing Target Alias");
            LYRA_CHECK(resolved_existing.has_value());
            LYRA_CHECK(resolved_existing->matches.size() == 1);
            LYRA_CHECK(resolved_existing->matches[0].artist_id == other_member.id);
        }
    }

    std::cout << "[PASS] test_high_severity_regressions_resolution_split_and_errors\n";
}

void test_get_merge_preview_record_source_names_as_aliases() {
    TempDbGuard db_guard("preview_record_aliases");
    const std::string &db_path = db_guard.path;

    {
        SqliteDatabaseContext ctx(db_path);
        SqliteArtistRepository artist_repo(ctx);
        ArtistGovernanceService gov(ctx);

        // Case 1: Source with NO existing aliases -> record_source_names_as_aliases=false yields empty aliases_to_add
        Artist tgt1{.id = UuidGenerator::generate_v4(), .name = "Preview Target Plain"};
        Artist src1{.id = UuidGenerator::generate_v4(), .name = "Preview Source Plain"};
        LYRA_CHECK(artist_repo.insert(tgt1).has_value());
        LYRA_CHECK(artist_repo.insert(src1).has_value());

        auto prev_omitted = gov.get_merge_preview(tgt1.id, {src1.id});
        LYRA_CHECK(prev_omitted.has_value());
        LYRA_CHECK(prev_omitted->aliases_to_add.size() == 1);
        LYRA_CHECK(prev_omitted->aliases_to_add[0] == "Preview Source Plain");

        auto prev_true = gov.get_merge_preview(tgt1.id, {src1.id}, true, true);
        LYRA_CHECK(prev_true.has_value());
        LYRA_CHECK(prev_true->aliases_to_add == prev_omitted->aliases_to_add);

        auto prev_false = gov.get_merge_preview(tgt1.id, {src1.id}, true, false);
        LYRA_CHECK(prev_false.has_value());
        LYRA_CHECK(prev_false->aliases_to_add.empty());

        // Exact parity with merge_artist when record_source_names_as_aliases=false
        MergeArtistRequest mreq1;
        mreq1.target_artist_id = tgt1.id;
        mreq1.source_artist_ids = {src1.id};
        mreq1.record_source_names_as_aliases = false;
        auto mres1 = gov.merge_artist(mreq1);
        LYRA_CHECK(mres1.has_value());
        LYRA_CHECK(mres1->aliases_added == prev_false->aliases_to_add);
        LYRA_CHECK(mres1->aliases_added.empty());

        // Case 2: Source WITH existing alias -> false transfers existing alias only; true includes source name too
        Artist tgt2{.id = UuidGenerator::generate_v4(), .name = "Preview Target Aliased"};
        Artist src2{.id = UuidGenerator::generate_v4(), .name = "Preview Source Aliased"};
        LYRA_CHECK(artist_repo.insert(tgt2).has_value());
        LYRA_CHECK(artist_repo.insert(src2).has_value());
        LYRA_CHECK(gov.add_alias(src2.id, "Transferred Source Alias", "manual").has_value());

        auto prev2_false = gov.get_merge_preview(tgt2.id, {src2.id}, true, false);
        LYRA_CHECK(prev2_false.has_value());
        LYRA_CHECK(prev2_false->aliases_to_add.size() == 1);
        LYRA_CHECK(prev2_false->aliases_to_add[0] == "Transferred Source Alias");

        auto prev2_true = gov.get_merge_preview(tgt2.id, {src2.id}, true, true);
        LYRA_CHECK(prev2_true.has_value());
        LYRA_CHECK(prev2_true->aliases_to_add.size() == 2);
        LYRA_CHECK(prev2_true->aliases_to_add[0] == "Transferred Source Alias");
        LYRA_CHECK(prev2_true->aliases_to_add[1] == "Preview Source Aliased");

        MergeArtistRequest mreq2;
        mreq2.target_artist_id = tgt2.id;
        mreq2.source_artist_ids = {src2.id};
        mreq2.record_source_names_as_aliases = true;
        auto mres2 = gov.merge_artist(mreq2);
        LYRA_CHECK(mres2.has_value());
        LYRA_CHECK(mres2->aliases_added == prev2_true->aliases_to_add);
    }

    std::cout << "[PASS] test_get_merge_preview_record_source_names_as_aliases\n";
}

void test_add_alias_trigger_abort_maps_to_database_error() {
    TempDbGuard db_guard("alias_trigger_err");
    const std::string &db_path = db_guard.path;

    {
        SqliteDatabaseContext ctx(db_path);
        SqliteArtistRepository artist_repo(ctx);
        ArtistGovernanceService gov(ctx);

        Artist artist{.id = UuidGenerator::generate_v4(), .name = "Trigger Test Artist"};
        LYRA_CHECK(artist_repo.insert(artist).has_value());

        ctx.get_db().exec(
            "CREATE TRIGGER fail_alias_insert BEFORE INSERT ON Artist_Alias "
            "BEGIN SELECT RAISE(ABORT, 'forced_alias_error'); END;");

        auto res = gov.add_alias(artist.id, "Triggered Alias", "manual");
        LYRA_CHECK(!res.has_value());
        LYRA_CHECK(res.error().type == ErrorType::DatabaseError);
        LYRA_CHECK(res.error().message.find("forced_alias_error") != std::string::npos);
    }

    std::cout << "[PASS] test_add_alias_trigger_abort_maps_to_database_error\n";
}

void test_audit_hardening_unicode_mutual_exclusion_and_ambiguity() {
    // 1. Unicode whitespace, case folding, and NFC composition in normalize_artist_name
    LYRA_CHECK(normalize_artist_name("\xE3\x80\x80\xC2\xA0  ") == ""); // U+3000 + U+00A0 + spaces
    LYRA_CHECK(normalize_artist_name("米津\xE3\x80\x80玄師") == "米津 玄師");
    LYRA_CHECK(normalize_artist_name("米津\xC2\xA0玄師") == "米津 玄師");
    LYRA_CHECK(normalize_artist_name("BJ\xC3\x96RK") == "bj\xC3\xB6rk");                       // BJÖRK -> björk
    LYRA_CHECK(normalize_artist_name("Bjo\xCC\x88rk") == "bj\xC3\xB6rk");                      // NFD o+U+0308 -> ö
    LYRA_CHECK(normalize_artist_name("Caf\xC3\xA9") == normalize_artist_name("Cafe\xCC\x81")); // é vs e+U+0301
    LYRA_CHECK(normalize_artist_name("CAF\xC3\x89") == normalize_artist_name("cafe\xCC\x81"));
    LYRA_CHECK(normalize_artist_name("\xE3\x81\x8B\xE3\x82\x99") == "\xE3\x81\x8C"); // か+U+3099 -> が
    LYRA_CHECK(normalize_artist_name("\xE3\x82\xAB\xE3\x82\x99") == "\xE3\x82\xAC"); // カ+U+3099 -> ガ

    TempDbGuard db_guard("audit_hardening");
    const std::string &db_path = db_guard.path;
    {
        SqliteDatabaseContext db_ctx(db_path);
        SqliteArtistRepository artist_repo(db_ctx);
        ArtistGovernanceService gov(db_ctx);

        Artist a_bjork{.id = UuidGenerator::generate_v4(), .name = "Bj\xC3\xB6rk"};
        LYRA_CHECK(artist_repo.insert(a_bjork).has_value());

        // Self-alias check must catch uppercase / NFD Unicode variants
        auto self_upper = gov.add_alias(a_bjork.id, "BJ\xC3\x96RK", "manual");
        LYRA_CHECK(!self_upper.has_value() && self_upper.error().type == ErrorType::InvalidValue);
        auto self_nfd = gov.add_alias(a_bjork.id, "Bjo\xCC\x88rk", "manual");
        LYRA_CHECK(!self_nfd.has_value() && self_nfd.error().type == ErrorType::InvalidValue);
        // Fullwidth whitespace-only alias rejected
        auto ws_only = gov.add_alias(a_bjork.id, "\xE3\x80\x80\xC2\xA0", "manual");
        LYRA_CHECK(!ws_only.has_value() && ws_only.error().type == ErrorType::InvalidValue);

        // 2. Service-level mutual exclusion (artist_id + name)
        {
            auto &db = db_ctx.get_db();
            auto both_res = ArtistGovernanceService::resolve_existing_artist_id(
                db, a_bjork.id, std::string("Bj\xC3\xB6rk"));
            LYRA_CHECK(!both_res.has_value() && both_res.error().type == ErrorType::InvalidValue);
        }

        // 3. Ambiguous normalized canonical Artist.name returns Conflict in find_unique_artist_id_by_name
        //    and blocks split_artist self-target bypass / ambiguous target creation.
        Artist dup1{.id = UuidGenerator::generate_v4(), .name = "Alpha Band"};
        Artist dup2{.id = UuidGenerator::generate_v4(), .name = "alpha  band"};
        LYRA_CHECK(artist_repo.insert(dup1).has_value());
        LYRA_CHECK(artist_repo.insert(dup2).has_value());
        {
            auto &db = db_ctx.get_db();
            auto ambig_res = ArtistGovernanceService::find_unique_artist_id_by_name(db, "ALPHA BAND");
            LYRA_CHECK(!ambig_res.has_value() && ambig_res.error().type == ErrorType::Conflict);
        }
        {
            SplitArtistRequest self_split;
            self_split.source_artist_id = dup1.id;
            self_split.targets.push_back(SplitArtistTarget{.name = "ALPHA BAND", .role = ArtistRole::Main});
            auto self_res = gov.split_artist(self_split);
            LYRA_CHECK(!self_res.has_value() && self_res.error().type == ErrorType::InvalidValue);

            SplitArtistRequest ambig_split;
            ambig_split.source_artist_id = a_bjork.id;
            ambig_split.targets.push_back(SplitArtistTarget{.name = "ALPHA BAND", .role = ArtistRole::Main});
            auto ambig_split_res = gov.split_artist(ambig_split);
            LYRA_CHECK(!ambig_split_res.has_value() && ambig_split_res.error().type == ErrorType::Conflict);
        }

        // 4. Backfill stale ASCII-only alias_normalized rows AND prune stale Unicode self-aliases on startup
        {
            auto &db = db_ctx.get_db();
            SQLite::Statement ins(
                db,
                "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
                "VALUES (?, ?, ?, ?, 'manual')");
            ins.bind(1, UuidGenerator::generate_v4());
            ins.bind(2, a_bjork.id);
            ins.bind(3, "Caf\xC3\x89  \xE3\x80\x80Mix");
            ins.bind(4, "caf\xC3\x89 \xE3\x80\x80mix"); // stale ASCII-only normalization
            ins.exec();
            ins.reset();

            // Stale self-alias allowed under old ASCII-only normalizer ("BJÖRK" != "bjÖrk")
            ins.bind(1, UuidGenerator::generate_v4());
            ins.bind(2, a_bjork.id);
            ins.bind(3, "BJ\xC3\x96RK");
            ins.bind(4, "bj\xC3\x96rk");
            ins.exec();
            ins.reset();
        }
    }
    SqliteDatabaseContext::invalidate_all_connections();

    // Re-open DB -> backfill updates stale row and prunes stale Unicode self-alias
    {
        SqliteDatabaseContext db_ctx(db_path);
        ArtistGovernanceService gov(db_ctx);
        auto resolved = gov.resolve_name("cafe\xCC\x81 mix");
        LYRA_CHECK(resolved.has_value());
        LYRA_CHECK(resolved->matches.size() == 1);
        LYRA_CHECK(resolved->matches[0].matched_via == "alias");

        auto aliases = gov.list_aliases();
        LYRA_CHECK(aliases.has_value());
        LYRA_CHECK(aliases->size() == 1);
        LYRA_CHECK((*aliases)[0].alias_normalized == "caf\xC3\xA9 mix");
    }

    std::cout << "[PASS] test_audit_hardening_unicode_mutual_exclusion_and_ambiguity\n";
}

void test_backfill_alias_normalized_two_phase_order_independence() {
    TempDbGuard db_guard("backfill_two_phase");
    const std::string &db_path = db_guard.path;

    {
        SqliteDatabaseContext db_ctx(db_path);
        SqliteArtistRepository artist_repo(db_ctx);

        Artist a_bjork;
        a_bjork.id = UuidGenerator::generate_v4();
        a_bjork.name = "Bj\xC3\xB6rk";
        LYRA_CHECK(artist_repo.insert(a_bjork).has_value());

        // Insert a lower-id valid alias with stale alias_normalized AND a higher-id self-alias
        // whose current alias_normalized collides with the lower-id row's target normalized value.
        // Phase 1 must delete the higher-id self-alias before Phase 2 updates the lower-id valid alias.
        auto &db = db_ctx.get_db();
        SQLite::Statement ins(
            db,
            "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
            "VALUES (?, ?, ?, ?, 'manual')");

        ins.bind(1, "0001-valid-alias");
        ins.bind(2, a_bjork.id);
        ins.bind(3, "Caf\xC3\x89");
        ins.bind(4, "caf\xC3\x89"); // stale ASCII-only normalization (target: "caf\xC3\xA9")
        ins.exec();
        ins.reset();

        ins.bind(1, "0002-self-alias");
        ins.bind(2, a_bjork.id);
        ins.bind(3, "BJ\xC3\x96RK");   // self-alias of "Bj\xC3\xB6rk" -> must be deleted in Phase 1
        ins.bind(4, "caf\xC3\xA9");    // intentionally collides with 0001-valid-alias's target norm
        ins.exec();
        ins.reset();
    }
    SqliteDatabaseContext::invalidate_all_connections();

    // Re-open DB -> triggers two-phase backfill_artist_alias_normalized
    {
        SqliteDatabaseContext db_ctx(db_path);
        ArtistGovernanceService gov(db_ctx);
        auto aliases = gov.list_aliases();
        LYRA_CHECK(aliases.has_value());
        LYRA_CHECK(aliases->size() == 1);
        LYRA_CHECK((*aliases)[0].id == "0001-valid-alias");
        LYRA_CHECK((*aliases)[0].alias_name == "Caf\xC3\x89");
        LYRA_CHECK((*aliases)[0].alias_normalized == "caf\xC3\xA9");
    }

    std::cout << "[PASS] test_backfill_alias_normalized_two_phase_order_independence\n";
}

void test_golden_normalization_vectors() {
    std::vector<fs::path> candidates;
#ifdef LYRA_CORE_SOURCE_DIR
    candidates.push_back(fs::path(LYRA_CORE_SOURCE_DIR) / "tests/fixtures/artist_governance_golden_vectors.json");
#endif
    candidates.push_back(fs::path("core/tests/fixtures/artist_governance_golden_vectors.json"));
    candidates.push_back(fs::path("../core/tests/fixtures/artist_governance_golden_vectors.json"));
    candidates.push_back(fs::path("../../core/tests/fixtures/artist_governance_golden_vectors.json"));
    candidates.push_back(fs::path("../../../core/tests/fixtures/artist_governance_golden_vectors.json"));
    fs::path found_path;
    for (const auto &p : candidates) {
        if (fs::exists(p)) {
            found_path = p;
            break;
        }
    }
    LYRA_CHECK(!found_path.empty() && "Could not locate core/tests/fixtures/artist_governance_golden_vectors.json");

    std::ifstream ifs(found_path);
    LYRA_CHECK(ifs.is_open());
    nlohmann::json doc = nlohmann::json::parse(ifs);
    LYRA_CHECK(doc.is_object() && doc.contains("normalize_artist_name") && doc["normalize_artist_name"].is_array());
    const auto &vectors = doc["normalize_artist_name"];
    LYRA_CHECK(!vectors.empty());

    for (const auto &entry : vectors) {
        const std::string label = entry.value("label", "<unlabeled>");
        const std::string input = entry.at("input").get<std::string>();
        const std::string expected = entry.at("expected").get<std::string>();
        const std::string actual = normalize_artist_name(input);
        if (actual != expected) {
            std::cerr << "[FAIL] golden vector '" << label << "': expected '" << expected
                      << "', got '" << actual << "'\n";
            LYRA_CHECK(actual == expected);
        }
    }
    std::cout << "[PASS] test_golden_normalization_vectors (" << vectors.size() << " vectors)\n";
}


void test_embedded_nul_bytes_rejected_at_service_boundaries() {
    TempDbGuard db_guard("nul_reject");
    const std::string &db_path = db_guard.path;

    {
        SqliteDatabaseContext ctx(db_path);
        SqliteArtistRepository artist_repo(ctx);
        ArtistGovernanceService gov(ctx);

        Artist a1{.id = UuidGenerator::generate_v4(), .name = "Nul Test Artist"};
        LYRA_CHECK(artist_repo.insert(a1).has_value());

        const std::vector<std::string> invalid_inputs = {
            std::string("\0", 1),
            std::string("  \0  ", 5),
            std::string("Alpha\0Beta", 10),
            std::string("\xFF\xFE", 2),
            std::string("\x80", 1),
            std::string("\xC0\xAF", 2),
        };

        auto &db = ctx.get_db();
        for (const auto &bad : invalid_inputs) {
            auto r_add = gov.add_alias(a1.id, bad, "manual");
            LYRA_CHECK(!r_add.has_value() && r_add.error().type == ErrorType::InvalidValue);

            auto r_res = gov.resolve_name(bad);
            LYRA_CHECK(!r_res.has_value() && r_res.error().type == ErrorType::InvalidValue);

            auto r_find = ArtistGovernanceService::find_unique_artist_id_by_name(db, bad);
            LYRA_CHECK(!r_find.has_value() && r_find.error().type == ErrorType::InvalidValue);

            auto r_exist = ArtistGovernanceService::resolve_existing_artist_id(db, std::nullopt, bad);
            LYRA_CHECK(!r_exist.has_value() && r_exist.error().type == ErrorType::InvalidValue);

            auto r_create = ArtistGovernanceService::resolve_or_create_artist(db, std::nullopt, bad);
            LYRA_CHECK(!r_create.has_value() && r_create.error().type == ErrorType::InvalidValue);

            auto r_list = gov.list_aliases(bad);
            LYRA_CHECK(!r_list.has_value() && r_list.error().type == ErrorType::InvalidValue);

            auto r_rem = gov.remove_alias(bad);
            LYRA_CHECK(!r_rem.has_value() && r_rem.error().type == ErrorType::InvalidValue);

            auto r_prev_t = gov.get_merge_preview(bad, {a1.id});
            LYRA_CHECK(!r_prev_t.has_value() && r_prev_t.error().type == ErrorType::InvalidValue);

            auto r_prev_s = gov.get_merge_preview(a1.id, {bad});
            LYRA_CHECK(!r_prev_s.has_value() && r_prev_s.error().type == ErrorType::InvalidValue);

            {
                MergeArtistRequest mreq;
                mreq.target_artist_id = bad;
                mreq.source_artist_ids = {a1.id};
                auto r_merge = gov.merge_artist(mreq);
                LYRA_CHECK(!r_merge.has_value() && r_merge.error().type == ErrorType::InvalidValue);
            }
            {
                MergeArtistRequest mreq;
                mreq.target_artist_id = a1.id;
                mreq.source_artist_ids = {bad};
                auto r_merge = gov.merge_artist(mreq);
                LYRA_CHECK(!r_merge.has_value() && r_merge.error().type == ErrorType::InvalidValue);
            }
            {
                SplitArtistRequest req;
                req.source_artist_id = bad;
                req.targets = {SplitArtistTarget{.name = "Valid Target", .role = ArtistRole::Main}};
                auto r_sp = gov.split_artist(req);
                LYRA_CHECK(!r_sp.has_value() && r_sp.error().type == ErrorType::InvalidValue);
            }
            {
                SplitArtistRequest req;
                req.source_artist_id = a1.id;
                req.targets = {SplitArtistTarget{.artist_id = bad, .role = ArtistRole::Main}};
                auto r_sp = gov.split_artist(req);
                LYRA_CHECK(!r_sp.has_value() && r_sp.error().type == ErrorType::InvalidValue);
            }
            {
                SplitArtistRequest req;
                req.source_artist_id = a1.id;
                req.targets = {SplitArtistTarget{.name = "Valid Target", .role = ArtistRole::Main}};
                req.aliases_to_record = {AliasRecordInput{.alias_name = "Valid Alias", .artist_id = bad, .source = "manual"}};
                auto r_sp = gov.split_artist(req);
                LYRA_CHECK(!r_sp.has_value() && r_sp.error().type == ErrorType::InvalidValue);
            }
            {
                SplitArtistRequest req;
                req.source_artist_id = a1.id;
                req.targets = {SplitArtistTarget{.name = "Valid Target", .role = ArtistRole::Main}};
                req.aliases_to_record = {AliasRecordInput{.alias_name = "Valid Alias", .artist_id = a1.id, .source = bad}};
                auto r_sp = gov.split_artist(req);
                LYRA_CHECK(!r_sp.has_value() && r_sp.error().type == ErrorType::InvalidValue);
            }

            {
                SplitArtistRequest req;
                req.source_artist_id = a1.id;
                req.targets = {SplitArtistTarget{.name = bad, .role = ArtistRole::Main}};
                auto r_sp = gov.split_artist(req);
                LYRA_CHECK(!r_sp.has_value() && r_sp.error().type == ErrorType::InvalidValue);
            }
            {
                SplitArtistRequest req;
                req.source_artist_id = a1.id;
                req.targets = {SplitArtistTarget{.name = "Valid Target", .role = ArtistRole::Main}};
                req.aliases_to_record = {AliasRecordInput{.alias_name = bad, .artist_id = a1.id, .source = "manual"}};
                auto r_sp = gov.split_artist(req);
                LYRA_CHECK(!r_sp.has_value() && r_sp.error().type == ErrorType::InvalidValue);
            }
            {
                SplitArtistRequest req;
                req.source_artist_id = a1.id;
                req.targets = {SplitArtistTarget{.name = "Valid Target", .role = ArtistRole::Main}};
                req.aliases_to_record = {AliasRecordInput{.alias_name = "Valid Alias", .canonical_artist_name = bad, .source = "manual"}};
                auto r_sp = gov.split_artist(req);
                LYRA_CHECK(!r_sp.has_value() && r_sp.error().type == ErrorType::InvalidValue);
            }
            {
                SplitArtistRequest req;
                req.source_artist_id = a1.id;
                req.targets = {SplitArtistTarget{.name = "Valid Target", .role = ArtistRole::Main}};
                req.track_ids = std::vector<std::string>{bad};
                auto r_sp = gov.split_artist(req);
                LYRA_CHECK(!r_sp.has_value() && r_sp.error().type == ErrorType::InvalidValue);
            }
        }
    }

    std::cout << "[PASS] test_embedded_nul_bytes_rejected_at_service_boundaries\n";
}

void test_wal_read_snapshot_isolation_for_multi_statement_reads() {
    TempDbGuard db_guard("wal_read_snap");
    const std::string &db_path = db_guard.path;

    {
        SqliteDatabaseContext ctx(db_path);
        SqliteArtistRepository artist_repo(ctx);
        SqliteAudioRepository audio_repo(ctx);
        SqliteTrackRepository track_repo(ctx);
        ArtistGovernanceService gov(ctx);

        Artist a1{.id = UuidGenerator::generate_v4(), .name = "Snapshot Artist"};
        LYRA_CHECK(artist_repo.insert(a1).has_value());
        LYRA_CHECK(gov.add_alias(a1.id, "Snap Alias", "manual").has_value());

        Audio audio;
        audio.pcm_hash = std::string(64, 'e');
        LYRA_CHECK(audio_repo.insert(audio).has_value());
        Track trk{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "Snapshot Track"};
        LYRA_CHECK(track_repo.insert(trk).has_value());
        LYRA_CHECK(track_repo.add_artist({trk.id, a1.id, ArtistRole::Main, 1}).has_value());

        struct TraceState {
            int begin_deferred_count = 0;
            int select_in_tx_count = 0;
            int select_autocommit_count = 0;
        };
        auto trace_cb = [](unsigned /*mask*/, void *ctx_ptr, void *p, void *x) -> int {
            auto *st = static_cast<TraceState *>(ctx_ptr);
            auto *stmt = static_cast<sqlite3_stmt *>(p);
            const char *sql = static_cast<const char *>(x);
            if (!sql || !stmt) return 0;
            std::string s(sql);
            if (s.find("BEGIN DEFERRED") != std::string::npos) {
                st->begin_deferred_count++;
            } else if (s.rfind("SELECT", 0) == 0) {
                sqlite3 *raw_db = sqlite3_db_handle(stmt);
                if (sqlite3_get_autocommit(raw_db) == 0) {
                    st->select_in_tx_count++;
                } else {
                    st->select_autocommit_count++;
                }
            }
            return 0;
        };

        Artist a2{.id = UuidGenerator::generate_v4(), .name = "Snapshot Source"};
        LYRA_CHECK(artist_repo.insert(a2).has_value());

        // 1. list_aliases executes inside BEGIN DEFERRED snapshot
        {
            TraceState st;
            {
                SqliteTraceGuard trace(ctx.get_db().getHandle(), SQLITE_TRACE_STMT, trace_cb, &st);
                auto res = gov.list_aliases(a1.id);
                LYRA_CHECK(res.has_value() && res->size() == 1);
            }
            LYRA_CHECK(st.begin_deferred_count == 1);
            LYRA_CHECK(st.select_in_tx_count >= 2);
            LYRA_CHECK(st.select_autocommit_count == 0);
            LYRA_CHECK(sqlite3_get_autocommit(ctx.get_db().getHandle()) == 1);
        }

        // 2. resolve_name executes inside BEGIN DEFERRED snapshot
        {
            TraceState st;
            {
                SqliteTraceGuard trace(ctx.get_db().getHandle(), SQLITE_TRACE_STMT, trace_cb, &st);
                auto res = gov.resolve_name("Snap Alias");
                LYRA_CHECK(res.has_value() && res->matches.size() == 1);
            }
            LYRA_CHECK(st.begin_deferred_count == 1);
            LYRA_CHECK(st.select_in_tx_count >= 2);
            LYRA_CHECK(st.select_autocommit_count == 0);
            LYRA_CHECK(sqlite3_get_autocommit(ctx.get_db().getHandle()) == 1);
        }

        // 3. SqliteTrackRepository::get_artists executes inside BEGIN DEFERRED snapshot
        {
            TraceState st;
            {
                SqliteTraceGuard trace(ctx.get_db().getHandle(), SQLITE_TRACE_STMT, trace_cb, &st);
                auto res = track_repo.get_artists(trk.id);
                LYRA_CHECK(res.has_value() && res->size() == 1);
            }
            LYRA_CHECK(st.begin_deferred_count == 1);
            LYRA_CHECK(st.select_in_tx_count >= 2);
            LYRA_CHECK(st.select_autocommit_count == 0);
            LYRA_CHECK(sqlite3_get_autocommit(ctx.get_db().getHandle()) == 1);
        }

        // 4. get_merge_preview executes inside BEGIN DEFERRED snapshot
        {
            TraceState st;
            {
                SqliteTraceGuard trace(ctx.get_db().getHandle(), SQLITE_TRACE_STMT, trace_cb, &st);
                auto res = gov.get_merge_preview(a1.id, {a2.id});
                LYRA_CHECK(res.has_value());
            }
            LYRA_CHECK(st.begin_deferred_count == 1);
            LYRA_CHECK(st.select_in_tx_count >= 2);
            LYRA_CHECK(st.select_autocommit_count == 0);
            LYRA_CHECK(sqlite3_get_autocommit(ctx.get_db().getHandle()) == 1);
        }

        // 5. Nested inside an active transaction: must NOT start a nested BEGIN DEFERRED
        {
            TraceState st;
            {
                SqliteTraceGuard trace(ctx.get_db().getHandle(), SQLITE_TRACE_STMT, trace_cb, &st);
                auto tx_res = ctx.with_transaction([&]() -> tl::expected<void, std::string> {
                    auto r1 = gov.list_aliases(a1.id);
                    LYRA_CHECK(r1.has_value() && r1->size() == 1);
                    auto r2 = gov.resolve_name("Snap Alias");
                    LYRA_CHECK(r2.has_value() && r2->matches.size() == 1);
                    auto r3 = track_repo.get_artists(trk.id);
                    LYRA_CHECK(r3.has_value() && r3->size() == 1);
                    auto r4 = gov.get_merge_preview(a1.id, {a2.id});
                    LYRA_CHECK(r4.has_value());
                    return {};
                });
                LYRA_CHECK(tx_res.has_value());
            }
            LYRA_CHECK(st.begin_deferred_count == 0);
            LYRA_CHECK(st.select_in_tx_count >= 6);
            LYRA_CHECK(st.select_autocommit_count == 0);
            LYRA_CHECK(sqlite3_get_autocommit(ctx.get_db().getHandle()) == 1);
        }
    }

    std::cout << "[PASS] test_wal_read_snapshot_isolation_for_multi_statement_reads\n";
}

void test_negative_position_rejected_in_service_and_repo() {
    TempDbGuard db_guard("neg_pos");
    const std::string &db_path = db_guard.path;

    {
        SqliteDatabaseContext ctx(db_path);
        SqliteArtistRepository artist_repo(ctx);
        SqliteAudioRepository audio_repo(ctx);
        SqliteTrackRepository track_repo(ctx);
        ArtistGovernanceService gov(ctx);

        Artist src{.id = UuidGenerator::generate_v4(), .name = "Pos Source"};
        LYRA_CHECK(artist_repo.insert(src).has_value());

        Audio audio;
        audio.pcm_hash = std::string(64, 'f');
        LYRA_CHECK(audio_repo.insert(audio).has_value());
        Track trk{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "Pos Track"};
        LYRA_CHECK(track_repo.insert(trk).has_value());
        LYRA_CHECK(track_repo.add_artist({trk.id, src.id, ArtistRole::Main, 1}).has_value());

        // 1. split_artist rejects negative position with OutOfRange and 0 DB mutation
        {
            SplitArtistRequest req;
            req.source_artist_id = src.id;
            req.targets = {
                SplitArtistTarget{.name = "Should Not Be Created Split", .role = ArtistRole::Main, .position = 1},
                SplitArtistTarget{.name = "Negative Pos Target", .role = ArtistRole::Featured, .position = -1},
            };
            auto res = gov.split_artist(req);
            LYRA_CHECK(!res.has_value() && res.error().type == ErrorType::OutOfRange);
            { auto r_chk = artist_repo.get_by_name("Should Not Be Created Split"); LYRA_CHECK(r_chk.has_value() && r_chk->empty()); }
            { auto r_chk = artist_repo.get_by_name("Negative Pos Target"); LYRA_CHECK(r_chk.has_value() && r_chk->empty()); }
            auto cur = track_repo.get_artists(trk.id);
            LYRA_CHECK(cur.has_value() && cur->size() == 1 && (*cur)[0].artist_id == src.id);
        }

        // 2. SqliteTrackRepository::set_artists rejects negative position with OutOfRange and 0 DB mutation
        {
            auto res = track_repo.set_artists(trk.id, {
                SetTrackArtistInput{.name = "Should Not Be Created Set", .role = ArtistRole::Main, .position = 0},
                SetTrackArtistInput{.name = "Neg Pos Set", .role = ArtistRole::Featured, .position = -5},
            });
            LYRA_CHECK(!res.has_value() && res.error().type == ErrorType::OutOfRange);
            { auto r_chk = artist_repo.get_by_name("Should Not Be Created Set"); LYRA_CHECK(r_chk.has_value() && r_chk->empty()); }
            { auto r_chk = artist_repo.get_by_name("Neg Pos Set"); LYRA_CHECK(r_chk.has_value() && r_chk->empty()); }
            auto cur = track_repo.get_artists(trk.id);
            LYRA_CHECK(cur.has_value() && cur->size() == 1 && (*cur)[0].artist_id == src.id);
        }

        // 3. SqliteTrackRepository::add_artist rejects negative position before DB mutation
        {
            Artist extra;
            extra.id = UuidGenerator::generate_v4();
            extra.name = "Extra Artist";
            LYRA_CHECK(artist_repo.insert(extra).has_value());
            TrackArtistParams bad_add;
            bad_add.track_id = trk.id;
            bad_add.artist_id = extra.id;
            bad_add.role = ArtistRole::Featured;
            bad_add.position = -1;
            auto add_res = track_repo.add_artist(bad_add);
            LYRA_CHECK(!add_res.has_value());
            LYRA_CHECK(add_res.error().find("position") != std::string::npos);

            TrackArtistParams bad_upd;
            bad_upd.track_id = trk.id;
            bad_upd.artist_id = src.id;
            bad_upd.position = -2;
            auto upd_res = track_repo.update_artist(bad_upd);
            LYRA_CHECK(!upd_res.has_value());
            LYRA_CHECK(upd_res.error().find("position") != std::string::npos);

            auto cur = track_repo.get_artists(trk.id);
            LYRA_CHECK(cur.has_value() && cur->size() == 1 && (*cur)[0].artist_id == src.id && (*cur)[0].position == 1);
        }
    }

    std::cout << "[PASS] test_negative_position_rejected_in_service_and_repo\n";
}

void test_asymmetric_mutual_exclusion_on_empty_or_whitespace_identifiers() {
    TempDbGuard db_guard("asym_mutex");
    const std::string &db_path = db_guard.path;

    {
        SqliteDatabaseContext ctx(db_path);
        SqliteArtistRepository artist_repo(ctx);
        ArtistGovernanceService gov(ctx);

        Artist a1{.id = UuidGenerator::generate_v4(), .name = "Mutex Artist"};
        Artist a2{.id = UuidGenerator::generate_v4(), .name = "Mutex Target"};
        LYRA_CHECK(artist_repo.insert(a1).has_value());
        LYRA_CHECK(artist_repo.insert(a2).has_value());

        auto &db = ctx.get_db();

        // resolve_existing_artist_id:
        // 1. Both set even if name is whitespace -> InvalidValue
        {
            auto r = ArtistGovernanceService::resolve_existing_artist_id(db, a1.id, std::string("   "));
            LYRA_CHECK(!r.has_value() && r.error().type == ErrorType::InvalidValue);
        }
        // 2. Both set even if artist_id is empty -> InvalidValue
        {
            auto r = ArtistGovernanceService::resolve_existing_artist_id(db, std::string(""), std::string("Mutex Artist"));
            LYRA_CHECK(!r.has_value() && r.error().type == ErrorType::InvalidValue);
        }
        // 3. Empty artist_id alone -> InvalidValue
        {
            auto r = ArtistGovernanceService::resolve_existing_artist_id(db, std::string(""), std::nullopt);
            LYRA_CHECK(!r.has_value() && r.error().type == ErrorType::InvalidValue);
        }

        // validate_alias_record_input (exercised via split_artist aliases_to_record):
        // 1. Both set even if canonical_artist_name is whitespace -> InvalidValue
        {
            SplitArtistRequest req;
            req.source_artist_id = a1.id;
            req.targets = {SplitArtistTarget{.artist_id = a2.id, .role = ArtistRole::Main}};
            req.aliases_to_record = {AliasRecordInput{
                .alias_name = "Alias X",
                .canonical_artist_name = std::string("   "),
                .artist_id = a2.id,
                .source = "manual",
            }};
            auto r = gov.split_artist(req);
            LYRA_CHECK(!r.has_value() && r.error().type == ErrorType::InvalidValue);
        }
        // 2. Both set even if artist_id is empty -> InvalidValue
        {
            SplitArtistRequest req;
            req.source_artist_id = a1.id;
            req.targets = {SplitArtistTarget{.artist_id = a2.id, .role = ArtistRole::Main}};
            req.aliases_to_record = {AliasRecordInput{
                .alias_name = "Alias Y",
                .canonical_artist_name = std::string("Mutex Target"),
                .artist_id = std::string(""),
                .source = "manual",
            }};
            auto r = gov.split_artist(req);
            LYRA_CHECK(!r.has_value() && r.error().type == ErrorType::InvalidValue);
        }
        // 3. Empty artist_id alone -> InvalidValue
        {
            SplitArtistRequest req;
            req.source_artist_id = a1.id;
            req.targets = {SplitArtistTarget{.artist_id = a2.id, .role = ArtistRole::Main}};
            req.aliases_to_record = {AliasRecordInput{
                .alias_name = "Alias Z",
                .canonical_artist_name = std::nullopt,
                .artist_id = std::string(""),
                .source = "manual",
            }};
            auto r = gov.split_artist(req);
            LYRA_CHECK(!r.has_value() && r.error().type == ErrorType::InvalidValue);
        }
    }

    std::cout << "[PASS] test_asymmetric_mutual_exclusion_on_empty_or_whitespace_identifiers\n";
}

void test_normalized_ambiguity_not_bypassed_by_exact_match() {
    TempDbGuard db_guard("norm_ambiguity_exact");
    const std::string &db_path = db_guard.path;

    {
        SqliteDatabaseContext ctx(db_path);
        SqliteArtistRepository artist_repo(ctx);
        SqliteAudioRepository audio_repo(ctx);
        SqliteTrackRepository track_repo(ctx);
        ArtistGovernanceService gov(ctx);

        Artist upper{.id = UuidGenerator::generate_v4(), .name = "YOASOBI"};
        Artist lower{.id = UuidGenerator::generate_v4(), .name = "yoasobi"};
        Artist source{.id = UuidGenerator::generate_v4(), .name = "Collab Source"};
        LYRA_CHECK(artist_repo.insert(upper).has_value());
        LYRA_CHECK(artist_repo.insert(lower).has_value());
        LYRA_CHECK(artist_repo.insert(source).has_value());

        Audio aud;
        aud.pcm_hash = "norm_ambig_pcm_01";
        aud.sample_rate = 44100;
        LYRA_CHECK(audio_repo.insert(aud).has_value());
        Track trk;
        trk.id = UuidGenerator::generate_v4();
        trk.pcm_hash = aud.pcm_hash;
        trk.title = "Ambiguity Track";
        LYRA_CHECK(track_repo.insert(trk).has_value());
        LYRA_CHECK(track_repo.add_artist(
            TrackArtistParams{.track_id = trk.id, .artist_id = source.id, .role = ArtistRole::Main, .position = 1}).has_value());

        auto &db = ctx.get_db();

        // Direct lookup with exact spelling "YOASOBI" must detect normalized collision with "yoasobi"
        auto lookup_res = ArtistGovernanceService::find_unique_artist_id_by_name(db, "YOASOBI");
        LYRA_CHECK(!lookup_res.has_value());
        LYRA_CHECK(lookup_res.error().type == ErrorType::Conflict);

        // resolve_or_create_artist (used by track.set_artists) with exact spelling "YOASOBI" must fail with Conflict
        auto resolve_res = ArtistGovernanceService::resolve_or_create_artist(db, std::nullopt, std::string("YOASOBI"));
        LYRA_CHECK(!resolve_res.has_value());
        LYRA_CHECK(resolve_res.error().type == ErrorType::Conflict);

        // artist.split targeting exact spelling "YOASOBI" must fail with Conflict
        SplitArtistRequest split_req;
        split_req.source_artist_id = source.id;
        split_req.targets = {SplitArtistTarget{.name = std::string("YOASOBI"), .role = ArtistRole::Main}};
        auto split_res = gov.split_artist(split_req);
        LYRA_CHECK(!split_res.has_value());
        LYRA_CHECK(split_res.error().type == ErrorType::Conflict);
    }

    std::cout << "[PASS] test_normalized_ambiguity_not_bypassed_by_exact_match\n";
}

void test_backfill_alias_normalized_no_collision_with_literal_tmp_prefix() {
    TempDbGuard db_guard("backfill_tmp_collision");
    const std::string &db_path = db_guard.path;

    const std::string stale_id_1 = "0001-stale-row-a";
    const std::string stale_id_2 = "0002-stale-row-b";
    const std::string literal_tmp_alias = "__lyra_backfill_tmp__" + stale_id_1;

    {
        SqliteDatabaseContext db_ctx(db_path);
        SqliteArtistRepository artist_repo(db_ctx);

        Artist artist{.id = UuidGenerator::generate_v4(), .name = "Backfill Collision Artist"};
        LYRA_CHECK(artist_repo.insert(artist).has_value());

        auto &db = db_ctx.get_db();
        SQLite::Statement ins(
            db,
            "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
            "VALUES (?, ?, ?, ?, 'manual')");

        // Unchanged legitimate alias whose normalized name literally matches "__lyra_backfill_tmp__" + stale_id_1
        ins.bind(1, "0000-literal-tmp-alias");
        ins.bind(2, artist.id);
        ins.bind(3, literal_tmp_alias);
        ins.bind(4, literal_tmp_alias);
        ins.exec();
        ins.reset();

        // Two stale rows to trigger the multi-row staging path (stale_updates.size() > 1)
        ins.bind(1, stale_id_1);
        ins.bind(2, artist.id);
        ins.bind(3, "Caf\xC3\x89  Alpha");
        ins.bind(4, "caf\xC3\x89 alpha"); // stale
        ins.exec();
        ins.reset();

        ins.bind(1, stale_id_2);
        ins.bind(2, artist.id);
        ins.bind(3, "Caf\xC3\x89  Beta");
        ins.bind(4, "caf\xC3\x89 beta"); // stale
        ins.exec();
        ins.reset();
    }
    SqliteDatabaseContext::invalidate_all_connections();

    // Re-open DB -> triggers startup backfill_artist_alias_normalized; must succeed without UNIQUE collision
    {
        SqliteDatabaseContext db_ctx(db_path);
        ArtistGovernanceService gov(db_ctx);
        auto aliases = gov.list_aliases();
        LYRA_CHECK(aliases.has_value());
        LYRA_CHECK(aliases->size() == 3);

        std::unordered_map<std::string, std::string> norm_by_id;
        for (const auto &a : *aliases) {
            norm_by_id[a.id] = a.alias_normalized;
        }
        LYRA_CHECK(norm_by_id["0000-literal-tmp-alias"] == literal_tmp_alias);
        LYRA_CHECK(norm_by_id[stale_id_1] == "caf\xC3\xA9 alpha");
        LYRA_CHECK(norm_by_id[stale_id_2] == "caf\xC3\xA9 beta");
    }

    std::cout << "[PASS] test_backfill_alias_normalized_no_collision_with_literal_tmp_prefix\n";
}


void test_merge_and_split_mid_tx_rollback() {
    TempDbGuard db_guard("mid_tx_rollback");
    const std::string &db_path = db_guard.path;

    {
        SqliteDatabaseContext ctx(db_path);
        auto &db = ctx.get_db();
        SqliteArtistRepository artist_repo(ctx);
        ArtistGovernanceService gov(ctx);

        const std::string src_id = UuidGenerator::generate_v4();
        const std::string tgt_id = UuidGenerator::generate_v4();
        const std::string track_id = UuidGenerator::generate_v4();
        const std::string img_hash = std::string(64, 'a');
        const std::string tag_id = UuidGenerator::generate_v4();
        const std::string text_hash = std::string(64, 'c');
        const std::string pcm_hash = std::string(64, 'b');

        LYRA_CHECK(artist_repo.insert(Artist{.id = src_id, .name = "Rollback Source"}).has_value());
        LYRA_CHECK(artist_repo.insert(Artist{.id = tgt_id, .name = "Rollback Target"}).has_value());

        db.exec("INSERT INTO Audio (pcm_hash, duration) VALUES ('" + pcm_hash + "', 1000)");
        db.exec("INSERT INTO Entity (id, entity_type) VALUES ('" + track_id + "', 'track')");
        db.exec("INSERT INTO Track (id, pcm_hash, title) VALUES ('" + track_id + "', '" + pcm_hash + "', 'RB Track')");
        db.exec("INSERT INTO Track_Artist (track_id, artist_id, role, position) VALUES ('" + track_id + "', '" + src_id + "', 'main', 0)");

        db.exec("INSERT INTO Asset (file_hash, file_size, asset_type, mime_type) VALUES ('" + img_hash + "', 123, 'image', 'image/png')");
        db.exec("INSERT INTO Image (image_hash, file_hash, width, height) VALUES ('" + img_hash + "', '" + img_hash + "', 100, 100)");
        db.exec("INSERT INTO Entity_Images (entity_id, image_hash, role) VALUES ('" + src_id + "', '" + img_hash + "', 'artist_avatar')");

        db.exec("INSERT INTO Entity (id, entity_type) VALUES ('" + tag_id + "', 'tag')");
        db.exec("INSERT INTO Tag (id, name, category) VALUES ('" + tag_id + "', 'rb_tag', 'genre')");
        db.exec("INSERT INTO Entity_Tag (entity_id, tag_id) VALUES ('" + src_id + "', '" + tag_id + "')");

        db.exec("INSERT INTO Asset (file_hash, file_size, asset_type, mime_type) VALUES ('" + text_hash + "', 42, 'text', 'text/plain')");
        db.exec("INSERT INTO Text (text_hash, file_hash, language, format) VALUES ('" + text_hash + "', '" + text_hash + "', 'en', 'txt')");
        db.exec("INSERT INTO Entity_Text (entity_id, text_hash, role) VALUES ('" + src_id + "', '" + text_hash + "', 'biography')");
        LYRA_CHECK(gov.add_alias(src_id, "Rollback Src Alias", "manual").has_value());

        auto count_sql = [&](const std::string &sql) -> int64_t {
            SQLite::Statement s(db, sql);
            LYRA_CHECK(s.executeStep());
            int64_t val = s.getColumn(0).getInt64();
            s.reset();
            return val;
        };

        // 1. Trigger failure during merge_artist
        db.exec(
            "CREATE TRIGGER fail_artist_delete BEFORE DELETE ON Artist "
            "BEGIN SELECT RAISE(ABORT, 'forced mid-tx failure'); END;");
        auto merge_res = gov.merge_artist(MergeArtistRequest{
            .target_artist_id = tgt_id,
            .source_artist_ids = {src_id},
            .record_source_names_as_aliases = true,
            .prefer_target_role_on_conflict = true,
        });
        LYRA_CHECK(!merge_res.has_value());
        LYRA_CHECK(merge_res.error().type == ErrorType::DatabaseError);
        LYRA_CHECK(merge_res.error().message.find("forced mid-tx failure") != std::string::npos);

        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Artist WHERE id = '" + src_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Track_Artist WHERE track_id = '" + track_id + "' AND artist_id = '" + src_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Track_Artist WHERE track_id = '" + track_id + "' AND artist_id = '" + tgt_id + "'") == 0);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Entity_Images WHERE entity_id = '" + src_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Entity_Images WHERE entity_id = '" + tgt_id + "'") == 0);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Entity_Tag WHERE entity_id = '" + src_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Entity_Tag WHERE entity_id = '" + tgt_id + "'") == 0);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Entity_Text WHERE entity_id = '" + src_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Entity_Text WHERE entity_id = '" + tgt_id + "'") == 0);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Artist_Alias WHERE artist_id = '" + src_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Artist_Alias WHERE artist_id = '" + tgt_id + "'") == 0);

        db.exec("DROP TRIGGER fail_artist_delete;");

        // 2. Trigger failure during split_artist (fires on Artist_Alias insert AFTER new targets
        //    are created and Track_Artist rows are rewritten, proving atomic mid-tx rollback)
        db.exec(
            "CREATE TRIGGER fail_split_alias_insert BEFORE INSERT ON Artist_Alias "
            "BEGIN SELECT RAISE(ABORT, 'forced split mid-tx failure'); END;");
        auto split_res = gov.split_artist(SplitArtistRequest{
            .source_artist_id = src_id,
            .targets = {
                SplitArtistTarget{.name = "New Split Target A", .role = ArtistRole::Main, .position = 0},
                SplitArtistTarget{.name = "New Split Target B", .role = ArtistRole::Featured, .position = 1},
            },
            .aliases_to_record = {
                AliasRecordInput{
                    .alias_name = "Rollback Split Alias",
                    .canonical_artist_name = "New Split Target A",
                    .source = "manual",
                },
            },
            .delete_source_if_empty = true,
        });
        LYRA_CHECK(!split_res.has_value());
        LYRA_CHECK(split_res.error().type == ErrorType::DatabaseError);
        LYRA_CHECK(split_res.error().message.find("forced split mid-tx failure") != std::string::npos);

        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Artist WHERE id = '" + src_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Artist WHERE name IN ('New Split Target A', 'New Split Target B')") == 0);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Track_Artist WHERE track_id = '" + track_id + "' AND artist_id = '" + src_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Track_Artist WHERE track_id = '" + track_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Entity_Images WHERE entity_id = '" + src_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Entity_Tag WHERE entity_id = '" + src_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Entity_Text WHERE entity_id = '" + src_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Artist_Alias WHERE artist_id = '" + src_id + "'") == 1);
        LYRA_CHECK(count_sql("SELECT COUNT(*) FROM Artist_Alias WHERE alias_name = 'Rollback Split Alias'") == 0);

        db.exec("DROP TRIGGER fail_split_alias_insert;");
    }

    std::cout << "[PASS] test_merge_and_split_mid_tx_rollback\n";
}

void test_normalize_unicode_name_long_descending_ccc_run() {
    // U+0300 (COMBINING GRAVE ACCENT, CCC=230) and U+0316 (COMBINING GRAVE ACCENT BELOW, CCC=220)
    // Repeating 50,000 marks in descending CCC order: 25,000 of CCC=230 followed by 25,000 of CCC=220.
    std::string input = "a";
    input.reserve(1 + 50000 * 2);
    for (int i = 0; i < 25000; ++i) {
        input += "\xCC\x80"; // U+0300, CCC=230
    }
    for (int i = 0; i < 25000; ++i) {
        input += "\xCC\x96"; // U+0316, CCC=220
    }

    const std::string out = utils::normalize_unicode_name(input);
    // Verify U+0316 (CCC=220) precedes U+0300 (CCC=230) across the entire 50,000-mark run
    // with zero dropped or duplicated combining marks.
    // After canonical reordering, all 25,000 U+0316 (CCC=220) precede U+0300 (CCC=230),
    // and the first U+0300 (unblocked by CCC=220) composes with 'a' into U+00E0 ("à", 2 bytes),
    // leaving 25,000 U+0316 followed by 24,999 U+0300.
    const size_t first_230 = out.find("\xCC\x80");
    const size_t last_220 = out.rfind("\xCC\x96");
    LYRA_CHECK(out.size() == 2 + 25000 * 2 + 24999 * 2);
    LYRA_CHECK(out.rfind("\xC3\xA0", 0) == 0);
    LYRA_CHECK(first_230 == 2 + 25000 * 2);
    LYRA_CHECK(last_220 == first_230 - 2);
    std::cout << "[PASS] test_normalize_unicode_name_long_descending_ccc_run\n";
}

void test_blank_or_whitespace_ids_rejected() {
    TempDbGuard db_guard("blank_ids");
    const std::string &db_path = db_guard.path;
    {
        SqliteDatabaseContext ctx(db_path);
        ArtistGovernanceService gov(ctx);
        const std::string ws = "   ";

        auto r1 = gov.list_aliases(ws);
        LYRA_CHECK(!r1.has_value() && r1.error().type == ErrorType::InvalidValue);

        auto r2 = gov.add_alias(ws, "Alias", "manual");
        LYRA_CHECK(!r2.has_value() && r2.error().type == ErrorType::InvalidValue);

        auto r3 = gov.remove_alias(ws);
        LYRA_CHECK(!r3.has_value() && r3.error().type == ErrorType::InvalidValue);

        auto r4 = gov.get_merge_preview(ws, {"valid-id"});
        LYRA_CHECK(!r4.has_value() && r4.error().type == ErrorType::InvalidValue);

        auto r5 = gov.get_merge_preview("valid-id", {ws});
        LYRA_CHECK(!r5.has_value() && r5.error().type == ErrorType::InvalidValue);

        auto r6 = gov.merge_artist(MergeArtistRequest{.target_artist_id = ws, .source_artist_ids = {"valid-id"}});
        LYRA_CHECK(!r6.has_value() && r6.error().type == ErrorType::InvalidValue);

        auto r7 = gov.merge_artist(MergeArtistRequest{.target_artist_id = "valid-id", .source_artist_ids = {ws}});
        LYRA_CHECK(!r7.has_value() && r7.error().type == ErrorType::InvalidValue);

        auto r8 = gov.split_artist(SplitArtistRequest{
            .source_artist_id = ws,
            .targets = {SplitArtistTarget{.name = "X"}},
        });
        LYRA_CHECK(!r8.has_value() && r8.error().type == ErrorType::InvalidValue);

        auto r9 = gov.split_artist(SplitArtistRequest{
            .source_artist_id = "valid-id",
            .targets = {SplitArtistTarget{.name = "X"}},
            .track_ids = std::vector<std::string>{ws},
        });
        LYRA_CHECK(!r9.has_value() && r9.error().type == ErrorType::InvalidValue);
    }
    std::cout << "[PASS] test_blank_or_whitespace_ids_rejected\n";
}


void test_split_artist_preserves_source_with_remaining_non_track_references() {
    TempDbGuard db_guard("split_ref_guard");
    const std::string &db_path = db_guard.path;

    SqliteDatabaseContext ctx(db_path);
    auto &db = ctx.get_db();
    SqliteArtistRepository artist_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    ArtistGovernanceService gov(ctx);

    Audio audio;
    audio.pcm_hash = std::string(64, '7');
    LYRA_CHECK(audio_repo.insert(audio).has_value());

    Artist target{.id = UuidGenerator::generate_v4(), .name = "Split Ref Target"};
    LYRA_CHECK(artist_repo.insert(target).has_value());

    // 1. Remaining Artist_Alias keeps source alive
    {
        Artist src{.id = UuidGenerator::generate_v4(), .name = "Src With Alias"};
        LYRA_CHECK(artist_repo.insert(src).has_value());
        LYRA_CHECK(gov.add_alias(src.id, "Keep Alive Alias", "manual").has_value());
        Track t{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "T Alias"};
        LYRA_CHECK(track_repo.insert(t).has_value());
        LYRA_CHECK(track_repo.add_artist({t.id, src.id, ArtistRole::Main, 1}).has_value());

        SplitArtistRequest req;
        req.source_artist_id = src.id;
        req.targets = {SplitArtistTarget{.artist_id = target.id, .role = ArtistRole::Main, .position = 1}};
        req.delete_source_if_empty = true;
        auto res = gov.split_artist(req);
        LYRA_CHECK(res.has_value());
        LYRA_CHECK(res->affected_track_count == 1);
        LYRA_CHECK(!res->source_deleted);
        LYRA_CHECK(artist_repo.get(src.id).has_value());
    }

    // 2. Remaining Entity_Images keeps source alive
    {
        Artist src{.id = UuidGenerator::generate_v4(), .name = "Src With Image"};
        LYRA_CHECK(artist_repo.insert(src).has_value());
        seed_image_for_entity(db, src.id, std::string(64, '8'), "artist_avatar");
        Track t{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "T Image"};
        LYRA_CHECK(track_repo.insert(t).has_value());
        LYRA_CHECK(track_repo.add_artist({t.id, src.id, ArtistRole::Main, 1}).has_value());

        SplitArtistRequest req;
        req.source_artist_id = src.id;
        req.targets = {SplitArtistTarget{.artist_id = target.id, .role = ArtistRole::Main, .position = 1}};
        req.delete_source_if_empty = true;
        auto res = gov.split_artist(req);
        LYRA_CHECK(res.has_value());
        LYRA_CHECK(!res->source_deleted);
        LYRA_CHECK(artist_repo.get(src.id).has_value());
    }

    // 3. Remaining Entity_Tag keeps source alive
    {
        Artist src{.id = UuidGenerator::generate_v4(), .name = "Src With Tag"};
        LYRA_CHECK(artist_repo.insert(src).has_value());
        const std::string tag_id = UuidGenerator::generate_v4();
        db.exec("INSERT INTO Entity (id, entity_type) VALUES ('" + tag_id + "', 'tag')");
        db.exec("INSERT INTO Tag (id, name, category) VALUES ('" + tag_id + "', 'ref_tag', 'genre')");
        db.exec("INSERT INTO Entity_Tag (entity_id, tag_id) VALUES ('" + src.id + "', '" + tag_id + "')");
        Track t{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "T Tag"};
        LYRA_CHECK(track_repo.insert(t).has_value());
        LYRA_CHECK(track_repo.add_artist({t.id, src.id, ArtistRole::Main, 1}).has_value());

        SplitArtistRequest req;
        req.source_artist_id = src.id;
        req.targets = {SplitArtistTarget{.artist_id = target.id, .role = ArtistRole::Main, .position = 1}};
        req.delete_source_if_empty = true;
        auto res = gov.split_artist(req);
        LYRA_CHECK(res.has_value());
        LYRA_CHECK(!res->source_deleted);
        LYRA_CHECK(artist_repo.get(src.id).has_value());
    }

    // 4. Remaining Entity_Text keeps source alive
    {
        Artist src{.id = UuidGenerator::generate_v4(), .name = "Src With Text"};
        LYRA_CHECK(artist_repo.insert(src).has_value());
        const std::string text_hash = std::string(64, '9');
        db.exec("INSERT INTO Asset (file_hash, file_size, asset_type, mime_type) VALUES ('" + text_hash + "', 16, 'text', 'text/plain')");
        db.exec("INSERT INTO Text (text_hash, file_hash, language, format) VALUES ('" + text_hash + "', '" + text_hash + "', 'en', 'txt')");
        db.exec("INSERT INTO Entity_Text (entity_id, text_hash, role) VALUES ('" + src.id + "', '" + text_hash + "', 'biography')");
        Track t{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "T Text"};
        LYRA_CHECK(track_repo.insert(t).has_value());
        LYRA_CHECK(track_repo.add_artist({t.id, src.id, ArtistRole::Main, 1}).has_value());

        SplitArtistRequest req;
        req.source_artist_id = src.id;
        req.targets = {SplitArtistTarget{.artist_id = target.id, .role = ArtistRole::Main, .position = 1}};
        req.delete_source_if_empty = true;
        auto res = gov.split_artist(req);
        LYRA_CHECK(res.has_value());
        LYRA_CHECK(!res->source_deleted);
        LYRA_CHECK(artist_repo.get(src.id).has_value());
    }

    // 5. Truly empty source (0 references in all 5 tables) IS deleted
    {
        Artist src{.id = UuidGenerator::generate_v4(), .name = "Src Truly Empty"};
        LYRA_CHECK(artist_repo.insert(src).has_value());
        Track t{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "T Empty"};
        LYRA_CHECK(track_repo.insert(t).has_value());
        LYRA_CHECK(track_repo.add_artist({t.id, src.id, ArtistRole::Main, 1}).has_value());

        SplitArtistRequest req;
        req.source_artist_id = src.id;
        req.targets = {SplitArtistTarget{.artist_id = target.id, .role = ArtistRole::Main, .position = 1}};
        req.delete_source_if_empty = true;
        auto res = gov.split_artist(req);
        LYRA_CHECK(res.has_value());
        LYRA_CHECK(res->source_deleted);
        LYRA_CHECK(!artist_repo.get(src.id).has_value());
    }

    std::cout << "[PASS] test_split_artist_preserves_source_with_remaining_non_track_references\n";
}

void test_merge_role_conflict_position_tracking_and_metadata_priority() {
    TempDbGuard db_guard("merge_pos_meta_prio");
    const std::string &db_path = db_guard.path;

    SqliteDatabaseContext ctx(db_path);
    auto &db = ctx.get_db();
    SqliteArtistRepository artist_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    ArtistGovernanceService gov(ctx);

    Artist tgt{.id = UuidGenerator::generate_v4(), .name = "Prio Target"};
    Artist s1{.id = UuidGenerator::generate_v4(), .name = "Prio Src 1"};
    Artist s2{.id = UuidGenerator::generate_v4(), .name = "Prio Src 2"};
    LYRA_CHECK(artist_repo.insert(tgt).has_value());
    LYRA_CHECK(artist_repo.insert(s1).has_value());
    LYRA_CHECK(artist_repo.insert(s2).has_value());

    Audio audio;
    audio.pcm_hash = std::string(64, '6');
    LYRA_CHECK(audio_repo.insert(audio).has_value());

    // Track with same role ('main') on tgt(pos=5) and s1(pos=1) -> pos_update conflict when prefer_target_role_on_conflict=false
    Track t_pos{.id = UuidGenerator::generate_v4(), .pcm_hash = audio.pcm_hash, .title = "Same Role Pos Conflict"};
    LYRA_CHECK(track_repo.insert(t_pos).has_value());
    LYRA_CHECK(track_repo.add_artist({t_pos.id, tgt.id, ArtistRole::Main, 5}).has_value());
    LYRA_CHECK(track_repo.add_artist({t_pos.id, s1.id, ArtistRole::Main, 1}).has_value());

    // Preview with prefer_target_role_on_conflict=true: same role, target position kept -> 0 conflicts
    auto prev_keep = gov.get_merge_preview(tgt.id, {s1.id, s2.id}, true);
    LYRA_CHECK(prev_keep.has_value());
    LYRA_CHECK(prev_keep->role_conflicts.empty());

    // Preview with prefer_target_role_on_conflict=false: pos_update conflict reports target/source/resolved positions
    auto prev_upgrade = gov.get_merge_preview(tgt.id, {s1.id, s2.id}, false);
    LYRA_CHECK(prev_upgrade.has_value());
    LYRA_CHECK(prev_upgrade->role_conflicts.size() == 1);
    const auto &rc = prev_upgrade->role_conflicts[0];
    LYRA_CHECK(rc.track_id == t_pos.id);
    LYRA_CHECK(rc.target_role == "main");
    LYRA_CHECK(rc.source_role == "main");
    LYRA_CHECK(rc.resolved_role == "main");
    LYRA_CHECK(rc.target_position == 5);
    LYRA_CHECK(rc.source_position == 1);
    LYRA_CHECK(rc.resolved_position == 1);

    // Seed multi-source Entity_Images with same image_hash but different roles:
    // s1 has 'artist_logo' (prio 2), s2 has 'artist_avatar' (prio 0) -> 'artist_avatar' must win!
    const std::string shared_img = std::string(64, '4');
    seed_image_for_entity(db, s1.id, shared_img, "artist_logo");
    seed_image_for_entity(db, s2.id, shared_img, "artist_avatar");

    // Seed multi-source Entity_Text with same text_hash but different roles:
    // s1 has 'other' (prio 9), s2 has 'biography' (prio 0) -> 'biography' must win!
    const std::string shared_txt = std::string(64, '5');
    db.exec("INSERT INTO Asset (file_hash, file_size, asset_type, mime_type) VALUES ('" + shared_txt + "', 32, 'text', 'text/plain')");
    db.exec("INSERT INTO Text (text_hash, file_hash, language, format) VALUES ('" + shared_txt + "', '" + shared_txt + "', 'en', 'txt')");
    db.exec("INSERT INTO Entity_Text (entity_id, text_hash, role) VALUES ('" + s1.id + "', '" + shared_txt + "', 'other')");
    db.exec("INSERT INTO Entity_Text (entity_id, text_hash, role) VALUES ('" + s2.id + "', '" + shared_txt + "', 'biography')");

    // Seed Entity_Tag on s1 (unique) and s2 (shared with s1) -> merged_tag_count == 1
    const std::string tag_id = UuidGenerator::generate_v4();
    db.exec("INSERT INTO Entity (id, entity_type) VALUES ('" + tag_id + "', 'tag')");
    db.exec("INSERT INTO Tag (id, name, category) VALUES ('" + tag_id + "', 'jpop', 'genre')");
    db.exec("INSERT INTO Entity_Tag (entity_id, tag_id) VALUES ('" + s1.id + "', '" + tag_id + "')");
    db.exec("INSERT INTO Entity_Tag (entity_id, tag_id) VALUES ('" + s2.id + "', '" + tag_id + "')");

    auto prev_meta = gov.get_merge_preview(tgt.id, {s1.id, s2.id}, false);
    LYRA_CHECK(prev_meta.has_value());
    LYRA_CHECK(prev_meta->merged_image_count == 1);
    LYRA_CHECK(prev_meta->merged_tag_count == 1);
    LYRA_CHECK(prev_meta->merged_text_count == 1);

    MergeArtistRequest mreq;
    mreq.target_artist_id = tgt.id;
    mreq.source_artist_ids = {s1.id, s2.id};
    mreq.prefer_target_role_on_conflict = false;
    auto mres = gov.merge_artist(mreq);
    LYRA_CHECK(mres.has_value());
    LYRA_CHECK(mres->merged_image_count == 1);
    LYRA_CHECK(mres->merged_tag_count == 1);
    LYRA_CHECK(mres->merged_text_count == 1);

    // Track position upgraded from 5 -> 1
    auto t_art = track_repo.get_artists(t_pos.id);
    LYRA_CHECK(t_art.has_value() && t_art->size() == 1);
    LYRA_CHECK((*t_art)[0].artist_id == tgt.id && (*t_art)[0].position == 1);

    // Winning image role is 'artist_avatar'
    {
        SQLite::Statement sel(db, "SELECT role FROM Entity_Images WHERE entity_id = ? AND image_hash = ?");
        sel.bind(1, tgt.id);
        sel.bind(2, shared_img);
        LYRA_CHECK(sel.executeStep() && sel.getColumn(0).getString() == "artist_avatar");
        sel.reset();
    }
    // Winning text role is 'biography'
    {
        SQLite::Statement sel(db, "SELECT role FROM Entity_Text WHERE entity_id = ? AND text_hash = ?");
        sel.bind(1, tgt.id);
        sel.bind(2, shared_txt);
        LYRA_CHECK(sel.executeStep() && sel.getColumn(0).getString() == "biography");
        sel.reset();
    }

    std::cout << "[PASS] test_merge_role_conflict_position_tracking_and_metadata_priority\n";
}

void test_constraint_unique_maps_to_conflict() {
    TempDbGuard db_guard("constraint_conflict");
    const std::string &db_path = db_guard.path;

    SqliteDatabaseContext ctx(db_path);
    auto &db = ctx.get_db();
    SqliteArtistRepository artist_repo(ctx);
    ArtistGovernanceService gov(ctx);

    Artist a1{.id = UuidGenerator::generate_v4(), .name = "Constraint Artist"};
    LYRA_CHECK(artist_repo.insert(a1).has_value());

    // Force a SQLITE_CONSTRAINT_UNIQUE via an extra unique index on Artist_Alias(alias_name)
    // so the service's pre-check (which checks (artist_id, alias_normalized)) passes while SQLite
    // raises SQLITE_CONSTRAINT_UNIQUE during INSERT.
    Artist a2{.id = UuidGenerator::generate_v4(), .name = "Constraint Artist 2"};
    LYRA_CHECK(artist_repo.insert(a2).has_value());
    LYRA_CHECK(gov.add_alias(a1.id, "Global Unique Alias", "manual").has_value());

    db.exec("CREATE UNIQUE INDEX idx_test_global_alias_name ON Artist_Alias(alias_name);");
    auto res = gov.add_alias(a2.id, "Global Unique Alias", "manual");
    LYRA_CHECK(!res.has_value());
    LYRA_CHECK(res.error().type == ErrorType::Conflict);
    db.exec("DROP INDEX idx_test_global_alias_name;");

    std::cout << "[PASS] test_constraint_unique_maps_to_conflict\n";
}

} // namespace

int main() {
    test_normalize_artist_name();
    test_ffprobe_flat_parsing();
    test_v2_to_v3_migration_and_schema();
    test_alias_crud_shared_alias_and_governance();
    test_import_track_db_failure_caught_and_rolled_back();
    test_audit_regressions_merge_and_split();
    test_merge_and_split_extended_branches();
    test_high_severity_regressions_resolution_split_and_errors();
    test_get_merge_preview_record_source_names_as_aliases();
    test_add_alias_trigger_abort_maps_to_database_error();
    test_audit_hardening_unicode_mutual_exclusion_and_ambiguity();
    test_backfill_alias_normalized_two_phase_order_independence();
    test_golden_normalization_vectors();
    test_embedded_nul_bytes_rejected_at_service_boundaries();
    test_wal_read_snapshot_isolation_for_multi_statement_reads();
    test_negative_position_rejected_in_service_and_repo();
    test_asymmetric_mutual_exclusion_on_empty_or_whitespace_identifiers();
    test_normalized_ambiguity_not_bypassed_by_exact_match();
    test_backfill_alias_normalized_no_collision_with_literal_tmp_prefix();
    test_merge_and_split_mid_tx_rollback();
    test_normalize_unicode_name_long_descending_ccc_run();
    test_blank_or_whitespace_ids_rejected();
    test_split_artist_preserves_source_with_remaining_non_track_references();
    test_merge_role_conflict_position_tracking_and_metadata_priority();
    test_constraint_unique_maps_to_conflict();
    std::cout << "All ArtistGovernance tests passed!\n";
    return 0;
}
