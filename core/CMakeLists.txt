# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

cmake_minimum_required(VERSION 3.20)
project(LyraCore CXX)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
# Ensure Nix-provided include paths are preserved in compile_commands.json for Clangd/LSP
set(CMAKE_CXX_IMPLICIT_INCLUDE_DIRECTORIES "")

# set C++ standard to 20
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

option(BUILD_TESTING "Build the testing suite" ON)
option(ENABLE_ASAN "Enable AddressSanitizer and LeakSanitizer" OFF)
option(ENABLE_PCH "Enable precompiled headers for faster builds" ON)
option(ENABLE_FAST_LINKER "Use mold or lld linker if available" ON)
if(ENABLE_ASAN)
    add_compile_options(-fsanitize=address -fno-omit-frame-pointer)
    add_link_options(-fsanitize=address)
endif()

if(ENABLE_FAST_LINKER AND UNIX AND NOT APPLE AND NOT CMAKE_LINKER_TYPE)
    find_program(MOLD_EXECUTABLE mold)
    find_program(LLD_EXECUTABLE ld.lld)
    if(MOLD_EXECUTABLE)
        if(CMAKE_VERSION VERSION_GREATER_EQUAL "3.29")
            set(CMAKE_LINKER_TYPE MOLD)
        else()
            add_link_options("-fuse-ld=mold")
        endif()
        message(STATUS "Using fast linker: mold (${MOLD_EXECUTABLE})")
    elseif(LLD_EXECUTABLE)
        if(CMAKE_VERSION VERSION_GREATER_EQUAL "3.29")
            set(CMAKE_LINKER_TYPE LLD)
        else()
            add_link_options("-fuse-ld=lld")
        endif()
        message(STATUS "Using fast linker: lld (${LLD_EXECUTABLE})")
    endif()
endif()

# load FetchContent module
include(FetchContent)

# load vcpkg / system dependencies
find_package(nlohmann_json CONFIG REQUIRED)
find_package(fmt CONFIG REQUIRED)
find_package(SQLiteCpp CONFIG REQUIRED)
find_package(stduuid CONFIG REQUIRED)
find_package(tl-expected CONFIG REQUIRED)

find_package(PkgConfig REQUIRED)
pkg_check_modules(FFMPEG REQUIRED IMPORTED_TARGET libavformat libavcodec libswresample libavutil)
if(UNIX AND NOT APPLE)
    pkg_check_modules(ALSA QUIET alsa)
    pkg_check_modules(PULSE QUIET libpulse)
endif()

set(CPP
    src/lyra_c_api.cpp
    src/router.cpp
    src/services/database_context.cpp
    src/services/configuration_service.cpp
    src/services/repositories/sqlite/sqlite_album_repository.cpp
    src/services/repositories/sqlite/sqlite_artist_repository.cpp
    src/services/repositories/sqlite/sqlite_asset_repository.cpp
    src/services/repositories/sqlite/sqlite_audio_repository.cpp
    src/services/repositories/sqlite/sqlite_image_repository.cpp
    src/services/repositories/sqlite/sqlite_playlist_repository.cpp
    src/services/repositories/sqlite/sqlite_source_data_repository.cpp
    src/services/repositories/sqlite/sqlite_tag_repository.cpp
    src/services/repositories/sqlite/sqlite_text_repository.cpp
    src/services/repositories/sqlite/sqlite_track_repository.cpp
    src/services/repositories/sqlite/sqlite_work_repository.cpp
    src/utils/uuid_generator.cpp
    src/utils/json_validator.cpp
    src/utils/utf8_helper.cpp
    src/utils/unicode_normalizer.cpp
    src/utils/sha256.cpp
    src/utils/sqlite_helper.cpp
    src/utils/sqlite_mappers.cpp
    src/utils/make_error.cpp
    src/utils/process_runner.cpp
    src/utils/audio_helper.cpp
    src/utils/storage_helper.cpp
    src/models/relation_types.cpp
    src/handlers/album_handlers.cpp
    src/handlers/artist_handlers.cpp
    src/handlers/asset_handlers.cpp
    src/handlers/audio_handlers.cpp
    src/handlers/cas_handlers.cpp
    src/handlers/db_handlers.cpp
    src/handlers/handler_helpers.cpp
    src/handlers/image_handlers.cpp
    src/handlers/library_handlers.cpp
    src/handlers/playback_error_mapper.cpp
    src/handlers/playback_handlers.cpp
    src/handlers/playlist_handlers.cpp
    src/handlers/source_data_handlers.cpp
    src/handlers/system_handlers.cpp
    src/handlers/tag_handlers.cpp
    src/handlers/text_handlers.cpp
    src/handlers/track_handlers.cpp
    src/handlers/work_handlers.cpp
    src/services/audio_sinks/null_audio_sink.cpp
    src/services/audio_sinks/local_audio_sink.cpp
    src/services/audio_decoder.cpp
    src/services/audio_engine.cpp
    src/services/ingestion_service.cpp
    src/services/image_service.cpp
    src/services/cover_art_service.cpp
    src/services/text_service.cpp
    src/services/waveform_service.cpp
    src/services/audio_scorer.cpp
    src/services/playback_service.cpp
    src/services/cas_maintenance_service.cpp
    src/services/database_maintenance_service.cpp
    src/services/artist_governance_service.cpp
)

