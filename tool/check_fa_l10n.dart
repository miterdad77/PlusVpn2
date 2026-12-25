import 'dart:convert';
import 'dart:io';

/// Checks that the Persian ARB catalog is complete and doesn't silently fall
/// back to English text. Run with: dart run tool/check_fa_l10n.dart
void main() {
  final templateFile = File('arb/intl_en.arb');
  final persianFile = File('arb/intl_fa.arb');
  if (!templateFile.existsSync() || !persianFile.existsSync()) {
    stderr.writeln('Localization ARB files are missing.');
    exitCode = 2;
    return;
  }

  final template =
      jsonDecode(templateFile.readAsStringSync()) as Map<String, dynamic>;
  final persian =
      jsonDecode(persianFile.readAsStringSync()) as Map<String, dynamic>;
  final missing = <String>[];
  final englishLeaks = <String>[];
  // Technical names and format-only labels intentionally stay unchanged.
  const unchangedTechnicalLabels = {
    'tun',
    'tailscale',
    'actionTun',
    'connectionRuleIndex',
    'ipFlagVpn',
    'ipFlagTor',
    'ipAsn',
    'failedItem',
    'mitm',
    'mitmScriptDns',
    'http2',
    'tailnetOfficial',
    'ping',
  };
  final placeholderIssues = <String>[];
  final metadataIssues = <String>[];
  final missingPersianScript = <String>[];
  final localeIssues = <String>[];

  for (final entry in template.entries) {
    final key = entry.key;
    if (key.startsWith('@')) continue;
    final source = entry.value;
    if (!persian.containsKey(key)) {
      missing.add(key);
      continue;
    }
    final translated = persian[key];
    if (source is String && translated is String) {
      if (source.trim().isNotEmpty &&
          source == translated &&
          !unchangedTechnicalLabels.contains(key)) {
        englishLeaks.add(key);
      }
      if (RegExp(r'[A-Za-z]{3,}').hasMatch(translated) &&
          !RegExp(r'[\u0600-\u06FF]').hasMatch(translated) &&
          !unchangedTechnicalLabels.contains(key)) {
        missingPersianScript.add(key);
      }
      final sourcePlaceholders = RegExp(r'\{([a-zA-Z][a-zA-Z0-9_]*)')
          .allMatches(source)
          .map((match) => match.group(1))
          .toSet();
      final translatedPlaceholders = RegExp(r'\{([a-zA-Z][a-zA-Z0-9_]*)')
          .allMatches(translated)
          .map((match) => match.group(1))
          .toSet();
      if (!sourcePlaceholders.containsAll(translatedPlaceholders) ||
          !translatedPlaceholders.containsAll(sourcePlaceholders)) {
        placeholderIssues.add(key);
      }
    } else if (source.runtimeType != translated.runtimeType) {
      placeholderIssues.add(key);
    }
  }

  for (final entry in template.entries.where(
    (entry) => entry.key.startsWith('@') && entry.key != '@@locale',
  )) {
    if (!persian.containsKey(entry.key) ||
        jsonEncode(persian[entry.key]) != jsonEncode(entry.value)) {
      metadataIssues.add(entry.key);
    }
  }

  if (persian['@@locale'] != 'fa') {
    localeIssues.add('@@locale must be fa');
  }

  final extra = persian.keys
      .where((key) => !key.startsWith('@') && !template.containsKey(key))
      .toList();
  final extraMetadata = persian.keys
      .where(
        (key) =>
            key.startsWith('@') &&
            key != '@@locale' &&
            !template.containsKey(key),
      )
      .toList();

  void report(String title, List<String> values) {
    stdout.writeln('$title: ${values.length}');
    for (final value in values) {
      stdout.writeln('  - $value');
    }
  }

  report('Missing Persian entries', missing);
  report('Exact English text left untranslated', englishLeaks);
  report('Entries without Persian script', missingPersianScript);
  report('Placeholder/type mismatches', placeholderIssues);
  report('Missing or changed placeholder metadata', metadataIssues);
  report('Unexpected metadata keys', extraMetadata);
  report('Locale declaration issues', localeIssues);
  report('Keys absent from English template', extra);

  if (missing.isNotEmpty ||
      englishLeaks.isNotEmpty ||
      missingPersianScript.isNotEmpty ||
      placeholderIssues.isNotEmpty ||
      metadataIssues.isNotEmpty ||
      extraMetadata.isNotEmpty ||
      localeIssues.isNotEmpty ||
      extra.isNotEmpty) {
    stderr.writeln('Persian localization is not ready for release.');
    exitCode = 1;
  } else {
    stdout.writeln('Persian ARB passes completeness and placeholder checks.');
  }
}
