// Free AI · Code — агент-кодер в стиле Claude Code / Qwen Code.
// Самостоятельный файл: свои импорты, символы остального приложения не использует.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:file_selector/file_selector.dart';

const _bg0 = Color(0xFF04070B), _bg1 = Color(0xFF0A1118);
const _surf = Color(0xFF0D1620), _line = Color(0xFF1D2E3A);
const _ink = Color(0xFFE6F4EC), _dim = Color(0xFF8FA99B), _faint = Color(0xFF5A7266);
const _ph = Color(0xFF2BE58A), _cy = Color(0xFF39C6FF), _am = Color(0xFFFFB454);
const _mg = Color(0xFFFF6ACD), _rd = Color(0xFFFF5C57), _bl = Color(0xFF6EA8FF);

TextStyle _mono(double s, {Color c = _ink, FontWeight w = FontWeight.w400}) =>
    TextStyle(fontFamily: 'monospace', fontSize: s, color: c, fontWeight: w, height: 1.45);
TextStyle _sans(double s, {Color c = _ink, FontWeight w = FontWeight.w400}) =>
    TextStyle(fontSize: s, color: c, fontWeight: w, height: 1.5);

class _PDef {
  final String id, name, base, hint, defModel;
  const _PDef(this.id, this.name, this.base, this.hint, this.defModel);
}

const _pdefs = [
  _PDef('gemini', 'Google Gemini', 'https://generativelanguage.googleapis.com/v1beta', 'AIza…', 'gemini-2.5-flash'),
  _PDef('groq', 'Groq', 'https://api.groq.com/openai/v1', 'gsk_…', 'llama-3.3-70b-versatile'),
  _PDef('openrouter', 'OpenRouter', 'https://openrouter.ai/api/v1', 'sk-or-…', 'meta-llama/llama-3.3-70b-instruct:free'),
  _PDef('cerebras', 'Cerebras', 'https://api.cerebras.ai/v1', 'csk-…', 'llama-3.3-70b'),
  _PDef('mistral', 'Mistral', 'https://api.mistral.ai/v1', 'ключ 32 символа', 'mistral-small-latest'),
  _PDef('custom', 'Свой API', '', 'OpenAI-формат', 'gpt-4o-mini'),
];

class _Act {
  String kind, path, content, search, replace, state, note;
  _Act({this.kind = 'file', this.path = '', this.content = '', this.search = '', this.replace = '', this.state = 'pending', this.note = ''});
  Map<String, dynamic> toJson() => {'k': kind, 'p': path, 'c': content, 's': search, 'r': replace, 'st': state, 'n': note};
  static _Act fromJson(Map j) => _Act(kind: j['k'] ?? 'file', path: j['p'] ?? '', content: j['c'] ?? '', search: j['s'] ?? '', replace: j['r'] ?? '', state: j['st'] ?? 'pending', note: j['n'] ?? '');
}

class _Turn {
  String role, text, status, model, note, req;
  List<_Act> acts;
  int ms, step;
  _Turn({this.role = 'user', this.text = '', this.status = 'done', this.model = '', this.note = '', this.req = '', List<_Act>? acts, this.ms = 0, this.step = 1}) : acts = acts ?? [];
  Map<String, dynamic> toJson() => {'ro': role, 't': text, 'st': status, 'm': model, 'n': note, 'q': req, 'a': acts.map((a) => a.toJson()).toList(), 'ms': ms, 's': step};
  static _Turn fromJson(Map j) => _Turn(role: j['ro'] ?? 'user', text: j['t'] ?? '', status: j['st'] ?? 'done', model: j['m'] ?? '', note: j['n'] ?? '', req: j['q'] ?? '', acts: ((j['a'] ?? []) as List).map((a) => _Act.fromJson(a)).toList(), ms: (j['ms'] ?? 0) is int ? j['ms'] : 0, step: (j['s'] ?? 1) is int ? j['s'] : 1);
}

class _Proj {
  String id, name;
  Map<String, String> files;
  List<_Turn> turns;
  int created;
  _Proj({required this.id, required this.name, Map<String, String>? files, List<_Turn>? turns, int? created})
      : files = files ?? {}, turns = turns ?? [], created = created ?? DateTime.now().millisecondsSinceEpoch;
  Map<String, dynamic> toJson() => {'id': id, 'n': name, 'f': files, 't': turns.map((t) => t.toJson()).toList(), 'c': created};
  static _Proj fromJson(Map j) => _Proj(id: j['id'] ?? '', name: j['n'] ?? 'Проект', files: Map<String, String>.from(j['f'] ?? {}), turns: ((j['t'] ?? []) as List).map((t) => _Turn.fromJson(t)).toList(), created: j['c'] ?? 0);
}

class _Seg {
  final String type, text, path;
  final _Act? act;
  final int lines;
  _Seg(this.type, {this.text = '', this.path = '', this.act, this.lines = 0});
}

class CodeScreen extends StatefulWidget {
  const CodeScreen({super.key});
  @override
  State<CodeScreen> createState() => _CodeState();
}

class _CodeState extends State<CodeScreen> with TickerProviderStateMixin {
  SharedPreferences? _prefs;
  bool _ready = false, _busy = false, _stopFlag = false, _auto = true, _follow = true;
  int _tab = 0, _steps = 3, _fs = 13;
  bool _wrap = false, _sortSize = false;
  String _prov = 'gemini', _fileQuery = '';
  Map<String, String> _keys = {}, _models = {}, _bases = {};
  List<_Proj> _projects = [];
  _Proj? _cur;
  http.Client? _client;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _fileSearch = TextEditingController();
  late final AnimationController _blink;
  final _rng = math.Random();

  @override
  void initState() {
    super.initState();
    _blink = AnimationController(vsync: this, duration: const Duration(milliseconds: 530))..repeat(reverse: true);
    _load();
  }

  @override
  void dispose() {
    _blink.dispose(); _input.dispose(); _scroll.dispose(); _fileSearch.dispose();
    try { _client?.close(); } catch (_) {}
    super.dispose();
  }

