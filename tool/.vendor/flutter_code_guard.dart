// flutter_code_guard: the owner's Flutter rules as one dependency-free CLI.
// Usage: dart run flutter_code_guard.dart [options]   (see SKILL.md)
import 'dart:convert';
import 'dart:io';

const allRules = ['lines', 'widget-method', 'set-state', 'classes', 'duplicates'];
const baselineName = '.flutter_code_guard_baseline.json';
const ignoreName = '.flutter_code_guard_ignore';

Future<void> main(List<String> args) async {
  exitCode = await guardMain(args, stdout);
}

class Opts {
  String root = '.';
  bool changed = false, writeBaseline = false, all = false, quiet = false;
  List<String> files = [];
  Set<String> rules = {...allRules};
  int maxLines = 400, dupWindow = 8;
}

class Finding {
  Finding(this.sev, this.rule, this.path, this.line, this.msg);
  final String sev; // fail | warn | info
  final String rule, path, msg;
  final int line;
}

class Scanned {
  Scanned(this.code, this.blank);
  final List<String> code; // comments removed, strings kept
  final List<String> blank; // comments removed, string contents blanked
}

class FileData {
  FileData(this.rel, this.lineCount, this.scanned);
  final String rel;
  final int lineCount;
  final Scanned scanned;
  final widgetMethods = <(int, String)>[];
  final setStates = <int>[];
  final classes = <(int, String)>[];
  final dupLines = <int>[]; // 1-based line numbers of kept lines
  final dupHashes = <int>[];
}

bool _isWord(String c) => RegExp(r'\w').hasMatch(c);

/// Strips comments and string contents. ponytail: regex-grade scanner, not a
/// parser; known limits are listed in SKILL.md.
Scanned scan(String src) {
  final code = <String>[], blank = <String>[];
  var c = StringBuffer(), b = StringBuffer();
  void nl() {
    code.add(c.toString());
    blank.add(b.toString());
    c = StringBuffer();
    b = StringBuffer();
  }

  final n = src.length;
  var i = 0, block = 0, interp = 0;
  String? q;
  var triple = false, raw = false;
  while (i < n) {
    final ch = src[i];
    if (ch == '\r') {
      i++;
      continue;
    }
    if (block > 0) {
      if (src.startsWith('*/', i)) {
        block--;
        i += 2;
      } else if (src.startsWith('/*', i)) {
        block++;
        i += 2;
      } else {
        if (ch == '\n') nl();
        i++;
      }
      continue;
    }
    if (q == null) {
      if (src.startsWith('//', i)) {
        while (i < n && src[i] != '\n') {
          i++;
        }
      } else if (src.startsWith('/*', i)) {
        block = 1;
        i += 2;
      } else if (ch == "'" || ch == '"') {
        q = ch;
        raw = i > 0 && src[i - 1] == 'r' && (i < 2 || !_isWord(src[i - 2]));
        triple = src.startsWith(ch * 3, i);
        final k = triple ? 3 : 1;
        c.write(ch * k);
        b.write(ch * k);
        i += k;
      } else {
        if (ch == '\n') {
          nl();
        } else {
          c.write(ch);
          b.write(ch);
        }
        i++;
      }
      continue;
    }
    // inside a string
    if (interp > 0) {
      if (ch == '\n') {
        nl();
      } else if (ch == "'" || ch == '"') {
        c.write(ch);
        i++;
        while (i < n && src[i] != ch && src[i] != '\n') {
          if (src[i] == '\\' && i + 1 < n) c.write(src[i++]);
          c.write(src[i++]);
        }
        if (i < n && src[i] == ch) c.write(src[i++]);
        continue;
      } else {
        if (ch == '{') interp++;
        if (ch == '}') interp--;
        c.write(ch);
      }
      i++;
      continue;
    }
    if (ch == '\n') {
      nl();
      if (!triple) q = null;
      i++;
    } else if (!raw && ch == '\\' && i + 1 < n) {
      c.write(ch);
      if (src[i + 1] == '\n') {
        nl();
      } else {
        c.write(src[i + 1]);
      }
      i += 2;
    } else if (!raw && src.startsWith(r'${', i)) {
      c.write(r'${');
      interp = 1;
      i += 2;
    } else if (triple ? src.startsWith(q * 3, i) : ch == q) {
      final k = triple ? 3 : 1;
      c.write(q * k);
      b.write(q * k);
      i += k;
      q = null;
    } else {
      c.write(ch);
      i++;
    }
  }
  nl();
  return Scanned(code, blank);
}

