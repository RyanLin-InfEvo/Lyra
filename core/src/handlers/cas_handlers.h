// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class CasMaintenanceService;

void register_cas_handlers(CommandRegistry &registry, CasMaintenanceService &cas_service);

} // namespace lyra
