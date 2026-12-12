// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include <nlohmann/json.hpp>
#include <optional>

#include "../services/playback_service.h"

namespace lyra::handlers {

using json = nlohmann::json;

json api_error_from_playback_error(const PlaybackError &err, std::optional<PlaybackTargetType> type);

} // namespace lyra::handlers
