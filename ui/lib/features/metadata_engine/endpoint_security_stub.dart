// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:http/http.dart' as http;

/// Web/non-IO fallback returning a standard [http.Client].
///
/// Note: DNS pinning, IP-range SSRF socket checks, and strict redirect blocking
/// are IO-only guarantees enforced by `endpoint_security_io.dart`. On non-IO
/// platforms, static pre-flight URL validation (including `allowLocalEndpoints`)
/// is enforced in `LlmMetadataParserService`, while network-level SSRF controls
/// rely on browser CORS or a server-side proxy.
http.Client createSecureHttpClientImpl({
  bool allowLocalEndpoints = true,
}) {
  return http.Client();
}
