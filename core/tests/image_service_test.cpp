/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "../src/models/album.h"
#include "../src/models/artist.h"
#include "../src/models/playlist.h"
#include "../src/models/relation_types.h"
#include "../src/models/tag.h"
#include "../src/models/track.h"
#include "../src/services/cover_art_service.h"
#include "../src/services/database_context.h"
#include "../src/services/image_service.h"
#include "../src/services/repositories/sqlite/sqlite_album_repository.h"
#include "../src/services/repositories/sqlite/sqlite_artist_repository.h"
#include "../src/services/repositories/sqlite/sqlite_asset_repository.h"
#include "../src/services/repositories/sqlite/sqlite_image_repository.h"
#include "../src/services/repositories/sqlite/sqlite_playlist_repository.h"
#include "../src/services/repositories/sqlite/sqlite_source_data_repository.h"
#include "../src/services/repositories/sqlite/sqlite_tag_repository.h"
#include "../src/services/repositories/sqlite/sqlite_track_repository.h"

#include <cassert>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <vector>
#ifndef _WIN32
#include <sys/stat.h>
#endif

using namespace lyra;

namespace {

void write_bytes(const std::filesystem::path &path, const std::vector<uint8_t> &bytes) {
    std::ofstream out(path, std::ios::binary);
    out.write(reinterpret_cast<const char *>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
    out.close();
}

// Minimal valid PNG header with IHDR (width x height)
std::vector<uint8_t> make_png_header(uint32_t w, uint32_t h, uint8_t salt = 0) {
    return {
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG sig
        0x00, 0x00, 0x00, 0x0D,                         // IHDR length = 13
        'I', 'H', 'D', 'R',
        static_cast<uint8_t>((w >> 24) & 0xFF),
        static_cast<uint8_t>((w >> 16) & 0xFF),
        static_cast<uint8_t>((w >> 8) & 0xFF),
        static_cast<uint8_t>(w & 0xFF),
        static_cast<uint8_t>((h >> 24) & 0xFF),
        static_cast<uint8_t>((h >> 16) & 0xFF),
        static_cast<uint8_t>((h >> 8) & 0xFF),
        static_cast<uint8_t>(h & 0xFF),
        0x08, 0x02, 0x00, 0x00, 0x00, // bit depth, color type, ...
        salt, 0x00, 0x00, 0x00};
}

// Minimal GIF89a header
std::vector<uint8_t> make_gif_header(uint16_t w, uint16_t h) {
    return {
        'G', 'I', 'F', '8', '9', 'a',
        static_cast<uint8_t>(w & 0xFF), static_cast<uint8_t>((w >> 8) & 0xFF),
        static_cast<uint8_t>(h & 0xFF), static_cast<uint8_t>((h >> 8) & 0xFF),
        0x00, 0x00, 0x00};
}

// Minimal BMP header (BITMAPINFOHEADER)
std::vector<uint8_t> make_bmp_header(int32_t w, int32_t h) {
    std::vector<uint8_t> b(54, 0);
    b[0] = 'B';
    b[1] = 'M';
    b[2] = 54;  // file size = 54
    b[10] = 54; // pixel data offset = 54 (>= 26)
    b[14] = 40; // BITMAPINFOHEADER size
    b[18] = static_cast<uint8_t>(w & 0xFF);
    b[19] = static_cast<uint8_t>((w >> 8) & 0xFF);
    b[20] = static_cast<uint8_t>((w >> 16) & 0xFF);
    b[21] = static_cast<uint8_t>((w >> 24) & 0xFF);
    b[22] = static_cast<uint8_t>(h & 0xFF);
    b[23] = static_cast<uint8_t>((h >> 8) & 0xFF);
    b[24] = static_cast<uint8_t>((h >> 16) & 0xFF);
    b[25] = static_cast<uint8_t>((h >> 24) & 0xFF);
    return b;
}

// Minimal JPEG with SOF0 marker
std::vector<uint8_t> make_jpeg_header(uint16_t w, uint16_t h) {
    return {
        0xFF, 0xD8,       // SOI
        0xFF, 0xE0,       // APP0
        0x00, 0x04, 0, 0, // length 4
        0xFF, 0xC0,       // SOF0
        0x00, 0x0B,       // length 11
        0x08,             // precision
        static_cast<uint8_t>((h >> 8) & 0xFF), static_cast<uint8_t>(h & 0xFF),
        static_cast<uint8_t>((w >> 8) & 0xFF), static_cast<uint8_t>(w & 0xFF),
        0x03, 1, 0x11, 0,
        0xFF, 0xD9}; // EOI
}

// Minimal WebP VP8X header
std::vector<uint8_t> make_webp_vp8x_header(uint32_t w, uint32_t h) {
    uint32_t wm1 = w - 1;
    uint32_t hm1 = h - 1;
    std::vector<uint8_t> b(30, 0);
    b[0] = 'R';
    b[1] = 'I';
    b[2] = 'F';
    b[3] = 'F';
    b[8] = 'W';
    b[9] = 'E';
    b[10] = 'B';
    b[11] = 'P';
    b[12] = 'V';
    b[13] = 'P';
    b[14] = '8';
    b[15] = 'X';
    b[24] = static_cast<uint8_t>(wm1 & 0xFF);
    b[25] = static_cast<uint8_t>((wm1 >> 8) & 0xFF);
    b[26] = static_cast<uint8_t>((wm1 >> 16) & 0xFF);
    b[27] = static_cast<uint8_t>(hm1 & 0xFF);
    b[28] = static_cast<uint8_t>((hm1 >> 8) & 0xFF);
    b[29] = static_cast<uint8_t>((hm1 >> 16) & 0xFF);
    return b;
}

} // namespace

bool test_magic_bytes_and_dimensions(const std::filesystem::path &temp_dir) {
    std::cout << "Running test_magic_bytes_and_dimensions..." << std::endl;

    // PNG
    auto png_path = temp_dir / "sample.png";
    auto png_bytes = make_png_header(640, 480);
    write_bytes(png_path, png_bytes);
    auto png_fmt = ImageService::detect_format_from_bytes(png_bytes);
    assert(png_fmt.has_value() && png_fmt->mime_type == "image/png" && png_fmt->extension == ".png");
    auto [pw, ph] = ImageService::parse_dimensions(png_path, "image/png");
    assert(pw == 640 && ph == 480);

    // JPEG
    auto jpg_path = temp_dir / "sample.jpg";
    auto jpg_bytes = make_jpeg_header(1200, 900);
    write_bytes(jpg_path, jpg_bytes);
    auto jpg_fmt = ImageService::detect_format_from_bytes(jpg_bytes);
    assert(jpg_fmt.has_value() && jpg_fmt->mime_type == "image/jpeg" && jpg_fmt->extension == ".jpg");
    auto [jw, jh] = ImageService::parse_dimensions(jpg_path, "image/jpeg");
    assert(jw == 1200 && jh == 900);

    // GIF
    auto gif_path = temp_dir / "sample.gif";
    auto gif_bytes = make_gif_header(320, 240);
    write_bytes(gif_path, gif_bytes);
    auto gif_fmt = ImageService::detect_format_from_bytes(gif_bytes);
    assert(gif_fmt.has_value() && gif_fmt->mime_type == "image/gif");
    auto [gw, gh] = ImageService::parse_dimensions(gif_path, "image/gif");
    assert(gw == 320 && gh == 240);

    // BMP (negative height = top-down DIB)
    auto bmp_path = temp_dir / "sample.bmp";
    auto bmp_bytes = make_bmp_header(512, -256);
    write_bytes(bmp_path, bmp_bytes);
    auto bmp_fmt = ImageService::detect_format_from_bytes(bmp_bytes);
    assert(bmp_fmt.has_value() && bmp_fmt->mime_type == "image/bmp");
    auto [bw, bh] = ImageService::parse_dimensions(bmp_path, "image/bmp");
    assert(bw == 512 && bh == 256);

    // WebP VP8X
    auto webp_path = temp_dir / "sample.webp";
    auto webp_bytes = make_webp_vp8x_header(1000, 800);
    write_bytes(webp_path, webp_bytes);
    auto webp_fmt = ImageService::detect_format_from_bytes(webp_bytes);
    assert(webp_fmt.has_value() && webp_fmt->mime_type == "image/webp");
    auto [ww, wh] = ImageService::parse_dimensions(webp_path, "image/webp");
    assert(ww == 1000 && wh == 800);

    // TIFF, AVIF, HEIC magic bytes
    auto tiff_fmt = ImageService::detect_format_from_bytes({0x49, 0x49, 0x2A, 0x00, 0x08, 0x00});
    assert(tiff_fmt.has_value() && tiff_fmt->mime_type == "image/tiff");

    auto avif_fmt = ImageService::detect_format_from_bytes({0x00, 0x00, 0x00, 0x18, 'f', 't', 'y', 'p', 'a', 'v', 'i', 'f'});
    assert(avif_fmt.has_value() && avif_fmt->mime_type == "image/avif");

    auto heic_fmt = ImageService::detect_format_from_bytes({0x00, 0x00, 0x00, 0x18, 'f', 't', 'y', 'p', 'h', 'e', 'i', 'c'});
    assert(heic_fmt.has_value() && heic_fmt->mime_type == "image/heic");

    // Non-image rejection (including 2-byte "BM" plain text false positive)
    auto txt_fmt = ImageService::detect_format_from_bytes({'H', 'e', 'l', 'l', 'o', ' ', 'w', 'o', 'r', 'l', 'd'});
    assert(!txt_fmt.has_value());
    auto bm_txt_fmt = ImageService::detect_format_from_bytes({'B', 'M', ' ', 'h', 'e', 'l', 'l', 'o'});
    assert(!bm_txt_fmt.has_value());

    // Hardened probe_dimensions_with_ffprobe: must pass -protocol_whitelist file,
    // prefix -i argument with file:, handle '-' and ':' in filenames, and reject embedded NUL.
#ifndef _WIN32
    {
        const auto shim_dir = temp_dir / "ffprobe_shim_bin";
        std::filesystem::create_directories(shim_dir);
        const auto log_path = temp_dir / "ffprobe_args.log";
        const auto shim_path = shim_dir / "ffprobe";
        {
            std::ofstream shim(shim_path);
            shim << "#!/bin/sh\n"
                 << "printf '%s\\n' \"$@\" > \"" << log_path.string() << "\"\n"
                 << "echo '64x32'\n"
                 << "exit 0\n";
        }
        std::filesystem::permissions(
            shim_path,
            std::filesystem::perms::owner_all | std::filesystem::perms::group_read |
                std::filesystem::perms::group_exec,
            std::filesystem::perm_options::replace);

        const char *old_path_env = std::getenv("PATH");
        const std::string saved_path = old_path_env ? old_path_env : "";
        struct PathRestoreGuard {
            std::string saved;
            bool had_value;
            ~PathRestoreGuard() {
                if (had_value) {
                    setenv("PATH", saved.c_str(), 1);
                } else {
                    unsetenv("PATH");
                }
            }
        } path_guard{saved_path, old_path_env != nullptr};

        const std::string new_path = shim_dir.string() + (saved_path.empty() ? "" : ":" + saved_path);
        setenv("PATH", new_path.c_str(), 1);

        const auto tricky_path = temp_dir / "-tricky:name.tiff";
        write_bytes(tricky_path, {0x49, 0x49, 0x2A, 0x00, 0x08, 0x00});
        auto [tw, th] = ImageService::parse_dimensions(tricky_path, "image/tiff");
        assert(tw == 64 && th == 32);

        std::ifstream log_in(log_path);
        std::vector<std::string> logged_args;
        std::string line;
        while (std::getline(log_in, line)) {
            logged_args.push_back(line);
        }
        bool found_whitelist = false;
        bool found_file_input = false;
        for (size_t i = 0; i + 1 < logged_args.size(); ++i) {
            if (logged_args[i] == "-protocol_whitelist" && logged_args[i + 1] == "file") {
                found_whitelist = true;
            }
            if (logged_args[i] == "-i" && logged_args[i + 1] == "file:" + tricky_path.string()) {
                found_file_input = true;
            }
        }
        assert(found_whitelist);
        assert(found_file_input);

        // Embedded NUL in file_path must fail closed without spawning ffprobe.
        std::filesystem::remove(log_path);
        std::string nul_str = tricky_path.string();
        nul_str.push_back('\0');
        nul_str.append("ignored");
        auto [nw, nh] = ImageService::parse_dimensions(std::filesystem::path(nul_str), "image/tiff");
        assert(nw == 0 && nh == 0);
        assert(!std::filesystem::exists(log_path));
    }
#endif

    std::cout << "test_magic_bytes_and_dimensions: SUCCESS" << std::endl;
    return true;
}

bool test_ingest_set_unlink_list_and_tiles(const std::filesystem::path &temp_dir) {
    std::cout << "Running test_ingest_set_unlink_list_and_tiles..." << std::endl;

    auto storage = temp_dir / "storage";
    std::filesystem::create_directories(storage);
    std::string db_path = (storage / "lyra.db").string();
    SqliteDatabaseContext ctx(db_path);

    SqliteAssetRepository asset_repo(ctx);
    SqliteImageRepository image_repo(ctx);
    SqliteSourceDataRepository source_data_repo(ctx);
    SqliteAlbumRepository album_repo(ctx);
    SqliteArtistRepository artist_repo(ctx);
    SqlitePlaylistRepository playlist_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    SqliteTagRepository tag_repo(ctx);

    ImageService img_service(ctx, asset_repo, image_repo, &source_data_repo, storage.string());
    CoverArtService cover_service(
        image_repo, track_repo, album_repo, artist_repo, playlist_repo, asset_repo, storage.string(), &tag_repo);

    // Reject non-image file
    auto bad_file = temp_dir / "not_an_image.txt";
    write_bytes(bad_file, {'t', 'e', 'x', 't'});
    auto bad_res = img_service.ingest_image({bad_file.string(), "local_import", std::nullopt});
    assert(!bad_res.has_value());
    assert(bad_res.error().type == ErrorType::InvalidValue);

    // [H4] Decompression bomb & 0x0 guard checks
    assert(!ImageService::is_valid_dimensions(0, 0));
    assert(!ImageService::is_valid_dimensions(0, 100));
    assert(!ImageService::is_valid_dimensions(100, 0));
    assert(!ImageService::is_valid_dimensions(-10, 100));
    assert(!ImageService::is_valid_dimensions(16385, 1));
    assert(!ImageService::is_valid_dimensions(1, 16385));
    assert(!ImageService::is_valid_dimensions(65535, 65535));
    assert(!ImageService::is_valid_dimensions(10001, 10000)); // > 100 MP
    assert(ImageService::is_valid_dimensions(10000, 10000));  // == 100 MP
    assert(ImageService::is_valid_dimensions(16384, 1));

    auto zero_png = temp_dir / "zero.png";
    write_bytes(zero_png, make_png_header(0, 0, 10));
    auto zero_res = img_service.ingest_image({zero_png.string(), "local_import", std::nullopt});
    assert(!zero_res.has_value());
    assert(zero_res.error().type == ErrorType::InvalidValue);

    auto bomb_png = temp_dir / "bomb_65535.png";
    write_bytes(bomb_png, make_png_header(65535, 65535, 11));
    auto bomb_res = img_service.ingest_image({bomb_png.string(), "local_import", std::nullopt});
    assert(!bomb_res.has_value());
    assert(bomb_res.error().type == ErrorType::InvalidValue);

    auto bomb_jpg = temp_dir / "bomb_65535.jpg";
    write_bytes(bomb_jpg, make_jpeg_header(65535, 65535));
    auto bomb_jpg_res = img_service.ingest_image({bomb_jpg.string(), "local_import", std::nullopt});
    assert(!bomb_jpg_res.has_value());
    assert(bomb_jpg_res.error().type == ErrorType::InvalidValue);

    auto mp_bomb_png = temp_dir / "bomb_100mp.png";
    write_bytes(mp_bomb_png, make_png_header(10001, 10000, 12));
    auto mp_bomb_res = img_service.ingest_image({mp_bomb_png.string(), "local_import", std::nullopt});
    assert(!mp_bomb_res.has_value());
    assert(mp_bomb_res.error().type == ErrorType::InvalidValue);

    // Ensure none of the rejected bomb/0x0 images were persisted into CAS or DB
    auto list_before = img_service.list_images(0, 50);
    assert(list_before.has_value() && list_before->total == 0);

    // Ingest 3 distinct PNG images
    auto p1 = temp_dir / "img1.png";
    auto p2 = temp_dir / "img2.png";
    auto p3 = temp_dir / "img3.png";
    write_bytes(p1, make_png_header(300, 300, 1));
    write_bytes(p2, make_png_header(400, 400, 2));
    write_bytes(p3, make_png_header(500, 500, 3));

    auto r1 = img_service.ingest_image({p1.string(), "local_import", "cover 1"});
    assert(r1.has_value());
    assert(r1->width == 300 && r1->height == 300);
    assert(r1->mime_type == "image/png");
    assert(std::filesystem::exists(r1->path));

    // Re-ingesting identical bytes deduplicates cleanly
    auto r1_dup = img_service.ingest_image({p1.string(), "local_import", "dup"});
    assert(r1_dup.has_value());
    assert(r1_dup->image_hash == r1->image_hash);

    auto r2 = img_service.ingest_image({p2.string(), "local_import", std::nullopt});
    auto r3 = img_service.ingest_image({p3.string(), "local_import", std::nullopt});
    assert(r2.has_value() && r3.has_value());

    // Create entities: Album, Artist, 2 Tracks, Playlist, Tag
    Album album;
    album.id = "11111111-1111-4111-8111-111111111111";
    album.title = "Test Album";
    assert(album_repo.insert(album).has_value());

    Artist artist;
    artist.id = "22222222-2222-4222-8222-222222222222";
    artist.name = "Test Artist";
    assert(artist_repo.insert(artist).has_value());

    ctx.get_db().exec("INSERT INTO Audio (pcm_hash) VALUES ('pcm-1'), ('pcm-2');");

    Track t1;
    t1.id = "33333333-3333-4333-8333-333333333331";
    t1.title = "Track 1";
    t1.pcm_hash = "pcm-1";
    assert(track_repo.insert(t1).has_value());

    Track t2;
    t2.id = "33333333-3333-4333-8333-333333333332";
    t2.title = "Track 2";
    t2.pcm_hash = "pcm-2";
    assert(track_repo.insert(t2).has_value());

    assert(track_repo.add_album({t1.id, album.id, 1}).has_value());
    assert(track_repo.add_album({t2.id, album.id, 2}).has_value());
    assert(track_repo.add_artist({t1.id, artist.id, ArtistRole::Main, 1}).has_value());

    Playlist pl;
    pl.id = "44444444-4444-4444-8444-444444444444";
    pl.title = "Test Playlist";
    assert(playlist_repo.insert(pl).has_value());
    assert(playlist_repo.add_track(pl.id, t1.id, 1).has_value());
    assert(playlist_repo.add_track(pl.id, t2.id, 2).has_value());

    Tag tag;
    tag.id = "55555555-5555-4555-8555-555555555555";
    tag.name = "Chill";
    tag.category = "mood";
    assert(tag_repo.insert(tag).has_value());
    assert(tag_repo.assign_to_entity(t1.id, tag.id).has_value());

    // Set single-slot role replaces previous
    auto s1 = img_service.set_entity_image({t1.id, r1->image_hash, "front", std::nullopt});
    assert(s1.has_value());
    auto s2 = img_service.set_entity_image({t1.id, r2->image_hash, "front", std::nullopt});
    assert(s2.has_value());
    auto t1_imgs = image_repo.get_images_by_entity(t1.id, "front");
    assert(t1_imgs.has_value() && t1_imgs->size() == 1 && (*t1_imgs)[0].image_hash == r2->image_hash);

    // Multi-image role (leaflet) defaults to append (replace_role = false)
    assert(img_service.set_entity_image({t1.id, r1->image_hash, "leaflet", std::nullopt}).has_value());
    assert(img_service.set_entity_image({t1.id, r3->image_hash, "leaflet", std::nullopt}).has_value());
    auto t1_leaflets = image_repo.get_images_by_entity(t1.id, "leaflet");
    assert(t1_leaflets.has_value() && t1_leaflets->size() == 2);

    // Role priority ordering: front must come before leaflet
    auto t1_all = image_repo.get_images_by_entity(t1.id);
    assert(t1_all.has_value() && t1_all->size() == 3);
    assert((*t1_all)[0].role.has_value() && *(*t1_all)[0].role == "front");

    // Set cover on t2
    assert(img_service.set_entity_image({t2.id, r3->image_hash, "front", std::nullopt}).has_value());

    // GetAlbumCover falls back to first track cover (t1 -> r2)
    auto album_cov = cover_service.get_album_cover(album.id);
    assert(album_cov.has_value());
    assert(album_cov->image_hash == r2->image_hash);
    assert(album_cov->is_custom == false);

    // GetArtistCover falls back to latest track cover when album has no direct cover
    auto artist_cov = cover_service.get_artist_cover(artist.id);
    assert(artist_cov.has_value());
    assert(artist_cov->image_hash == r2->image_hash);
    assert(artist_cov->is_custom == false);

    // GetTagCover falls back to tagged track cover
    auto tag_cov = cover_service.get_tag_cover(tag.id);
    assert(tag_cov.has_value());
    assert(tag_cov->image_hash == r2->image_hash);
    assert(tag_cov->is_custom == false);

    // GetCollectionCoverTiles for playlist -> mosaic [r2, r3]
    auto pl_tiles = cover_service.get_collection_cover_tiles(pl.id, 9);
    assert(pl_tiles.has_value());
    assert(pl_tiles->mode == "mosaic");
    assert(pl_tiles->entity_type == "playlist");
    assert(pl_tiles->tiles.size() == 2);
    assert(pl_tiles->tiles[0].image_hash == r2->image_hash);
    assert(pl_tiles->tiles[1].image_hash == r3->image_hash);

    // Set custom cover on playlist -> mode becomes "custom"
    assert(img_service.set_entity_image({pl.id, r1->image_hash, "front", std::nullopt}).has_value());
    auto pl_custom = cover_service.get_collection_cover_tiles(pl.id, 9);
    assert(pl_custom.has_value());
    assert(pl_custom->mode == "custom");
    assert(pl_custom->tiles.size() == 1);
    assert(pl_custom->primary.has_value() && pl_custom->primary->image_hash == r1->image_hash);
    assert(pl_custom->primary->is_custom == true);

    // GetCollectionCoverTiles rejects track (not a collection)
    auto track_tiles = cover_service.get_collection_cover_tiles(t1.id, 9);
    assert(!track_tiles.has_value());
    assert(track_tiles.error().type == ErrorType::InvalidValue);

    // UnlinkEntityImage by role
    auto unlink_res = img_service.unlink_entity_image({t1.id, std::nullopt, "leaflet"});
    assert(unlink_res.has_value() && unlink_res->removed_count == 2);

    // Unlink again -> RelationNotFound
    auto unlink_again = img_service.unlink_entity_image({t1.id, std::nullopt, "leaflet"});
    assert(!unlink_again.has_value());
    assert(unlink_again.error().type == ErrorType::RelationNotFound);

    // ListImages with entity_id filter (playlist includes its own direct image r1 + tracks r2, r3)
    auto list_pl = img_service.list_images(0, 50, pl.id);
    assert(list_pl.has_value());
    assert(list_pl->total == 3); // r1 (playlist direct), r2 (t1), r3 (t2)

    // Non-primary role ('leaflet') on album/tag must NOT override primary cover resolution
    Album leaflet_album;
    leaflet_album.id = "66666666-6666-4666-8666-666666666666";
    leaflet_album.title = "Leaflet Only Album";
    assert(album_repo.insert(leaflet_album).has_value());
    assert(img_service.set_entity_image({leaflet_album.id, r1->image_hash, "leaflet", std::nullopt}).has_value());
    auto leaflet_album_cov = cover_service.get_album_cover(leaflet_album.id);
    assert(!leaflet_album_cov.has_value());
    assert(leaflet_album_cov.error().type == ErrorType::NotFound);

    // Reusing an existing writable CAS image must re-seal it to 0444
#ifndef _WIN32
    {
        if (::chmod(r1->path.c_str(), 0644) != 0) {
            std::cerr << "chmod(0644) failed on existing CAS image" << std::endl;
            return false;
        }
        auto r1_retry = img_service.ingest_image({p1.string(), "local_import", std::nullopt});
        struct stat st{};
        if (!r1_retry.has_value() || ::stat(r1->path.c_str(), &st) != 0 || (st.st_mode & 0777) != 0444) {
            std::cerr << "Re-ingesting existing writable CAS image must seal it to 0444" << std::endl;
            return false;
        }
    }
#endif

    std::cout << "test_ingest_set_unlink_list_and_tiles: SUCCESS" << std::endl;
    return true;
}

bool test_empty_storage_root_returns_operation_failed(const std::filesystem::path &temp_dir) {
    const std::string db_path = (temp_dir / "empty_root_image.db").string();
    SqliteDatabaseContext db(db_path);
    SqliteAssetRepository asset_repo(db);
    SqliteImageRepository image_repo(db);
    SqliteSourceDataRepository sd_repo(db);

    ImageService img_service(db, asset_repo, image_repo, &sd_repo, "");

    const auto src_png = temp_dir / "empty_root_src.png";
    write_bytes(src_png, make_png_header(16, 16, 7));

    IngestImageRequest req;
    req.source_path = src_png.string();
    auto res = img_service.ingest_image(req);
    if (res.has_value() || res.error().type != ErrorType::OperationFailed ||
        res.error().message.find("Storage root must not be empty") == std::string::npos) {
        std::cerr << "test_empty_storage_root_returns_operation_failed failed: "
                  << (res.has_value() ? std::string("unexpected success") : res.error().message) << std::endl;
        return false;
    }

    std::cout << "test_empty_storage_root_returns_operation_failed: SUCCESS" << std::endl;
    return true;
}

int main(int argc, char *argv[]) {
    std::filesystem::path temp_dir = "./temp_image_service_test_dir";
    if (argc > 1) {
        temp_dir = argv[1];
    }
    std::filesystem::remove_all(temp_dir);
    std::filesystem::create_directories(temp_dir);

    std::cout << "=== Running ImageService C++ Unit Tests ===" << std::endl;

    assert(test_magic_bytes_and_dimensions(temp_dir));
    assert(test_ingest_set_unlink_list_and_tiles(temp_dir));
    assert(test_empty_storage_root_returns_operation_failed(temp_dir));

    std::filesystem::remove_all(temp_dir);
    std::cout << "ALL_IMAGE_SERVICE_TESTS_PASSED" << std::endl;
    return 0;
}
