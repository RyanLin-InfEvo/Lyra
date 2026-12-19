/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "../src/models/asset.h"
#include "../src/models/audio.h"
#include "../src/utils/audio_helper.h"
#include <cassert>
#include <clocale>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>
#ifndef _WIN32
#include <unistd.h>
#endif

using namespace lyra::utils;

void setup_fixtures() {
    std::cout << "Setting up test fixtures using ffmpeg..." << std::endl;
    // Generate wav/flac files with identical content (44.1kHz, 2 channels, 2 seconds)
    int r1 = std::system("ffmpeg -y -f lavfi -i sine=frequency=1000:duration=2:sample_rate=44100 -ac 2 test_44k_stereo.wav > /dev/null 2>&1");
    int r2 = std::system("ffmpeg -y -i test_44k_stereo.wav test_44k_stereo.flac > /dev/null 2>&1");

    // Generate different formats/qualities (48kHz, mono)
    int r3 = std::system("ffmpeg -y -f lavfi -i sine=frequency=1000:duration=2:sample_rate=48000 -ac 2 test_48k_stereo.wav > /dev/null 2>&1");
    int r4 = std::system("ffmpeg -y -f lavfi -i sine=frequency=1000:duration=2:sample_rate=44100 -ac 1 test_44k_mono.wav > /dev/null 2>&1");

    // Generate a cover image
    int r5 = std::system("ffmpeg -y -f lavfi -i color=c=blue:s=100x100:d=1 -vframes 1 cover.jpg > /dev/null 2>&1");

    // Generate an MP3 with the cover image attached (ID3v2) and tags
    int r6 = std::system("ffmpeg -y -i test_44k_stereo.wav -i cover.jpg -map 0:a -map 1:v -c:a libmp3lame -c:v copy -id3v2_version 3 -metadata:s:v title=\"Album cover\" -metadata:s:v comment=\"Cover (front)\" -metadata title=\"Test Title\" -metadata artist=\"Test Artist\" -metadata album=\"Test Album\" -metadata date=\"2026\" -metadata track=\"3\" test_with_cover.mp3 > /dev/null 2>&1");

    // Generate a video file (3 seconds duration, width 320, height 240, h264)
    int r7 = std::system("ffmpeg -y -f lavfi -i sine=frequency=1000:duration=3 -f lavfi -i color=c=red:s=320x240:duration=3 -c:a aac -c:v libx264 -pix_fmt yuv420p test_video.mp4 > /dev/null 2>&1");

    (void)r1;
    (void)r2;
    (void)r3;
    (void)r4;
    (void)r5;
    (void)r6;
    (void)r7;
}

void cleanup_fixtures() {
    std::cout << "Cleaning up test fixtures..." << std::endl;
    std::remove("test_44k_stereo.wav");
    std::remove("test_44k_stereo.flac");
    std::remove("test_48k_stereo.wav");
    std::remove("test_44k_mono.wav");
    std::remove("cover.jpg");
    std::remove("test_with_cover.mp3");
    std::remove("test_video.mp4");
    std::remove("extracted_cover.jpg");
}

bool test_pcm_hash_format_independence_and_difference() {
    std::cout << "Running test_pcm_hash_format_independence_and_difference..." << std::endl;

    auto res_wav = AudioHelper::calculate_pcm_hash("test_44k_stereo.wav");
    auto res_flac = AudioHelper::calculate_pcm_hash("test_44k_stereo.flac");
    auto res_48k = AudioHelper::calculate_pcm_hash("test_48k_stereo.wav");
    auto res_mono = AudioHelper::calculate_pcm_hash("test_44k_mono.wav");

    if (!res_wav) {
        std::cerr << "Failed to calculate WAV hash: " << res_wav.error() << std::endl;
        return false;
    }
    if (!res_flac) {
        std::cerr << "Failed to calculate FLAC hash: " << res_flac.error() << std::endl;
        return false;
    }
    if (!res_48k) {
        std::cerr << "Failed to calculate 48kHz WAV hash: " << res_48k.error() << std::endl;
        return false;
    }
    if (!res_mono) {
        std::cerr << "Failed to calculate mono WAV hash: " << res_mono.error() << std::endl;
        return false;
    }

    std::cout << "WAV PCM hash:  " << res_wav.value() << std::endl;
    std::cout << "FLAC PCM hash: " << res_flac.value() << std::endl;
    std::cout << "48k PCM hash:  " << res_48k.value() << std::endl;
    std::cout << "Mono PCM hash: " << res_mono.value() << std::endl;

    // Lossless WAV and FLAC must yield identical PCM hashes
    if (res_wav.value() != res_flac.value()) {
        std::cerr << "Error: Lossless formats (WAV/FLAC) did not produce the same PCM hash!" << std::endl;
        return false;
    }

    // Different sample rate must yield different PCM hash
    if (res_wav.value() == res_48k.value()) {
        std::cerr << "Error: 44.1kHz and 48kHz audio produced the same PCM hash!" << std::endl;
        return false;
    }

    // Different channel configuration must yield different PCM hash
    if (res_wav.value() == res_mono.value()) {
        std::cerr << "Error: Stereo and Mono audio produced the same PCM hash!" << std::endl;
        return false;
    }

    return true;
}

bool test_extract_metadata() {
    std::cout << "Running test_extract_metadata..." << std::endl;

    // 1. WAV file metadata
    auto meta_wav = AudioHelper::extract_metadata("test_44k_stereo.wav");
    if (!meta_wav) {
        std::cerr << "Failed to extract WAV metadata: " << meta_wav.error() << std::endl;
        return false;
    }
    if (std::abs(meta_wav->duration - 2.0) > 0.1) {
        std::cerr << "WAV: Expected duration ~2.0, got " << meta_wav->duration << std::endl;
        return false;
    }
    if (meta_wav->sample_rate != 44100) {
        std::cerr << "WAV: Expected sample rate 44100, got " << meta_wav->sample_rate << std::endl;
        return false;
    }
    if (meta_wav->channels != 2) {
        std::cerr << "WAV: Expected 2 channels, got " << meta_wav->channels << std::endl;
        return false;
    }
    if (meta_wav->has_cover_art) {
        std::cerr << "WAV: Expected no cover art, but has_cover_art is true" << std::endl;
        return false;
    }

    // 2. MP3 file with cover art
    auto meta_mp3 = AudioHelper::extract_metadata("test_with_cover.mp3");
    if (!meta_mp3) {
        std::cerr << "Failed to extract MP3 metadata: " << meta_mp3.error() << std::endl;
        return false;
    }
    if (!meta_mp3->has_cover_art) {
        std::cerr << "MP3: Expected has_cover_art to be true" << std::endl;
        return false;
    }
    if (!meta_mp3->title.has_value() || meta_mp3->title.value() != "Test Title") {
        std::cerr << "MP3: Expected title 'Test Title', got " << (meta_mp3->title ? meta_mp3->title.value() : "none") << std::endl;
        return false;
    }
    if (!meta_mp3->artist.has_value() || meta_mp3->artist.value() != "Test Artist") {
        std::cerr << "MP3: Expected artist 'Test Artist', got " << (meta_mp3->artist ? meta_mp3->artist.value() : "none") << std::endl;
        return false;
    }
    if (!meta_mp3->album.has_value() || meta_mp3->album.value() != "Test Album") {
        std::cerr << "MP3: Expected album 'Test Album', got " << (meta_mp3->album ? meta_mp3->album.value() : "none") << std::endl;
        return false;
    }
    if (!meta_mp3->date.has_value() || meta_mp3->date.value() != "2026") {
        std::cerr << "MP3: Expected date '2026', got " << (meta_mp3->date ? meta_mp3->date.value() : "none") << std::endl;
        return false;
    }
    if (!meta_mp3->track.has_value() || meta_mp3->track.value() != "3") {
        std::cerr << "MP3: Expected track '3', got " << (meta_mp3->track ? meta_mp3->track.value() : "none") << std::endl;
        return false;
    }

    // 3. MP4 video file
    auto meta_video = AudioHelper::extract_metadata("test_video.mp4");
    if (!meta_video) {
        std::cerr << "Failed to extract MP4 metadata: " << meta_video.error() << std::endl;
        return false;
    }
    if (std::abs(meta_video->duration - 3.0) > 0.1) {
        std::cerr << "MP4: Expected duration ~3.0, got " << meta_video->duration << std::endl;
        return false;
    }
    if (!meta_video->video_width.has_value() || meta_video->video_width.value() != 320) {
        std::cerr << "MP4: Expected video width 320, got "
                  << (meta_video->video_width ? std::to_string(meta_video->video_width.value()) : "none") << std::endl;
        return false;
    }
    if (!meta_video->video_height.has_value() || meta_video->video_height.value() != 240) {
        std::cerr << "MP4: Expected video height 240, got "
                  << (meta_video->video_height ? std::to_string(meta_video->video_height.value()) : "none") << std::endl;
        return false;
    }
    if (!meta_video->video_codec.has_value() || (meta_video->video_codec.value() != "h264" && meta_video->video_codec.value().find("264") == std::string::npos)) {
        std::cerr << "MP4: Expected video codec h264, got "
                  << (meta_video->video_codec ? meta_video->video_codec.value() : "none") << std::endl;
        return false;
    }

    return true;
}

bool test_extract_cover_art_to_memory() {
    std::cout << "Running test_extract_cover_art_to_memory..." << std::endl;

    auto cover_mp3 = AudioHelper::extract_cover_art("test_with_cover.mp3");
    if (!cover_mp3) {
        std::cerr << "Failed to extract MP3 cover art: " << cover_mp3.error() << std::endl;
        return false;
    }
    if (cover_mp3->empty()) {
        std::cerr << "MP3 cover art is empty" << std::endl;
        return false;
    }
    std::cout << "Extracted MP3 cover art size: " << cover_mp3->size() << " bytes" << std::endl;
    return true;
}

bool test_extract_cover_art_to_file() {
    std::cout << "Running test_extract_cover_art_to_file..." << std::endl;

    auto res_to_file = AudioHelper::extract_cover_art_to_file("test_with_cover.mp3", "extracted_cover.jpg");
    if (!res_to_file) {
        std::cerr << "Failed to extract MP3 cover art to file: " << res_to_file.error() << std::endl;
        return false;
    }

    std::ifstream check_file("extracted_cover.jpg", std::ios::binary);
    if (!check_file.is_open()) {
        std::cerr << "Failed to open extracted cover image file" << std::endl;
        return false;
    }
    check_file.seekg(0, std::ios::end);
    size_t file_size = check_file.tellg();
    check_file.close();

    if (file_size == 0) {
        std::cerr << "Extracted cover file is empty" << std::endl;
        return false;
    }
    std::cout << "Extracted cover file size: " << file_size << " bytes" << std::endl;
    std::remove("extracted_cover.jpg");
    return true;
}

bool test_extract_cover_art_to_file_failure_cleanup() {
    std::cout << "Running test_extract_cover_art_to_file_failure_cleanup..." << std::endl;

    std::remove("extracted_cover_failed.jpg"); // ensure clean slate
    auto res_failed = AudioHelper::extract_cover_art_to_file("test_44k_stereo.wav", "extracted_cover_failed.jpg");
    if (res_failed) {
        std::cerr << "Expected failure for WAV file, but got success" << std::endl;
        std::remove("extracted_cover_failed.jpg");
        return false;
    }

    // Verify file does not exist
    std::ifstream check_failed_file("extracted_cover_failed.jpg");
    if (check_failed_file.good()) {
        std::cerr << "Error: File 'extracted_cover_failed.jpg' was created/not deleted on failure!" << std::endl;
        check_failed_file.close();
        std::remove("extracted_cover_failed.jpg");
        return false;
    }
    return true;
}

