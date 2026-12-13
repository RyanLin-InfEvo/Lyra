/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "cover_art_service.h"

#include <filesystem>

#include "../utils/storage_helper.h"
#include "repositories/i_album_repository.h"
#include "repositories/i_artist_repository.h"
#include "repositories/i_asset_repository.h"
#include "repositories/i_image_repository.h"
#include "repositories/i_playlist_repository.h"
#include "repositories/i_tag_repository.h"
#include "repositories/i_track_repository.h"
#include "repositories/i_work_repository.h"

namespace lyra {

namespace {

bool is_primary_cover_role(const std::optional<std::string> &role) {
    if (!role.has_value()) return false;
    return *role == "front" || *role == "thumbnail" || *role == "artist_avatar";
}

const Image *find_primary_image(const std::vector<Image> &images) {
    for (const auto &img : images) {
        if (is_primary_cover_role(img.role)) {
            return &img;
        }
    }
    return nullptr;
}

} // namespace

CoverArtService::CoverArtService(
    IImageRepository &image_repo,
    ITrackRepository &track_repo,
    IAlbumRepository &album_repo,
    IArtistRepository &artist_repo,
    IPlaylistRepository &playlist_repo,
    IAssetRepository &asset_repo,
    const std::string &storage_root,
    ITagRepository *tag_repo,
    IWorkRepository *work_repo)
    : m_image_repo(image_repo),
      m_track_repo(track_repo),
      m_album_repo(album_repo),
      m_artist_repo(artist_repo),
      m_playlist_repo(playlist_repo),
      m_asset_repo(asset_repo),
      m_storage_root(storage_root),
      m_tag_repo(tag_repo),
      m_work_repo(work_repo) {}

tl::expected<CoverResolutionResult, Error> CoverArtService::resolve_image(
    const Image &img,
    const std::string &source_entity_type,
    const std::string &source_entity_id,
    bool is_custom) {
    auto asset_res = m_asset_repo.get(img.file_hash);
    if (!asset_res) {
        return tl::unexpected(Error{ErrorType::AssetNotFound, asset_res.error()});
    }
    std::string mime_type = asset_res->mime_type;
    uintmax_t file_size = asset_res->file_size;

    std::string ext;
    if (mime_type == "image/jpeg" || mime_type == "image/jpg") {
        ext = ".jpg";
    } else if (mime_type == "image/png") {
        ext = ".png";
    } else if (mime_type == "image/gif") {
        ext = ".gif";
    } else if (mime_type == "image/webp") {
        ext = ".webp";
    } else if (mime_type == "image/bmp") {
        ext = ".bmp";
    } else if (mime_type == "image/tiff") {
        ext = ".tiff";
    } else if (mime_type == "image/avif") {
        ext = ".avif";
    } else if (mime_type == "image/heic") {
        ext = ".heic";
    }

    std::string path;
    if (utils::StorageHelper::is_valid_sha256_hex(img.file_hash)) {
        if (!ext.empty() && utils::StorageHelper::is_valid_extension(ext)) {
            std::error_code ec;
            if (auto cas_path = utils::StorageHelper::resolve_cas_path(m_storage_root, img.file_hash, ext);
                std::filesystem::exists(cas_path, ec) && !ec) {
                path = cas_path.string();
            }
        }

        if (path.empty()) {
            std::error_code dir_ec;
            if (auto cas_dir = utils::StorageHelper::resolve_cas_dir(m_storage_root, img.file_hash);
                std::filesystem::exists(cas_dir, dir_ec) && !dir_ec) {
                if (auto find_res = utils::StorageHelper::find_file_by_prefix(cas_dir, img.file_hash);
                    find_res.has_value()) {
                    std::error_code found_ec;
                    if (std::filesystem::exists(find_res.value(), found_ec) && !found_ec) {
                        path = find_res.value();
                    }
                }
            }
        }

        if (path.empty()) {
            const std::string fallback_ext = ext.empty() ? ".jpg" : ext;
            if (utils::StorageHelper::is_valid_extension(fallback_ext)) {
                path = utils::StorageHelper::resolve_cas_path(m_storage_root, img.file_hash, fallback_ext).string();
            }
        }
    }

    if (file_size == 0 && !path.empty()) {
        std::error_code ec;
        if (std::filesystem::exists(path, ec) && !ec) {
            auto fs = std::filesystem::file_size(path, ec);
            if (!ec) {
                file_size = fs;
            }
        }
    }

    CoverResolutionResult res;
    res.image_hash = img.image_hash;
    res.file_hash = img.file_hash;
    res.mime_type = mime_type;
    res.width = img.width;
    res.height = img.height;
    res.file_size = file_size;
    res.file_path = path;
    res.source_entity_type = source_entity_type;
    res.source_entity_id = source_entity_id;
    res.dominant_color = img.dominant_color;
    res.role = img.role;
    res.is_custom = is_custom;

    return res;
}

tl::expected<CoverResolutionResult, Error> CoverArtService::get_album_cover(const std::string &album_id) {
    if (auto album_res = m_album_repo.get(album_id); !album_res) {
        if (album_res.error().find("not found") != std::string::npos ||
            album_res.error().find("Not found") != std::string::npos) {
            return tl::unexpected(Error{ErrorType::AlbumNotFound, "Album not found: " + album_id});
        }
        return tl::unexpected(Error{ErrorType::DatabaseError, album_res.error()});
    }

    auto images_res = m_image_repo.get_images_by_entity(album_id);
    if (!images_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, images_res.error()});
    }
    if (const Image *primary = find_primary_image(images_res.value()); primary != nullptr) {
        return resolve_image(*primary, "album", album_id, true);
    }

    auto candidates_res = m_image_repo.get_album_cover_candidates(album_id, 1);
    if (!candidates_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, candidates_res.error()});
    }
    if (!candidates_res.value().empty()) {
        const auto &c = candidates_res.value()[0];
        return resolve_image(c.image, c.source_entity_type, c.source_entity_id, false);
    }

    return tl::unexpected(Error{ErrorType::NotFound, "No cover image found for album: " + album_id});
}

