// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class ITrackRepository;

void register_library_handlers(CommandRegistry &registry, ITrackRepository &track_repo);

} // namespace lyra