bool test_extract_cover_art_to_file_invalid_path() {
    std::cout << "Running test_extract_cover_art_to_file_invalid_path..." << std::endl;

    auto res_invalid_path = AudioHelper::extract_cover_art_to_file("test_with_cover.mp3", "/nonexistent_directory_123/cover.jpg");
    if (res_invalid_path) {
        std::cerr << "Expected failure for invalid output path, but got success" << std::endl;
        return false;
    }
    if (res_invalid_path.error().find("Failed to open output image file") == std::string::npos) {
        std::cerr << "Expected open file error, got: " << res_invalid_path.error() << std::endl;
        return false;
    }
    return true;
}

bool test_extract_video_thumbnail() {
    std::cout << "Running test_extract_video_thumbnail..." << std::endl;

    auto cover_video = AudioHelper::extract_cover_art("test_video.mp4");
    if (!cover_video) {
        std::cerr << "Failed to extract video cover art (thumbnail): " << cover_video.error() << std::endl;
        return false;
    }
    if (cover_video->empty()) {
        std::cerr << "Video cover art is empty" << std::endl;
        return false;
    }
    std::cout << "Extracted video thumbnail size: " << cover_video->size() << " bytes" << std::endl;
    return true;
}

bool test_extract_cover_art_from_wav_failure() {
    std::cout << "Running test_extract_cover_art_from_wav_failure..." << std::endl;

    auto cover_wav = AudioHelper::extract_cover_art("test_44k_stereo.wav");
    if (cover_wav) {
        std::cerr << "Expected error extracting cover art from WAV, but succeeded!" << std::endl;
        return false;
    }
    std::cout << "Got expected error on WAV: " << cover_wav.error() << std::endl;
    return true;
}

bool test_evaluate_quality() {
    std::cout << "Running test_evaluate_quality..." << std::endl;

    // 1. FLAC 24-bit 96kHz Lossless Stereo
    {
        lyra::Audio audio;
        audio.pcm_hash = "flac-24-96";
        audio.bit_depth = 24;
        audio.sample_rate = 96000;
        audio.channels = 2;
        audio.duration = 180.0;

        lyra::Asset asset;
        asset.file_hash = "fhash-flac";
        asset.mime_type = "audio/flac";
        asset.file_size = 50000000;
        audio.assets.push_back(asset);

        auto q = AudioHelper::evaluate_quality(audio);
        // Resolution: 25 + 22 = 47, Lossless: 45, Channels: 5 -> Total: 97
        assert(q.quality_score == 97);
        assert(q.is_lossless == true);
        assert(q.format == "FLAC 24-bit / 96kHz");
        assert(q.file_size == 50000000);
    }

    // 2. WAV 16-bit 44.1kHz Lossless Stereo
    {
        lyra::Audio audio;
        audio.pcm_hash = "wav-16-44";
        audio.bit_depth = 16;
        audio.sample_rate = 44100;
        audio.channels = 2;
        audio.duration = 200.0;

        lyra::Asset asset;
        asset.file_hash = "fhash-wav";
        asset.mime_type = "audio/wav";
        asset.file_size = 35000000;
        audio.assets.push_back(asset);

        auto q = AudioHelper::evaluate_quality(audio);
        // Resolution: 18 + 15 = 33, Lossless: 45, Channels: 5 -> Total: 83
        assert(q.quality_score == 83);
        assert(q.is_lossless == true);
        assert(q.format == "WAV 16-bit / 44.1kHz");
        assert(q.file_size == 35000000);
    }

    // 3. MP3 16-bit 44.1kHz Lossy Stereo (320kbps)
    {
        lyra::Audio audio;
        audio.pcm_hash = "mp3-320";
        audio.bit_depth = 16;
        audio.sample_rate = 44100;
        audio.channels = 2;
        audio.duration = 100.0;

        lyra::Asset asset;
        asset.file_hash = "fhash-mp3";
        asset.mime_type = "audio/mpeg";
        asset.file_size = 4000000; // 4,000,000 * 8 / 100 = 320,000 bps
        audio.assets.push_back(asset);

        auto q = AudioHelper::evaluate_quality(audio);
        // Resolution: 18 + 15 = 33, Bitrate >= 320k: 30, Channels: 5 -> Total: 68
        assert(q.quality_score == 68);
        assert(q.is_lossless == false);
        assert(q.format == "MP3 16-bit / 44.1kHz");
        assert(q.file_size == 4000000);
    }

    // 4. AAC 16-bit 48kHz Lossy Stereo (192kbps)
    {
        lyra::Audio audio;
        audio.pcm_hash = "aac-192";
        audio.bit_depth = 16;
        audio.sample_rate = 48000;
        audio.channels = 2;
        audio.duration = 100.0;

        lyra::Asset asset;
        asset.file_hash = "fhash-aac";
        asset.mime_type = "audio/aac";
        asset.file_size = 2400000; // 2,400,000 * 8 / 100 = 192,000 bps
        audio.assets.push_back(asset);

        auto q = AudioHelper::evaluate_quality(audio);
        // Resolution: 18 + 16 = 34, Bitrate >= 192k: 18, Channels: 5 -> Total: 57
        assert(q.quality_score == 57);
        assert(q.is_lossless == false);
        assert(q.format == "AAC 16-bit / 48kHz");
        assert(q.file_size == 2400000);
    }

    // 5. 24-bit 192kHz ALAC
    {
        lyra::Audio audio;
        audio.pcm_hash = "alac-24-192";
        audio.bit_depth = 24;
        audio.sample_rate = 192000;
        audio.channels = 2;
        audio.duration = 60.0;

        lyra::Asset asset;
        asset.file_hash = "fhash-alac";
        asset.mime_type = "audio/alac";
        asset.file_size = 60000000;
        audio.assets.push_back(asset);

        auto q = AudioHelper::evaluate_quality(audio);
        // Resolution: 25 + 25 = 50, Lossless: 45, Channels: 5 -> Total: 100
        assert(q.quality_score == 100);
        assert(q.is_lossless == true);
        assert(q.format == "ALAC 24-bit / 192kHz");
    }

    // 6. Mono low sample rate lossy (< 128kbps, mono, < 16-bit, < 44.1kHz)
    {
        lyra::Audio audio;
        audio.pcm_hash = "low-quality";
        audio.bit_depth = 8;
        audio.sample_rate = 22050;
        audio.channels = 1;
        audio.duration = 100.0;

        lyra::Asset asset;
        asset.file_hash = "fhash-low";
        asset.mime_type = "audio/mp3";
        asset.file_size = 800000; // 800,000 * 8 / 100 = 64,000 bps (< 128k)
        audio.assets.push_back(asset);

        auto q = AudioHelper::evaluate_quality(audio);
        // Resolution: 8 + 10 = 18, Bitrate < 128k: 5, Channels: 2 -> Total: 25
        assert(q.quality_score == 25);
        assert(q.is_lossless == false);
        assert(q.format == "MP3 8-bit / 22.05kHz");
    }

    // 7. Empty assets handling
    {
        lyra::Audio audio;
        audio.pcm_hash = "empty-assets";
        audio.bit_depth = 16;
        audio.sample_rate = 44100;
        audio.channels = 2;
        audio.duration = 100.0;

        auto q = AudioHelper::evaluate_quality(audio);
        assert(q.is_lossless == false);
        assert(q.quality_score > 0);
        assert(q.file_size == 0);
        assert(q.format == "MP3 16-bit / 44.1kHz");
    }

    // 8. Multi-assets prioritization (lossless asset prioritized over larger lossy asset)
    {
        lyra::Audio audio;
        audio.pcm_hash = "multi-assets";
        audio.bit_depth = 24;
        audio.sample_rate = 96000;
        audio.channels = 2;
        audio.duration = 100.0;

        lyra::Asset mp3_asset;
        mp3_asset.file_hash = "fhash-mp3-large";
        mp3_asset.mime_type = "audio/mpeg";
        mp3_asset.file_size = 10000000; // 10MB
        audio.assets.push_back(mp3_asset);

        lyra::Asset flac_asset;
        flac_asset.file_hash = "fhash-flac-small";
        flac_asset.mime_type = "audio/flac";
        flac_asset.file_size = 8000000; // 8MB
        audio.assets.push_back(flac_asset);

        auto q = AudioHelper::evaluate_quality(audio);
        assert(q.is_lossless == true);
        assert(q.format == "FLAC 24-bit / 96kHz");
        assert(q.file_size == 8000000);
        assert(q.quality_score == 97);
    }

    return true;
}

bool test_evaluate_asset_quality() {
    std::cout << "Running test_evaluate_asset_quality..." << std::endl;

    lyra::Audio audio;
    audio.pcm_hash = "pcm-test-asset-quality";
    audio.bit_depth = 24;
    audio.sample_rate = 96000;
    audio.channels = 2;
    audio.duration = 100.0;

    lyra::Asset flac_asset;
    flac_asset.file_hash = "fhash-flac";
    flac_asset.mime_type = "audio/flac";
    flac_asset.file_size = 50000000;

    auto q_flac = AudioHelper::evaluate_quality(audio, flac_asset);
    assert(q_flac.quality_score == 97);
    assert(q_flac.is_lossless == true);
    assert(q_flac.format == "FLAC 24-bit / 96kHz");
    assert(q_flac.file_size == 50000000);

    lyra::Asset mp3_asset;
    mp3_asset.file_hash = "fhash-mp3";
    mp3_asset.mime_type = "audio/mpeg";
    mp3_asset.file_size = 4000000; // 320 kbps

    auto q_mp3 = AudioHelper::evaluate_quality(audio, mp3_asset);
    assert(q_mp3.quality_score == 82);
    assert(q_mp3.is_lossless == false);
    assert(q_mp3.format == "MP3 24-bit / 96kHz");
    assert(q_mp3.file_size == 4000000);

    return true;
}

bool test_matches_format() {
    std::cout << "Running test_matches_format..." << std::endl;

    lyra::Asset asset;
    asset.file_hash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef.flac";
    asset.mime_type = "audio/flac";

    assert(AudioHelper::matches_format(asset, "flac"));
    assert(AudioHelper::matches_format(asset, "FLAC"));
    assert(AudioHelper::matches_format(asset, ".flac"));
    assert(AudioHelper::matches_format(asset, "audio/flac"));
    assert(!AudioHelper::matches_format(asset, "mp3"));

    asset.mime_type = "audio/mpeg";
    asset.file_hash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef.mp3";
    assert(AudioHelper::matches_format(asset, "mp3"));
    assert(AudioHelper::matches_format(asset, "mpeg"));

    asset.mime_type = "audio/wav";
    asset.file_hash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef.wav";
    assert(AudioHelper::matches_format(asset, "wav"));

    asset.mime_type = "audio/aac";
    asset.file_hash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef.aac";
    assert(AudioHelper::matches_format(asset, "aac"));

    asset.mime_type = "audio/m4a";
    asset.file_hash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef.m4a";
    assert(AudioHelper::matches_format(asset, "m4a"));
    assert(AudioHelper::matches_format(asset, "aac"));

    asset.mime_type = "audio/ogg";
    asset.file_hash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef.ogg";
    assert(AudioHelper::matches_format(asset, "ogg"));
    assert(AudioHelper::matches_format(asset, "vorbis"));

    asset.mime_type = "audio/alac";
    asset.file_hash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef.alac";
    assert(AudioHelper::matches_format(asset, "alac"));

    asset.mime_type = "audio/aiff";
    asset.file_hash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef.aiff";
    assert(AudioHelper::matches_format(asset, "aiff"));
    assert(AudioHelper::matches_format(asset, "aif"));

    return true;
}

