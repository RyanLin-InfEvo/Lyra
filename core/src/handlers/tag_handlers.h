// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class ITagRepository;

void register_tag_handlers(CommandRegistry &registry, ITagRepository &tag_repo);

} // namespace lyra
