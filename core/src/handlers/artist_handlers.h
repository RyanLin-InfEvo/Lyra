// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class IArtistRepository;
class ITrackRepository;
class IAlbumRepository;
class ArtistGovernanceService;

void register_artist_handlers(CommandRegistry &registry,
                              IArtistRepository &artist_repo,
                              ITrackRepository &track_repo,
                              IAlbumRepository &album_repo,
                              ArtistGovernanceService &governance_service);

} // namespace lyra
