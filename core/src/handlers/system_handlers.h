// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class ConfigurationService;

void register_system_handlers(CommandRegistry &registry, ConfigurationService &configuration_service);

} // namespace lyra