tl::expected<CoverResolutionResult, Error> CoverArtService::get_track_cover(const std::string &track_id) {
    if (auto track_res = m_track_repo.get(track_id); !track_res) {
        if (track_res.error().find("not found") != std::string::npos ||
            track_res.error().find("Not found") != std::string::npos) {
            return tl::unexpected(Error{ErrorType::TrackNotFound, "Track not found: " + track_id});
        }
        return tl::unexpected(Error{ErrorType::DatabaseError, track_res.error()});
    }

    // 1. Direct track cover
    auto images_res = m_image_repo.get_images_by_entity(track_id);
    if (!images_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, images_res.error()});
    }
    if (!images_res.value().empty()) {
        return resolve_image(images_res.value()[0], "track", track_id, true);
    }

    // 2. Fallback to album cover if track belongs to an album
    auto album_id_res = m_track_repo.get_album_id_by_track(track_id);
    if (!album_id_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, album_id_res.error()});
    }

    if (album_id_res.value().has_value()) {
        const auto &album_id = *album_id_res.value();
        auto album_images_res = m_image_repo.get_images_by_entity(album_id);
        if (!album_images_res) {
            return tl::unexpected(Error{ErrorType::DatabaseError, album_images_res.error()});
        }
        if (const Image *primary = find_primary_image(album_images_res.value()); primary != nullptr) {
            return resolve_image(*primary, "album", album_id, false);
        }
    }

    return tl::unexpected(Error{ErrorType::NotFound, "No cover image found for track or its album: " + track_id});
}

tl::expected<CoverResolutionResult, Error> CoverArtService::get_artist_cover(const std::string &artist_id) {
    if (auto artist_res = m_artist_repo.get(artist_id); !artist_res) {
        if (artist_res.error().find("not found") != std::string::npos ||
            artist_res.error().find("Not found") != std::string::npos) {
            return tl::unexpected(Error{ErrorType::ArtistNotFound, "Artist not found: " + artist_id});
        }
        return tl::unexpected(Error{ErrorType::DatabaseError, artist_res.error()});
    }

    auto avatar_images = m_image_repo.get_images_by_entity(artist_id, "artist_avatar");
    if (!avatar_images) {
        return tl::unexpected(Error{ErrorType::DatabaseError, avatar_images.error()});
    }
    if (!avatar_images.value().empty()) {
        return resolve_image(avatar_images.value()[0], "artist", artist_id, true);
    }

    auto candidates_res = m_image_repo.get_artist_cover_candidates(artist_id, 1);
    if (!candidates_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, candidates_res.error()});
    }
    if (!candidates_res.value().empty()) {
        const auto &c = candidates_res.value()[0];
        return resolve_image(c.image, c.source_entity_type, c.source_entity_id, false);
    }

    return tl::unexpected(Error{ErrorType::NotFound, "No cover image found for artist: " + artist_id});
}

