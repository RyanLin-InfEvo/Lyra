// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class ConfigurationService;
class PlaybackService;

void register_playback_handlers(CommandRegistry &registry,
                                PlaybackService &playback_service,
                                ConfigurationService &configuration_service);

} // namespace lyra
