// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class CoverArtService;
class ImageService;

void register_image_handlers(CommandRegistry &registry,
                             CoverArtService &cover_art_service,
                             ImageService &image_service);

} // namespace lyra
