/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "relation_types.h"

namespace lyra {
namespace ArtistRoleMapper {

// clang-format off
std::optional<ArtistRole> from_string(std::string_view role_str) {
    if (role_str == "main") return ArtistRole::Main;
    if (role_str == "featured") return ArtistRole::Featured;
    if (role_str == "remixer") return ArtistRole::Remixer;
    if (role_str == "producer") return ArtistRole::Producer;
    if (role_str == "conductor") return ArtistRole::Conductor;
    if (role_str == "performer") return ArtistRole::Performer;
    if (role_str == "engineer") return ArtistRole::Engineer;
    return std::nullopt;
}

const char *to_string(ArtistRole role) {
    switch (role) {
        case ArtistRole::Main: return "main";
        case ArtistRole::Featured: return "featured";
        case ArtistRole::Remixer: return "remixer";
        case ArtistRole::Producer: return "producer";
        case ArtistRole::Conductor: return "conductor";
        case ArtistRole::Performer: return "performer";
        case ArtistRole::Engineer: return "engineer";
        default: return "main";
    }
}

int priority(ArtistRole role) {
    switch (role) {
        case ArtistRole::Main: return 0;
        case ArtistRole::Featured: return 1;
        case ArtistRole::Remixer: return 2;
        case ArtistRole::Producer: return 3;
        case ArtistRole::Conductor: return 4;
        case ArtistRole::Performer: return 5;
        case ArtistRole::Engineer: return 6;
        default: return 7;
    }
}

int priority(std::string_view role_str) {
    if (auto role = from_string(role_str)) {
        return priority(*role);
    }
    return 7;
}
// clang-format on

} // namespace ArtistRoleMapper
} // namespace lyra