int fnv(String s, [int h = 0xcbf29ce484222325]) {
  for (final u in s.codeUnits) {
    h = (h ^ u) * 0x100000001b3;
  }
  return h;
}

final _widgetDecl = RegExp(
    r'^[ \t]*(?:@\w+(?:\([^)]*\))?[ \t]+)*(?:static[ \t]+)?'
    r'(?:Widget\??|PreferredSizeWidget|List<Widget>|Iterable<Widget>)[ \t]+'
    r'(get[ \t]+)?([A-Za-z_]\w*)[ \t]*(<[^>(]*>)?',
    multiLine: true);
const _allowedWidgetNames = {'build', 'buildTransitions', 'Function'};
final _classDecl = RegExp(
    r'^(?:(?:abstract|sealed|base|final|interface|mixin)\s+)*class\s+([A-Za-z]\w*)');
final _setState = RegExp(r'(?<![\w.$])setState\s*\(');
final _trivial = RegExp(r'^[\s)\]}(\[{,;:>]*$');
// boilerplate that is not worth extracting: field declarations, `this.x,` params, `super.key`
final _boiler = RegExp(r'^((@\w+ )?(static )?(late )?(final|const) [\w<>?,. ]+ \w+;|(required )?(this|super)\.\w+,?|const \w+\(\{?.*\}?\);)$');

void _findWidgetMethods(FileData f) {
  final text = f.scanned.blank.join('\n');
  final starts = <int>[0];
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) == 10) starts.add(i + 1);
  }
  int lineOf(int off) {
    var lo = 0, hi = starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (starts[mid] <= off) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo + 1;
  }

  for (final m in _widgetDecl.allMatches(text)) {
    final name = m.group(2)!;
    if (_allowedWidgetNames.contains(name)) continue;
    // A framework override cannot change its signature: skip it.
    if (m.group(0)!.contains('@override') ||
        text.substring(0, m.start).trimRight().endsWith('@override')) {
      continue;
    }
    var p = m.end;
    while (p < text.length && text[p].trim().isEmpty) {
      p++;
    }
    if (m.group(1) == null) {
      if (p >= text.length || text[p] != '(') continue;
      var depth = 0;
      for (; p < text.length; p++) {
        if (text[p] == '(') depth++;
        if (text[p] == ')' && --depth == 0) {
          p++;
          break;
        }
      }
      while (p < text.length && text[p].trim().isEmpty) {
        p++;
      }
    }
    final rest = text.substring(p, p + 8 > text.length ? text.length : p + 8);
    if (rest.startsWith('{') || rest.startsWith('=>') || rest.startsWith('async')) {
      f.widgetMethods.add((lineOf(m.start + m.group(0)!.indexOf(RegExp(r'\S'))), name));
    }
  }
}

FileData analyse(String rel, String src) {
  final sc = scan(src);
  var lc = src.split('\n').length;
  if (src.endsWith('\n')) lc--;
  final f = FileData(rel, lc, sc);
  _findWidgetMethods(f);
  for (var i = 0; i < sc.blank.length; i++) {
    final l = sc.blank[i];
    for (final _ in _setState.allMatches(l)) {
      f.setStates.add(i + 1);
    }
    final cm = _classDecl.firstMatch(l);
    if (cm != null && !cm.group(1)!.startsWith('_')) f.classes.add((i + 1, cm.group(1)!));
    final t = sc.code[i].trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty || _trivial.hasMatch(t) || t.length < 12 || _boiler.hasMatch(t)) continue;
    if (RegExp(r'^(import|export|part)\b').hasMatch(t) || t.startsWith('@')) continue;
    f.dupLines.add(i + 1);
    f.dupHashes.add(fnv(t));
  }
  return f;
}

class DupGroup {
  DupGroup(this.id, this.length, this.locs);
  final String id;
  final int length; // lines spanned in the first location
  final List<(String, int)> locs; // path, start line
}

