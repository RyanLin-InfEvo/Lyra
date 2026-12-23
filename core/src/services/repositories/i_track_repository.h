// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "../../models/relation_types.h"
#include "../../models/track.h"
#include "../../utils/make_error.h"
#include "../../utils/paginated_result.h"
#include <optional>
#include <string>
#include <tl/expected.hpp>
#include <vector>

namespace lyra {

enum class LibraryTrackSortBy {
    Title,
    Artist,
    Album,
    Duration,
    Year,
    CreatedAt,
    UpdatedAt,
    Position,
    SampleRate,
    BitDepth,
};

enum class LibraryTrackSortDir {
    Asc,
    Desc,
};

struct LibraryTrackQuery {
    std::optional<std::string> search;
    LibraryTrackSortBy sort_by{LibraryTrackSortBy::Title};
    LibraryTrackSortDir sort_dir{LibraryTrackSortDir::Asc};
    std::optional<std::string> artist_id;
    std::optional<std::string> album_id;
    std::optional<std::string> work_id;
    std::optional<std::string> tag_id;
    std::optional<std::string> playlist_id;
    int limit{200};
    int offset{0};
};

struct LibraryTrackArtist {
    std::string artist_id;
    std::string name;
    std::optional<std::string> role;
    std::optional<int> position;
};

struct TrackArtistCredit {
    std::string artist_id;
    std::string name;
    std::string role;
    std::optional<int> position = std::nullopt;
};

struct SetTrackArtistInput {
    std::optional<std::string> artist_id = std::nullopt;
    std::optional<std::string> name = std::nullopt;
    ArtistRole role = ArtistRole::Main;
    std::optional<int> position = std::nullopt;
};

struct LibraryTrackProjection {
    Track track;
    std::optional<std::string> album_id;
    std::optional<std::string> created_at;
    std::optional<std::string> updated_at;
    int version_count{0};
    std::vector<LibraryTrackArtist> artists;
    std::vector<std::string> tag_ids;
};

struct LibraryTrackQueryResult {
    std::vector<LibraryTrackProjection> items;
    int total_count{0};
    int offset{0};
    int limit{200};
};

class ITrackRepository {
  public:
    virtual ~ITrackRepository() = default;

    virtual tl::expected<void, std::string> insert(const Track &track) = 0;
    virtual tl::expected<void, std::string> update(const TrackUpdate &update_data) = 0;
    virtual tl::expected<void, std::string> delete_track(const std::string &track_id) = 0;
    virtual tl::expected<Track, std::string> get(const std::string &track_id) = 0;
    virtual tl::expected<PaginatedResult<Track>, std::string> list(
        int offset, int limit, const std::optional<std::string> &search) = 0;
    virtual tl::expected<LibraryTrackQueryResult, std::string> query_tracks(
        const LibraryTrackQuery &query) = 0;

    virtual tl::expected<void, std::string> add_artist(const TrackArtistParams &params) = 0;
    virtual tl::expected<void, std::string> remove_artist(const std::string &track_id, const std::string &artist_id) = 0;
    virtual tl::expected<void, std::string> update_artist(const TrackArtistParams &params) = 0;
    virtual tl::expected<std::vector<TrackArtistCredit>, Error> get_artists(
        const std::string &track_id) = 0;
    virtual tl::expected<std::vector<TrackArtistCredit>, Error> set_artists(
        const std::string &track_id,
        const std::vector<SetTrackArtistInput> &artists) = 0;

    // Track-Album relations
    virtual tl::expected<void, std::string> add_album(const TrackAlbumParams &params) = 0;
    virtual tl::expected<void, std::string> remove_album(const std::string &track_id, const std::string &album_id) = 0;
    virtual tl::expected<void, std::string> remove_all_albums(const std::string &track_id) = 0;
    virtual tl::expected<void, std::string> update_album(const TrackAlbumParams &params) = 0;
    virtual tl::expected<std::optional<std::string>, std::string> get_album_id_by_track(const std::string &track_id) = 0;

    virtual tl::expected<std::vector<Track>, std::string> get_by_title(const std::string &title) = 0;
    virtual tl::expected<std::vector<Track>, std::string> get_by_pcm_hash(const std::string &pcm_hash) = 0;
    virtual tl::expected<std::vector<Track>, std::string> get_by_album(const std::string &album_id) = 0;
    virtual tl::expected<std::vector<Track>, std::string> get_by_artist(const std::string &artist_id) = 0;
};

} // namespace lyra
