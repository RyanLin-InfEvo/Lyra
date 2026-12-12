// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "playback_error_mapper.h"

#include <string>

#include "../utils/make_error.h"

namespace lyra::handlers {

/**
 * @brief Translates domain-level PlaybackError into JSON-RPC / API Error responses.
 *
 * Implements layered boundary defense between core domain errors and HTTP/API error codes:
 *
 * 1. **Fail-Fast Parameter & State Validation (HTTP 400 - ErrorType::InvalidValue):**
 *    Invalid client parameters (empty identifiers, malformed UUIDs, non-hex hashes, invalid options)
 *    and invalid transport state preconditions (`PlaybackErrorCode::InvalidState`)
 *    are immediately mapped to `ErrorType::InvalidValue`. This ensures client protocol errors fail
 *    fast before any database query or storage lookup is initiated.
 *
 * 2. **Missing Resource Boundary Defense (HTTP 404 - Not Found Matrix):**
 *    When a requested entity does not exist in the database or physical CAS storage, the error is
 *    mapped to a strongly typed semantic Not Found error corresponding to the target domain entity:
 *    - DirectFile target: Generic `NotFound`
 *    - Track target / "Track not found": `ErrorType::TrackNotFound`
 *    - Audio target / "Audio not found" / NoPlayableAsset: `ErrorType::AudioNotFound`
 *    - Asset target / CasObjectMissing: `ErrorType::AssetNotFound`
 *    - WaveformError: Generic `NotFound` (preserves waveform RPC contract)
 *
 * 3. **Decoder / Engine Execution Errors (HTTP 400 - ErrorType::InvalidValue):**
 *    If the underlying AudioEngine fails to initialize the decoder (corrupted audio headers,
 *    unsupported codecs, truncated bitstreams), it maps to `ErrorType::InvalidValue` to indicate
 *    an unprocessable media resource to the client.
 */
json api_error_from_playback_error(const PlaybackError &err, std::optional<PlaybackTargetType> type) {
    if (err.code == PlaybackErrorCode::DeviceUnavailable) {
        return ApiResponse::error(Error{ErrorType::DeviceUnavailable, err.message});
    }
    if (err.code == PlaybackErrorCode::InvalidParameter ||
        err.code == PlaybackErrorCode::InvalidState) {
        return ApiResponse::error(Error{ErrorType::InvalidValue, err.message});
    }
    if (err.code == PlaybackErrorCode::WaveformError) {
        return ApiResponse::error(Error{ErrorType::NotFound, err.message});
    }

    if (type == PlaybackTargetType::DirectFile) {
        if (err.code == PlaybackErrorCode::EngineError) {
            return ApiResponse::error(Error{ErrorType::InvalidValue, err.message});
        }
        return ApiResponse::error(Error{ErrorType::NotFound, err.message});
    }

    if (err.code == PlaybackErrorCode::TargetNotFound &&
        err.message.rfind("Track not found: ", 0) == 0) {
        return ApiResponse::error(Error{ErrorType::TrackNotFound, err.message});
    }

    if (type == PlaybackTargetType::Asset) {
        if (err.code == PlaybackErrorCode::EngineError) {
            return ApiResponse::error(Error{ErrorType::InvalidValue, err.message});
        }
        return ApiResponse::error(Error{ErrorType::AssetNotFound, err.message});
    }

    switch (err.code) {
        case PlaybackErrorCode::TargetNotFound: {
            if (err.message.rfind("Audio not found", 0) == 0 || type == PlaybackTargetType::Audio) { // TODO: String matching, Fragile!
                return ApiResponse::error(Error{ErrorType::AudioNotFound, err.message});
            }
            if (type == PlaybackTargetType::Track) {
                return ApiResponse::error(Error{ErrorType::TrackNotFound, err.message});
            }
            return ApiResponse::error(Error{ErrorType::NotFound, err.message});
        }
        case PlaybackErrorCode::NoPlayableAsset: {
            return ApiResponse::error(Error{ErrorType::AudioNotFound, err.message});
        }
        case PlaybackErrorCode::CasObjectMissing: {
            return ApiResponse::error(Error{ErrorType::AssetNotFound, err.message});
        }
        case PlaybackErrorCode::EngineError: {
            return ApiResponse::error(Error{ErrorType::InvalidValue, err.message});
        }
        case PlaybackErrorCode::Success:
        default: {
            return ApiResponse::error(Error{ErrorType::NotFound, err.message});
        }
    }
}

} // namespace lyra::handlers