  String _id() => DateTime.now().millisecondsSinceEpoch.toRadixString(36) + _rng.nextInt(1296).toRadixString(36);

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    _prefs = p;
    try { _keys = Map<String, String>.from(jsonDecode(p.getString('code.keys') ?? '{}')); } catch (_) {}
    try { _models = Map<String, String>.from(jsonDecode(p.getString('code.models') ?? '{}')); } catch (_) {}
    try { _bases = Map<String, String>.from(jsonDecode(p.getString('code.bases') ?? '{}')); } catch (_) {}
    _prov = p.getString('code.prov') ?? 'gemini';
    _auto = p.getBool('code.auto') ?? true;
    _steps = p.getInt('code.steps') ?? 3;
    _fs = p.getInt('code.fs') ?? 13;
    final raw = p.getString('code.projects');
    if (raw != null) {
      try { _projects = ((jsonDecode(raw)) as List).map((j) => _Proj.fromJson(j)).toList(); } catch (_) {}
    }
    if (_projects.isEmpty) { _projects.add(_seed()); }
    final curId = p.getString('code.cur');
    _cur = _projects.firstWhere((x) => x.id == curId, orElse: () => _projects.first);
    if (_keys.isEmpty) { final found = _scanAppKeys(p); if (found.isNotEmpty) { _keys.addAll(found); _saveKeys(); } }
    if (!mounted) return;
    setState(() => _ready = true);
  }

  Map<String, String> _scanAppKeys(SharedPreferences p) {
    final out = <String, String>{};
    void scan(dynamic v) {
      if (v is! String) return;
      if (v.startsWith('{')) { try { final m = jsonDecode(v); if (m is Map) m.values.forEach(scan); } catch (_) {} return; }
      String? id;
      if (v.startsWith('AIza') && v.length > 30) id = 'gemini';
      else if (v.startsWith('gsk_')) id = 'groq';
      else if (v.startsWith('sk-or-')) id = 'openrouter';
      else if (v.startsWith('csk-')) id = 'cerebras';
      if (id != null && !out.containsKey(id)) out[id] = v;
    }
    for (final k in p.getKeys()) { if (!k.startsWith('code.')) scan(p.get(k)); }
    return out;
  }

  Future<void> _save() async {
    final p = _prefs; if (p == null) return;
    await p.setString('code.projects', jsonEncode(_projects.map((x) => x.toJson()).toList()));
    await p.setString('code.cur', _cur?.id ?? '');
  }

  Future<void> _saveKeys() async {
    final p = _prefs; if (p == null) return;
    await p.setString('code.keys', jsonEncode(_keys));
    await p.setString('code.models', jsonEncode(_models));
    await p.setString('code.bases', jsonEncode(_bases));
    await p.setString('code.prov', _prov);
  }

  _PDef get _def => _pdefs.firstWhere((d) => d.id == _prov, orElse: () => _pdefs.first);
  String get _model => _models[_prov] ?? _def.defModel;
  String get _base => _prov == 'custom' ? (_bases['custom'] ?? '') : _def.base;
  String get _key => _keys[_prov] ?? '';

  void _toast(String s, {String? action, VoidCallback? onAction, Color c = _surf}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      backgroundColor: c, behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: _line)),
      content: Text(s, style: _sans(13)),
      action: action != null ? SnackBarAction(label: action, textColor: _ph, onPressed: onAction ?? () {}) : null,
    ));
  }

  // ---------- агент ----------

  String _tree(_Proj p) => p.files.isEmpty ? '(пусто)' : (p.files.keys.toList()..sort()).map((f) => '$f (${p.files[f]!.length} симв.)').join('\n');

  String _system(_Proj p) {
    final buf = StringBuffer();
    buf.writeln('Ты — агент-кодер в стиле Claude Code. Работаешь в проекте «${p.name}» внутри мобильного приложения. Отвечай по-русски, кратко и по делу.');
    buf.writeln('Действия выполняй ТОЛЬКО специальными блоками (вне блоков — обычные пояснения):');
    buf.writeln('```file:путь/имя\nполное содержимое файла\n``` — создать или полностью перезаписать файл.');
    buf.writeln('```edit:путь/имя\n<<<<<<< SEARCH\nточный фрагмент как в файле\n=======\nновый фрагмент\n>>>>>>> REPLACE\n``` — точечная правка (SEARCH должен совпадать символ в символ, можно несколько таких секций в одном блоке).');
    buf.writeln('```delete:путь/имя\n``` — удалить файл.');
    buf.writeln('Правила: внутри содержимого файлов НЕ используй тройные обратные кавычки (для markdown бери ~~~). Пути относительные, без ../. За один шаг можно сделать несколько файлов. Сначала думай, потом пиши файлы.');
    buf.writeln('Когда задача полностью решена — напиши ГОТОВО и 1-2 предложения итога. Система применяет блоки сама и присылает результат; если были ошибки — исправь их.');
    buf.writeln('\nТекущие файлы проекта:\n${_tree(p)}');
    var budget = 20000;
    for (final f in p.files.keys.toList()..sort()) {
      final c = p.files[f]!;
      if (budget <= 0) { buf.writeln('\n[остальные файлы скрыты, запроси при необходимости]'); break; }
      final take = c.length > budget ? c.substring(0, budget) + '\n…[обрезано]' : c;
      buf.writeln('\n--- $f ---\n$take');
      budget -= take.length;
    }
    return buf.toString();
  }

  List<Map<String, String>> _msgs(_Proj p, _Turn cur, String lastUser) {
    final out = <Map<String, String>>[{'role': 'system', 'content': _system(p)}];
    final hist = p.turns.where((t) => t != cur && (t.role == 'user' || (t.role == 'agent' && t.text.isNotEmpty))).toList();
    for (final t in hist.skip(math.max(0, hist.length - 8))) {
      out.add({'role': t.role == 'user' ? 'user' : 'assistant', 'content': t.text});
    }
    out.add({'role': 'user', 'content': lastUser});
    return out;
  }

  List<_Seg> _parse(String t, {bool live = false}) {
    final segs = <_Seg>[];
    final re = RegExp(r'```(file|edit|delete):([^\n]+)\n');
    int pos = 0;
    for (final m in re.allMatches(t)) {
      if (m.start < pos) continue;
      if (m.start > pos) { final txt = t.substring(pos, m.start).trim(); if (txt.isNotEmpty) segs.add(_Seg('text', text: txt)); }
      final kind = m.group(1)!, path = m.group(2)!.trim();
      final bodyStart = m.end;
      int close = bodyStart;
      while (true) {
        close = t.indexOf('\n```', close);
        if (close < 0) break;
        final after = close + 4;
        if (after >= t.length || t[after] == '\n' || t[after] == ' ') break;
        close = after;
      }
      if (close < 0) {
        if (live) {
          final partial = t.substring(bodyStart);
          segs.add(_Seg('write', path: path, lines: partial.isEmpty ? 0 : partial.split('\n').length));
        }
        pos = t.length;
        break;
      }
      final body = t.substring(bodyStart, close);
      final a = _Act(kind: kind, path: path, content: body);
      if (kind == 'edit') {
        final ms = RegExp(r'<<<<<<< SEARCH\n([\s\S]*?)\n=======\n([\s\S]*?)\n>>>>>>> REPLACE').firstMatch(body);
        if (ms != null) { a.search = ms.group(1)!; a.replace = ms.group(2)!; }
        else { a.state = 'failed'; a.note = 'не разобраны SEARCH/REPLACE'; }
      }
      segs.add(_Seg('act', act: a));
      pos = close + 4;
    }
    if (pos < t.length) { final txt = t.substring(pos).trim(); if (txt.isNotEmpty) segs.add(_Seg('text', text: txt)); }
    return segs;
  }

  String _applyAct(_Proj p, _Act a) {
    if (a.state == 'failed') return a.note;
    if (a.kind == 'delete') {
      if (!p.files.containsKey(a.path)) { a.state = 'failed'; a.note = 'файла нет'; }
      else { p.files.remove(a.path); a.state = 'applied'; }
    } else if (a.kind == 'edit') {
      final cur = p.files[a.path];
      if (cur == null) { a.state = 'failed'; a.note = 'файла нет'; }
      else if (a.search.isEmpty) { a.state = 'failed'; a.note = 'пустой SEARCH'; }
      else if (!cur.contains(a.search)) { a.state = 'failed'; a.note = 'фрагмент не найден'; }
      else { p.files[a.path] = cur.replaceFirst(a.search, a.replace); a.state = 'applied'; }
    } else {
      p.files[a.path] = a.content; a.state = 'applied';
    }
    return a.note;
  }

  String _feedback(_Proj p, _Turn t) {
    final ok = t.acts.where((a) => a.state == 'applied').map((a) => a.path).toList();
    final bad = t.acts.where((a) => a.state == 'failed').map((a) => '${a.path}: ${a.note}').toList();
    return 'Система: применено: ${ok.isEmpty ? 'ничего' : ok.join(', ')}.${bad.isEmpty ? '' : ' ОШИБКИ: ${bad.join('; ')} — исправь.'}\nДерево проекта:\n${_tree(p)}\nПродолжай. Если всё готово — напиши ГОТОВО и краткий итог.';
  }

  Future<String> _stream(List<Map<String, String>> msgs, void Function(String) onDelta) async {
    final client = http.Client();
    _client = client;
    try {
      Uri uri; Map<String, String> headers; String body;
      if (_prov == 'gemini') {
        uri = Uri.parse('$_base/models/$_model:streamGenerateContent?alt=sse&key=$_key');
        headers = {'Content-Type': 'application/json'};
        final sys = msgs.firstWhere((m) => m['role'] == 'system', orElse: () => {'content': ''})['content'];
        body = jsonEncode({
          'systemInstruction': {'parts': [{'text': sys}]},
          'contents': [for (final m in msgs.where((m) => m['role'] != 'system')) {'role': m['role'] == 'assistant' ? 'model' : 'user', 'parts': [{'text': m['content']}]}],
          'generationConfig': {'temperature': 0.4},
        });
      } else {
        uri = Uri.parse('$_base/chat/completions');
        headers = {'Content-Type': 'application/json', 'Authorization': 'Bearer $_key'};
        body = jsonEncode({'model': _model, 'stream': true, 'temperature': 0.4, 'messages': msgs});
      }
      final req = http.Request('POST', uri)..headers.addAll(headers)..body = body;
      final res = await client.send(req).timeout(const Duration(seconds: 60));
      if (res.statusCode != 200) {
        final t = await res.stream.bytesToString();
        throw 'HTTP ${res.statusCode}: ${t.length > 260 ? t.substring(0, 260) : t}';
      }
      final buf = StringBuffer();
      await for (final line in res.stream.transform(utf8.decoder).transform(const LineSplitter())) {
        if (_stopFlag) break;
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data == '[DONE]') break;
        try {
          final j = jsonDecode(data);
          String d = '';
          if (_prov == 'gemini') {
            final c = j['candidates'];
            if (c is List && c.isNotEmpty) { final parts = c[0]['content']?['parts']; if (parts is List) for (final pp in parts) d += (pp['text'] ?? '') as String; }
          } else {
            final ch = j['choices'];
            if (ch is List && ch.isNotEmpty) d = (ch[0]['delta']?['content'] ?? '') as String;
          }
          if (d.isNotEmpty) { buf.write(d); onDelta(buf.toString()); }
        } catch (_) {}
      }
      return buf.toString();
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
    }
  }

  void _kick() {
    if (!_follow) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _send() async {
    final task = _input.text.trim();
    if (task.isEmpty || _busy || _cur == null) return;
    if (_key.isEmpty || (_prov == 'custom' && _base.isEmpty)) { _toast('Сначала подключи ключ', c: const Color(0xFF3A1D22)); _keysSheet(); return; }
    _input.clear();
    _follow = true; _stopFlag = false;
    final p = _cur!;
    setState(() { p.turns.add(_Turn(role: 'user', text: task)); _busy = true; });
    _kick(); _save();
    await _step(p, task, 1);
    if (!mounted) return;
    setState(() => _busy = false);
    _save();
  }

  Future<void> _step(_Proj p, String lastUser, int step) async {
    final t = _Turn(role: 'agent', status: 'run', model: '$_prov/$_model', req: lastUser, step: step);
    if (!mounted) return;
    setState(() => p.turns.add(t));
    _kick();
    final sw = Stopwatch()..start();
    try {
      final raw = await _stream(_msgs(p, t, lastUser), (s) { if (!mounted) return; setState(() => t.text = s); _kick(); });
      sw.stop();
      t.text = raw; t.ms = sw.elapsedMilliseconds;
      final segs = _parse(raw);
      t.acts = segs.where((s) => s.type == 'act').map((s) => s.act!).toList();
      if (t.acts.isEmpty) { t.status = 'done'; }
      else if (_auto) {
        for (final a in t.acts) _applyAct(p, a);
        t.status = 'done';
        if (!mounted) return;
        setState(() {}); _save(); _kick();
        final failed = t.acts.any((a) => a.state == 'failed');
        if ((failed || !raw.contains('ГОТОВО')) && step < _steps && !_stopFlag) {
          await _step(p, _feedback(p, t), step + 1);
        }
      } else { t.status = 'wait'; }
    } catch (e) {
      sw.stop();
      t.ms = sw.elapsedMilliseconds;
      t.status = _stopFlag ? 'stop' : 'err';
      t.note = _stopFlag ? 'остановлено' : e.toString();
    }
    if (!mounted) return;
    setState(() {}); _save(); _kick();
  }

  void _stop() { _stopFlag = true; try { _client?.close(); } catch (_) {} }

  Future<void> _continue(_Proj p, _Turn t) async {
    if (_busy) return;
    for (final a in t.acts) { if (a.state == 'pending') _applyAct(p, a); }
    t.status = 'done';
    setState(() => _busy = true); _save();
    await _step(p, _feedback(p, t), t.step + 1);
    if (!mounted) return;
    setState(() => _busy = false); _save();
  }

  // ---------- виджеты ленты ----------

  TextSpan _inline(String s, TextStyle base) {
    final spans = <TextSpan>[];
    final re = RegExp(r'`([^`]+)`|\*\*([^*]+)\*\*');
    int i = 0;
    for (final m in re.allMatches(s)) {
      if (m.start > i) spans.add(TextSpan(text: s.substring(i, m.start)));
      if (m.group(1) != null) spans.add(TextSpan(text: m.group(1), style: base.copyWith(fontFamily: 'monospace', color: _am, backgroundColor: _am.withOpacity(.09))));
      else spans.add(TextSpan(text: m.group(2), style: base.copyWith(fontWeight: FontWeight.w700, color: Colors.white)));
      i = m.end;
    }
    if (i < s.length) spans.add(TextSpan(text: s.substring(i)));
    return TextSpan(children: spans, style: base);
  }

  Widget _prose(String s) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: SelectableText.rich(_inline(s, _sans(14, c: _ink.withOpacity(.92)))),
  );

  Color _kindColor(String k) => k == 'file' ? _ph : k == 'edit' ? _am : k == 'delete' ? _rd : _cy;
  String _kindName(String k) => k == 'file' ? 'Write' : k == 'edit' ? 'Edit' : 'Delete';

  Widget _cursor() => FadeTransition(opacity: Tween(begin: .2, end: 1.0).animate(_blink), child: Text('▍', style: _mono(14, c: _ph)));

  Widget _chip(String s, Color c, {IconData? icon}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: c.withOpacity(.12), borderRadius: BorderRadius.circular(20), border: Border.all(color: c.withOpacity(.4))),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      if (icon != null) ...[Icon(icon, size: 11, color: c), const SizedBox(width: 4)],
      Text(s, style: _mono(10.5, c: c, w: FontWeight.w600)),
    ]),
  );

  Widget _actCard(_Proj p, _Act a, {bool live = false, int lines = 0}) {
    final c = _kindColor(a.kind);
    final writing = live;
    final st = writing ? 'run' : a.state;
    final stColor = st == 'applied' ? _ph : st == 'failed' ? _rd : st == 'rejected' ? _faint : st == 'run' ? _cy : _am;
    final stLabel = st == 'applied' ? 'применено' : st == 'failed' ? 'ошибка' : st == 'rejected' ? 'отклонено' : st == 'run' ? 'пишет…' : 'ждёт';
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1), duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic,
      builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 12 * (1 - v)), child: child)),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: _surf, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.withOpacity(st == 'run' ? .65 : .3)),
          boxShadow: st == 'run' ? [BoxShadow(color: c.withOpacity(.18), blurRadius: 18)] : null,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Row(children: [
              Container(width: 9, height: 9, decoration: BoxDecoration(shape: BoxShape.circle, color: c, boxShadow: [BoxShadow(color: c.withOpacity(.7), blurRadius: 7)])),
              const SizedBox(width: 9),
              Expanded(child: Text('${_kindName(a.kind)}(${writing ? a.path : a.path})', style: _mono(12.5, c: _ink, w: FontWeight.w600), overflow: TextOverflow.ellipsis)),
              if (writing) _chip('$lines строк', _cy) else _chip(stLabel, stColor, icon: st == 'applied' ? Icons.check : st == 'failed' ? Icons.error_outline : null),
            ]),
          ),
          if (a.note.isNotEmpty && st == 'failed') Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 10), child: Text(a.note, style: _mono(11, c: _rd))),
          if (!writing && a.kind != 'delete' && (a.content.isNotEmpty || a.search.isNotEmpty)) _ActBody(a: a, fs: (_fs - 1).toDouble()),
          if (!writing && st == 'pending') Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Row(children: [
              _smallBtn('Применить', _ph, () { setState(() { _applyAct(p, a); }); _save(); }),
              const SizedBox(width: 8),
              _smallBtn('Отклонить', _faint, () { setState(() => a.state = 'rejected'); _save(); }),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _smallBtn(String s, Color c, VoidCallback onTap, {bool solid = false}) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(color: solid ? c : c.withOpacity(.12), borderRadius: BorderRadius.circular(10), border: Border.all(color: c.withOpacity(.5))),
      child: Text(s, style: _mono(11.5, c: solid ? _bg0 : c, w: FontWeight.w700)),
    ),
  );

  Widget _turnView(_Proj p, _Turn t, int idx) {
    if (t.role == 'user') {
      return Container(
        margin: const EdgeInsets.only(bottom: 14, top: 6),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: LinearGradient(colors: [_ph.withOpacity(.07), _cy.withOpacity(.05)]),
          border: Border.all(color: _ph.withOpacity(.22)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('❯', style: _mono(14, c: _ph, w: FontWeight.w700)),
          const SizedBox(width: 9),
          Expanded(child: SelectableText(t.text, style: _mono(13.5, c: Colors.white))),
        ]),
      );
    }
    final segs = _parse(t.text, live: t.status == 'run');
    final children = <Widget>[];
    int ai = 0;
    for (final s in segs) {
      if (s.type == 'text') children.add(_prose(s.text));
      else if (s.type == 'write') children.add(_actCard(p, _Act(kind: 'file', path: s.path), live: true, lines: s.lines));
      else {
        final stored = ai < t.acts.length ? t.acts[ai] : s.act!;
        ai++;
        children.add(_actCard(p, stored));
      }
    }
    if (t.status == 'run') children.add(Row(children: [_cursor(), const SizedBox(width: 6), Text('шаг ${t.step}/$_steps · $_model', style: _mono(11, c: _faint))]));
    if (t.status == 'err') children.add(Container(
      margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: _rd.withOpacity(.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: _rd.withOpacity(.4))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Ошибка: ${t.note}', style: _mono(11.5, c: _rd)),
        const SizedBox(height: 8),
        _smallBtn('Повторить', _rd, () { if (_busy) return; setState(() { p.turns.remove(t); _busy = true; }); _stopFlag = false; _step(p, t.req, t.step).then((_) { if (mounted) { setState(() => _busy = false); _save(); } }); }),
      ]),
    ));
    if (t.status == 'stop') children.add(Padding(padding: const EdgeInsets.only(bottom: 10), child: _chip('остановлено', _faint)));
    if (t.status == 'wait') {
      final pending = t.acts.where((a) => a.state == 'pending').length;
      children.add(Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(children: [
        if (pending > 0) _smallBtn('Применить всё ($pending)', _ph, () { setState(() { for (final a in t.acts) { if (a.state == 'pending') _applyAct(p, a); } }); _save(); }, solid: true),
        if (pending == 0) _smallBtn('Продолжить ▶', _cy, () => _continue(p, t), solid: true),
        const SizedBox(width: 8),
        _smallBtn('Завершить', _faint, () { setState(() { for (final a in t.acts) { if (a.state == 'pending') a.state = 'rejected'; } t.status = 'done'; }); _save(); }),
      ])));
    }
    if (t.status == 'done' && t.ms > 0) children.add(Padding(padding: const EdgeInsets.only(bottom: 12), child: Text('✓ шаг ${t.step} · ${(t.ms / 1000).toStringAsFixed(1)} c · ${t.model}', style: _mono(10.5, c: _faint))));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }

  // ---------- вкладка «Агент» ----------

  Widget _agentTab(_Proj p) {
    final items = p.turns;
    return Stack(children: [
      NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n is ScrollUpdateNotification && n.dragDetails != null) _follow = false;
          return false;
        },
        child: Scrollbar(
          controller: _scroll,
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
            itemCount: items.isEmpty ? 1 : items.length,
            itemBuilder: (_, i) {
              if (items.isEmpty) return _emptyAgent();
              return _turnView(p, items[i], i);
            },
          ),
        ),
      ),
      if (!_follow) Positioned(right: 14, bottom: 12, child: GestureDetector(
        onTap: () { setState(() => _follow = true); _kick(); },
        child: Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(shape: BoxShape.circle, color: _surf, border: Border.all(color: _ph.withOpacity(.5)), boxShadow: [BoxShadow(color: _ph.withOpacity(.2), blurRadius: 12)]),
          child: const Icon(Icons.arrow_downward, size: 16, color: _ph),
        ),
      )),
    ]);
  }

  Widget _emptyAgent() {
    final examples = ['Сделай игру «змейка» на HTML в одном файле', 'Парсер погоды на Python с сохранением в JSON', 'Красивая неоновая кнопка на Flutter (виджет)'];
    return Container(
      margin: const EdgeInsets.only(top: 24),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [_surf, _bg1]),
        border: Border.all(color: _ph.withOpacity(.25)),
        boxShadow: [BoxShadow(color: _ph.withOpacity(.07), blurRadius: 30)],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), gradient: const LinearGradient(colors: [_ph, _cy])), child: const Icon(Icons.terminal, size: 18, color: _bg0)),
          const SizedBox(width: 10),
          Text('FREE AI · CODE', style: _mono(15, c: _ph, w: FontWeight.w700)),
        ]),
        const SizedBox(height: 12),
        Text('Агент-кодер как Claude Code: ставишь задачу — он сам пишет и правит файлы проекта, показывает каждое действие и исправляет ошибки.', style: _sans(13.5, c: _dim)),
        const SizedBox(height: 14),
        Text('Попробуй:', style: _mono(11.5, c: _faint)),
        const SizedBox(height: 8),
        for (final e in examples) GestureDetector(
          onTap: () { _input.text = e; setState(() {}); },
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: _bg0.withOpacity(.6), borderRadius: BorderRadius.circular(10), border: Border.all(color: _line)),
            child: Row(children: [Text('❯', style: _mono(12, c: _cy)), const SizedBox(width: 8), Expanded(child: Text(e, style: _mono(12, c: _ink.withOpacity(.85))))]),
          ),
        ),
      ]),
    );
  }

  // ---------- вкладка «Файлы» ----------

  IconData _fileIcon(String path) {
    final e = path.split('.').last.toLowerCase();
    if (e == 'html' || e == 'htm') return Icons.html;
    if (e == 'css') return Icons.css;
    if (e == 'js' || e == 'ts') return Icons.javascript;
    if (e == 'py') return Icons.code;
    if (e == 'dart') return Icons.flutter_dash;
    if (e == 'json') return Icons.data_object;
    if (e == 'md') return Icons.article_outlined;
    return Icons.description_outlined;
  }

  Color _fileColor(String path) {
    final e = path.split('.').last.toLowerCase();
    if (e == 'html' || e == 'htm') return _am;
    if (e == 'css') return _cy;
    if (e == 'js' || e == 'ts') return _mg;
    if (e == 'py') return _bl;
    if (e == 'dart') return _cy;
    if (e == 'json') return _ph;
    return _dim;
  }

  Widget _filesTab(_Proj p) {
    var names = p.files.keys.where((f) => f.toLowerCase().contains(_fileQuery.toLowerCase())).toList();
    names.sort((a, b) => _sortSize ? p.files[b]!.length.compareTo(p.files[a]!.length) : a.compareTo(b));
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
        child: Row(children: [
          Expanded(child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(12), border: Border.all(color: _line)),
            child: Row(children: [
              const Icon(Icons.search, size: 16, color: _faint),
              const SizedBox(width: 8),
              Expanded(child: TextField(controller: _fileSearch, onChanged: (v) => setState(() => _fileQuery = v), style: _mono(12.5), cursorColor: _ph, decoration: InputDecoration(border: InputBorder.none, isDense: true, contentPadding: const EdgeInsets.symmetric(vertical: 10), hintText: 'поиск файла…', hintStyle: _mono(12.5, c: _faint)))),
            ]),
          )),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () => setState(() => _sortSize = !_sortSize),
            child: Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(12), border: Border.all(color: _sortSize ? _cy.withOpacity(.5) : _line)), child: Icon(Icons.sort, size: 16, color: _sortSize ? _cy : _dim)),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () => _newFileDialog(p),
            child: Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), gradient: const LinearGradient(colors: [_ph, _cy])), child: const Icon(Icons.add, size: 16, color: _bg0)),
          ),
        ]),
      ),
      Padding(padding: const EdgeInsets.fromLTRB(16, 2, 16, 6), child: Row(children: [
        Text('${names.length} файлов · ${p.files.values.fold<int>(0, (s, c) => s + c.length)} симв.', style: _mono(10.5, c: _faint)),
        const Spacer(),
        if (p.files.isNotEmpty) GestureDetector(onTap: () => _exportProject(p), child: Text('экспорт ⤓', style: _mono(10.5, c: _cy))),
      ])),
      Expanded(child: names.isEmpty
        ? Center(child: Text('пусто — создай файл или поставь задачу агенту', style: _mono(12, c: _faint)))
        : ListView.builder(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
            itemCount: names.length,
            itemBuilder: (_, i) {
              final f = names[i];
              final c = _fileColor(f);
              return GestureDetector(
                onTap: () => _viewer(p, f),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(12), border: Border.all(color: _line)),
                  child: Row(children: [
                    Icon(_fileIcon(f), size: 17, color: c),
                    const SizedBox(width: 10),
                    Expanded(child: Text(f, style: _mono(12.5), overflow: TextOverflow.ellipsis)),
                    Text('${p.files[f]!.split('\n').length} стр.', style: _mono(10.5, c: _faint)),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right, size: 16, color: _faint),
                  ]),
                ),
              );
            },
          )),
    ]);
  }

  // ---------- просмотр файла ----------

  TextSpan _hl(String code, double fs) {
    final re = RegExp(r'''(//[^\n]*|/\*[\s\S]*?\*/|#[^\n]*|<!--[\s\S]*?-->)|("(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*')|\b(\d+(?:\.\d+)?)\b|\b(function|const|let|var|return|if|else|for|while|class|import|from|def|print|new|await|async|void|int|double|String|bool|final|true|false|null|None|True|False|self|this|export|default|try|catch|except|with|as|in|of|switch|case|break|continue|extends|super|static|get|set|yield|lambda|elif|pass|raise|required|Widget|build|override)\b|(<\/?[a-zA-Z][^>\n]*>)''', multiLine: true);
    final base = _mono(fs, c: const Color(0xFFD7EFE2));
    final spans = <TextSpan>[];
    int i = 0;
    for (final m in re.allMatches(code)) {
      if (m.start > i) spans.add(TextSpan(text: code.substring(i, m.start)));
      final t = m.group(0)!;
      if (m.group(1) != null) spans.add(TextSpan(text: t, style: base.copyWith(color: const Color(0xFF5C7A6A), fontStyle: FontStyle.italic)));
      else if (m.group(2) != null) spans.add(TextSpan(text: t, style: base.copyWith(color: const Color(0xFFFFD28A))));
      else if (m.group(3) != null) spans.add(TextSpan(text: t, style: base.copyWith(color: _cy)));
      else if (m.group(4) != null) spans.add(TextSpan(text: t, style: base.copyWith(color: _ph, fontWeight: FontWeight.w600)));
      else spans.add(TextSpan(text: t, style: base.copyWith(color: _mg)));
      i = m.end;
    }
    if (i < code.length) spans.add(TextSpan(text: code.substring(i)));
    return TextSpan(children: spans, style: base);
  }

  Future<void> _saveText(String name, String content) async {
    try {
      final loc = await getSaveLocation(suggestedName: name);
      if (loc == null) return;
      final x = XFile.fromData(Uint8List.fromList(utf8.encode(content)), name: name, mimeType: 'text/plain');
      await x.saveTo(loc.path);
      _toast('Сохранено: $name');
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: content));
      _toast('Сохранение недоступно — файл скопирован в буфер');
    }
  }

  void _viewer(_Proj p, String path) {
    final editCtrl = TextEditingController(text: p.files[path] ?? '');
    bool editing = false;
    showModalBottomSheet(
      context: context, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (c) => StatefulBuilder(builder: (c, setS) {
        final code = p.files[path] ?? '';
        final n = code.split('\n').length;
        final gw = '$n'.length;
        return DraggableScrollableSheet(
          initialChildSize: .92, maxChildSize: .97, minChildSize: .5, expand: false,
          builder: (c, sc) => Container(
            decoration: const BoxDecoration(color: _bg0, borderRadius: BorderRadius.vertical(top: Radius.circular(22)), border: Border(top: BorderSide(color: _line))),
            child: Column(children: [
              const SizedBox(height: 8),
              Container(width: 40, height: 4, decoration: BoxDecoration(color: _line, borderRadius: BorderRadius.circular(2))),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
                child: Row(children: [
                  Icon(_fileIcon(path), size: 16, color: _fileColor(path)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(path, style: _mono(13, w: FontWeight.w600), overflow: TextOverflow.ellipsis)),
                  IconButton(tooltip: 'Копировать', icon: const Icon(Icons.content_copy, size: 17, color: _dim), onPressed: () { Clipboard.setData(ClipboardData(text: editing ? editCtrl.text : code)); _toast('Скопировано'); }),
                  IconButton(tooltip: 'Сохранить на телефон', icon: const Icon(Icons.save_alt, size: 18, color: _cy), onPressed: () => _saveText(path.split('/').last, editing ? editCtrl.text : code)),
                  IconButton(tooltip: editing ? 'Готово' : 'Править', icon: Icon(editing ? Icons.check : Icons.edit_outlined, size: 18, color: editing ? _ph : _am), onPressed: () {
                    if (editing) { p.files[path] = editCtrl.text; _save(); setS(() => editing = false); setState(() {}); _toast('Файл обновлён'); }
                    else setS(() => editing = true);
                  }),
                  PopupMenuButton<String>(
                    color: _surf, icon: const Icon(Icons.more_vert, size: 18, color: _dim),
                    onSelected: (v) {
                      if (v == 'del') {
                        final backup = p.files.remove(path);
                        _save(); setState(() {}); Navigator.pop(c);
                        _toast('Удалён: $path', action: 'Отмена', onAction: () { if (backup != null) { p.files[path] = backup; _save(); setState(() {}); } });
                      } else if (v == 'ren') {
                        Navigator.pop(c);
                        _renameDialog(p, path);
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'ren', child: Text('Переименовать', style: _sans(13))),
                      PopupMenuItem(value: 'del', child: Text('Удалить', style: _sans(13, c: _rd))),
                    ],
                  ),
                ]),
              ),
              if (!editing) Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: Row(children: [
                  _chip('$n строк', _faint),
                  const SizedBox(width: 8),
                  GestureDetector(onTap: () => setS(() => _wrap = !_wrap), child: _chip(_wrap ? 'перенос ✓' : 'перенос ✗', _wrap ? _cy : _faint)),
                  const Spacer(),
                  GestureDetector(onTap: () { if (_fs > 9) setS(() => _fs--); _prefs?.setInt('code.fs', _fs); }, child: Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(8), border: Border.all(color: _line)), child: const Icon(Icons.remove, size: 13, color: _dim))),
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 7), child: Text('$_fs', style: _mono(11.5, c: _dim))),
                  GestureDetector(onTap: () { if (_fs < 22) setS(() => _fs++); _prefs?.setInt('code.fs', _fs); }, child: Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(8), border: Border.all(color: _line)), child: const Icon(Icons.add, size: 13, color: _dim))),
                ]),
              ),
              Expanded(child: editing
                ? Padding(
                    padding: EdgeInsets.fromLTRB(12, 0, 12, MediaQuery.of(c).viewInsets.bottom + 12),
                    child: TextField(controller: editCtrl, maxLines: null, expands: true, style: _mono(_fs.toDouble()), cursorColor: _ph, decoration: InputDecoration(filled: true, fillColor: _surf, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _line)), focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _ph)))),
                  )
                : Scrollbar(
                    child: SingleChildScrollView(
                      controller: sc,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                      child: _wrap
                        ? SelectableText.rich(_hl(code, _fs.toDouble()))
                        : SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(List.generate(n, (i) => '${i + 1}'.padLeft(gw)).join('\n'), style: _mono(_fs.toDouble(), c: _faint.withOpacity(.6))),
                            const SizedBox(width: 12),
                            SelectableText.rich(_hl(code, _fs.toDouble())),
                          ])),
                    ),
                  )),
            ]),
          ),
        );
      }),
    );
  }

  // ---------- диалоги ----------

  InputDecoration _dec(String hint) => InputDecoration(
    hintText: hint, hintStyle: _mono(12.5, c: _faint), filled: true, fillColor: _bg0,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(11), borderSide: const BorderSide(color: _line)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(11), borderSide: const BorderSide(color: _ph)),
  );

  Widget _dialog(String title, Widget body, List<Widget> actions) => AlertDialog(
    backgroundColor: _surf,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: _line)),
    title: Text(title, style: _mono(14, c: _ph, w: FontWeight.w700)),
    content: body, actions: actions,
  );

  void _newFileDialog(_Proj p) {
    final pc = TextEditingController(), cc = TextEditingController();
    showDialog(context: context, builder: (c) => _dialog('Новый файл', Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: pc, style: _mono(13), cursorColor: _ph, decoration: _dec('путь, например src/app.js')),
      const SizedBox(height: 10),
      TextField(controller: cc, style: _mono(12.5), cursorColor: _ph, maxLines: 6, minLines: 3, decoration: _dec('содержимое')),
    ]), [
      TextButton(onPressed: () => Navigator.pop(c), child: Text('Отмена', style: _sans(13, c: _dim))),
      TextButton(onPressed: () {
        final path = pc.text.trim().replaceAll('\\', '/');
        if (path.isEmpty || path.startsWith('/') || path.contains('..')) { _toast('Неверный путь', c: const Color(0xFF3A1D22)); return; }
        p.files[path] = cc.text; _save(); setState(() {}); Navigator.pop(c);
      }, child: Text('Создать', style: _sans(13, c: _ph, w: FontWeight.w700))),
    ]));
  }

  void _renameDialog(_Proj p, String path) {
    final pc = TextEditingController(text: path);
    showDialog(context: context, builder: (c) => _dialog('Переименовать', TextField(controller: pc, style: _mono(13), cursorColor: _ph, decoration: _dec('новый путь')), [
      TextButton(onPressed: () => Navigator.pop(c), child: Text('Отмена', style: _sans(13, c: _dim))),
      TextButton(onPressed: () {
        final np = pc.text.trim();
        if (np.isEmpty || np.contains('..')) return;
        final content = p.files.remove(path);
        if (content != null) p.files[np] = content;
        _save(); setState(() {}); Navigator.pop(c);
      }, child: Text('ОК', style: _sans(13, c: _ph, w: FontWeight.w700))),
    ]));
  }

  void _projectDialog({_Proj? rename}) {
    final nc = TextEditingController(text: rename?.name ?? '');
    String tpl = 'Сайт (HTML/CSS/JS)';
    final tpls = ['Пустой', 'Сайт (HTML/CSS/JS)', 'Python', 'Flutter виджет', 'Node.js'];
    showDialog(context: context, builder: (c) => StatefulBuilder(builder: (c, setS) => _dialog(rename == null ? 'Новый проект' : 'Переименовать', Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: nc, style: _mono(13), cursorColor: _ph, decoration: _dec('название проекта')),
      if (rename == null) ...[
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: tpl, dropdownColor: _surf, style: _mono(12.5),
          decoration: _dec('шаблон'),
          items: [for (final t in tpls) DropdownMenuItem(value: t, child: Text(t))],
          onChanged: (v) => setS(() => tpl = v ?? tpl),
        ),
      ],
    ]), [
      TextButton(onPressed: () => Navigator.pop(c), child: Text('Отмена', style: _sans(13, c: _dim))),
      TextButton(onPressed: () {
        final name = nc.text.trim().isEmpty ? 'Проект' : nc.text.trim();
        if (rename != null) { rename.name = name; }
        else {
          final p = _Proj(id: _id(), name: name, files: _template(tpl));
          _projects.add(p); _cur = p; _tab = 0;
        }
        _save(); setState(() {}); Navigator.pop(c);
      }, child: Text(rename == null ? 'Создать' : 'ОК', style: _sans(13, c: _ph, w: FontWeight.w700))),
    ])));
  }

  void _deleteProject(_Proj p) {
    showDialog(context: context, builder: (c) => _dialog('Удалить проект?', Text('«${p.name}» и все его файлы будут удалены.', style: _sans(13, c: _dim)), [
      TextButton(onPressed: () => Navigator.pop(c), child: Text('Отмена', style: _sans(13, c: _dim))),
      TextButton(onPressed: () {
        final idx = _projects.indexOf(p);
        _projects.remove(p);
        if (_cur == p) _cur = _projects.isEmpty ? null : _projects.first;
        if (_projects.isEmpty) { final s = _seed(); _projects.add(s); _cur = s; }
        _save(); setState(() {}); Navigator.pop(c);
        _toast('Проект удалён', action: 'Отмена', onAction: () { _projects.insert(math.min(idx, _projects.length), p); _cur = p; _save(); setState(() {}); });
      }, child: Text('Удалить', style: _sans(13, c: _rd, w: FontWeight.w700))),
    ]));
  }

  Future<void> _exportProject(_Proj p) async {
    final bundle = const JsonEncoder.withIndent('  ').convert({'project': p.name, 'files': p.files});
    await _saveText('${p.name.replaceAll(' ', '_')}.freeai.json', bundle);
  }

  // ---------- ключи и модели ----------

  Future<List<String>> _fetchModels(String provId) async {
    final def = _pdefs.firstWhere((d) => d.id == provId);
    final key = _keys[provId] ?? '';
    final base = provId == 'custom' ? (_bases['custom'] ?? '') : def.base;
    if (provId == 'gemini') {
      final r = await http.get(Uri.parse('$base/models?key=$key&pageSize=200')).timeout(const Duration(seconds: 25));
      if (r.statusCode != 200) throw 'HTTP ${r.statusCode}';
      final j = jsonDecode(r.body);
      final out = <String>[];
      for (final m in (j['models'] ?? []) as List) {
        final name = (m['name'] ?? '').toString().replaceFirst('models/', '');
        final methods = (m['supportedGenerationMethods'] ?? []) as List;
        if (name.contains('gemini') && methods.contains('generateContent')) out.add(name);
      }
      out.sort();
      return out;
    }
    final r = await http.get(Uri.parse('$base/models'), headers: key.isEmpty ? {} : {'Authorization': 'Bearer $key'}).timeout(const Duration(seconds: 25));
    if (r.statusCode != 200) throw 'HTTP ${r.statusCode}';
    final j = jsonDecode(r.body);
    final out = <String>[for (final m in (j['data'] ?? []) as List) (m['id'] ?? '').toString()];
    out.sort();
    return out;
  }

  void _keysSheet() {
    showModalBottomSheet(context: context, isScrollControlled: true, backgroundColor: Colors.transparent, builder: (c) => StatefulBuilder(builder: (c, setS) {
      return Container(
        padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(c).viewInsets.bottom + 16),
        decoration: const BoxDecoration(color: _bg1, borderRadius: BorderRadius.vertical(top: Radius.circular(22)), border: Border(top: BorderSide(color: _line))),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.key_outlined, size: 16, color: _am),
            const SizedBox(width: 8),
            Text('Ключи Code', style: _mono(14, c: _am, w: FontWeight.w700)),
            const Spacer(),
            GestureDetector(onTap: () {
              final found = _scanAppKeys(_prefs!);
              var added = 0;
              found.forEach((k, v) { if (!_keys.containsKey(k)) { _keys[k] = v; added++; } });
              _saveKeys(); setS(() {}); setState(() {});
              _toast(added > 0 ? 'Импортировано ключей: $added' : 'Новых ключей не найдено');
            }, child: _chip('импорт из приложения', _cy)),
          ]),
          const SizedBox(height: 6),
          Text('Ключи хранятся только на телефоне. Gemini: AIza…, Groq: gsk_…, OpenRouter: sk-or-…, Cerebras: csk-…', style: _sans(11.5, c: _faint)),
          const SizedBox(height: 10),
          for (final d in _pdefs) GestureDetector(
            onTap: () => _keyDialog(d, setS),
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(12), border: Border.all(color: (_keys[d.id] ?? '').isNotEmpty ? _ph.withOpacity(.35) : _line)),
              child: Row(children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: (_keys[d.id] ?? '').isNotEmpty ? _ph : _faint)),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(d.name, style: _mono(12.5, w: FontWeight.w600)),
                  Text((_keys[d.id] ?? '').isEmpty ? d.hint : _mask(_keys[d.id]!), style: _mono(10.5, c: _faint)),
                ])),
                const Icon(Icons.chevron_right, size: 16, color: _faint),
              ]),
            ),
          ),
        ]),
      );
    }));
  }

  String _mask(String k) => k.length <= 10 ? '•••' : '${k.substring(0, 6)}…${k.substring(k.length - 4)}';

  void _keyDialog(_PDef d, void Function(void Function()) parentSet) {
    final kc = TextEditingController(text: _keys[d.id] ?? '');
    final bc = TextEditingController(text: _bases['custom'] ?? '');
    bool obscure = true, checking = false;
    showDialog(context: context, builder: (c) => StatefulBuilder(builder: (c, setS) => _dialog(d.name, Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: kc, obscureText: obscure, style: _mono(12.5), cursorColor: _ph, decoration: _dec('API-ключ (${d.hint})').copyWith(suffixIcon: IconButton(icon: Icon(obscure ? Icons.visibility_off : Icons.visibility, size: 16, color: _faint), onPressed: () => setS(() => obscure = !obscure)))),
      if (d.id == 'custom') ...[const SizedBox(height: 10), TextField(controller: bc, style: _mono(12.5), cursorColor: _ph, decoration: _dec('адрес, например https://api.example.com/v1'))],
      const SizedBox(height: 10),
      GestureDetector(onTap: checking ? null : () async {
        setS(() => checking = true);
        _keys[d.id] = kc.text.trim();
        if (d.id == 'custom') _bases['custom'] = bc.text.trim().replaceAll(RegExp(r'/+$'), '');
        await _saveKeys();
        try { final n = (await _fetchModels(d.id)).length; _toast('Ключ работает · моделей: $n'); }
        catch (e) { _toast('Проверка: $e', c: const Color(0xFF3A1D22)); }
        if (c.mounted) setS(() => checking = false);
      }, child: _chip(checking ? 'проверяю…' : 'проверить ключ', checking ? _faint : _cy)),
    ]), [
      TextButton(onPressed: () { _keys.remove(d.id); _saveKeys(); setS(() {}); parentSet(() {}); setState(() {}); Navigator.pop(c); }, child: Text('Убрать', style: _sans(13, c: _rd))),
      TextButton(onPressed: () {
        final k = kc.text.trim();
        if (k.isEmpty) { _keys.remove(d.id); } else { _keys[d.id] = k; }
        if (d.id == 'custom') _bases['custom'] = bc.text.trim().replaceAll(RegExp(r'/+$'), '');
        _saveKeys(); parentSet(() {}); setState(() {}); Navigator.pop(c);
      }, child: Text('Сохранить', style: _sans(13, c: _ph, w: FontWeight.w700))),
    ])));
  }

  void _provSheet() {
    showModalBottomSheet(context: context, backgroundColor: Colors.transparent, builder: (c) => Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
      decoration: const BoxDecoration(color: _bg1, borderRadius: BorderRadius.vertical(top: Radius.circular(22)), border: Border(top: BorderSide(color: _line))),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Сервис для Code', style: _mono(14, c: _ph, w: FontWeight.w700)),
        const SizedBox(height: 10),
        for (final d in _pdefs) GestureDetector(
          onTap: () { setState(() => _prov = d.id); _saveKeys(); Navigator.pop(c); },
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(12), border: Border.all(color: _prov == d.id ? _ph.withOpacity(.6) : _line)),
            child: Row(children: [
              Icon(_prov == d.id ? Icons.radio_button_checked : Icons.radio_button_off, size: 16, color: _prov == d.id ? _ph : _faint),
              const SizedBox(width: 10),
              Expanded(child: Text(d.name, style: _mono(12.5))),
              _chip((_keys[d.id] ?? '').isEmpty ? 'нет ключа' : 'ключ ✓', (_keys[d.id] ?? '').isEmpty ? _faint : _ph),
            ]),
          ),
        ),
      ]),
    ));
  }

  void _modelSheet() {
    final mc = TextEditingController(text: _model);
    List<String> list = [];
    bool loading = false;
    String err = '';
    showModalBottomSheet(context: context, isScrollControlled: true, backgroundColor: Colors.transparent, builder: (c) => StatefulBuilder(builder: (c, setS) {
      final filtered = list.where((m) => m.toLowerCase().contains(mc.text.toLowerCase())).toList();
      return Container(
        height: MediaQuery.of(c).size.height * .7,
        padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(c).viewInsets.bottom + 12),
        decoration: const BoxDecoration(color: _bg1, borderRadius: BorderRadius.vertical(top: Radius.circular(22)), border: Border(top: BorderSide(color: _line))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('Модель · ${_def.name}', style: _mono(13.5, c: _cy, w: FontWeight.w700)),
            const Spacer(),
            GestureDetector(onTap: loading ? null : () async {
              setS(() { loading = true; err = ''; });
              try { list = await _fetchModels(_prov); }
              catch (e) { err = e.toString(); }
              if (c.mounted) setS(() => loading = false);
            }, child: _chip(loading ? 'загрузка…' : 'загрузить список', loading ? _faint : _ph)),
          ]),
          const SizedBox(height: 10),
          TextField(controller: mc, style: _mono(12.5), cursorColor: _ph, decoration: _dec('название модели (можно ввести вручную)'), onChanged: (_) => setS(() {})),
          const SizedBox(height: 8),
          if (err.isNotEmpty) Text(err, style: _mono(11, c: _rd)),
          Expanded(child: ListView(children: [
            GestureDetector(
              onTap: () { _models[_prov] = mc.text.trim(); _saveKeys(); setState(() {}); Navigator.pop(c); },
              child: Container(margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(11), decoration: BoxDecoration(color: _ph.withOpacity(.1), borderRadius: BorderRadius.circular(11), border: Border.all(color: _ph.withOpacity(.5))), child: Text('Использовать: ${mc.text.trim()}', style: _mono(12, c: _ph, w: FontWeight.w600))),
            ),
            for (final m in filtered.take(300)) GestureDetector(
              onTap: () { _models[_prov] = m; _saveKeys(); setState(() {}); Navigator.pop(c); },
              child: Container(margin: const EdgeInsets.only(bottom: 6), padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9), decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(10), border: Border.all(color: m == _model ? _cy.withOpacity(.5) : _line)), child: Text(m, style: _mono(11.5, c: m == _model ? _cy : _ink.withOpacity(.85)))),
            ),
          ])),
        ]),
      );
    }));
  }

  // ---------- каркас ----------

  ThemeData _codeTheme() {
    final t = ThemeData.dark();
    return t.copyWith(
      scaffoldBackgroundColor: _bg0,
      colorScheme: t.colorScheme.copyWith(primary: _ph, secondary: _cy, surface: _surf),
      scrollbarTheme: ScrollbarThemeData(thickness: WidgetStateProperty.all(4), radius: const Radius.circular(2), thumbColor: WidgetStateProperty.all(_ph.withOpacity(.45)), trackColor: WidgetStateProperty.all(Colors.white.withOpacity(.04))),
      snackBarTheme: const SnackBarThemeData(contentTextStyle: TextStyle(color: _ink)),
    );
  }

  Widget _tabToggle(_Proj p) {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 4),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(13), border: Border.all(color: _line)),
      child: Row(children: [
        for (final e in [('⌨ Агент', 0), ('🗂 Файлы · ${p.files.length}', 1)]) Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _tab = e.$2),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                gradient: _tab == e.$2 ? LinearGradient(colors: [_ph.withOpacity(.22), _cy.withOpacity(.16)]) : null,
                border: _tab == e.$2 ? Border.all(color: _ph.withOpacity(.45)) : Border.all(color: Colors.transparent),
              ),
              child: Center(child: Text(e.$1, style: _mono(12, c: _tab == e.$2 ? _ph : _dim, w: FontWeight.w600))),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _projRow() {
    return SizedBox(
      height: 42,
      child: ListView(padding: const EdgeInsets.symmetric(horizontal: 14), scrollDirection: Axis.horizontal, children: [
        for (final p in _projects) GestureDetector(
          onTap: () { setState(() => _cur = p); _save(); },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            margin: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 13),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _cur == p ? null : _surf,
              gradient: _cur == p ? LinearGradient(colors: [_ph.withOpacity(.18), _cy.withOpacity(.12)]) : null,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _cur == p ? _ph.withOpacity(.6) : _line),
              boxShadow: _cur == p ? [BoxShadow(color: _ph.withOpacity(.15), blurRadius: 10)] : null,
            ),
            child: Text(p.name, style: _mono(11.5, c: _cur == p ? _ph : _dim, w: FontWeight.w600)),
          ),
        ),
        GestureDetector(
          onTap: () => _projectDialog(),
          child: Container(margin: const EdgeInsets.only(top: 4, bottom: 4), padding: const EdgeInsets.symmetric(horizontal: 12), alignment: Alignment.center, decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(20), border: Border.all(color: _line)), child: const Icon(Icons.add, size: 15, color: _cy)),
        ),
      ]),
    );
  }

  Widget _controlRow() {
    return SizedBox(
      height: 40,
      child: ListView(padding: const EdgeInsets.symmetric(horizontal: 14), scrollDirection: Axis.horizontal, children: [
        _ctlChip(_def.name, _ph, Icons.bolt, _provSheet),
        _ctlChip(_model.length > 26 ? _model.substring(0, 26) + '…' : _model, _cy, Icons.memory, _modelSheet),
        GestureDetector(
          onTap: () { setState(() => _auto = !_auto); _prefs?.setBool('code.auto', _auto); },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            margin: const EdgeInsets.only(right: 8, top: 5, bottom: 5),
            padding: const EdgeInsets.symmetric(horizontal: 11),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: _auto ? _ph.withOpacity(.14) : _surf, borderRadius: BorderRadius.circular(18), border: Border.all(color: _auto ? _ph.withOpacity(.55) : _line)),
            child: Text(_auto ? 'Авто ✓' : 'Авто ✗', style: _mono(11, c: _auto ? _ph : _faint, w: FontWeight.w600)),
          ),
        ),
        Container(
          margin: const EdgeInsets.only(right: 8, top: 5, bottom: 5),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(18), border: Border.all(color: _line)),
          child: Row(children: [
            GestureDetector(onTap: () { if (_steps > 1) { setState(() => _steps--); _prefs?.setInt('code.steps', _steps); } }, child: const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.remove, size: 13, color: _dim))),
            Text('шаги $_steps', style: _mono(11, c: _am)),
            GestureDetector(onTap: () { if (_steps < 6) { setState(() => _steps++); _prefs?.setInt('code.steps', _steps); } }, child: const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.add, size: 13, color: _dim))),
          ]),
        ),
        _ctlChip('ключи', _am, Icons.key_outlined, _keysSheet),
      ]),
    );
  }

  Widget _ctlChip(String s, Color c, IconData icon, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      margin: const EdgeInsets.only(right: 8, top: 5, bottom: 5),
      padding: const EdgeInsets.symmetric(horizontal: 11),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(18), border: Border.all(color: c.withOpacity(.4))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 12, color: c), const SizedBox(width: 5), Text(s, style: _mono(11, c: _ink.withOpacity(.85)))]),
    ),
  );

  Widget _inputBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
      decoration: BoxDecoration(color: _bg1.withOpacity(.9), border: const Border(top: BorderSide(color: _line))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(color: _surf, borderRadius: BorderRadius.circular(16), border: Border.all(color: _busy ? _am.withOpacity(.4) : _ph.withOpacity(.3))),
          child: TextField(
            controller: _input, maxLines: 5, minLines: 1, style: _mono(13), cursorColor: _ph,
            textInputAction: TextInputAction.newline,
            decoration: InputDecoration(border: InputBorder.none, hintText: _busy ? 'агент работает…' : '❯ поставь задачу агенту…', hintStyle: _mono(13, c: _faint), contentPadding: const EdgeInsets.symmetric(vertical: 12)),
            onChanged: (_) => setState(() {}),
          ),
        )),
        const SizedBox(width: 10),
        GestureDetector(
          onTap: _busy ? _stop : _send,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            width: 46, height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: _busy ? null : const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [_ph, _cy]),
              color: _busy ? _rd.withOpacity(.15) : null,
              border: _busy ? Border.all(color: _rd.withOpacity(.7)) : null,
              boxShadow: [BoxShadow(color: (_busy ? _rd : _ph).withOpacity(.3), blurRadius: 14)],
            ),
            child: Icon(_busy ? Icons.stop_rounded : Icons.send_rounded, size: 20, color: _busy ? _rd : _bg0),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const Scaffold(body: Center(child: CircularProgressIndicator(color: _ph)));
    final p = _cur ?? _projects.first;
    return Theme(
      data: _codeTheme(),
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [_bg0, _bg1, _bg0])),
          child: SafeArea(child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 8, 0),
              child: Row(children: [
                IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back, size: 20, color: _dim)),
                Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), gradient: const LinearGradient(colors: [_ph, _cy]), boxShadow: [BoxShadow(color: _ph.withOpacity(.35), blurRadius: 10)]), child: const Icon(Icons.terminal, size: 14, color: _bg0)),
                const SizedBox(width: 9),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('FREE AI · CODE', style: _mono(12.5, c: _ph, w: FontWeight.w700)),
                  Text(p.name, style: _mono(10, c: _faint), overflow: TextOverflow.ellipsis),
                ])),
                if (_busy) _chip('шаг · работает', _am),
                PopupMenuButton<String>(
                  color: _surf, icon: const Icon(Icons.more_vert, size: 19, color: _dim),
                  onSelected: (v) {
                    if (v == 'ren') _projectDialog(rename: p);
                    else if (v == 'exp') _exportProject(p);
                    else if (v == 'del') _deleteProject(p);
                    else if (v == 'clear') { setState(() => p.turns.clear()); _save(); }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'ren', child: Text('Переименовать проект', style: _sans(13))),
                    PopupMenuItem(value: 'exp', child: Text('Экспорт проекта', style: _sans(13))),
                    PopupMenuItem(value: 'clear', child: Text('Очистить ленту', style: _sans(13))),
                    PopupMenuItem(value: 'del', child: Text('Удалить проект', style: _sans(13, c: _rd))),
                  ],
                ),
              ]),
            ),
            _tabToggle(p),
            _projRow(),
            Expanded(child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              child: KeyedSubtree(key: ValueKey(_tab), child: _tab == 0 ? _agentTab(p) : _filesTab(p)),
            )),
            if (_tab == 0) ...[_controlRow(), _inputBar()],
          ])),
        ),
      ),
    );
  }

  // ---------- шаблоны и демо ----------

  Map<String, String> _template(String t) {
    if (t == 'Python') return {'main.py': 'import json\nfrom pathlib import Path\n\ndef main():\n    data = {"привет": "мир"}\n    Path("out.json").write_text(json.dumps(data, ensure_ascii=False, indent=2))\n    print("Готово: out.json")\n\nif __name__ == "__main__":\n    main()\n'};
    if (t == 'Flutter виджет') return {'widget.dart': 'import \'package:flutter/material.dart\';\n\nclass NeonButton extends StatelessWidget {\n  const NeonButton({super.key});\n  @override\n  Widget build(BuildContext context) {\n    return Container(\n      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),\n      decoration: BoxDecoration(\n        borderRadius: BorderRadius.circular(14),\n        border: Border.all(color: const Color(0xFF2BE58A)),\n      ),\n      child: const Text("Нажми меня"),\n    );\n  }\n}\n'};
    if (t == 'Node.js') return {'index.js': 'const http = require("http");\n\nconst server = http.createServer((req, res) => {\n  res.writeHead(200, { "Content-Type": "text/plain; charset=utf-8" });\n  res.end("Привет из Free AI Code!");\n});\n\nserver.listen(3000, () => console.log("http://localhost:3000"));\n'};
    if (t == 'Сайт (HTML/CSS/JS)') return {
      'index.html': '<!DOCTYPE html>\n<html lang="ru">\n<head>\n  <meta charset="UTF-8">\n  <meta name="viewport" content="width=device-width, initial-scale=1">\n  <title>Мой сайт</title>\n  <link rel="stylesheet" href="style.css">\n</head>\n<body>\n  <h1>Привет!</h1>\n  <button id="btn">Нажми</button>\n  <script src="app.js"></script>\n</body>\n</html>\n',
      'style.css': 'body { background: #04070b; color: #e6f4ec; font-family: sans-serif; display: grid; place-items: center; min-height: 100vh; }\nh1 { color: #2be58a; }\nbutton { background: none; border: 1px solid #39c6ff; color: #39c6ff; padding: 12px 24px; border-radius: 12px; }\n',
      'app.js': 'document.getElementById("btn").addEventListener("click", () => {\n  alert("Работает!");\n});\n',
    };
    return {};
  }

  _Proj _seed() {
    const html = '<!DOCTYPE html>\n<html lang="ru">\n<head>\n  <meta charset="UTF-8">\n  <meta name="viewport" content="width=device-width, initial-scale=1">\n  <title>Neon · визитка</title>\n  <link rel="stylesheet" href="style.css">\n</head>\n<body>\n  <main class="card">\n    <h1>FREE AI</h1>\n    <p>неоновая визитка, собранная агентом</p>\n    <button id="glow">зажечь</button>\n  </main>\n  <script src="app.js"></script>\n</body>\n</html>\n';
    const css = '* { margin: 0; box-sizing: border-box; }\nbody { min-height: 100vh; display: grid; place-items: center; background: radial-gradient(circle at 30% 20%, #0a1118, #04070b); font-family: monospace; }\n.card { text-align: center; padding: 40px; border: 1px solid #2be58a55; border-radius: 20px; box-shadow: 0 0 40px #2be58a22; }\nh1 { color: #2be58a; letter-spacing: 6px; text-shadow: 0 0 18px #2be58a; }\np { color: #8fa99b; margin: 14px 0 22px; }\nbutton { background: none; border: 1px solid #39c6ff; color: #39c6ff; padding: 12px 28px; border-radius: 12px; cursor: pointer; transition: .3s; }\nbutton.on { box-shadow: 0 0 24px #39c6ff; color: #fff; }\n';
    const js = 'const btn = document.getElementById("glow");\nbtn.addEventListener("click", () => btn.classList.toggle("on"));\n';
    final p = _Proj(id: _id(), name: 'Демо · неон-визитка', files: {'index.html': html, 'style.css': css, 'app.js': js});
    final t = _Turn(role: 'agent', status: 'done', model: 'demo', ms: 1240, text: 'Собрал неоновую визитку: три файла, кнопка с подсветкой по клику. ГОТОВО');
    t.acts = [
      _Act(kind: 'file', path: 'index.html', content: html, state: 'applied'),
      _Act(kind: 'file', path: 'style.css', content: css, state: 'applied'),
      _Act(kind: 'file', path: 'app.js', content: js, state: 'applied'),
    ];
    p.turns.add(_Turn(role: 'user', text: 'Сделай неоновую страницу-визитку с кнопкой'));
    p.turns.add(t);
    return p;
  }
}