bool test_format_from_mime_type_and_lossless() {
    std::cout << "Running test_format_from_mime_type_and_lossless..." << std::endl;

    assert(AudioHelper::format_from_mime_type("audio/flac") == "FLAC");
    assert(AudioHelper::format_from_mime_type("audio/x-flac") == "FLAC");
    assert(AudioHelper::format_from_mime_type("audio/flac; codecs=flac") == "FLAC");
    assert(AudioHelper::format_from_mime_type("audio/x-mpeg") == "MP3");
    assert(AudioHelper::format_from_mime_type("audio/x-m4a") == "AAC");
    assert(AudioHelper::format_from_mime_type("application/ogg") == "OGG");
    assert(AudioHelper::format_from_mime_type("audio/ogg; codecs=opus") == "OGG");
    assert(AudioHelper::format_from_mime_type("audio/mpeg4-generic") == "MPEG4-GENERIC");
    assert(AudioHelper::format_from_mime_type("audio/wavpack") == "WV");
    assert(AudioHelper::format_from_mime_type("audio/x-wavpack") == "WV");
    assert(AudioHelper::format_from_mime_type("audio/dsf") == "DSF");
    assert(AudioHelper::format_from_mime_type("audio/x-dff") == "DFF");
    assert(AudioHelper::format_from_mime_type("audio/x-ape") == "APE");
    assert(AudioHelper::format_from_mime_type("audio/mp4; codecs=alac") == "ALAC");
    assert(AudioHelper::format_from_mime_type("audio/mp4; codecs=mp4a.40.2") == "AAC");
    assert(AudioHelper::format_from_mime_type("audio/webm; codecs=opus") == "OPUS");
    assert(AudioHelper::format_from_mime_type("audio/webm; codecs=vorbis") == "OGG");

    assert(!AudioHelper::format_from_mime_type("application/octet-stream").has_value());
    assert(!AudioHelper::format_from_mime_type("audio/octet-stream").has_value());
    assert(!AudioHelper::format_from_mime_type("image/png").has_value());
    assert(!AudioHelper::format_from_mime_type("text/plain").has_value());
    assert(!AudioHelper::format_from_mime_type("video/mp4").has_value());
    assert(!AudioHelper::format_from_mime_type("audio/").has_value());
    assert(!AudioHelper::format_from_mime_type("audio/x-").has_value());
    assert(!AudioHelper::format_from_mime_type("   ").has_value());

    assert(AudioHelper::format_from_mime_type("", "abc.flac") == "FLAC");
    assert(AudioHelper::format_from_mime_type("audio/octet-stream", "abc.wav") == "WAV");
    assert(AudioHelper::format_from_mime_type("application/octet-stream", "abc.mp3") == "MP3");

    lyra::Audio audio;
    audio.bit_depth = 24;
    audio.sample_rate = 96000;
    audio.channels = 2;
    audio.duration = 180.0;

    lyra::Asset x_flac;
    x_flac.file_hash = "hash_no_ext";
    x_flac.mime_type = "audio/x-flac";
    x_flac.file_size = 30000000;
    auto q_x_flac = AudioHelper::evaluate_quality(audio, x_flac);
    assert(q_x_flac.is_lossless);
    assert(q_x_flac.format == "FLAC 24-bit / 96kHz");

    lyra::Asset wavpack;
    wavpack.file_hash = "hash_wv";
    wavpack.mime_type = "audio/wavpack";
    wavpack.file_size = 20000000;
    auto q_wv = AudioHelper::evaluate_quality(audio, wavpack);
    assert(q_wv.is_lossless);
    assert(q_wv.format == "WV 24-bit / 96kHz");

    lyra::Asset ape_asset{"hash_ape", "audio/x-ape", "audio", 20000000, ""};
    auto q_ape = AudioHelper::evaluate_quality(audio, ape_asset);
    assert(q_ape.is_lossless);
    assert(q_ape.format == "APE 24-bit / 96kHz");

    lyra::Asset dsf_asset{"hash_dsf", "audio/x-dsf", "audio", 20000000, ""};
    auto q_dsf = AudioHelper::evaluate_quality(audio, dsf_asset);
    assert(q_dsf.is_lossless);
    assert(q_dsf.format == "DSF 24-bit / 96kHz");

    lyra::Asset dff_asset{"hash_dff", "audio/x-dff", "audio", 20000000, ""};
    auto q_dff = AudioHelper::evaluate_quality(audio, dff_asset);
    assert(q_dff.is_lossless);
    assert(q_dff.format == "DFF 24-bit / 96kHz");

    lyra::Asset m4a_alac{"hash_m4a_alac", "audio/mp4; codecs=alac", "audio", 20000000, ""};
    auto q_m4a_alac = AudioHelper::evaluate_quality(audio, m4a_alac);
    assert(q_m4a_alac.is_lossless);
    assert(q_m4a_alac.format == "ALAC 24-bit / 96kHz");

    lyra::Asset m4a_aac{"hash_m4a_aac", "audio/mp4; codecs=mp4a.40.2", "audio", 2000000, ""};
    auto q_m4a_aac = AudioHelper::evaluate_quality(audio, m4a_aac);
    assert(!q_m4a_aac.is_lossless);
    assert(q_m4a_aac.format == "AAC 24-bit / 96kHz");

    // Explicit lossy / non-audio MIME must not fall through to .flac extension
    lyra::Asset lossy_with_flac_ext{"demo.flac", "audio/mpeg", "audio", 5000000, ""};
    auto q_lossy_ext = AudioHelper::evaluate_quality(audio, lossy_with_flac_ext);
    assert(!q_lossy_ext.is_lossless);
    assert(q_lossy_ext.format == "MP3 24-bit / 96kHz");

    lyra::Asset lossy_with_param{"hash_param", "audio/mpeg; filename=demo.flac", "audio", 5000000, ""};
    auto q_lossy_param = AudioHelper::evaluate_quality(audio, lossy_with_param);
    assert(!q_lossy_param.is_lossless);
    assert(q_lossy_param.format == "MP3 24-bit / 96kHz");

    lyra::Asset image_with_flac_ext{"cover.flac", "image/png", "image", 5000000, ""};
    auto q_img_ext = AudioHelper::evaluate_quality(audio, image_with_flac_ext);
    assert(!q_img_ext.is_lossless);
    assert(q_img_ext.format == "MP3 24-bit / 96kHz");
    assert(!AudioHelper::format_from_mime_type(image_with_flac_ext.mime_type, image_with_flac_ext.file_hash).has_value());

    lyra::Asset aif_asset{"hash_aif", "audio/x-aif", "audio", 20000000, ""};
    auto q_aif = AudioHelper::evaluate_quality(audio, aif_asset);
    assert(q_aif.is_lossless);
    assert(q_aif.format == "AIFF 24-bit / 96kHz");

    // Bare extension MIME, non-slash fallback, whitespace, and RFC 2045 symmetry cases
    assert(AudioHelper::format_from_mime_type(".flac", "hash_no_ext") == "FLAC");
    lyra::Asset bare_flac{"hash_no_ext", ".flac", "audio", 20000000, ""};
    auto q_bare_flac = AudioHelper::evaluate_quality(audio, bare_flac);
    assert(q_bare_flac.is_lossless);
    assert(q_bare_flac.format == "FLAC 24-bit / 96kHz");

    assert(AudioHelper::format_from_mime_type(".mp3", "abc.flac") == "MP3");
    lyra::Asset bare_mp3_flac_hash{"abc.flac", ".mp3", "audio", 20000000, ""};
    auto q_bare_mp3 = AudioHelper::evaluate_quality(audio, bare_mp3_flac_hash);
    assert(!q_bare_mp3.is_lossless);
    assert(q_bare_mp3.format == "MP3 24-bit / 96kHz");

    assert(AudioHelper::format_from_mime_type("foo.webm", "bar.flac") == "WEBM");
    lyra::Asset bare_webm_flac_hash{"bar.flac", "foo.webm", "audio", 20000000, ""};
    auto q_bare_webm = AudioHelper::evaluate_quality(audio, bare_webm_flac_hash);
    assert(!q_bare_webm.is_lossless);
    assert(q_bare_webm.format == "WEBM 24-bit / 96kHz");

    lyra::Asset webm_opus{"hash_webm_opus", "audio/webm; codecs=opus", "audio", 2000000, ""};
    auto q_webm_opus = AudioHelper::evaluate_quality(audio, webm_opus);
    assert(!q_webm_opus.is_lossless);
    assert(q_webm_opus.format == "OPUS 24-bit / 96kHz");

    lyra::Asset webm_vorbis{"hash_webm_vorbis", "audio/webm; codecs=vorbis", "audio", 2000000, ""};
    auto q_webm_vorbis = AudioHelper::evaluate_quality(audio, webm_vorbis);
    assert(!q_webm_vorbis.is_lossless);
    assert(q_webm_vorbis.format == "OGG 24-bit / 96kHz");

    assert(AudioHelper::format_from_mime_type("\t audio/flac \t; codecs=flac", "h") == "FLAC");
    lyra::Asset tab_flac{"h", "\t audio/flac \t; codecs=flac", "audio", 20000000, ""};
    assert(AudioHelper::evaluate_quality(audio, tab_flac).is_lossless);

    assert(AudioHelper::format_from_mime_type("", "abc.flac\n") == "FLAC");
    lyra::Asset newline_hash{"abc.flac\n", "", "audio", 20000000, ""};
    assert(AudioHelper::evaluate_quality(audio, newline_hash).is_lossless);

    assert(AudioHelper::format_from_mime_type("audio/x-octet-stream", "abc.flac") == "FLAC");
    lyra::Asset x_octet{"abc.flac", "audio/x-octet-stream", "audio", 20000000, ""};
    assert(AudioHelper::evaluate_quality(audio, x_octet).is_lossless);

    // RFC 2045 forbids internal whitespace around '/' or within subtype tokens
    lyra::Asset space_after_slash{"abc.flac", "audio/ flac", "audio", 20000000, ""};
    assert(!AudioHelper::evaluate_quality(audio, space_after_slash).is_lossless);

    lyra::Asset space_after_x{"abc.flac", "audio/x- flac", "audio", 20000000, ""};
    assert(!AudioHelper::evaluate_quality(audio, space_after_x).is_lossless);

    // Parameter-only / ';'-parameter edge cases
    assert(!AudioHelper::format_from_mime_type("; filename=demo.flac", "hash_no_ext").has_value());
    lyra::Asset semi_only{"hash_no_ext", "; filename=demo.flac", "audio", 20000000, ""};
    assert(!AudioHelper::evaluate_quality(audio, semi_only).is_lossless);

    assert(AudioHelper::format_from_mime_type("track.flac; path=a/b", "hash_no_ext") == "FLAC");
    lyra::Asset bare_flac_param{"hash_no_ext", "track.flac; path=a/b", "audio", 20000000, ""};
    assert(AudioHelper::evaluate_quality(audio, bare_flac_param).is_lossless);

    return true;
}

