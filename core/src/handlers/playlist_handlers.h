// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class IPlaylistRepository;

void register_playlist_handlers(CommandRegistry &registry, IPlaylistRepository &playlist_repo);

} // namespace lyra