tl::expected<CoverResolutionResult, Error> CoverArtService::get_playlist_cover(const std::string &playlist_id) {
    if (auto playlist_res = m_playlist_repo.get(playlist_id); !playlist_res) {
        if (playlist_res.error().find("not found") != std::string::npos ||
            playlist_res.error().find("Not found") != std::string::npos) {
            return tl::unexpected(Error{ErrorType::PlaylistNotFound, "Playlist not found: " + playlist_id});
        }
        return tl::unexpected(Error{ErrorType::DatabaseError, playlist_res.error()});
    }

    auto playlist_images = m_image_repo.get_images_by_entity(playlist_id);
    if (!playlist_images) {
        return tl::unexpected(Error{ErrorType::DatabaseError, playlist_images.error()});
    }
    if (const Image *primary = find_primary_image(playlist_images.value()); primary != nullptr) {
        return resolve_image(*primary, "playlist", playlist_id, true);
    }

    auto candidates_res = m_image_repo.get_playlist_cover_candidates(playlist_id, 1);
    if (!candidates_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, candidates_res.error()});
    }
    if (!candidates_res.value().empty()) {
        const auto &c = candidates_res.value()[0];
        return resolve_image(c.image, c.source_entity_type, c.source_entity_id, false);
    }

    return tl::unexpected(Error{ErrorType::NotFound, "No cover image found for playlist: " + playlist_id});
}

tl::expected<CoverResolutionResult, Error> CoverArtService::get_tag_cover(const std::string &tag_id) {
    if (m_tag_repo != nullptr) {
        if (auto tag_res = m_tag_repo->get(tag_id); !tag_res) {
            if (tag_res.error().find("not found") != std::string::npos ||
                tag_res.error().find("Not found") != std::string::npos) {
                return tl::unexpected(Error{ErrorType::TagNotFound, "Tag not found: " + tag_id});
            }
            return tl::unexpected(Error{ErrorType::DatabaseError, tag_res.error()});
        }
    } else {
        auto type_res = m_image_repo.get_entity_type(tag_id);
        if (!type_res) {
            return tl::unexpected(Error{ErrorType::DatabaseError, type_res.error()});
        }
        if (!type_res->has_value() || **type_res != "tag") {
            return tl::unexpected(Error{ErrorType::TagNotFound, "Tag not found: " + tag_id});
        }
    }

    auto tag_images = m_image_repo.get_images_by_entity(tag_id);
    if (!tag_images) {
        return tl::unexpected(Error{ErrorType::DatabaseError, tag_images.error()});
    }
    if (const Image *primary = find_primary_image(tag_images.value()); primary != nullptr) {
        return resolve_image(*primary, "tag", tag_id, true);
    }

    auto candidates_res = m_image_repo.get_tag_cover_candidates(tag_id, 1);
    if (!candidates_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, candidates_res.error()});
    }
    if (!candidates_res.value().empty()) {
        const auto &c = candidates_res.value()[0];
        return resolve_image(c.image, c.source_entity_type, c.source_entity_id, false);
    }

    return tl::unexpected(Error{ErrorType::NotFound, "No cover image found for tag: " + tag_id});
}

tl::expected<CoverResolutionResult, Error> CoverArtService::get_work_cover(const std::string &work_id) {
    if (m_work_repo != nullptr) {
        if (auto work_res = m_work_repo->get(work_id); !work_res) {
            if (work_res.error().find("not found") != std::string::npos ||
                work_res.error().find("Not found") != std::string::npos) {
                return tl::unexpected(Error{ErrorType::WorkNotFound, "Work not found: " + work_id});
            }
            return tl::unexpected(Error{ErrorType::DatabaseError, work_res.error()});
        }
    } else {
        auto type_res = m_image_repo.get_entity_type(work_id);
        if (!type_res) {
            return tl::unexpected(Error{ErrorType::DatabaseError, type_res.error()});
        }
        if (!type_res->has_value() || **type_res != "work") {
            return tl::unexpected(Error{ErrorType::WorkNotFound, "Work not found: " + work_id});
        }
    }

    auto work_images = m_image_repo.get_images_by_entity(work_id);
    if (!work_images) {
        return tl::unexpected(Error{ErrorType::DatabaseError, work_images.error()});
    }
    if (const Image *primary = find_primary_image(work_images.value()); primary != nullptr) {
        return resolve_image(*primary, "work", work_id, true);
    }

    auto candidates_res = m_image_repo.get_work_cover_candidates(work_id, 1);
    if (!candidates_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, candidates_res.error()});
    }
    if (!candidates_res.value().empty()) {
        const auto &c = candidates_res.value()[0];
        return resolve_image(c.image, c.source_entity_type, c.source_entity_id, false);
    }

    return tl::unexpected(Error{ErrorType::NotFound, "No cover image found for work: " + work_id});
}