bool test_extract_cover_thumbnail_and_stream_meta() {
    std::cout << "Running test_extract_cover_thumbnail_and_stream_meta..." << std::endl;

    auto meta_mp3 = AudioHelper::extract_metadata("test_with_cover.mp3");
    assert(meta_mp3.has_value());
    assert(meta_mp3->has_cover_art);
    assert(meta_mp3->cover_stream_index.has_value());
    assert(meta_mp3->cover_width.has_value() && *meta_mp3->cover_width == 100);
    assert(meta_mp3->cover_height.has_value() && *meta_mp3->cover_height == 100);
    assert(meta_mp3->cover_codec.has_value() && !meta_mp3->cover_codec->empty());

    // Extract downscaled thumbnail (64px) using pre-extracted metadata
    auto thumb_res = AudioHelper::extract_cover_thumbnail("test_with_cover.mp3", *meta_mp3, 64);
    if (!thumb_res.has_value()) {
        std::cerr << "extract_cover_thumbnail failed: " << thumb_res.error() << std::endl;
        return false;
    }
    const auto &bytes = thumb_res.value();
    assert(bytes.size() >= 3);
    // Must be valid JPEG magic bytes (\xFF\xD8\xFF)
    assert(bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF);

    // WAV without cover art must fail cleanly
    auto no_cover_thumb = AudioHelper::extract_cover_thumbnail("test_44k_stereo.wav", 64);
    assert(!no_cover_thumb.has_value());

    // Local relative filename starting with '-' and containing ':' must work safely
    int r_special = std::system(
        "ffmpeg -y -v error -f lavfi -i sine=frequency=440:duration=0.5 -f wav \"file:-01:special.wav\" > /dev/null 2>&1");
    assert(r_special == 0);
    auto meta_special = AudioHelper::extract_metadata("-01:special.wav");
    assert(meta_special.has_value());
    assert(meta_special->duration > 0.3);
    auto pcm_special = AudioHelper::calculate_pcm_hash("-01:special.wav");
    assert(pcm_special.has_value() && !pcm_special->empty());
    std::remove("-01:special.wav");

    // Non-file protocol URL must be rejected by protocol whitelist
    auto url_meta = AudioHelper::extract_metadata("http://127.0.0.1:1/should_not_connect.mp3");
    assert(!url_meta.has_value());

    // Container with BOTH video stream and attached_pic must prioritize attached_pic in extract_cover_art & extract_cover_thumbnail
    int r_vid_cover = std::system(
        "ffmpeg -y -v error -i test_video.mp4 -i cover.jpg -map 0:v -map 0:a -map 1:v "
        "-c:v copy -c:a copy -disposition:v:1 attached_pic test_video_with_cover.mp4 > /dev/null 2>&1");
    assert(r_vid_cover == 0);
    {
        auto meta_vc = AudioHelper::extract_metadata("test_video_with_cover.mp4");
        assert(meta_vc.has_value());
        assert(meta_vc->has_cover_art);
        assert(meta_vc->video_width.has_value());
        assert(meta_vc->cover_width.has_value() && *meta_vc->cover_width == 100);

        auto extracted = AudioHelper::extract_cover_art("test_video_with_cover.mp4", *meta_vc);
        assert(extracted.has_value() && !extracted->empty());
        // Extracted bytes must match the 100x100 attached_pic (JPEG), NOT a 320x240 video frame!
        std::ofstream check_out("extracted_vc_cover.jpg", std::ios::binary);
        check_out.write(reinterpret_cast<const char *>(extracted->data()), static_cast<std::streamsize>(extracted->size()));
        check_out.close();
        auto check_meta = AudioHelper::extract_metadata("extracted_vc_cover.jpg");
        assert(check_meta.has_value());
        assert(check_meta->video_width.has_value() && *check_meta->video_width == 100);
        assert(check_meta->video_height.has_value() && *check_meta->video_height == 100);

        // extract_cover_thumbnail must also select the square attached_pic (64x64), not 320x240 video
        auto thumb_vc = AudioHelper::extract_cover_thumbnail("test_video_with_cover.mp4", *meta_vc, 64);
        assert(thumb_vc.has_value() && !thumb_vc->empty());
        std::ofstream thumb_out("extracted_vc_thumb.jpg", std::ios::binary);
        thumb_out.write(reinterpret_cast<const char *>(thumb_vc->data()), static_cast<std::streamsize>(thumb_vc->size()));
        thumb_out.close();
        auto thumb_meta = AudioHelper::extract_metadata("extracted_vc_thumb.jpg");
        assert(thumb_meta.has_value());
        assert(thumb_meta->video_width.has_value() && *thumb_meta->video_width == 64);
        assert(thumb_meta->video_height.has_value() && *thumb_meta->video_height == 64);

        std::remove("extracted_vc_thumb.jpg");
        std::remove("extracted_vc_cover.jpg");
        std::remove("test_video_with_cover.mp4");
    }

    return true;
}

bool test_bit_depth_codec_and_stream_bitrate() {
    std::cout << "Running test_bit_depth_codec_and_stream_bitrate..." << std::endl;

    // 1. Real 24-bit FLAC via ffprobe bits_per_raw_sample
    int r_flac24 = std::system(
        "ffmpeg -y -v error -f lavfi -i sine=frequency=1000:duration=1:sample_rate=96000 "
        "-ac 2 -c:a flac -sample_fmt s32 -bits_per_raw_sample 24 test_24bit_96k.flac > /dev/null 2>&1");
    assert(r_flac24 == 0);
    {
        auto meta = AudioHelper::extract_metadata("test_24bit_96k.flac");
        assert(meta.has_value());
        assert(meta->bit_depth == 24);
        assert(meta->sample_rate == 96000);
        assert(meta->audio_codec.has_value() && *meta->audio_codec == "flac");
        assert(AudioHelper::detect_codec_from_metadata(*meta) == "FLAC");
    }
    std::remove("test_24bit_96k.flac");

    // 2. Real 16-bit WAV bit_depth
    {
        auto meta = AudioHelper::extract_metadata("test_44k_stereo.wav");
        assert(meta.has_value());
        assert(meta->bit_depth == 16);
    }

    // 3. ALAC vs AAC inside .m4a container
    int r_alac = std::system(
        "ffmpeg -y -v error -i test_44k_stereo.wav -c:a alac test_alac.m4a > /dev/null 2>&1");
    int r_aac = std::system(
        "ffmpeg -y -v error -i test_44k_stereo.wav -c:a aac -b:a 128k test_aac.m4a > /dev/null 2>&1");
    assert(r_alac == 0);
    assert(r_aac == 0);
    {
        auto meta_alac = AudioHelper::extract_metadata("test_alac.m4a");
        auto meta_aac = AudioHelper::extract_metadata("test_aac.m4a");
        assert(meta_alac.has_value() && meta_alac->audio_codec == "alac");
        assert(meta_aac.has_value() && meta_aac->audio_codec == "aac");
        assert(AudioHelper::detect_codec_from_metadata(*meta_alac) == "ALAC");
        assert(AudioHelper::detect_codec_from_metadata(*meta_aac) == "AAC");

        lyra::Audio audio;
        audio.bit_depth = 16;
        audio.sample_rate = 44100;
        audio.channels = 2;
        audio.duration = 2.0;

        lyra::Asset m4a_asset{"hash.m4a", "audio/mp4", "audio", 300000, ""};
        auto q_alac = AudioHelper::evaluate_quality(audio, m4a_asset, *meta_alac);
        assert(q_alac.is_lossless == true);
        assert(q_alac.format == "ALAC 16-bit / 44.1kHz");

        auto q_aac = AudioHelper::evaluate_quality(audio, m4a_asset, *meta_aac);
        assert(q_aac.is_lossless == false);
        assert(q_aac.format == "AAC 16-bit / 44.1kHz");
    }
    std::remove("test_alac.m4a");
    std::remove("test_aac.m4a");

    // 4. Stream bitrate prevents large embedded cover art from inflating lossy bitrate score
    int r_big_cover = std::system(
        "ffmpeg -y -v error -f lavfi -i testsrc2=s=800x800:d=1 -vframes 1 big_cover.png > /dev/null 2>&1");
    int r_mp3_big_cover = std::system(
        "ffmpeg -y -v error -i test_44k_stereo.wav -i big_cover.png -map 0:a -map 1:v "
        "-c:a libmp3lame -b:a 128k -c:v copy -id3v2_version 3 test_128k_big_cover.mp3 > /dev/null 2>&1");
    assert(r_big_cover == 0);
    assert(r_mp3_big_cover == 0);
    {
        auto meta = AudioHelper::extract_metadata("test_128k_big_cover.mp3");
        assert(meta.has_value());
        assert(meta->bit_rate.has_value());
        // Audio stream bit_rate must be ~128kbps (well below 192kbps), despite huge embedded PNG
        assert(*meta->bit_rate >= 120000 && *meta->bit_rate < 160000);

        std::ifstream f("test_128k_big_cover.mp3", std::ios::binary | std::ios::ate);
        const int64_t fsize = static_cast<int64_t>(f.tellg());
        // Verify file_size / duration would falsely exceed 320kbps!
        assert((static_cast<double>(fsize) * 8.0) / meta->duration > 320000.0);

        lyra::Audio audio;
        audio.bit_depth = 16;
        audio.sample_rate = 44100;
        audio.channels = 2;
        audio.duration = meta->duration;

        lyra::Asset asset{"hash_mp3_cover", "audio/mpeg", "audio", fsize, ""};
        auto q_with_meta = AudioHelper::evaluate_quality(audio, asset, *meta);
        // Resolution: 18 + 15 = 33, Bitrate 128k: 10, Channels: 5 -> Total: 48 (NOT 68!)
        assert(q_with_meta.quality_score == 48);
        assert(!q_with_meta.is_lossless);
    }
    std::remove("big_cover.png");
    std::remove("test_128k_big_cover.mp3");

    return true;
}

bool test_extract_cover_thumbnail_rejects_decompression_bomb() {
    std::cout << "Running test_extract_cover_thumbnail_rejects_decompression_bomb..." << std::endl;

    struct Case {
        std::optional<int> w;
        std::optional<int> h;
        const char *label;
    };
    const std::vector<Case> bad_cases = {
        {16385, 1, "width > 16384"},
        {1, 16385, "height > 16384"},
        {10001, 10000, "pixels > 100 MP"},
        {20000, 20000, "20000x20000 bomb"},
        {0, 0, "0x0"},
        {std::nullopt, std::nullopt, "missing dimensions"},
    };

    for (const auto &c : bad_cases) {
        MediaMetadata meta;
        meta.has_cover_art = true;
        meta.cover_stream_index = 1;
        meta.cover_width = c.w;
        meta.cover_height = c.h;

        // Pass real MP3 with valid cover art: guard MUST reject based on meta dimensions
        // BEFORE spawning ffmpeg, so even a valid underlying file must return error.
        auto thumb_res = AudioHelper::extract_cover_thumbnail("test_with_cover.mp3", meta, 64);
        if (thumb_res.has_value()) {
            std::cerr << "extract_cover_thumbnail should have rejected " << c.label << std::endl;
            return false;
        }
    }

    return true;
}

