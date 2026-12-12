// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include <string>

#include "command_registry.h"

namespace lyra {

class AudioEngine;
class ConfigurationService;
class IAudioRepository;
class ITrackRepository;
class PlaybackService;

void register_playback_handlers(CommandRegistry &registry,
                                PlaybackService &playback_service,
                                AudioEngine &audio_engine,
                                ITrackRepository &track_repo,
                                IAudioRepository &audio_repo,
                                ConfigurationService *configuration_service,
                                std::string storage_root);

} // namespace lyra
