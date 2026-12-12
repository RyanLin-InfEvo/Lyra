// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class IAudioRepository;
class ITrackRepository;

void register_audio_handlers(CommandRegistry &registry,
                             IAudioRepository &audio_repo,
                             ITrackRepository &track_repo);

} // namespace lyra
