// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import '../../design_system/tokens/lyra_tokens.dart';
import '../common/metadata_autocomplete_field.dart';

typedef InspectorAutocompleteOption = LyraMetadataAutocompleteOption;

/// Inspector wrapper delegating to the shared [LyraMetadataAutocompleteField].
class InspectorMetadataAutocompleteField extends StatelessWidget {
  final Key? inputKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final List<String> suggestions;
  final IconData itemIcon;
  final LyraThemeTokens tokens;

  const InspectorMetadataAutocompleteField({
    super.key,
    this.inputKey,
    required this.controller,
    required this.focusNode,
    required this.placeholder,
    required this.suggestions,
    required this.itemIcon,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return LyraMetadataAutocompleteField(
      inputKey: inputKey,
      controller: controller,
      focusNode: focusNode,
      placeholder: placeholder,
      suggestions: suggestions,
      itemIcon: itemIcon,
      tokens: tokens,
    );
  }
}