bool test_parse_ffprobe_flat_tags_primary_audio_stream_selection() {
    std::cout << "Running test_parse_ffprobe_flat_tags_primary_audio_stream_selection..." << std::endl;

    // Case A: Stream 0 is non-default audio, Stream 1 is default audio -> select ONLY Stream 1.
    {
        const std::string flat_default_second =
            "streams.stream.0.codec_type=\"audio\"\n"
            "streams.stream.0.disposition.default=0\n"
            "streams.stream.0.tags.ARTIST=\"Commentary Host\"\n"
            "streams.stream.0.tags.TITLE=\"Commentary Track\"\n"
            "streams.stream.0.tags.COMPOSER=\"Secondary Composer\"\n"
            "streams.stream.1.codec_type=\"audio\"\n"
            "streams.stream.1.disposition.default=1\n"
            "streams.stream.1.tags.ARTIST=\"Primary Artist\"\n"
            "streams.stream.1.tags.TITLE=\"Primary Title\"\n";

        auto parsed = AudioHelper::parse_ffprobe_flat_tags(flat_default_second);
        assert(parsed.raw_artist.has_value() && *parsed.raw_artist == "Primary Artist");
        assert(parsed.title.has_value() && *parsed.title == "Primary Title");
        assert(!parsed.composer.has_value());
        assert(parsed.raw_artists.size() == 1 && parsed.raw_artists[0] == "Primary Artist");
    }

    // Case B: Stream 0 is default video, Stream 1 and Stream 2 are non-default audio ->
    // fall back to first audio stream (Stream 1) without mixing Stream 0 or Stream 2.
    {
        const std::string flat_first_audio_fallback =
            "streams.stream.0.codec_type=\"video\"\n"
            "streams.stream.0.disposition.default=1\n"
            "streams.stream.0.tags.ARTIST=\"Video Artist\"\n"
            "streams.stream.1.codec_type=\"audio\"\n"
            "streams.stream.1.disposition.default=0\n"
            "streams.stream.1.tags.ARTIST=\"First Audio Artist\"\n"
            "streams.stream.1.tags.ALBUM=\"First Audio Album\"\n"
            "streams.stream.2.codec_type=\"audio\"\n"
            "streams.stream.2.disposition.default=0\n"
            "streams.stream.2.tags.ARTIST=\"Second Audio Artist\"\n"
            "streams.stream.2.tags.COMPOSER=\"Second Audio Composer\"\n";

        auto parsed = AudioHelper::parse_ffprobe_flat_tags(flat_first_audio_fallback);
        assert(parsed.raw_artist.has_value() && *parsed.raw_artist == "First Audio Artist");
        assert(parsed.album.has_value() && *parsed.album == "First Audio Album");
        assert(!parsed.composer.has_value());
        assert(parsed.raw_artists.size() == 1 && parsed.raw_artists[0] == "First Audio Artist");
    }

    // Case C: End-to-end ffprobe on a real multi-audio-stream MKV where stream 1 is default.
    // Also verify tags present only on the non-default audio stream (COMPOSER, DATE) do not leak.
    {
        int r_mkv = std::system(
            "ffmpeg -y -v error "
            "-f lavfi -i sine=frequency=440:duration=0.3 "
            "-f lavfi -i sine=frequency=880:duration=0.3 "
            "-map 0:a -map 1:a -c:a flac "
            "-disposition:a:0 0 -disposition:a:1 default "
            "-metadata:s:a:0 ARTIST=SecondaryStream "
            "-metadata:s:a:0 COMPOSER=SecondaryComposer "
            "-metadata:s:a:0 DATE=1999 "
            "-metadata:s:a:1 ARTIST=PrimaryStream "
            "test_multi_audio_streams.mkv > /dev/null 2>&1");
        assert(r_mkv == 0);
        auto meta = AudioHelper::extract_metadata("test_multi_audio_streams.mkv");
        std::remove("test_multi_audio_streams.mkv");
        assert(meta.has_value());
        assert(meta->artist.has_value() && *meta->artist == "PrimaryStream");
        assert(meta->raw_artists.size() == 1 && meta->raw_artists[0] == "PrimaryStream");
        assert(!meta->composer.has_value());
        assert(!meta->date.has_value());
    }

    return true;
}

bool test_parse_ffprobe_flat_tags_unicode_whitespace_trimming() {
    std::cout << "Running test_parse_ffprobe_flat_tags_unicode_whitespace_trimming..." << std::endl;

    // U+3000 = "\xE3\x80\x80" (ideographic fullwidth space), U+00A0 = "\xC2\xA0" (NBSP)
    const std::string flat_unicode_ws =
        "format.tags.ARTIST=\"\xE3\x80\x80\xE3\x80\x80\"\n"
        "format.tags.ARTIST=\"\xE3\x80\x80"
        "Alice\xE3\x80\x80\"\n"
        "format.tags.ARTIST=\"\xC2\xA0"
        "Bob\xE3\x80\x80;\xE3\x80\x80\xC2\xA0;\xE3\x80\x80"
        "Charlie\xC2\xA0\"\n"
        "format.tags.TITLE=\"\xE3\x80\x80\xC2\xA0\xE3\x80\x80\"\n"
        "format.tags.ALBUM=\"\xE3\x80\x80"
        "My Album\xE3\x80\x80\"\n"
        "format.tags.COMPOSER=\"\xC2\xA0"
        "Bach\xE3\x80\x80\"\n"
        "format.tags.ALBUM_ARTIST=\"\xE3\x80\x80\"\n"
        "format.tags.TRACK=\"\xE3\x80\x80"
        "07\xC2\xA0\"\n";

    auto parsed = AudioHelper::parse_ffprobe_flat_tags(flat_unicode_ws);
    assert(parsed.raw_artist.has_value() && *parsed.raw_artist == "Alice");
    assert(parsed.raw_artists.size() == 3);
    assert(parsed.raw_artists[0] == "Alice");
    assert(parsed.raw_artists[1] == "Bob");
    assert(parsed.raw_artists[2] == "Charlie");
    assert(!parsed.title.has_value());
    assert(parsed.album.has_value() && *parsed.album == "My Album");
    assert(parsed.composer.has_value() && *parsed.composer == "Bach");
    assert(!parsed.album_artist.has_value());
    assert(parsed.track.has_value() && *parsed.track == "07");

    return true;
}


bool test_parse_ffprobe_flat_tags_dollar_and_backtick_unescaping() {
    std::cout << "Running test_parse_ffprobe_flat_tags_dollar_and_backtick_unescaping..." << std::endl;

    // 1. Unit test for parse_ffprobe_flat_tags with \$, \`, \", \\, \n
    const std::string flat_escaped =
        "format.tags.ARTIST=\"A\\$AP Rocky\"\n"
        "format.tags.TITLE=\"Back\\`tick\\` \\$100 \\\"Quote\\\" \\\\Slash\\nLine2\"\n";

    auto parsed = AudioHelper::parse_ffprobe_flat_tags(flat_escaped);
    assert(parsed.raw_artist.has_value() && *parsed.raw_artist == "A$AP Rocky");
    assert(parsed.raw_artists.size() == 1 && parsed.raw_artists[0] == "A$AP Rocky");
    assert(parsed.title.has_value() && *parsed.title == "Back`tick` $100 \"Quote\" \\Slash\nLine2");

    // 2. End-to-end extract_metadata on a real FLAC file tagged with A$AP Rocky and Back`tick` $100
    int r_tagged = std::system(
        "ffmpeg -y -v error -f lavfi -i sine=frequency=440:duration=0.3 -c:a flac "
        "-metadata 'ARTIST=A$AP Rocky' "
        "-metadata 'TITLE=Back`tick` $100' "
        "test_escaped_dollar_backtick.flac > /dev/null 2>&1");
    assert(r_tagged == 0);
    auto meta = AudioHelper::extract_metadata("test_escaped_dollar_backtick.flac");
    std::remove("test_escaped_dollar_backtick.flac");
    assert(meta.has_value());
    assert(meta->artist.has_value() && *meta->artist == "A$AP Rocky");
    assert(meta->raw_artists.size() == 1 && meta->raw_artists[0] == "A$AP Rocky");
    assert(meta->title.has_value() && *meta->title == "Back`tick` $100");

    return true;
}

bool test_parse_ffprobe_flat_tags_bounded_raw_artists_and_length() {
    std::cout << "Running test_parse_ffprobe_flat_tags_bounded_raw_artists_and_length..." << std::endl;

    // 1. >128 semicolon-separated artists must be capped at 128
    std::string many_artists;
    for (int i = 0; i < 200; ++i) {
        if (i > 0) many_artists += "; ";
        many_artists += "Artist_" + std::to_string(i);
    }
    const std::string flat_many = "format.tags.ARTIST=\"" + many_artists + "\"\n";
    auto parsed_many = AudioHelper::parse_ffprobe_flat_tags(flat_many);
    assert(parsed_many.raw_artists.size() <= 128);
    assert(parsed_many.raw_artists.size() == 128);
    assert(parsed_many.raw_artists.front() == "Artist_0");
    assert(parsed_many.raw_artists.back() == "Artist_127");

    // 2. Oversized individual artist tag (> 512 bytes, with multi-byte UTF-8) must be bounded <= 512 bytes
    //    and remain valid UTF-8 (no split multi-byte sequence).
    std::string long_utf8_artist(510, 'A');
    long_utf8_artist += "\xE7\xB1\xB3\xE6\xB4\xA5"; // 米津 (6 bytes -> crosses 512-byte boundary at byte 512)
    const std::string flat_long = "format.tags.ARTIST=\"" + long_utf8_artist + "\"\n";
    auto parsed_long = AudioHelper::parse_ffprobe_flat_tags(flat_long);
    assert(parsed_long.raw_artists.size() == 1);
    assert(parsed_long.raw_artists[0].size() <= 512);
    // Must not cut inside the 3-byte UTF-8 sequence starting at index 510 -> size should be 510
    assert(parsed_long.raw_artists[0].size() == 510);

    return true;
}

bool test_extract_embedded_lyrics_primary_audio_stream_only() {
    std::cout << "Running test_extract_embedded_lyrics_primary_audio_stream_only..." << std::endl;

    // Case 1: Stream 0 (non-default) has LYRICS, Stream 1 (default) has NO LYRICS -> must NOT leak Stream 0 lyrics.
    {
        int r_mkv = std::system(
            "ffmpeg -y -v error "
            "-f lavfi -i sine=frequency=440:duration=0.3 "
            "-f lavfi -i sine=frequency=880:duration=0.3 "
            "-map 0:a -map 1:a -c:a flac "
            "-disposition:a:0 0 -disposition:a:1 default "
            "-metadata:s:a:0 'LYRICS=Secondary Stream Lyrics' "
            "test_lyrics_primary_none.mkv > /dev/null 2>&1");
        assert(r_mkv == 0);
        auto meta = AudioHelper::extract_metadata("test_lyrics_primary_none.mkv");
        std::remove("test_lyrics_primary_none.mkv");
        assert(meta.has_value());
        assert(meta->embedded_lyrics.empty());
    }

    // Case 2: Stream 0 (non-default) has LYRICS, Stream 1 (default) has DIFFERENT LYRICS -> only Stream 1 extracted.
    {
        int r_mkv = std::system(
            "ffmpeg -y -v error "
            "-f lavfi -i sine=frequency=440:duration=0.3 "
            "-f lavfi -i sine=frequency=880:duration=0.3 "
            "-map 0:a -map 1:a -c:a flac "
            "-disposition:a:0 0 -disposition:a:1 default "
            "-metadata:s:a:0 'LYRICS=Secondary Stream Lyrics' "
            "-metadata:s:a:1 'LYRICS=Primary Stream Lyrics' "
            "test_lyrics_primary_diff.mkv > /dev/null 2>&1");
        assert(r_mkv == 0);
        auto meta = AudioHelper::extract_metadata("test_lyrics_primary_diff.mkv");
        std::remove("test_lyrics_primary_diff.mkv");
        assert(meta.has_value());
        assert(meta->embedded_lyrics.size() == 1);
        assert(meta->embedded_lyrics[0].content == "Primary Stream Lyrics");
    }

    return true;
}