List<DupGroup> findDuplicates(List<FileData> files, int n) {
  final windows = <List<int>>[]; // per file: window hash per start index
  final index = <int, List<(int, int)>>{};
  for (var fi = 0; fi < files.length; fi++) {
    final h = files[fi].dupHashes;
    final w = <int>[];
    for (var i = 0; i + n <= h.length; i++) {
      var x = 0xcbf29ce484222325;
      for (var k = 0; k < n; k++) {
        x = (x ^ h[i + k]) * 0x100000001b3;
      }
      w.add(x);
      (index[x] ??= []).add((fi, i));
    }
    windows.add(w);
  }
  // keep only non-overlapping occurrences; a hash is duplicated if 2+ remain
  final kept = <int, List<(int, int)>>{};
  index.forEach((hash, occ) {
    if (occ.length < 2) return;
    final out = <(int, int)>[];
    for (final o in occ) {
      if (out.isNotEmpty && out.last.$1 == o.$1 && o.$2 - out.last.$2 < n) continue;
      out.add(o);
    }
    if (out.length >= 2) kept[hash] = out;
  });
  bool isDup(int fi, int i) =>
      i >= 0 &&
      i < windows[fi].length &&
      (kept[windows[fi][i]]?.any((o) => o.$1 == fi && o.$2 == i) ?? false);
  final seen = <int>{};
  final groups = <DupGroup>[];
  for (var fi = 0; fi < files.length; fi++) {
    for (var i = 0; i < windows[fi].length; i++) {
      if (!isDup(fi, i) || isDup(fi, i - 1)) continue;
      final hash = windows[fi][i];
      if (!seen.add(hash)) continue;
      var j = i;
      while (isDup(fi, j + 1)) {
        j++;
      }
      final span = j - i + n; // kept lines in the run
      final locs = [
        for (final o in kept[hash]!) (files[o.$1].rel, files[o.$1].dupLines[o.$2])
      ];
      final endLine = files[fi].dupLines[j + n - 1];
      groups.add(DupGroup((hash >>> 24).toRadixString(16).padLeft(10, '0').substring(0, 10),
          span > 0 ? endLine - files[fi].dupLines[i] + 1 : n, locs));
    }
  }
  return groups;
}

// --- scope ------------------------------------------------------------------

RegExp globToRe(String g) {
  var p = g.trim();
  final anchored = p.startsWith('/');
  if (anchored) p = p.substring(1);
  if (p.endsWith('/')) p = p.substring(0, p.length - 1);
  final sb = StringBuffer(anchored || p.contains('/') ? '^' : r'(^|.*/)');
  for (var i = 0; i < p.length; i++) {
    if (p.startsWith('**/', i)) {
      sb.write('(.*/)?');
      i += 2;
    } else if (p.startsWith('**', i)) {
      sb.write('.*');
      i++;
    } else if (p[i] == '*') {
      sb.write('[^/]*');
    } else if (p[i] == '?') {
      sb.write('[^/]');
    } else {
      sb.write(RegExp.escape(p[i]));
    }
  }
  sb.write(r'(/.*)?$');
  return RegExp(sb.toString());
}

bool pathSkipped(String rel) {
  final segs = rel.split('/');
  if (segs.contains('.dart_tool') || segs.contains('build')) return true;
  final base = segs.last;
  return RegExp(r'\.(g|freezed|gr|mocks|config)\.dart$').hasMatch(base) ||
      RegExp(r'^app_localizations.*\.dart$').hasMatch(base);
}

bool headerGenerated(String src) {
  final head = src.split('\n').take(5).join('\n');
  return head.contains('GENERATED CODE') ||
      head.contains('DO NOT EDIT') ||
      head.contains('// coverage:ignore-file');
}

List<String> libDirs(String root) {
  final dirs = <String>{'$root/lib'};
  for (final g in ['packages', 'apps']) {
    final d = Directory('$root/$g');
    if (d.existsSync()) {
      for (final e in d.listSync().whereType<Directory>()) {
        dirs.add('${e.path}/lib');
      }
    }
  }
  final pub = File('$root/pubspec.yaml');
  if (pub.existsSync()) {
    var inWs = false;
    for (final l in pub.readAsLinesSync()) {
      if (RegExp(r'^workspace:\s*$').hasMatch(l)) {
        inWs = true;
      } else if (inWs) {
        final m = RegExp(r'^\s+-\s+([^\s#]+)').firstMatch(l);
        if (m != null) {
          dirs.add('$root/${m.group(1)}/lib');
        } else if (RegExp(r'^\S').hasMatch(l)) {
          inWs = false;
        }
      }
    }
  }
  return dirs.where((d) => Directory(d).existsSync()).toList()..sort();
}

