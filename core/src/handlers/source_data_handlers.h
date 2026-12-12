// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class ISourceDataRepository;

void register_source_data_handlers(CommandRegistry &registry, ISourceDataRepository &source_data_repo);

} // namespace lyra