bool test_extract_cover_art_to_file_write_failure_and_bomb_guard() {
    std::cout << "Running test_extract_cover_art_to_file_write_failure_and_bomb_guard..." << std::endl;

    // 1. Decompression bomb cover art (10001x10000 > 100 MP) must be rejected before writing output file
    {
        static constexpr uint8_t kBombPng[] = {
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
            0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x27, 0x11, 0x00, 0x00, 0x27, 0x10,
            0x08, 0x02, 0x00, 0x00, 0x00, 0xDA, 0xEE, 0x9E, 0x4E, 0x00, 0x00, 0x00,
            0x0C, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x60, 0x60, 0x60, 0x00,
            0x00, 0x00, 0x04, 0x00, 0x01, 0xF6, 0x17, 0x38, 0x55, 0x00, 0x00, 0x00,
            0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82};
        const std::string bomb_png = "test_bomb_cover.png";
        const std::string bomb_mp3 = "test_bomb_cover.mp3";
        const std::string bomb_out = "test_bomb_cover_out.png";
        {
            std::ofstream f(bomb_png, std::ios::binary);
            f.write(reinterpret_cast<const char *>(kBombPng), sizeof(kBombPng));
        }
        int r = std::system(
            "ffmpeg -y -v error -f lavfi -i sine=frequency=440:duration=0.2 "
            "-i test_bomb_cover.png -map 0:a -map 1:v -c:a libmp3lame -c:v copy "
            "-disposition:v attached_pic test_bomb_cover.mp3 > /dev/null 2>&1");
        assert(r == 0);
        std::remove(bomb_out.c_str());

        auto res = AudioHelper::extract_cover_art_to_file(bomb_mp3, bomb_out);
        assert(!res.has_value());
        assert(res.error().find("dimensions") != std::string::npos);
        assert(!std::filesystem::exists(bomb_out));

        std::remove(bomb_png.c_str());
        std::remove(bomb_mp3.c_str());
    }

    // 2. Write failure on /dev/full must return error AND not throw from cleanup fs::remove
#ifndef _WIN32
    if (std::filesystem::exists("/dev/full")) {
        auto res = AudioHelper::extract_cover_art_to_file("test_with_cover.mp3", "/dev/full");
        assert(!res.has_value());
        assert(res.error().find("write") != std::string::npos);
    }
#endif

    return true;
}

bool test_calculate_pcm_hash_primary_audio_stream_and_empty_rejection() {
    std::cout << "Running test_calculate_pcm_hash_primary_audio_stream_and_empty_rejection..." << std::endl;

    // 1. Multi-stream MKV where stream 0 is 440Hz (non-default) and stream 1 is 880Hz (default).
    //    calculate_pcm_hash MUST select stream 1 (default), matching standalone 880Hz FLAC.
    {
        int r1 = std::system(
            "ffmpeg -y -v error -f lavfi -i sine=frequency=440:duration=0.3 -c:a flac test_pcm_440.flac > /dev/null 2>&1");
        int r2 = std::system(
            "ffmpeg -y -v error -f lavfi -i sine=frequency=880:duration=0.3 -c:a flac test_pcm_880.flac > /dev/null 2>&1");
        int r3 = std::system(
            "ffmpeg -y -v error "
            "-i test_pcm_440.flac -i test_pcm_880.flac "
            "-map 0:a -map 1:a -c:a copy "
            "-disposition:a:0 0 -disposition:a:1 default "
            "test_pcm_multi_default1.mkv > /dev/null 2>&1");
        assert(r1 == 0 && r2 == 0 && r3 == 0);

        auto h440 = AudioHelper::calculate_pcm_hash("test_pcm_440.flac");
        auto h880 = AudioHelper::calculate_pcm_hash("test_pcm_880.flac");
        auto hmulti = AudioHelper::calculate_pcm_hash("test_pcm_multi_default1.mkv");

        std::remove("test_pcm_440.flac");
        std::remove("test_pcm_880.flac");
        std::remove("test_pcm_multi_default1.mkv");

        assert(h440.has_value() && h880.has_value() && hmulti.has_value());
        assert(*h440 != *h880);
        assert(*hmulti == *h880);
    }

    // 2. Video-only file with no audio stream must fail instead of hashing 0 bytes
    {
        int r_vid = std::system(
            "ffmpeg -y -v error -f lavfi -i color=c=black:s=64x64:d=0.2 -c:v libx264 -an test_no_audio.mp4 > /dev/null 2>&1");
        if (r_vid == 0) {
            auto h_no_audio = AudioHelper::calculate_pcm_hash("test_no_audio.mp4");
            std::remove("test_no_audio.mp4");
            assert(!h_no_audio.has_value());
        }
    }

    return true;
}

bool test_parse_ffprobe_flat_tags_raw_artist_nul_and_truncation() {
    std::cout << "Running test_parse_ffprobe_flat_tags_raw_artist_nul_and_truncation..." << std::endl;

    // 1. Embedded NUL bytes in ARTIST must be sanitized out of raw_artist
    const std::string flat_nul = "format.tags.ARTIST=\"Artist A\\x00Artist B\"\n";
    auto parsed_nul = AudioHelper::parse_ffprobe_flat_tags(flat_nul);
    assert(parsed_nul.raw_artist.has_value());
    assert(parsed_nul.raw_artist->find('\0') == std::string::npos);
    assert(*parsed_nul.raw_artist == "Artist A; Artist B");

    // 2. NUL-only ARTIST produces empty raw_artist
    const std::string flat_only_nul = "format.tags.ARTIST=\"\\x00\\x00\"\n";
    auto parsed_only_nul = AudioHelper::parse_ffprobe_flat_tags(flat_only_nul);
    assert(!parsed_only_nul.raw_artist.has_value());

    // 3. Oversized raw_artist (> 512 bytes crossing UTF-8 multi-byte boundary) is UTF-8-safely truncated <= 512
    std::string long_utf8(510, 'B');
    long_utf8 += "\xE7\xB1\xB3\xE6\xB4\xA5"; // 米津 (6 bytes)
    const std::string flat_long = "format.tags.ARTIST=\"" + long_utf8 + "\"\n";
    auto parsed_long = AudioHelper::parse_ffprobe_flat_tags(flat_long);
    assert(parsed_long.raw_artist.has_value());
    assert(parsed_long.raw_artist->size() == 510);

    return true;
}

bool test_multi_video_stream_selection_and_cover_art_bomb_guard() {
    std::cout << "Running test_multi_video_stream_selection_and_cover_art_bomb_guard..." << std::endl;

    // 1. Multi-video-stream MKV: stream 0 = 160x120 (non-default), stream 1 = 320x240 (default),
    //    stream 2 = 64x64 (non-default). extract_metadata must deterministically select stream 1
    //    (first non-attached-pic video stream with disposition.default == 1), NOT the last stream,
    //    and extract_cover_art must extract strictly stream 1 (320x240).
    {
        int r_mkv = std::system(
            "ffmpeg -y -v error "
            "-f lavfi -i color=c=blue:s=160x120:d=0.5 "
            "-f lavfi -i color=c=red:s=320x240:d=0.5 "
            "-f lavfi -i color=c=green:s=64x64:d=0.5 "
            "-map 0:v -map 1:v -map 2:v "
            "-c:v libx264 -pix_fmt yuv420p "
            "-disposition:v:0 0 -disposition:v:1 default -disposition:v:2 0 "
            "test_multi_video_default1.mkv > /dev/null 2>&1");
        assert(r_mkv == 0);

        auto meta = AudioHelper::extract_metadata("test_multi_video_default1.mkv");
        assert(meta.has_value());
        assert(!meta->has_cover_art);
        assert(meta->video_stream_index.has_value() && *meta->video_stream_index == 1);
        assert(meta->video_width.has_value() && *meta->video_width == 320);
        assert(meta->video_height.has_value() && *meta->video_height == 240);

        auto extracted = AudioHelper::extract_cover_art("test_multi_video_default1.mkv", *meta);
        assert(extracted.has_value() && !extracted->empty());
        {
            std::ofstream out("extracted_multi_v1.img", std::ios::binary);
            out.write(reinterpret_cast<const char *>(extracted->data()), static_cast<std::streamsize>(extracted->size()));
        }
        auto check_meta = AudioHelper::extract_metadata("extracted_multi_v1.img");
        std::remove("extracted_multi_v1.img");
        std::remove("test_multi_video_default1.mkv");
        assert(check_meta.has_value());
        assert(check_meta->video_width.has_value() && *check_meta->video_width == 320);
        assert(check_meta->video_height.has_value() && *check_meta->video_height == 240);
    }

    // 2. Multi-video-stream MKV with NO default video stream: must fall back to FIRST non-attached-pic
    //    video stream (stream 0: 160x120), NOT the last stream (stream 1: 320x240).
    {
        int r_mkv = std::system(
            "ffmpeg -y -v error "
            "-f lavfi -i color=c=blue:s=160x120:d=0.5 "
            "-f lavfi -i color=c=red:s=320x240:d=0.5 "
            "-map 0:v -map 1:v "
            "-c:v libx264 -pix_fmt yuv420p "
            "-disposition:v:0 0 -disposition:v:1 0 "
            "test_multi_video_nodefault.mkv > /dev/null 2>&1");
        assert(r_mkv == 0);

        auto meta = AudioHelper::extract_metadata("test_multi_video_nodefault.mkv");
        std::remove("test_multi_video_nodefault.mkv");
        assert(meta.has_value());
        assert(!meta->has_cover_art);
        assert(meta->video_stream_index.has_value() && *meta->video_stream_index == 0);
        assert(meta->video_width.has_value() && *meta->video_width == 160);
        assert(meta->video_height.has_value() && *meta->video_height == 120);
    }

    // 3. extract_cover_art(filepath, meta) rejects oversized video_width/video_height upfront
    {
        MediaMetadata meta;
        meta.has_cover_art = false;
        meta.video_stream_index = 0;
        meta.video_width = 16385;
        meta.video_height = 100;
        auto res = AudioHelper::extract_cover_art("test_video.mp4", meta);
        assert(!res.has_value());
        assert(res.error().find("dimensions") != std::string::npos);
    }

    // 4. extract_cover_art(filepath, meta) verifies extracted buffer dimensions when probed dimensions
    //    are absent: rejects a 10001x10000 decompression-bomb PNG and accepts valid 100x100 cover art.
    {
        static constexpr uint8_t kBombPng[] = {
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
            0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x27, 0x11, 0x00, 0x00, 0x27, 0x10,
            0x08, 0x02, 0x00, 0x00, 0x00, 0xDA, 0xEE, 0x9E, 0x4E, 0x00, 0x00, 0x00,
            0x0C, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x60, 0x60, 0x60, 0x00,
            0x00, 0x00, 0x04, 0x00, 0x01, 0xF6, 0x17, 0x38, 0x55, 0x00, 0x00, 0x00,
            0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82};
        const std::string bomb_png = "test_bomb_mem.png";
        const std::string bomb_mp3 = "test_bomb_mem.mp3";
        {
            std::ofstream f(bomb_png, std::ios::binary);
            f.write(reinterpret_cast<const char *>(kBombPng), sizeof(kBombPng));
        }
        int r = std::system(
            "ffmpeg -y -v error -f lavfi -i sine=frequency=440:duration=0.2 "
            "-i test_bomb_mem.png -map 0:a -map 1:v -c:a libmp3lame -c:v copy "
            "-disposition:v attached_pic test_bomb_mem.mp3 > /dev/null 2>&1");
        assert(r == 0);

        MediaMetadata missing_dims_meta;
        missing_dims_meta.has_cover_art = true;
        missing_dims_meta.cover_stream_index = 1;
        // Probed dimensions intentionally omitted -> post-extraction parse_dimensions check must catch it.
        auto bomb_res = AudioHelper::extract_cover_art(bomb_mp3, missing_dims_meta);
        std::remove(bomb_png.c_str());
        std::remove(bomb_mp3.c_str());
        assert(!bomb_res.has_value());
        assert(bomb_res.error().find("dimensions") != std::string::npos);

        // Positive control: valid 100x100 cover with missing probed dimensions succeeds after verification.
        auto valid_res = AudioHelper::extract_cover_art("test_with_cover.mp3", missing_dims_meta);
        assert(valid_res.has_value() && !valid_res->empty());
    }

    return true;
}

#ifndef _WIN32
namespace {

struct ScopedPathShim {
    std::filesystem::path dir;
    std::string saved_path;
    bool had_path = false;

