// spec: CA-4, CA-6
import '../check/finding.dart';
import '../model/map.dart';
import '../model/query.dart';
import '../project.dart';

const _layerOrder = ['domain', 'application', 'data', 'presentation'];
const _broken = 'broken (syntax error or not UTF-8)';
const _width = 120;

/// One finding per line from [from], then a count per rule. Baselined and
/// exempt findings are only counted.
String formatFindings(List<Finding> f, {int from = 0, int limit = 50}) {
  final listed = [
    for (final x in f)
      if (!x.baselined && !x.exempt) x,
  ];
  final page = listed.skip(from).take(limit);
  final next = from + limit;
  final counts = <String, int>{};
  for (final x in listed) {
    counts[x.rule] = (counts[x.rule] ?? 0) + 1;
  }
  final baselined = f.where((x) => x.baselined).length;
  final exempt = f.where((x) => x.exempt).length;
  return [
    if (listed.isEmpty)
      'clean: 0 findings'
    else if (page.isEmpty)
      'nothing from $from',
    ...page.map(_finding),
    if (next < listed.length) 'more: ${listed.length - next} (from: $next)',
    if (counts.isNotEmpty)
      'counts: ${counts.entries.map((e) => '${e.key}=${e.value}').join(', ')}',
    if (baselined + exempt > 0) 'baselined: $baselined, exempt: $exempt',
  ].join('\n');
}

String _finding(Finding f) {
  // The code guard warns on `classes`, it never fails on it.
  final warning = f.rule == 'classes' ? 'warning: ' : '';
  final fix = f.rule == 'set-state'
      ? '  fix=manual (skill flutter-setstate-to-riverpod)'
      : '';
  return '[${f.rule}] ${f.path}:${f.line} $warning${f.message}$fix';
}

/// A header, then each feature with one line per file that declares providers.
String formatMap(ProjectMap m) {
  final kind = m.kind == ProjectKind.starterKit
      ? 'starter-kit app'
      : 'plain project';
  return [
    '$kind "${m.name}"  features=${m.features.length}  files=${m.fileCount}',
    for (final f in m.features) ...[
      [
        f.name,
        if (f.layers.isNotEmpty) 'layers=${_inLayerOrder(f.layers).join(',')}',
        if (f.screens.isNotEmpty) 'screens=${f.screens.join(',')}',
        'providers=${f.providers.length}',
        if (f.routes.isNotEmpty) 'routes=${f.routes.join(',')}',
      ].join('  '),
      ..._providers(f.providers, 'lib/features/${f.name}/'),
    ],
    if (m.otherProviders.isNotEmpty) ...[
      'other providers=${m.otherProviders.length}',
      ..._providers(m.otherProviders, ''),
    ],
    if (m.otherScreens.isNotEmpty) 'other screens=${m.otherScreens.join(',')}',
    if (m.otherRoutes.isNotEmpty) 'other routes=${m.otherRoutes.join(',')}',
    if (m.unlistedRoutes > 0)
      '+${m.unlistedRoutes} routes with a computed path, not listed',
    if (m.longFiles.isNotEmpty)
      'over 300 lines: '
          '${m.longFiles.map((f) => '${f.path} (${f.lines})').join(', ')}',
    if (m.brokenFiles.isNotEmpty) '$_broken: ${m.brokenFiles.join(', ')}',
  ].expand(_wrap).join('\n');
}

/// Breaks a long line after a comma; what follows is indented under it.
Iterable<String> _wrap(String line) sync* {
  var rest = line;
  while (rest.length > _width) {
    var cut = rest.lastIndexOf(',', _width - 1);
    if (cut < 0) cut = rest.indexOf(',', _width);
    if (cut < 0) break;
    yield rest.substring(0, cut + 1);
    rest = '    ${rest.substring(cut + 1).trimLeft()}';
  }
  yield rest;
}

/// Inside out; a folder that is no known layer comes after them.
List<String> _inLayerOrder(List<String> layers) => [
  ..._layerOrder.where(layers.contains),
  ...layers.where((l) => !_layerOrder.contains(l)),
];

Iterable<String> _providers(List<ProviderInfo> providers, String prefix) {
  final byFile = <String, List<String>>{};
  for (final p in providers) {
    (byFile[p.path.substring(prefix.length)] ??= []).add('${p.name} ${p.type}');
  }
  return [for (final e in byFile.entries) '  ${e.key}: ${e.value.join(', ')}'];
}

/// At most [limit] lines of matches and their users from line [from], one line
/// per using file. A page that starts among a match's users names it again.
String formatMatches(
  List<Match> m, {
  int limit = 50,
  int from = 0,
  bool usages = false,
  Iterable<String> broken = const [],
}) {
  // Each line with the header of the match it belongs to.
  final lines = <(String, String)>[];
  for (final x in m) {
    final header =
        '${x.kind == QueryKind.klass ? 'class' : x.kind.name} ${x.name} '
        '${x.path}:${x.line}${usages ? '  used=${x.usedAt.length}' : ''}';
    lines.add((header, header));
    if (usages) {
      lines.addAll([for (final use in _uses(x.usedAt)) (use, header)]);
    }
  }
  final page = lines.skip(from).take(limit);
  final next = from + limit;
  return [
    if (m.isEmpty) 'no matches' else if (page.isEmpty) 'nothing from $from',
    if (page.firstOrNull case (final line, final header)? when line != header)
      '$header (continued)',
    for (final (line, _) in page) line,
    if (next < lines.length) 'more: ${lines.length - next} lines (from: $next)',
    if (broken.isNotEmpty)
      '$_broken, searched only partly: ${broken.join(', ')}',
  ].join('\n');
}

/// `path:line` references as `path:line,line`.
Iterable<String> _uses(List<String> usedAt) {
  final byFile = <String, List<String>>{};
  for (final use in usedAt) {
    final colon = use.lastIndexOf(':');
    (byFile[use.substring(0, colon)] ??= []).add(use.substring(colon + 1));
  }
  return [for (final e in byFile.entries) '  ${e.key}:${e.value.join(',')}'];
}
