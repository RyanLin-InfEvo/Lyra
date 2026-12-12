// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include <functional>
#include <nlohmann/json.hpp>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <utility>

namespace lyra {

using json = nlohmann::json;
using CommandHandler = std::function<json(const json &)>;
using CommandRegistry = std::unordered_map<std::string, CommandHandler>;

inline void register_command(CommandRegistry &registry, std::string command, CommandHandler handler) {
    auto [it, inserted] = registry.emplace(std::move(command), std::move(handler));
    if (!inserted) {
        throw std::logic_error("Duplicate command handler registered: " + it->first);
    }
}

} // namespace lyra
