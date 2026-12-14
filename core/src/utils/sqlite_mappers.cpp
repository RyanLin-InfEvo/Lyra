/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "sqlite_mappers.h"
#include "audio_helper.h"

namespace lyra {
namespace SqliteMappers {

Asset map_asset(SQLite::Statement &query) {
    Asset asset;
    asset.file_hash = query.getColumn("file_hash").getString();
    asset.mime_type = SqliteHelper::get_safe<std::string>(query, "mime_type", "");
    asset.asset_type = SqliteHelper::get_safe<std::string>(query, "asset_type", "");
    asset.file_size = SqliteHelper::get_safe<int64_t>(query, "file_size", 0);
    asset.created_at = SqliteHelper::get_safe<std::string>(query, "created_at", "");
    if (SqliteHelper::has_column(query, "reference_count")) {
        asset.reference_count = SqliteHelper::get_safe<int>(query, "reference_count", 0);
    }
    return asset;
}

Audio map_audio(SQLite::Statement &query) {
    Audio audio;
    audio.pcm_hash = query.getColumn("pcm_hash").getString();
    audio.parent_hash = SqliteHelper::get_safe<std::string>(query, "parent_hash", "");
    audio.quality_score = SqliteHelper::get_safe<int>(query, "quality_score", 0);
    audio.bit_depth = SqliteHelper::get_safe<int>(query, "bit_depth", 0);
    audio.sample_rate = SqliteHelper::get_safe<int>(query, "sample_rate", 0);
    audio.channels = SqliteHelper::get_safe<int>(query, "channels", 0);
    audio.duration = SqliteHelper::get_safe<double>(query, "duration", 0.0);
    audio.integrated_loudness = SqliteHelper::get_safe<double>(query, "integrated_loudness", 0.0);
    audio.true_peak = SqliteHelper::get_safe<double>(query, "true_peak", 0.0);
    return audio;
}

Track map_track(SQLite::Statement &query) {
    Track track;
    track.id = query.getColumn("id").getString();
    track.pcm_hash = query.getColumn("pcm_hash").getString();
    track.work_id = SqliteHelper::get_optional<std::string>(query, "work_id");
    track.title = SqliteHelper::get_optional<std::string>(query, "title");
    track.recording_year = SqliteHelper::get_optional<int>(query, "recording_year");
    track.recording_month = SqliteHelper::get_optional<int>(query, "recording_month");
    track.recording_day = SqliteHelper::get_optional<int>(query, "recording_day");
    track.recording_location = SqliteHelper::get_optional<std::string>(query, "recording_location");
    track.duration = SqliteHelper::get_optional<uint32_t>(query, "duration");
    track.isrc = SqliteHelper::get_optional<std::string>(query, "isrc");
    track.musicbrainz_id = SqliteHelper::get_optional<std::string>(query, "musicbrainz_id");
    track.ytm_id = SqliteHelper::get_optional<std::string>(query, "ytm_id");
    track.spotify_id = SqliteHelper::get_optional<std::string>(query, "spotify_id");

    if (SqliteHelper::has_column(query, "artist_name")) {
        track.artist_name = SqliteHelper::get_optional<std::string>(query, "artist_name");
    }
    if (SqliteHelper::has_column(query, "album_title")) {
        track.album_title = SqliteHelper::get_optional<std::string>(query, "album_title");
    }
    if (SqliteHelper::has_column(query, "work_title")) {
        track.work_title = SqliteHelper::get_optional<std::string>(query, "work_title");
    }
    if (SqliteHelper::has_column(query, "asset_mime_type")) {
        auto mime_opt = SqliteHelper::get_optional<std::string>(query, "asset_mime_type");
        std::optional<std::string> hash_opt;
        if (SqliteHelper::has_column(query, "asset_file_hash")) {
            hash_opt = SqliteHelper::get_optional<std::string>(query, "asset_file_hash");
        }
        if ((mime_opt && !mime_opt->empty()) || (hash_opt && !hash_opt->empty())) {
            track.format = utils::AudioHelper::format_from_mime_type(
                mime_opt.value_or(""),
                hash_opt.value_or(""));
        }
    } else if (SqliteHelper::has_column(query, "format")) {
        track.format = SqliteHelper::get_optional<std::string>(query, "format");
    }
    if (SqliteHelper::has_column(query, "sample_rate")) {
        if (auto sr = SqliteHelper::get_optional<int>(query, "sample_rate"); sr && *sr > 0) {
            track.sample_rate = sr;
        }
    }
    if (SqliteHelper::has_column(query, "bit_depth")) {
        if (auto bd = SqliteHelper::get_optional<int>(query, "bit_depth"); bd && *bd > 0) {
            track.bit_depth = bd;
        }
    }
    if (SqliteHelper::has_column(query, "track_number")) {
        track.track_number = SqliteHelper::get_optional<int>(query, "track_number");
    }
    if (SqliteHelper::has_column(query, "disc_number")) {
        track.disc_number = SqliteHelper::get_optional<int>(query, "disc_number");
    }
    return track;
}

Album map_album(SQLite::Statement &query) {
    Album album;
    album.id = query.getColumn("id").getString();
    album.title = query.getColumn("title").getString();
    album.release_year = SqliteHelper::get_optional<int>(query, "release_year");
    album.release_month = SqliteHelper::get_optional<int>(query, "release_month");
    album.release_day = SqliteHelper::get_optional<int>(query, "release_day");
    return album;
}

Artist map_artist(SQLite::Statement &query) {
    Artist artist;
    artist.id = query.getColumn("id").getString();
    artist.name = query.getColumn("name").getString();
    artist.musicbrainz_id = SqliteHelper::get_optional<std::string>(query, "musicbrainz_id");
    artist.ytm_id = SqliteHelper::get_optional<std::string>(query, "ytm_id");
    artist.spotify_id = SqliteHelper::get_optional<std::string>(query, "spotify_id");
    return artist;
}

Work map_work(SQLite::Statement &query) {
    Work work;
    work.id = query.getColumn("id").getString();
    work.title = query.getColumn("title").getString();
    work.composition_start_year = SqliteHelper::get_optional<int>(query, "composition_start_year");
    work.composition_end_year = SqliteHelper::get_optional<int>(query, "composition_end_year");
    work.composition_date_text = SqliteHelper::get_optional<std::string>(query, "composition_date_text");
    work.iswc = SqliteHelper::get_optional<std::string>(query, "iswc");
    work.musicbrainz_id = SqliteHelper::get_optional<std::string>(query, "musicbrainz_id");
    return work;
}

Playlist map_playlist(SQLite::Statement &query) {
    Playlist playlist;
    playlist.id = query.getColumn("id").getString();
    playlist.title = query.getColumn("title").getString();
    playlist.description = SqliteHelper::get_optional<std::string>(query, "description");
    return playlist;
}

Tag map_tag(SQLite::Statement &query) {
    Tag tag;
    tag.id = query.getColumn("id").getString();
    tag.name = query.getColumn("name").getString();
    tag.category = SqliteHelper::get_safe<std::string>(query, "category", "general");
    tag.created_at = SqliteHelper::get_optional<std::string>(query, "created_at");
    return tag;
}

Image map_image(SQLite::Statement &query) {
    Image img;
    img.image_hash = query.getColumn("image_hash").getString();
    img.file_hash = query.getColumn("file_hash").getString();
    img.width = SqliteHelper::get_safe<int>(query, "width", 0);
    img.height = SqliteHelper::get_safe<int>(query, "height", 0);
    img.dominant_color = SqliteHelper::get_safe<std::string>(query, "dominant_color", "");
    if (SqliteHelper::has_column(query, "role") && !query.isColumnNull("role")) {
        img.role = query.getColumn("role").getString();
    }
    return img;
}

SourceData map_source_data(SQLite::Statement &query) {
    SourceData sd;
    sd.id = query.getColumn("id").getString();
    sd.file_hash = query.getColumn("file_hash").getString();
    sd.source_type = SqliteHelper::get_safe<std::string>(query, "source_type", "");
    sd.original_path = SqliteHelper::get_safe<std::string>(query, "original_path", "");
    sd.created_at = SqliteHelper::get_safe<std::string>(query, "created_at", "");
    sd.note = SqliteHelper::get_safe<std::string>(query, "note", "");
    return sd;
}

Text map_text(SQLite::Statement &query) {
    Text text;
    text.text_hash = query.getColumn("text_hash").getString();
    text.file_hash = query.getColumn("file_hash").getString();
    text.language = SqliteHelper::get_safe<std::string>(query, "language", "");
    text.encoding = SqliteHelper::get_safe<std::string>(query, "encoding", "utf-8");
    text.format = SqliteHelper::get_safe<std::string>(query, "format", "");
    if (SqliteHelper::has_column(query, "role") && !query.isColumnNull("role")) {
        text.role = query.getColumn("role").getString();
    }
    return text;
}

} // namespace SqliteMappers
} // namespace lyra
