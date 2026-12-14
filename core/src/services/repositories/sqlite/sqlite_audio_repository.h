// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "../../database_context.h"
#include "../i_audio_repository.h"

namespace lyra {

class SqliteAudioRepository : public IAudioRepository {
  public:
    explicit SqliteAudioRepository(IDatabaseContext &context);

    tl::expected<void, std::string> insert(const Audio &audio) override;
    tl::expected<void, std::string> update(const AudioUpdate &update_data) override;
    tl::expected<Audio, std::string> get(const std::string &pcm_hash) override;
    tl::expected<PaginatedResult<Audio>, std::string> list(
        int offset, int limit, const std::optional<std::string> &search) override;
    tl::expected<std::vector<Audio>, std::string> get_related_versions(
        const std::string &pcm_hash) override;
    tl::expected<SetFamilyRootResult, std::string> set_family_root(
        const std::string &new_root_hash) override;
    tl::expected<void, std::string> delete_audio(
        const std::string &pcm_hash) override;

  private:
    IDatabaseContext &m_context;
};

} // namespace lyra
