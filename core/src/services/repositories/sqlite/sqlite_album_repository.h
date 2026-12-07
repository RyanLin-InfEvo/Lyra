// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "../../database_context.h"
#include "../i_album_repository.h"
#include "sqlite_entity_repository.h"

namespace lyra {

class SqliteAlbumRepository : public IAlbumRepository, public SqliteEntityRepository<Album, AlbumUpdate> {
  public:
    explicit SqliteAlbumRepository(IDatabaseContext &context);

    tl::expected<void, std::string> insert(const Album &album) override;
    tl::expected<void, std::string> update(const AlbumUpdate &update_data) override;
    tl::expected<Album, std::string> get(const std::string &album_id) override;
    tl::expected<PaginatedResult<Album>, std::string> list(
        int offset, int limit, const std::optional<std::string> &search) override;
    tl::expected<std::vector<Album>, std::string> get_by_title(const std::string &title) override;
    tl::expected<std::vector<Album>, std::string> get_by_artist(const std::string &artist_id) override;
    tl::expected<void, std::string> delete_album(const std::string &album_id) override;

  protected:
    tl::expected<void, std::string> do_insert(SQLite::Database &db, const Album &album) override;
    void build_update(SqliteUpdateBuilder &builder, const AlbumUpdate &data) const override;
};

} // namespace lyra
