// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class DatabaseMaintenanceService;

void register_db_handlers(CommandRegistry &registry, DatabaseMaintenanceService &db_service);

} // namespace lyra