add_library(lyra_core SHARED ${CPP})

# .h files in include/ and src/ directory
target_include_directories(lyra_core PUBLIC include src)

if(ENABLE_PCH)
    target_precompile_headers(lyra_core PRIVATE
        <algorithm>
        <cstdint>
        <filesystem>
        <memory>
        <optional>
        <string>
        <string_view>
        <utility>
        <vector>
        <fmt/core.h>
        <nlohmann/json.hpp>
        <SQLiteCpp/SQLiteCpp.h>
        <tl/expected.hpp>
    )
    # Required for ccache to cache GCC precompiled header consumers
    if(CMAKE_CXX_COMPILER_ID STREQUAL "GNU")
        target_compile_options(lyra_core PRIVATE -fpch-preprocess)
    endif()
endif()

# link vcpkg packages with our code
target_link_libraries(lyra_core PRIVATE 
    nlohmann_json::nlohmann_json 
    fmt::fmt
    SQLiteCpp
    stduuid
    tl::expected
    PkgConfig::FFMPEG
)

# miniaudio loads PulseAudio / ALSA dynamically via dlopen() at runtime.
# Embed their library directories into liblyra_core's RUNPATH on Linux so
# liblyra_core.so stays self-contained when loaded via FFI without relying
# on the host process's LD_LIBRARY_PATH (e.g. NixOS Flutter shell).
if(UNIX AND NOT APPLE)
    set(_lyra_audio_lib_dirs "")
    if(PULSE_FOUND)
        list(APPEND _lyra_audio_lib_dirs ${PULSE_LIBRARY_DIRS})
    endif()
    if(ALSA_FOUND)
        list(APPEND _lyra_audio_lib_dirs ${ALSA_LIBRARY_DIRS})
    endif()
    list(REMOVE_DUPLICATES _lyra_audio_lib_dirs)
    foreach(_audio_dir IN LISTS _lyra_audio_lib_dirs)
        target_link_options(lyra_core PRIVATE "-Wl,-rpath,${_audio_dir}")
    endforeach()
endif()

