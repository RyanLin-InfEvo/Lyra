// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class ITrackRepository;
class IngestionService;

void register_track_handlers(CommandRegistry &registry,
                             ITrackRepository &track_repo,
                             IngestionService &ingestion_service);

} // namespace lyra
