// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class IAssetRepository;
class IngestionService;
class PlaybackService;

void register_asset_handlers(CommandRegistry &registry,
                             IAssetRepository &asset_repo,
                             IngestionService &ingestion_service,
                             PlaybackService &playback_service);

} // namespace lyra