    explicit ScopedPathShim(const std::string &name) {
        dir = std::filesystem::temp_directory_path() /
              ("lyra_audio_shim_" + name + "_" + std::to_string(::getpid()));
        std::filesystem::remove_all(dir);
        std::filesystem::create_directories(dir);
        const char *old = std::getenv("PATH");
        had_path = (old != nullptr);
        if (had_path) {
            saved_path = old;
        }
        std::string next = dir.string() + (saved_path.empty() ? "" : ":" + saved_path);
        setenv("PATH", next.c_str(), 1);
    }

    ~ScopedPathShim() {
        if (had_path) {
            setenv("PATH", saved_path.c_str(), 1);
        } else {
            unsetenv("PATH");
        }
        std::error_code ec;
        std::filesystem::remove_all(dir, ec);
    }

    std::filesystem::path write_script(const std::string &tool, const std::string &body) const {
        const std::filesystem::path p = dir / tool;
        {
            std::ofstream out(p, std::ios::binary | std::ios::trunc);
            out << "#!/bin/sh\n" << body;
        }
        std::filesystem::permissions(
            p,
            std::filesystem::perms::owner_all | std::filesystem::perms::group_read |
                std::filesystem::perms::group_exec,
            std::filesystem::perm_options::replace);
        return p;
    }
};

std::string read_text_file(const std::filesystem::path &p) {
    std::ifstream in(p, std::ios::binary);
    return std::string((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
}

int count_lines(const std::filesystem::path &p) {
    std::ifstream in(p, std::ios::binary);
    int n = 0;
    std::string line;
    while (std::getline(in, line)) {
        ++n;
    }
    return n;
}

std::vector<uint8_t> make_bomb_png_bytes() {
    static constexpr uint8_t kBombPng[] = {
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
        0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x27, 0x11, 0x00, 0x00, 0x27, 0x10,
        0x08, 0x02, 0x00, 0x00, 0x00, 0xDA, 0xEE, 0x9E, 0x4E, 0x00, 0x00, 0x00,
        0x0C, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x60, 0x60, 0x60, 0x00,
        0x00, 0x00, 0x04, 0x00, 0x01, 0xF6, 0x17, 0x38, 0x55, 0x00, 0x00, 0x00,
        0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82};
    return std::vector<uint8_t>(std::begin(kBombPng), std::end(kBombPng));
}

} // namespace

bool test_non_image_cover_fails_closed_without_ffprobe() {
    std::cout << "Running test_non_image_cover_fails_closed_without_ffprobe..." << std::endl;
    ScopedPathShim shim("non_image_cover");
    const auto ffprobe_log = shim.dir / "ffprobe_calls.log";
    shim.write_script(
        "ffprobe",
        "echo \"$*\" >> \"" + ffprobe_log.string() + "\"\n"
        "for a in \"$@\"; do\n"
        "  if [ \"$a\" = \"csv=s=x:p=0\" ]; then\n"
        "    echo '100x100'\n"
        "    exit 0\n"
        "  fi\n"
        "done\n"
        "cat <<'EOF'\n"
        "{\"streams\":[{\"index\":0,\"codec_type\":\"video\",\"disposition\":{\"attached_pic\":1},\"width\":100,\"height\":100}]}\n"
        "EOF\n");
    shim.write_script(
        "ffmpeg",
        "printf '#EXTM3U\\nhttp://127.0.0.1:9/boom.m3u8\\n'\n");

    // 1. Memory path (validate_image_buffer_dimensions) must fail closed without invoking ffprobe for dimensions
    MediaMetadata meta;
    meta.has_cover_art = true;
    meta.cover_stream_index = 0;
    meta.cover_width = 100;
    meta.cover_height = 100;
    auto mem_res = AudioHelper::extract_cover_art("dummy.mp3", meta);
    assert(!mem_res.has_value());
    assert(!std::filesystem::exists(ffprobe_log));

    // 2. File path (validate_image_file_dimensions) must fail closed, remove output file, and NOT invoke csv ffprobe
    const std::filesystem::path out_file = shim.dir / "non_image_out.img";
    auto file_res = AudioHelper::extract_cover_art_to_file("dummy.mp3", out_file.string());
    assert(!file_res.has_value());
    assert(!std::filesystem::exists(out_file));
    const std::string calls = read_text_file(ffprobe_log);
    assert(calls.find("csv=s=x:p=0") == std::string::npos);

    return true;
}

bool test_spoofed_cover_dims_and_missing_video_dims_guards() {
    std::cout << "Running test_spoofed_cover_dims_and_missing_video_dims_guards..." << std::endl;

    // 1. Spoofed 100x100 container dimensions wrapping a 10001x10000 bomb PNG
    const std::string bomb_png = "test_spoof_bomb.png";
    const std::string bomb_mp3 = "test_spoof_bomb.mp3";
    {
        auto bytes = make_bomb_png_bytes();
        std::ofstream f(bomb_png, std::ios::binary);
        f.write(reinterpret_cast<const char *>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
    }
    int r = std::system(
        "ffmpeg -y -v error -f lavfi -i sine=frequency=440:duration=0.2 "
        "-i test_spoof_bomb.png -map 0:a -map 1:v -c:a libmp3lame -c:v copy "
        "-disposition:v attached_pic test_spoof_bomb.mp3 > /dev/null 2>&1");
    assert(r == 0);

    MediaMetadata spoofed_meta;
    spoofed_meta.has_cover_art = true;
    spoofed_meta.cover_stream_index = 1;
    spoofed_meta.cover_width = 100;
    spoofed_meta.cover_height = 100;

    auto mem_res = AudioHelper::extract_cover_art(bomb_mp3, spoofed_meta);
    assert(!mem_res.has_value());
    assert(mem_res.error().find("dimensions") != std::string::npos);

    // File path with spoofed ffprobe metadata must exercise validate_image_file_dimensions and delete output
    {
        ScopedPathShim shim("spoof_file_cover");
        const std::string real_ffmpeg = [&]() -> std::string {
            FILE *pipe = ::popen("command -v ffmpeg", "r");
            assert(pipe != nullptr);
            char buf[512] = {};
            std::string p;
            if (fgets(buf, sizeof(buf), pipe) != nullptr) {
                p = buf;
                while (!p.empty() && (p.back() == '\n' || p.back() == '\r')) p.pop_back();
            }
            ::pclose(pipe);
            return p;
        }();
        assert(!real_ffmpeg.empty());
        shim.write_script(
            "ffprobe",
            "cat <<'EOF'\n"
            "{\"streams\":[{\"index\":0,\"codec_type\":\"audio\"},"
            "{\"index\":1,\"codec_type\":\"video\",\"disposition\":{\"attached_pic\":1},\"width\":100,\"height\":100}]}\n"
            "EOF\n");
        shim.write_script("ffmpeg", "exec \"" + real_ffmpeg + "\" \"$@\"\n");

        const auto out_path = shim.dir / "spoof_out.png";
        auto file_res = AudioHelper::extract_cover_art_to_file(bomb_mp3, out_path.string());
        assert(!file_res.has_value());
        assert(file_res.error().find("dimensions") != std::string::npos);
        assert(!std::filesystem::exists(out_path));
    }

    std::remove(bomb_png.c_str());
    std::remove(bomb_mp3.c_str());

    // 2. Missing video_width / video_height must fail closed BEFORE spawning ffmpeg
    {
        ScopedPathShim shim("missing_vid_dims");
        const auto ffmpeg_log = shim.dir / "ffmpeg_calls.log";
        shim.write_script("ffmpeg", "echo \"$*\" >> \"" + ffmpeg_log.string() + "\"\nexit 0\n");
        shim.write_script(
            "ffprobe",
            "cat <<'EOF'\n"
            "{\"streams\":[{\"index\":0,\"codec_type\":\"video\"}]}\n"
            "EOF\n");

        MediaMetadata no_vid_dims;
        no_vid_dims.has_cover_art = false;
        no_vid_dims.video_stream_index = 0;

        auto mem_vid_res = AudioHelper::extract_cover_art("dummy.mp4", no_vid_dims);
        assert(!mem_vid_res.has_value());
        assert(mem_vid_res.error().find("dimensions") != std::string::npos);
        assert(!std::filesystem::exists(ffmpeg_log));

        auto file_vid_res = AudioHelper::extract_cover_art_to_file("dummy.mp4", (shim.dir / "vid_out.jpg").string());
        assert(!file_vid_res.has_value());
        assert(file_vid_res.error().find("dimensions") != std::string::npos);
        assert(!std::filesystem::exists(ffmpeg_log));
    }

    return true;
}

bool test_extract_metadata_strict_parsing_positive_checks_nul_and_flat_skip() {
    std::cout << "Running test_extract_metadata_strict_parsing_positive_checks_nul_and_flat_skip..." << std::endl;

    // 1. Audio-less file must skip second ffprobe -of flat subprocess
    {
        ScopedPathShim shim("skip_flat");
        const auto ffprobe_log = shim.dir / "ffprobe_calls.log";
        shim.write_script(
            "ffprobe",
            "echo \"$*\" >> \"" + ffprobe_log.string() + "\"\n"
            "cat <<'EOF'\n"
            "{\"format\":{\"format_name\":\"png_pipe\"},"
            "\"streams\":[{\"index\":0,\"codec_type\":\"video\",\"width\":64,\"height\":64,\"codec_name\":\"png\"}]}\n"
            "EOF\n");

        auto meta = AudioHelper::extract_metadata("dummy.png");
        assert(meta.has_value());
        assert(meta->video_width.has_value() && *meta->video_width == 64);
        assert(!meta->audio_stream_index.has_value());
        assert(count_lines(ffprobe_log) == 1);
    }

    // 2. Strict from_chars parsing, > 0 checks, duration fallback, and get_tag NUL sanitization
    {
        ScopedPathShim shim("strict_json");
        shim.write_script(
            "ffprobe",
            "for a in \"$@\"; do\n"
            "  if [ \"$a\" = \"flat\" ]; then exit 1; fi\n"
            "done\n"
            "cat <<'EOF'\n"
            "{\"format\":{\"duration\":\"12.5\",\"bit_rate\":\"99999999999999999999999\","
            "\"tags\":{\"TITLE\":\"\\u0000\\u0000\",\"DATE\":\"2020\\u00002021\",\"ALBUM\":\"\\u0000\"}},"
            "\"streams\":[{\"index\":2,\"codec_type\":\"audio\",\"disposition\":{\"default\":1},"
            "\"sample_rate\":\"44100hz\",\"channels\":-2,\"duration\":\"0.0\","
            "\"bit_rate\":\"320000abc\","
            "\"tags\":{\"TITLE\":\"Stream Title\"}}]}\n"
            "EOF\n");

        auto meta = AudioHelper::extract_metadata("dummy.flac");
        assert(meta.has_value());
        assert(meta->audio_stream_index.has_value() && *meta->audio_stream_index == 2);
        assert(meta->sample_rate == 0);
        assert(meta->channels == 0);
        assert(std::abs(meta->duration - 12.5) < 1e-6);
        assert(!meta->bit_rate.has_value());
        assert(meta->title.has_value() && *meta->title == "Stream Title");
        assert(meta->date.has_value() && *meta->date == "2020; 2021");
        assert(!meta->album.has_value());
    }

    // 3. Valid padded numeric strings accepted; NaN/trailing junk/negative format.duration rejected
    {
        ScopedPathShim shim("padded_json");
        shim.write_script(
            "ffprobe",
            "for a in \"$@\"; do\n"
            "  if [ \"$a\" = \"flat\" ]; then exit 0; fi\n"
            "done\n"
            "cat <<'EOF'\n"
            "{\"format\":{\"duration\":\"-3.0\"},"
            "\"streams\":[{\"index\":1,\"codec_type\":\"audio\","
            "\"sample_rate\":\" 48000 \",\"channels\":\" 2 \",\"duration\":\" 3.25 \","
            "\"bit_rate\":\" 256000 \"}]}\n"
            "EOF\n");

        auto meta = AudioHelper::extract_metadata("dummy.flac");
        assert(meta.has_value());
        assert(meta->audio_stream_index.has_value() && *meta->audio_stream_index == 1);
        assert(meta->sample_rate == 48000);
        assert(meta->channels == 2);
        assert(std::abs(meta->duration - 3.25) < 1e-6);
        assert(meta->bit_rate.has_value() && *meta->bit_rate == 256000);
    }

    {
        ScopedPathShim shim("bad_dur_json");
        shim.write_script(
            "ffprobe",
            "for a in \"$@\"; do\n"
            "  if [ \"$a\" = \"flat\" ]; then exit 0; fi\n"
            "done\n"
            "cat <<'EOF'\n"
            "{\"format\":{\"duration\":\"-3.0\"},"
            "\"streams\":[{\"index\":0,\"codec_type\":\"audio\",\"duration\":\"12.5s\"}]}\n"
            "EOF\n");

        auto meta = AudioHelper::extract_metadata("dummy.flac");
        assert(meta.has_value());
        assert(meta->duration == 0.0);
    }

    {
        ScopedPathShim shim("nan_dur_json");
        shim.write_script(
            "ffprobe",
            "for a in \"$@\"; do\n"
            "  if [ \"$a\" = \"flat\" ]; then exit 0; fi\n"
            "done\n"
            "cat <<'EOF'\n"
            "{\"format\":{\"duration\":\"inf\"},"
            "\"streams\":[{\"index\":0,\"codec_type\":\"audio\",\"duration\":\"NaN\"}]}\n"
            "EOF\n");

        auto meta = AudioHelper::extract_metadata("dummy.flac");
        assert(meta.has_value());
        assert(meta->duration == 0.0);
    }

    return true;
}

bool test_parse_ffprobe_flat_tags_nul_joining_and_pool_isolation() {
    std::cout << "Running test_parse_ffprobe_flat_tags_nul_joining_and_pool_isolation..." << std::endl;

    // 1. Multi-value NUL bytes in album_artist / composer / album / track must join with "; "
    const std::string flat_nul =
        "format.tags.ALBUM_ARTIST=\"Bach\\x00Mozart\"\n"
        "format.tags.COMPOSER=\"Chopin\\x00Liszt\"\n"
        "format.tags.ALBUM=\"Disc 1\\x00Disc 2\"\n"
        "format.tags.TRACK=\"1\\x002\"\n"
        "format.tags.TITLE=\"\\x00\\x00\"\n"
        "streams.stream.0.codec_type=\"audio\"\n"
        "streams.stream.0.tags.TITLE=\"Stream Title\"\n";
    auto parsed_nul = AudioHelper::parse_ffprobe_flat_tags(flat_nul);
    assert(parsed_nul.album_artist.has_value() && *parsed_nul.album_artist == "Bach; Mozart");
    assert(parsed_nul.composer.has_value() && *parsed_nul.composer == "Chopin; Liszt");
    assert(parsed_nul.album.has_value() && *parsed_nul.album == "Disc 1; Disc 2");
    assert(parsed_nul.track.has_value() && *parsed_nul.track == "1; 2");
    assert(parsed_nul.title.has_value() && *parsed_nul.title == "Stream Title");

    // 2. Pool isolation: format has ARTISTS only while stream has ARTIST -> never mix pools
    const std::string flat_mixed =
        "format.tags.ARTISTS=\"Format Artist 1; Format Artist 2\"\n"
        "streams.stream.0.codec_type=\"audio\"\n"
        "streams.stream.0.tags.ARTIST=\"Stream Artist\"\n";
    auto parsed_mixed = AudioHelper::parse_ffprobe_flat_tags(flat_mixed);
    assert(parsed_mixed.raw_artists.size() == 2);
    assert(parsed_mixed.raw_artists[0] == "Format Artist 1");
    assert(parsed_mixed.raw_artists[1] == "Format Artist 2");
    assert(parsed_mixed.raw_artist.has_value() && *parsed_mixed.raw_artist == "Format Artist 1");

    // 3. Format has only empty/NUL ARTISTS -> cleanly fall back to stream pool
    const std::string flat_empty_fmt =
        "format.tags.ARTISTS=\"\\x00   \"\n"
        "streams.stream.0.codec_type=\"audio\"\n"
        "streams.stream.0.tags.ARTIST=\"Stream Artist\"\n";
    auto parsed_empty_fmt = AudioHelper::parse_ffprobe_flat_tags(flat_empty_fmt);
    assert(parsed_empty_fmt.raw_artists.size() == 1 && parsed_empty_fmt.raw_artists[0] == "Stream Artist");
    assert(parsed_empty_fmt.raw_artist.has_value() && *parsed_empty_fmt.raw_artist == "Stream Artist");

    return true;
}

bool test_locale_independent_seek_and_empty_pcm_and_nul_filepath() {
    std::cout << "Running test_locale_independent_seek_and_empty_pcm_and_nul_filepath..." << std::endl;

    // 1. Seek time -ss must always use '.' decimal separator (even under comma-decimal locales if installed)
    {
        ScopedPathShim shim("locale_ss");
        const auto ffmpeg_log = shim.dir / "ffmpeg_args.log";
        shim.write_script("ffmpeg", "printf '%s\\n' \"$@\" > \"" + ffmpeg_log.string() + "\"\nexit 1\n");

        const char *old_loc = std::setlocale(LC_NUMERIC, nullptr);
        std::string saved_loc = old_loc ? old_loc : "C";
        for (const char *cand : {"de_DE.UTF-8", "fr_FR.UTF-8", "de_DE.utf8", "fr_FR.utf8"}) {
            if (std::setlocale(LC_NUMERIC, cand) != nullptr) {
                break;
            }
        }
        struct LocaleGuard {
            std::string saved;
            ~LocaleGuard() { std::setlocale(LC_NUMERIC, saved.c_str()); }
        } loc_guard{saved_loc};

        MediaMetadata vid;
        vid.has_cover_art = false;
        vid.video_stream_index = 0;
        vid.video_width = 320;
        vid.video_height = 240;
        vid.duration = 5.0;
        (void)AudioHelper::extract_cover_art("dummy.mp4", vid);

        const std::string logged = read_text_file(ffmpeg_log);
        assert(logged.find("2.000000") != std::string::npos);
        assert(logged.find("2,000000") == std::string::npos);
    }

    // 2. Real 0-byte PCM rejection path (passes stream index probe, ffmpeg exits 0 with 0 bytes stdout)
    {
        ScopedPathShim shim("empty_pcm");
        const auto ffprobe_log = shim.dir / "ffprobe_calls.log";
        shim.write_script(
            "ffprobe",
            "echo \"$*\" >> \"" + ffprobe_log.string() + "\"\n"
            "cat <<'EOF'\n"
            "{\"streams\":[{\"index\":0,\"codec_type\":\"audio\"}]}\n"
            "EOF\n");
        shim.write_script("ffmpeg", "exit 0\n");

        auto pcm_res = AudioHelper::calculate_pcm_hash("empty_audio.flac");
        assert(!pcm_res.has_value());
        assert(pcm_res.error().find("0 bytes") != std::string::npos);
        assert(count_lines(ffprobe_log) == 1);

        // Overload reusing explicit audio_stream_index must NOT spawn ffprobe at all
        auto pcm_idx_res = AudioHelper::calculate_pcm_hash("empty_audio.flac", 0);
        assert(!pcm_idx_res.has_value());
        assert(pcm_idx_res.error().find("0 bytes") != std::string::npos);
        assert(count_lines(ffprobe_log) == 1);

        // Negative audio_stream_index must fail fast without spawning ffprobe or ffmpeg
        assert(!AudioHelper::calculate_pcm_hash("empty_audio.flac", -1).has_value());
        assert(count_lines(ffprobe_log) == 1);
    }

    // 3. Embedded NUL in filepath must fail closed without truncating at execve
    {
        std::string nul_path("test_44k_stereo.wav");
        nul_path.push_back('\0');
        nul_path.append("ignored");

        assert(!AudioHelper::extract_metadata(nul_path).has_value());
        assert(!AudioHelper::calculate_pcm_hash(nul_path).has_value());
        assert(!AudioHelper::calculate_pcm_hash(nul_path, 0).has_value());
        assert(!AudioHelper::extract_cover_art(nul_path).has_value());
        assert(!AudioHelper::extract_cover_thumbnail(nul_path, 64).has_value());
        assert(!AudioHelper::extract_cover_art_to_file(nul_path, "should_not_exist.jpg").has_value());
        assert(!std::filesystem::exists("should_not_exist.jpg"));

        std::string nul_out("should_not_exist_out");
        nul_out.push_back('\0');
        nul_out.append(".jpg");
        assert(!AudioHelper::extract_cover_art_to_file("test_with_cover.mp3", nul_out).has_value());
        assert(!std::filesystem::exists("should_not_exist_out"));
    }

    return true;
}
#endif

int main() {
    setup_fixtures();

    bool success = true;
    try {
        if (!test_pcm_hash_format_independence_and_difference()) success = false;
        if (!test_extract_metadata()) success = false;
        if (!test_extract_cover_art_to_memory()) success = false;
        if (!test_extract_cover_art_to_file()) success = false;
        if (!test_extract_cover_art_to_file_failure_cleanup()) success = false;
        if (!test_extract_cover_art_to_file_invalid_path()) success = false;
        if (!test_extract_video_thumbnail()) success = false;
        if (!test_extract_cover_art_from_wav_failure()) success = false;
        if (!test_extract_cover_thumbnail_and_stream_meta()) success = false;
        if (!test_evaluate_quality()) success = false;
        if (!test_evaluate_asset_quality()) success = false;
        if (!test_matches_format()) success = false;
        if (!test_format_from_mime_type_and_lossless()) success = false;
        if (!test_bit_depth_codec_and_stream_bitrate()) success = false;
        if (!test_extract_cover_thumbnail_rejects_decompression_bomb()) success = false;
        if (!test_parse_ffprobe_flat_tags_primary_audio_stream_selection()) success = false;
        if (!test_parse_ffprobe_flat_tags_unicode_whitespace_trimming()) success = false;
        if (!test_parse_ffprobe_flat_tags_dollar_and_backtick_unescaping()) success = false;
        if (!test_parse_ffprobe_flat_tags_bounded_raw_artists_and_length()) success = false;
        if (!test_extract_embedded_lyrics_primary_audio_stream_only()) success = false;
        if (!test_extract_cover_art_to_file_write_failure_and_bomb_guard()) success = false;
        if (!test_calculate_pcm_hash_primary_audio_stream_and_empty_rejection()) success = false;
        if (!test_parse_ffprobe_flat_tags_raw_artist_nul_and_truncation()) success = false;
        if (!test_multi_video_stream_selection_and_cover_art_bomb_guard()) success = false;
#ifndef _WIN32
        if (!test_non_image_cover_fails_closed_without_ffprobe()) success = false;
        if (!test_spoofed_cover_dims_and_missing_video_dims_guards()) success = false;
        if (!test_extract_metadata_strict_parsing_positive_checks_nul_and_flat_skip()) success = false;
        if (!test_parse_ffprobe_flat_tags_nul_joining_and_pool_isolation()) success = false;
        if (!test_locale_independent_seek_and_empty_pcm_and_nul_filepath()) success = false;
#endif
    } catch (const std::exception &e) {
        std::cerr << "Exception caught during tests: " << e.what() << std::endl;
        success = false;
    }

    cleanup_fixtures();

    if (success) {
        std::cout << "ALL_TESTS_PASSED" << std::endl;
        return 0;
    } else {
        std::cerr << "SOME TESTS FAILED" << std::endl;
        return 1;
    }
}
