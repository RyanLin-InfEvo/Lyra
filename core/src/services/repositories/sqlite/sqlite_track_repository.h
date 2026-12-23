// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "../../database_context.h"
#include "../i_track_repository.h"
#include "sqlite_entity_repository.h"

namespace lyra {

class SqliteTrackRepository : public ITrackRepository, public SqliteEntityRepository<Track, TrackUpdate> {
  public:
    explicit SqliteTrackRepository(IDatabaseContext &context);

    tl::expected<void, std::string> insert(const Track &track) override;
    tl::expected<void, std::string> update(const TrackUpdate &update_data) override;
    tl::expected<void, std::string> delete_track(const std::string &track_id) override;
    tl::expected<Track, std::string> get(const std::string &track_id) override;
    tl::expected<PaginatedResult<Track>, std::string> list(
        int offset, int limit, const std::optional<std::string> &search) override;
    tl::expected<LibraryTrackQueryResult, std::string> query_tracks(
        const LibraryTrackQuery &query) override;

    tl::expected<void, std::string> add_artist(const TrackArtistParams &params) override;
    tl::expected<void, std::string> remove_artist(const std::string &track_id, const std::string &artist_id) override;
    tl::expected<void, std::string> update_artist(const TrackArtistParams &params) override;
    tl::expected<std::vector<TrackArtistCredit>, Error> get_artists(
        const std::string &track_id) override;
    tl::expected<std::vector<TrackArtistCredit>, Error> set_artists(
        const std::string &track_id,
        const std::vector<SetTrackArtistInput> &artists) override;

    tl::expected<void, std::string> add_album(const TrackAlbumParams &params) override;
    tl::expected<void, std::string> remove_album(const std::string &track_id, const std::string &album_id) override;
    tl::expected<void, std::string> remove_all_albums(const std::string &track_id) override;
    tl::expected<void, std::string> update_album(const TrackAlbumParams &params) override;
    tl::expected<std::optional<std::string>, std::string> get_album_id_by_track(const std::string &track_id) override;

    tl::expected<std::vector<Track>, std::string> get_by_title(const std::string &title) override;
    tl::expected<std::vector<Track>, std::string> get_by_pcm_hash(const std::string &pcm_hash) override;
    tl::expected<std::vector<Track>, std::string> get_by_album(const std::string &album_id) override;
    tl::expected<std::vector<Track>, std::string> get_by_artist(const std::string &artist_id) override;

  protected:
    tl::expected<void, std::string> do_insert(SQLite::Database &db, const Track &track) override;
    void build_update(SqliteUpdateBuilder &builder, const TrackUpdate &data) const override;
};

} // namespace lyra