tl::expected<CollectionCoverTilesResult, Error> CoverArtService::get_collection_cover_tiles(
    const std::string &entity_id, int max_tiles) {
    if (max_tiles < 1 || max_tiles > 16) {
        return tl::unexpected(Error{ErrorType::OutOfRange, "max_tiles must be between 1 and 16."});
    }

    auto type_res = m_image_repo.get_entity_type(entity_id);
    if (!type_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, type_res.error()});
    }
    if (!type_res->has_value()) {
        return tl::unexpected(Error{ErrorType::EntityNotFound, "Entity not found: " + entity_id});
    }

    const std::string &entity_type = **type_res;
    if (entity_type != "playlist" && entity_type != "tag" &&
        entity_type != "album" && entity_type != "artist" && entity_type != "work") {
        return tl::unexpected(Error{
            ErrorType::InvalidValue,
            "Entity type '" + entity_type + "' does not support collection cover tiles (expected playlist, tag, album, artist, or work)."});
    }

    // 1. Check if entity has a direct primary cover (front, thumbnail, or artist_avatar)
    auto direct_images_res = m_image_repo.get_images_by_entity(entity_id);
    if (!direct_images_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, direct_images_res.error()});
    }
    for (const auto &img : direct_images_res.value()) {
        if (is_primary_cover_role(img.role)) {
            auto resolved = resolve_image(img, entity_type, entity_id, true);
            if (!resolved) {
                return tl::unexpected(resolved.error());
            }
            CollectionCoverTilesResult out;
            out.entity_id = entity_id;
            out.entity_type = entity_type;
            out.mode = "custom";
            out.primary = resolved.value();
            out.tiles.push_back(std::move(resolved.value()));
            return out;
        }
    }

    // 2. Collect up to max_tiles distinct-by-image_hash fallback candidates
    tl::expected<std::vector<CoverCandidate>, std::string> candidates_res;
    if (entity_type == "playlist") {
        candidates_res = m_image_repo.get_playlist_cover_candidates(entity_id, max_tiles);
    } else if (entity_type == "tag") {
        candidates_res = m_image_repo.get_tag_cover_candidates(entity_id, max_tiles);
    } else if (entity_type == "album") {
        candidates_res = m_image_repo.get_album_cover_candidates(entity_id, max_tiles);
    } else if (entity_type == "artist") {
        candidates_res = m_image_repo.get_artist_cover_candidates(entity_id, max_tiles);
    } else {
        candidates_res = m_image_repo.get_work_cover_candidates(entity_id, max_tiles);
    }

    if (!candidates_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, candidates_res.error()});
    }

    CollectionCoverTilesResult out;
    out.entity_id = entity_id;
    out.entity_type = entity_type;

    for (const auto &c : candidates_res.value()) {
        if (auto resolved = resolve_image(c.image, c.source_entity_type, c.source_entity_id, false); resolved) {
            out.tiles.push_back(std::move(resolved.value()));
        }
    }

    if (out.tiles.empty()) {
        out.mode = "empty";
        out.primary = std::nullopt;
    } else {
        out.mode = "mosaic";
        out.primary = out.tiles[0];
    }

    return out;
}

tl::expected<std::vector<CoverResolutionResult>, Error> CoverArtService::get_entity_images(
    const std::string &entity_id, const std::optional<std::string> &role) {
    auto exists_res = m_image_repo.entity_exists(entity_id);
    if (!exists_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, exists_res.error()});
    }
    if (!exists_res.value()) {
        return tl::unexpected(Error{ErrorType::NotFound, "Entity not found: " + entity_id});
    }

    auto images_res = m_image_repo.get_images_by_entity(entity_id, role);
    if (!images_res) {
        return tl::unexpected(Error{ErrorType::DatabaseError, images_res.error()});
    }

    std::vector<CoverResolutionResult> results;
    results.reserve(images_res.value().size());
    for (const auto &img : images_res.value()) {
        if (auto res = resolve_image(img, "entity", entity_id, true); res) {
            results.push_back(std::move(res.value()));
        }
    }

    return results;
}

} // namespace lyra
