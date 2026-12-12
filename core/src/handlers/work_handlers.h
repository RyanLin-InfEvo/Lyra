// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "command_registry.h"

namespace lyra {

class IWorkRepository;

void register_work_handlers(CommandRegistry &registry, IWorkRepository &work_repo);

} // namespace lyra