String _rel(String root, String p) => p.startsWith('$root/') ? p.substring(root.length + 1) : p;

List<String> collectScope(String root) {
  final ignores = <RegExp>[];
  final ig = File('$root/$ignoreName');
  if (ig.existsSync()) {
    for (final l in ig.readAsLinesSync()) {
      if (l.trim().isNotEmpty && !l.trim().startsWith('#')) ignores.add(globToRe(l));
    }
  }
  final out = <String>{};
  for (final d in libDirs(root)) {
    for (final e in Directory(d).listSync(recursive: true, followLinks: false)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      final rel = _rel(root, e.path);
      if (pathSkipped(rel) || ignores.any((r) => r.hasMatch(rel))) continue;
      out.add(rel);
    }
  }
  return out.toList()..sort();
}

// --- baseline ----------------------------------------------------------------

class Baseline {
  Baseline(this.files, this.dups);
  final Map<String, Map<String, dynamic>> files;
  final Set<String> dups;
}

Baseline? loadBaseline(String root) {
  final f = File('$root/$baselineName');
  if (!f.existsSync()) return null;
  final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  return Baseline(
    {for (final e in (j['files'] as Map<String, dynamic>).entries) e.key: e.value as Map<String, dynamic>},
    {...(j['duplicates'] as List).cast<String>()},
  );
}

// --- main --------------------------------------------------------------------

const usage = 'usage: flutter_code_guard.dart [--root DIR] [--changed] [--files a.dart ...] '
    '[--rules ${'lines,widget-method,set-state,classes,duplicates'}] [--max-lines 400] '
    '[--dup-window 6] [--write-baseline] [--all] [--quiet]';

Opts? parseArgs(List<String> a) {
  final o = Opts();
  for (var i = 0; i < a.length; i++) {
    switch (a[i]) {
      case '--root':
        o.root = a[++i];
      case '--changed':
        o.changed = true;
      case '--write-baseline':
        o.writeBaseline = true;
      case '--all':
        o.all = true;
      case '--quiet':
        o.quiet = true;
      case '--max-lines':
        o.maxLines = int.parse(a[++i]);
      case '--dup-window':
        o.dupWindow = int.parse(a[++i]);
      case '--rules':
        o.rules = a[++i].split(',').toSet();
        if (!o.rules.every(allRules.contains)) return null;
      case '--files':
        while (i + 1 < a.length && !a[i + 1].startsWith('--')) {
          o.files.add(a[++i]);
        }
      default:
        return null;
    }
  }
  return o;
}

String _real(String p) {
  try {
    return (FileSystemEntity.isDirectorySync(p) ? Directory(p) : File(p)).resolveSymbolicLinksSync();
  } catch (_) {
    return File(p).absolute.path;
  }
}

