// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'secret_store.dart';

/// Web/non-IO fallback returning an in-memory [SecretStore] without disk I/O.
SecretStore createPlatformSecretStoreImpl({
  String? overrideFilePath,
  Map<String, String>? environmentOverride,
}) {
  return InMemorySecretStore(environment: environmentOverride);
}
