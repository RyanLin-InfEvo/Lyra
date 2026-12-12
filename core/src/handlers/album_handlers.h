// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class IAlbumRepository;
class ITrackRepository;

void register_album_handlers(CommandRegistry &registry,
                             IAlbumRepository &album_repo,
                             ITrackRepository &track_repo);

} // namespace lyra