Future<int> guardMain(List<String> args, StringSink out) async {
  final o = parseArgs(args);
  if (o == null) {
    out.writeln(usage);
    return 2;
  }
  final root = _real(o.root);
  final scope = collectScope(root);
  var selected = scope;
  if (o.files.isNotEmpty) {
    final want = {for (final f in o.files) _rel(root, _real(f))};
    selected = scope.where(want.contains).toList();
  } else if (o.changed) {
    final names = <String>{};
    for (final a in [
      ['diff', '--name-only', '--relative', 'HEAD'],
      ['ls-files', '--others', '--exclude-standard']
    ]) {
      final r = Process.runSync('git', a, workingDirectory: root);
      if (r.exitCode == 0) names.addAll(LineSplitter.split(r.stdout as String));
    }
    selected = scope.where(names.contains).toList();
  }
  final base = o.all || o.writeBaseline ? null : loadBaseline(root);
  final needDup = o.rules.contains('duplicates');
  final analysed = <String, FileData?>{};
  FileData? get(String rel) => analysed.putIfAbsent(rel, () {
        final src = File('$root/$rel').readAsStringSync();
        return headerGenerated(src) ? null : analyse(rel, src);
      });
  final toRead = (needDup || o.writeBaseline) ? scope : selected;
  for (final r in toRead) {
    get(r);
  }
  final sel = [for (final r in selected) if (get(r) != null) get(r)!];
  final findings = <Finding>[];

  void countRule(String rule, FileData f, List<(int, String)> hits) {
    if (!o.rules.contains(rule) || hits.isEmpty) return;
    final b = base?.files[f.rel]?[rule] as int?;
    final worse = base == null || hits.length > (b ?? 0);
    for (final h in hits) {
      findings.add(Finding(
          worse ? 'fail' : 'info',
          rule,
          f.rel,
          h.$1,
          worse
              ? '${h.$2}${base != null ? ' (${hits.length} found, baseline ${b ?? 0})' : ''}'
              : '${h.$2} (baselined)'));
    }
  }

  for (final f in sel) {
    if (o.rules.contains('lines') && f.lineCount > o.maxLines) {
      final b = base?.files[f.rel]?['lines'] as int?;
      final worse = b == null || f.lineCount > b;
      findings.add(Finding(
          worse ? 'fail' : 'info',
          'lines',
          f.rel,
          1,
          b == null
              ? '${f.lineCount} lines (max ${o.maxLines}): split by responsibility'
              : worse
                  ? '${f.lineCount} lines, grew from baseline $b (max ${o.maxLines})'
                  : '${f.lineCount} lines (baseline $b, max ${o.maxLines}) (baselined)'));
    }
    countRule('widget-method', f, [for (final w in f.widgetMethods) (w.$1, 'widget-returning method/function `${w.$2}`: extract a widget class')]);
    countRule('set-state', f, [for (final l in f.setStates) (l, 'setState: move state to Riverpod')]);
    if (o.rules.contains('classes') && f.classes.length > 3) {
      findings.add(Finding('warn', 'classes', f.rel, f.classes[3].$1,
          '${f.classes.length} public top-level classes (${f.classes.map((c) => c.$2).join(', ')}): one responsibility per file'));
    }
  }
  final dupGroups = needDup ? findDuplicates([for (final r in scope) if (get(r) != null) get(r)!], o.dupWindow) : <DupGroup>[];

  if (o.writeBaseline) {
    final files = <String, Map<String, int>>{};
    for (final r in scope) {
      final f = get(r);
      if (f == null) continue;
      final m = <String, int>{
        if (f.lineCount > o.maxLines) 'lines': f.lineCount,
        if (f.widgetMethods.isNotEmpty) 'widget-method': f.widgetMethods.length,
        if (f.setStates.isNotEmpty) 'set-state': f.setStates.length,
      };
      if (m.isNotEmpty) files[r] = m;
    }
    final ids = dupGroups.map((g) => g.id).toList()..sort();
    File('$root/$baselineName').writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
      'version': 1,
      'maxLines': o.maxLines,
      'dupWindow': o.dupWindow,
      'files': files,
      'duplicates': ids,
    }) + '\n');
    out.writeln('flutter_code_guard: baseline written: ${files.length} files, ${ids.length} duplicate groups -> $root/$baselineName');
    return 0;
  }

  final selSet = {for (final f in sel) f.rel};
  for (final g in dupGroups) {
    if (!g.locs.any((l) => selSet.contains(l.$1))) continue;
    final known = base?.dups.contains(g.id) ?? false;
    final first = g.locs.first;
    findings.add(Finding(known ? 'info' : 'fail', 'duplicates', first.$1, first.$2,
        '${g.length}-line block [${g.id}]${known ? ' (baselined)' : ''} also at: ${g.locs.skip(1).map((l) => '${l.$1}:${l.$2}').join(', ')}'));
  }
  findings.sort((a, b) => a.path != b.path ? a.path.compareTo(b.path) : a.line.compareTo(b.line));
  var fails = 0, warns = 0;
  for (final f in findings) {
    if (f.sev == 'fail') fails++;
    if (f.sev == 'warn') warns++;
    if (o.quiet && f.sev != 'fail') continue;
    out.writeln('[${f.rule}] ${f.path}:${f.line} ${f.msg.trim()}');
  }
  out.writeln('flutter_code_guard: $fails failures, $warns warnings, ${sel.length} files (baseline: ${base != null ? 'on' : 'off'})');
  return fails > 0 ? 1 : 0;
}