class _ActBody extends StatefulWidget {
  final _Act a;
  final double fs;
  const _ActBody({required this.a, required this.fs});
  @override
  State<_ActBody> createState() => _ActBodyState();
}

class _ActBodyState extends State<_ActBody> {
  bool _open = false;
  @override
  Widget build(BuildContext context) {
    final a = widget.a;
    final isEdit = a.kind == 'edit' && a.search.isNotEmpty;
    final lines = isEdit
      ? [...a.search.split('\n').map((l) => '- $l'), ...a.replace.split('\n').map((l) => '+ $l')]
      : a.content.split('\n');
    final shown = _open ? lines : lines.take(6).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      GestureDetector(
        onTap: () => setState(() => _open = !_open),
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: _bg0, borderRadius: BorderRadius.circular(10), border: Border.all(color: _line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final l in shown.take(400)) Text(
              l.isEmpty ? ' ' : l,
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: _mono(widget.fs, c: isEdit ? (l.startsWith('- ') ? _rd : _ph) : _ink.withOpacity(.8)),
            ),
            if (lines.length > 6) Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_open ? 'свернуть ▲' : 'ещё ${lines.length - 6} строк ▼', style: _mono(10.5, c: _cy)),
            ),
          ]),
        ),
      ),
    ]);
  }
}