add_executable(lyra-cli src/cli/main.cpp)
target_link_libraries(lyra-cli PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
target_include_directories(lyra-cli PRIVATE include)

if(BUILD_TESTING)
    add_executable(database_context_test tests/database_context_test.cpp)
    target_link_libraries(database_context_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(database_context_test PRIVATE include src)

    add_executable(sha256_test tests/sha256_test.cpp)
    target_link_libraries(sha256_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(sha256_test PRIVATE include src)

    add_executable(unicode_normalizer_test tests/unicode_normalizer_test.cpp)
    target_link_libraries(unicode_normalizer_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(unicode_normalizer_test PRIVATE include src)

    add_executable(sqlite_helper_test tests/sqlite_helper_test.cpp)
    target_link_libraries(sqlite_helper_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(sqlite_helper_test PRIVATE include src)

    add_executable(sqlite_mappers_test tests/sqlite_mappers_test.cpp)
    target_link_libraries(sqlite_mappers_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(sqlite_mappers_test PRIVATE include src)

    add_executable(json_validator_test tests/json_validator_test.cpp)
    target_link_libraries(json_validator_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(json_validator_test PRIVATE include src)

    add_executable(uuid_generator_test tests/uuid_generator_test.cpp)
    target_link_libraries(uuid_generator_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(uuid_generator_test PRIVATE include src)

    add_executable(make_error_test tests/make_error_test.cpp)
    target_link_libraries(make_error_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(make_error_test PRIVATE include src)

    add_executable(process_runner_test tests/process_runner_test.cpp)
    target_link_libraries(process_runner_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(process_runner_test PRIVATE include src)

    add_executable(audio_helper_test tests/audio_helper_test.cpp)
    target_link_libraries(audio_helper_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(audio_helper_test PRIVATE include src)

    add_executable(storage_helper_test tests/storage_helper_test.cpp)
    target_link_libraries(storage_helper_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(storage_helper_test PRIVATE include src)

    add_executable(repository_test tests/repository_test.cpp)
    target_link_libraries(repository_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(repository_test PRIVATE include src)

    add_executable(image_repository_test tests/image_repository_test.cpp)
    target_link_libraries(image_repository_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(image_repository_test PRIVATE include src)

    add_executable(audio_engine_test tests/audio_engine_test.cpp)
    target_link_libraries(audio_engine_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(audio_engine_test PRIVATE include src)

    add_executable(audio_decoder_test tests/audio_decoder_test.cpp)
    target_link_libraries(audio_decoder_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(audio_decoder_test PRIVATE include src)

    add_executable(ingestion_service_test tests/ingestion_service_test.cpp)
    target_link_libraries(ingestion_service_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(ingestion_service_test PRIVATE include src)

    add_executable(cover_art_service_test tests/cover_art_service_test.cpp)
    target_link_libraries(cover_art_service_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(cover_art_service_test PRIVATE include src)

    add_executable(image_service_test tests/image_service_test.cpp)
    target_link_libraries(image_service_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(image_service_test PRIVATE include src)

    add_executable(waveform_service_test tests/waveform_service_test.cpp)
    target_link_libraries(waveform_service_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(waveform_service_test PRIVATE include src)

    add_executable(audio_scorer_test tests/audio_scorer_test.cpp)
    target_link_libraries(audio_scorer_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(audio_scorer_test PRIVATE include src)

    add_executable(playback_service_test tests/playback_service_test.cpp)
    target_link_libraries(playback_service_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(playback_service_test PRIVATE include src)

    add_executable(audio_device_info_test tests/audio_device_info_test.cpp)
    target_link_libraries(audio_device_info_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt)
    target_include_directories(audio_device_info_test PRIVATE include src)

    add_executable(tag_repository_test tests/tag_repository_test.cpp)
    target_link_libraries(tag_repository_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(tag_repository_test PRIVATE include src)

    add_executable(command_registry_test tests/command_registry_test.cpp)
    target_link_libraries(command_registry_test PRIVATE nlohmann_json::nlohmann_json)
    target_include_directories(command_registry_test PRIVATE include src)

    add_executable(source_data_repository_test tests/source_data_repository_test.cpp)
    target_link_libraries(source_data_repository_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(source_data_repository_test PRIVATE include src)

    add_executable(text_service_test tests/text_service_test.cpp)
    target_link_libraries(text_service_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(text_service_test PRIVATE include src)

    add_executable(cas_maintenance_service_test tests/cas_maintenance_service_test.cpp)
    target_link_libraries(cas_maintenance_service_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(cas_maintenance_service_test PRIVATE include src)

    add_executable(database_maintenance_service_test tests/database_maintenance_service_test.cpp)
    target_link_libraries(database_maintenance_service_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    target_include_directories(database_maintenance_service_test PRIVATE include src)

    add_executable(artist_governance_test tests/artist_governance_test.cpp)
    target_link_libraries(artist_governance_test PRIVATE lyra_core nlohmann_json::nlohmann_json fmt::fmt SQLiteCpp)
    if(TARGET SQLite::SQLite3)
        target_link_libraries(artist_governance_test PRIVATE SQLite::SQLite3)
    endif()
    target_include_directories(artist_governance_test PRIVATE include src)
    target_compile_definitions(artist_governance_test PRIVATE LYRA_CORE_SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}")
endif()
