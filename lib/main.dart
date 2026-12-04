import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const App());

class Prov {
  final String id, name, url, keyUrl;
  final bool gemini;
  String model, key = '';
  Set<String> mods = {'text'};
  Prov(this.id, this.name, this.url, this.model, this.keyUrl, {this.gemini = false});
}

// Модели можно менять в настройках: бесплатные списки у сервисов обновляются.
final provs = <Prov>[
  Prov('gemini', 'Google Gemini', 'https://generativelanguage.googleapis.com/v1beta/models', 'gemini-3.8-flash', 'aistudio.google.com/apikey', gemini: true),
  Prov('groq', 'Groq (Llama)', 'https://api.groq.com/openai/v1/chat/completions', 'llama-3.3-70b-versatile', 'console.groq.com/keys'),
  Prov('mistral', 'Mistral', 'https://api.mistral.ai/v1/chat/completions', 'mistral-small-latest', 'console.mistral.ai/api-keys'),
  Prov('openrouter', 'OpenRouter (free)', 'https://openrouter.ai/api/v1/chat/completions', 'meta-llama/llama-3.3-70b-instruct:free', 'openrouter.ai/keys'),
  Prov('cerebras', 'Cerebras', 'https://api.cerebras.ai/v1/chat/completions', 'llama3.1-8b', 'cloud.cerebras.ai'),
];

final themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);

class Att {
  final String name, mime, kind;
  final Uint8List bytes;
  Att(this.name, this.mime, this.kind, this.bytes);
}

class Msg {
  final String role, text;
  final List<Att> atts;
  Msg(this.role, this.text, [this.atts = const []]);
}

String mimeOf(String n) {
  final e = n.split('.').last.toLowerCase();
  const m = {
    'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp', 'gif': 'image/gif', 'heic': 'image/heic',
    'mp4': 'video/mp4', 'mov': 'video/quicktime', 'webm': 'video/webm', 'mkv': 'video/x-matroska', '3gp': 'video/3gpp',
    'mp3': 'audio/mpeg', 'wav': 'audio/wav', 'm4a': 'audio/mp4', 'aac': 'audio/aac', 'ogg': 'audio/ogg', 'flac': 'audio/flac',
    'pdf': 'application/pdf',
  };
  return m[e] ?? 'text/plain';
}

String kindOf(String mime) => mime.startsWith('image/')
    ? 'image'
    : mime.startsWith('video/')
        ? 'video'
        : mime.startsWith('audio/')
            ? 'audio'
            : mime == 'application/pdf'
                ? 'file'
                : 'text';

const kindRu = {'image': 'фото', 'video': 'видео', 'audio': 'аудио', 'file': 'PDF'};

Set<String> guessMods(Prov p, String id) {
  final m = id.toLowerCase();
  if (p.gemini && m.startsWith('gemini') && !m.contains('tts')) return {'text', 'image', 'video', 'audio', 'file'};
  if (m.contains('vision') || m.contains('llama-4') || m.contains('-vl') || m.contains('pixtral') || m.contains('gpt-4o')) return {'text', 'image'};
  return {'text'};
}

String _txt(Msg m, bool full) {
  final b = StringBuffer(m.text);
  for (final a in m.atts) {
    if (a.kind == 'text') {
      if (full) {
        var t = utf8.decode(a.bytes, allowMalformed: true);
        if (t.length > 100000) t = t.substring(0, 100000);
        b.write('\n\n[Файл ${a.name}]\n$t');
      } else {
        b.write('\n[файл: ${a.name}]');
      }
    } else if (!full) {
      b.write('\n[вложение: ${a.name}]');
    }
  }
  return b.toString();
}

Future<String> ask(Prov p, List<Msg> h) async {
  final head = {'Content-Type': 'application/json'};
  final last = h.length - 1;
  http.Response r;
  if (p.gemini) {
    head['x-goog-api-key'] = p.key;
    final contents = [
      for (var i = 0; i < h.length; i++)
        {
          'role': h[i].role == 'user' ? 'user' : 'model',
          'parts': [
            {'text': _txt(h[i], i == last)},
            if (i == last)
              for (final a in h[i].atts)
                if (a.kind != 'text') {'inline_data': {'mime_type': a.mime, 'data': base64Encode(a.bytes)}},
          ]
        }
    ];
    r = await http.post(Uri.parse('${p.url}/${p.model}:generateContent'), headers: head, body: jsonEncode({'contents': contents}));
  } else {
    head['Authorization'] = 'Bearer ${p.key}';
    final msgs = [
      for (var i = 0; i < h.length; i++)
        {
          'role': h[i].role,
          'content': (i == last && h[i].atts.any((a) => a.kind == 'image'))
              ? [
                  {'type': 'text', 'text': _txt(h[i], true)},
                  for (final a in h[i].atts)
                    if (a.kind == 'image') {'type': 'image_url', 'image_url': {'url': 'data:${a.mime};base64,${base64Encode(a.bytes)}'}},
                ]
              : _txt(h[i], i == last)
        }
    ];
    r = await http.post(Uri.parse(p.url), headers: head, body: jsonEncode({'model': p.model, 'messages': msgs}));
  }
  final j = jsonDecode(utf8.decode(r.bodyBytes));
  if (r.statusCode != 200) throw (j['error'] is Map ? j['error']['message'] : r.body);
  return p.gemini ? j['candidates'][0]['content']['parts'][0]['text'] : j['choices'][0]['message']['content'];
}

class MInfo {
  final String id;
  final int? ctx;
  final Set<String> mod;
  final bool? free;
  MInfo(this.id, {this.ctx, this.mod = const {'text'}, this.free});
}

int? _n(dynamic v) => v is num ? v.toInt() : null;

Future<List<MInfo>> listModels(Prov p) async {
  final head = <String, String>{};
  late Uri uri;
  if (p.gemini) {
    head['x-goog-api-key'] = p.key;
    uri = Uri.parse('${p.url}?pageSize=200');
  } else {
    head['Authorization'] = 'Bearer ${p.key}';
    uri = Uri.parse(p.url.replaceFirst('/chat/completions', '/models'));
  }
  final r = await http.get(uri, headers: head);
  final j = jsonDecode(utf8.decode(r.bodyBytes));
  if (r.statusCode != 200) throw (j['error'] is Map ? j['error']['message'] : r.body);
  final out = <MInfo>[];
  if (p.gemini) {
    for (final m in j['models']) {
      final ms = (m['supportedGenerationMethods'] ?? []) as List;
      if (!ms.contains('generateContent')) continue;
      final id = m['name'].toString().replaceFirst('models/', '');
      final mm = id.startsWith('gemini') && !id.contains('tts')
          ? {'text', 'image', 'video', 'audio', 'file'}
          : {'text'};
      out.add(MInfo(id, ctx: _n(m['inputTokenLimit']), mod: mm));
    }
  } else if (p.id == 'openrouter') {
    for (final m in j['data']) {
      final pr = m['pricing'] ?? {};
      final inm = ((m['architecture']?['input_modalities']) ?? ['text']) as List;
      out.add(MInfo(m['id'].toString(),
          ctx: _n(m['context_length']),
          mod: inm.map((e) => e.toString()).toSet(),
          free: '${pr['prompt']}' == '0' && '${pr['completion']}' == '0'));
    }
  } else if (p.id == 'mistral') {
    for (final m in j['data']) {
      final v = m['capabilities']?['vision'] == true;
      out.add(MInfo(m['id'].toString(),
          ctx: _n(m['max_context_length']), mod: v ? {'text', 'image'} : {'text'}));
    }
  } else {
    for (final m in j['data']) {
      final id = m['id'].toString();
      if (id.contains('whisper') || id.contains('tts') || id.contains('playai')) continue;
      final v = id.contains('vision') || id.contains('llama-4');
      out.add(MInfo(id, ctx: _n(m['context_window']), mod: v ? {'text', 'image'} : {'text'}));
    }
  }
  out.sort((a, b) {
    final fa = a.free == true ? 0 : 1, fb = b.free == true ? 0 : 1;
    return fa != fb ? fa - fb : a.id.compareTo(b.id);
  });
  return out;
}

// Пробный запрос на 1 токен: показывает, работает ли модель с вашим ключом бесплатно.
Future<String> probe(Prov p, String model) async {
  try {
    final head = {'Content-Type': 'application/json'};
    http.Response r;
    if (p.gemini) {
      head['x-goog-api-key'] = p.key;
      r = await http.post(Uri.parse('${p.url}/$model:generateContent'),
          headers: head,
          body: jsonEncode({
            'contents': [{'role': 'user', 'parts': [{'text': 'hi'}]}],
            'generationConfig': {'maxOutputTokens': 1}
          }));
    } else {
      head['Authorization'] = 'Bearer ${p.key}';
      r = await http.post(Uri.parse(p.url),
          headers: head,
          body: jsonEncode({'model': model, 'messages': [{'role': 'user', 'content': 'hi'}], 'max_tokens': 1}));
    }
    final b = utf8.decode(r.bodyBytes);
    if (r.statusCode == 200) return 'ok';
    if (r.statusCode == 402 || (r.statusCode == 429 && b.contains('limit: 0'))) return 'paid';
    if (r.statusCode == 429) return 'busy';
    if (r.statusCode == 404 || b.contains('no longer available')) return 'gone';
    return 'err';
  } catch (_) {
    return 'err';
  }
}

String ctxStr(int? x) {
  if (x == null) return 'контекст ?';
  if (x >= 1000000) return 'контекст ${(x / 1000000).toStringAsFixed(x % 1000000 == 0 ? 0 : 1)}M';
  if (x >= 1000) return 'контекст ${x ~/ 1000}K';
  return 'контекст $x';
}

const modNames = {'text': '📝 текст', 'image': '🖼 фото', 'video': '🎬 видео', 'audio': '🎧 аудио', 'file': '📎 файлы'};

const brand = LinearGradient(
    colors: [Color(0xFF7C5CFF), Color(0xFFFF6FB1)], begin: Alignment.topLeft, end: Alignment.bottomRight);

Color pc(Prov p) => const {
      'gemini': Color(0xFF4285F4),
      'groq': Color(0xFFF55036),
      'mistral': Color(0xFFFA520F),
      'openrouter': Color(0xFF6467F2),
      'cerebras': Color(0xFF0E7C86),
    }[p.id] ??
    Colors.deepPurple;

Widget pop(Widget child, {int ms = 380}) => TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: ms),
      curve: Curves.easeOutCubic,
      builder: (_, v, ch) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 24 * (1 - v)), child: ch)),
      child: child,
    );

Route<T> fade<T>(Widget w) => PageRouteBuilder<T>(
      pageBuilder: (_, __, ___) => w,
      transitionDuration: const Duration(milliseconds: 300),
      transitionsBuilder: (_, a, __, ch) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, .06), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
          child: ch,
        ),
      ),
    );

const modIc = {
  'text': Icons.text_fields,
  'image': Icons.image_outlined,
  'video': Icons.videocam_outlined,
  'audio': Icons.mic_none,
  'file': Icons.attach_file,
};
const modRu = {'text': 'текст', 'image': 'фото', 'video': 'видео', 'audio': 'аудио', 'file': 'файлы'};

Widget modIcons(BuildContext c, Set<String> mods, {double size = 16, bool dim = false}) {
  final col = Theme.of(c).colorScheme.onSurface;
  return Row(mainAxisSize: MainAxisSize.min, children: [
    for (final e in modIc.entries)
      if (dim || mods.contains(e.key))
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Tooltip(message: modRu[e.key]!, child: Icon(e.value, size: size, color: mods.contains(e.key) ? col : col.withAlpha(40))),
        ),
  ]);
}

String ctxShort(int? x) {
  if (x == null) return '?';
  if (x >= 1000000) return '${(x / 1000000).toStringAsFixed(x % 1000000 == 0 ? 0 : 1)}M';
  if (x >= 1000) return '${x ~/ 1000}K';
  return '$x';
}

List<InlineSpan> inl(String t, TextStyle s) {
  final out = <InlineSpan>[];
  final re = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`|\*([^*\s][^*]*?)\*');
  var pos = 0;
  for (final m in re.allMatches(t)) {
    if (m.start > pos) out.add(TextSpan(text: t.substring(pos, m.start), style: s));
    if (m[1] != null) {
      out.add(TextSpan(text: m[1], style: s.copyWith(fontWeight: FontWeight.w800)));
    } else if (m[2] != null) {
      out.add(TextSpan(text: m[2], style: s.copyWith(fontFamily: 'monospace', backgroundColor: Colors.black.withAlpha(50))));
    } else {
      out.add(TextSpan(text: m[3], style: s.copyWith(fontStyle: FontStyle.italic)));
    }
    pos = m.end;
  }
  if (pos < t.length) out.add(TextSpan(text: t.substring(pos), style: s));
  return out;
}

Widget md(String t, Color col) {
  final st = TextStyle(color: col, height: 1.4, fontSize: 15.5);
  final parts = t.split('```');
  final kids = <Widget>[];
  for (var i = 0; i < parts.length; i++) {
    if (i.isOdd) {
      var code = parts[i];
      final nl = code.indexOf('\n');
      if (nl >= 0 && nl < 20) code = code.substring(nl + 1);
      kids.add(Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Colors.black.withAlpha(60), borderRadius: BorderRadius.circular(12)),
        child: SelectableText(code.trimRight(), style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: col)),
      ));
    } else if (parts[i].trim().isNotEmpty) {
      final spans = <InlineSpan>[];
      final lines = parts[i].trim().split('\n');
      for (var j = 0; j < lines.length; j++) {
        var l = lines[j];
        var s = st;
        final h = RegExp(r'^#{1,6}\s+').firstMatch(l);
        if (h != null) {
          l = l.substring(h.end);
          s = st.copyWith(fontWeight: FontWeight.w800, fontSize: 17);
        }
        l = l.replaceFirstMapped(RegExp(r'^(\s*)[-*]\s+'), (m) => '${m[1]}• ');
        spans.addAll(inl(l, s));
        if (j < lines.length - 1) spans.add(TextSpan(text: '\n', style: s));
      }
      kids.add(SelectableText.rich(TextSpan(children: spans, style: st)));
    }
  }
  return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: kids);
}

Widget thumb(Att a, {double size = 100}) {
  if (a.kind == 'image') {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.memory(a.bytes, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(width: size, height: size, color: Colors.black26, child: const Icon(Icons.broken_image))),
    );
  }
  final ic = a.kind == 'video' ? Icons.videocam : a.kind == 'audio' ? Icons.audiotrack : Icons.insert_drive_file;
  return Container(
    width: size,
    height: size,
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(color: Colors.black.withAlpha(45), borderRadius: BorderRadius.circular(12)),
    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(ic, size: 28),
      const SizedBox(height: 4),
      Text(a.name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11)),
    ]),
  );
}

class ModelPicker extends StatefulWidget {
  final Prov p;
  const ModelPicker(this.p, {super.key});
  @override
  State<ModelPicker> createState() => _MPState();
}

class _MPState extends State<ModelPicker> {
  List<MInfo> all = [];
  final chk = <String, String>{};
  String q = '';
  bool loading = true, onlyFree = false, checking = false, legend = true;
  String? err;

  @override
  void initState() {
    super.initState();
    init();
  }

  Future<void> init() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final l = await listModels(widget.p);
      for (final m in l) {
        final v = sp.getString('c_${widget.p.id}_${m.id}');
        if (v != null) chk[m.id] = v;
      }
      all = l;
    } catch (e) {
      err = '$e';
    }
    if (mounted) setState(() => loading = false);
  }

  List<MInfo> get vis => all.where((m) {
        if (!m.id.toLowerCase().contains(q.toLowerCase())) return false;
        if (onlyFree) {
          final s = chk[m.id];
          if (s == 'paid' || s == 'gone') return false;
          if (m.free == false && s != 'ok') return false;
        }
        return true;
      }).toList();

  (IconData, Color, String) st(MInfo m) {
    switch (chk[m.id]) {
      case 'ok': return (Icons.check_circle, Colors.green, 'работает бесплатно');
      case 'paid': return (Icons.paid, Colors.orange, 'нужен платный тариф');
      case 'gone': return (Icons.block, Colors.red, 'недоступна');
      case 'busy': return (Icons.hourglass_bottom, Colors.amber, 'лимит на сейчас');
      case 'err': return (Icons.error_outline, Colors.red, 'ошибка проверки');
      case '…': return (Icons.sync, Colors.blueGrey, 'проверяю');
    }
    if (m.free == true) return (Icons.check_circle_outline, Colors.green, 'бесплатная');
    if (m.free == false) return (Icons.paid_outlined, Colors.orange, 'платная');
    return (Icons.help_outline, Colors.grey, 'не проверена');
  }

  Future<void> check(String id) async {
    setState(() => chk[id] = '…');
    final r = await probe(widget.p, id);
    (await SharedPreferences.getInstance()).setString('c_${widget.p.id}_$id', r);
    if (mounted) setState(() => chk[id] = r);
  }

  Future<void> checkAll() async {
    setState(() => checking = true);
    for (final m in vis.take(20)) {
      if (!mounted) return;
      await check(m.id);
      await Future.delayed(const Duration(seconds: 1));
    }
    if (mounted) setState(() => checking = false);
  }

  Widget legendRow(BuildContext c) {
    final col = Theme.of(c).colorScheme.onSurface;
    Widget it(IconData i, Color k, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(i, size: 15, color: k),
          const SizedBox(width: 3),
          Text(t, style: const TextStyle(fontSize: 11)),
        ]);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Wrap(spacing: 12, runSpacing: 4, children: [
        it(Icons.check_circle, Colors.green, 'бесплатно'),
        it(Icons.paid, Colors.orange, 'платно'),
        it(Icons.block, Colors.red, 'недоступна'),
        it(Icons.help_outline, Colors.grey, 'не проверена'),
        for (final e in modIc.entries) it(e.value, col, modRu[e.key]!),
        it(Icons.memory, col, 'контекст'),
      ]),
    );
  }

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    final list = vis;
    return SizedBox(
      height: MediaQuery.of(c).size.height * .88,
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 10, 14, MediaQuery.of(c).viewInsets.bottom),
        child: Column(children: [
          Container(width: 40, height: 4, margin: const EdgeInsets.only(bottom: 8), decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(2))),
          Row(children: [
            Expanded(child: Text('Модель · ${widget.p.name}', style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
            IconButton(icon: Icon(legend ? Icons.info : Icons.info_outline), tooltip: 'Обозначения', onPressed: () => setState(() => legend = !legend)),
          ]),
          TextField(
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'Поиск или своя модель',
              filled: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
            ),
            onChanged: (v) => setState(() => q = v),
          ),
          AnimatedSize(duration: const Duration(milliseconds: 250), child: legend ? legendRow(c) : const SizedBox(width: double.infinity)),
          Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            FilterChip(label: const Text('Только бесплатные'), selected: onlyFree, onSelected: (v) => setState(() => onlyFree = v)),
            TextButton.icon(
              onPressed: checking ? null : checkAll,
              icon: const Icon(Icons.fact_check_outlined),
              label: Text(checking ? 'Проверяю...' : 'Проверить все (до 20)'),
            ),
          ]),
          if (loading) const Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()),
          if (err != null) Padding(padding: const EdgeInsets.all(8), child: Text('Не удалось загрузить список: $err')),
          if (q.trim().isNotEmpty)
            ListTile(
              leading: const Icon(Icons.edit),
              title: Text('Использовать: ${q.trim()}'),
              onTap: () => Navigator.pop(c, MInfo(q.trim(), mod: guessMods(widget.p, q.trim()))),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) {
                final m = list[i];
                final sel = m.id == widget.p.model;
                final s = st(m);
                return Card(
                  elevation: 0,
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  color: sel ? cs.primaryContainer : cs.surfaceContainerHighest.withAlpha(110),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => Navigator.pop(c, m),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 2, 10),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Tooltip(message: s.$3, child: Icon(s.$1, color: s.$2, size: 20)),
                          const SizedBox(width: 8),
                          Expanded(child: Text(m.id, style: const TextStyle(fontWeight: FontWeight.w600))),
                          if (sel) Icon(Icons.check, color: cs.primary),
                          IconButton(icon: const Icon(Icons.speed), tooltip: 'Проверить', onPressed: () => check(m.id)),
                        ]),
                        Row(children: [
                          Icon(Icons.memory, size: 15, color: cs.onSurfaceVariant),
                          const SizedBox(width: 3),
                          Text(ctxShort(m.ctx), style: const TextStyle(fontSize: 12)),
                          const SizedBox(width: 14),
                          modIcons(c, m.mod, size: 17, dim: true),
                        ]),
                      ]),
                    ),
                  ),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}

ThemeData _theme(Brightness b) => ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF7C5CFF), brightness: b),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    );

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext c) => ValueListenableBuilder<ThemeMode>(
        valueListenable: themeMode,
        builder: (_, m, __) => MaterialApp(
          title: 'Free AI',
          debugShowCheckedModeBanner: false,
          theme: _theme(Brightness.light),
          darkTheme: _theme(Brightness.dark),
          themeMode: m,
          home: const Chat(),
        ),
      );
}

class TypingDots extends StatefulWidget {
  const TypingDots({super.key});
  @override
  State<TypingDots> createState() => _TDState();
}

class _TDState extends State<TypingDots> with SingleTickerProviderStateMixin {
  late final AnimationController a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat();
  @override
  void dispose() {
    a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => AnimatedBuilder(
        animation: a,
        builder: (_, __) => Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 3; i++)
            Transform.translate(
              offset: Offset(0, -6 * math.max(0.0, math.sin(a.value * 2 * math.pi - i * 0.9))),
              child: Container(
                width: 9,
                height: 9,
                margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
                decoration: BoxDecoration(shape: BoxShape.circle, color: Theme.of(c).colorScheme.primary.withAlpha(200)),
              ),
            ),
        ]),
      );
}

class Chat extends StatefulWidget {
  const Chat({super.key});
  @override
  State<Chat> createState() => _ChatState();
}

class _ChatState extends State<Chat> {
  final hist = <Msg>[];
  final atts = <Att>[];
  final ctl = TextEditingController();
  final scroll = ScrollController();
  Prov cur = provs.first;
  bool busy = false;
  static const ideas = ['Объясни простыми словами, как работает ИИ', 'Придумай идею для мини-проекта', 'Составь план тренировок на неделю', 'Напиши короткий стих про осень'];

  @override
  void initState() {
    super.initState();
    ctl.addListener(() => setState(() {}));
    load();
  }

  void snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    for (final p in provs) {
      p.key = sp.getString('k_${p.id}') ?? '';
      p.model = sp.getString('m_${p.id}') ?? p.model;
      p.mods = (sp.getStringList('mm_${p.id}') ?? guessMods(p, p.model).toList()).toSet();
    }
    final last = sp.getString('cur');
    cur = provs.firstWhere((p) => p.id == last, orElse: () => provs.first);
    themeMode.value = ThemeMode.values.firstWhere((e) => e.name == sp.getString('theme'), orElse: () => ThemeMode.system);
    setState(() {});
  }

  Future<void> cycleTheme() async {
    final n = {ThemeMode.system: ThemeMode.light, ThemeMode.light: ThemeMode.dark, ThemeMode.dark: ThemeMode.system}[themeMode.value]!;
    themeMode.value = n;
    (await SharedPreferences.getInstance()).setString('theme', n.name);
    snack(n == ThemeMode.system ? 'Тема: как в телефоне' : n == ThemeMode.light ? 'Тема: светлая' : 'Тема: тёмная');
  }

  void toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (scroll.hasClients) {
          scroll.animateTo(scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
        }
      });

  Future<void> addAtt(String name, Uint8List b, String mime) async {
    final k = kindOf(mime);
    if (k == 'text' && b.contains(0)) {
      snack('Этот формат файла не поддерживается');
      return;
    }
    if (atts.fold<int>(0, (s, a) => s + a.bytes.length) + b.length > 18 * 1024 * 1024) {
      snack('Слишком большие вложения (лимит около 18 МБ)');
      return;
    }
    setState(() => atts.add(Att(name, mime, k, b)));
  }

  Future<void> pickPhoto(ImageSource s) async {
    final x = await ImagePicker().pickImage(source: s, maxWidth: 2048, imageQuality: 88);
    if (x == null) return;
    final mt = mimeOf(x.name);
    await addAtt(x.name, await x.readAsBytes(), mt.startsWith('image/') ? mt : 'image/jpeg');
  }

  Future<void> pickVideo() async {
    final x = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (x == null) return;
    final mt = mimeOf(x.name);
    await addAtt(x.name, await x.readAsBytes(), mt.startsWith('video/') ? mt : 'video/mp4');
  }

  Future<void> pickFiles() async {
    final r = await FilePicker.platform.pickFiles(withData: true, allowMultiple: true);
    if (r == null) return;
    for (final f in r.files) {
      if (f.bytes != null) await addAtt(f.name, f.bytes!, mimeOf(f.name));
    }
  }

  Widget attachBtn(IconData i, String t, Future<void> Function() f) => InkResponse(
        onTap: () {
          Navigator.pop(context);
          f();
        },
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 58, height: 58, decoration: const BoxDecoration(gradient: brand, shape: BoxShape.circle), child: Icon(i, color: Colors.white)),
          const SizedBox(height: 6),
          Text(t),
        ]),
      );

  void attachSheet() => showModalBottomSheet(
        context: context,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        builder: (_) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Прикрепить', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 18),
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                attachBtn(Icons.photo_library_rounded, 'Фото', () => pickPhoto(ImageSource.gallery)),
                attachBtn(Icons.photo_camera_rounded, 'Камера', () => pickPhoto(ImageSource.camera)),
                attachBtn(Icons.videocam_rounded, 'Видео', pickVideo),
                attachBtn(Icons.insert_drive_file_rounded, 'Файл', pickFiles),
              ]),
              const SizedBox(height: 18),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Text('Эта модель принимает: ', style: TextStyle(fontSize: 12)),
                modIcons(context, cur.mods, size: 17),
              ]),
            ]),
          ),
        ),
      );

  Future<void> send() async {
    var t = ctl.text.trim();
    if ((t.isEmpty && atts.isEmpty) || busy) return;
    if (cur.key.isEmpty) {
      await settings();
      if (cur.key.isEmpty) return;
    }
    final miss = {for (final a in atts) if (a.kind != 'text') a.kind}.where((k) => !cur.mods.contains(k)).toList();
    if (miss.isNotEmpty) {
      snack('Модель ${cur.model} не принимает: ${miss.map((k) => kindRu[k]).join(', ')}. Выберите другую: иконки показывают, что она умеет.');
      return;
    }
    if (t.isEmpty) t = 'Опиши вложение.';
    HapticFeedback.lightImpact();
    ctl.clear();
    setState(() {
      hist.add(Msg('user', t, List.of(atts)));
      atts.clear();
      busy = true;
    });
    toBottom();
    try {
      final a = await ask(cur, hist);
      hist.add(Msg('assistant', a));
    } catch (e) {
      hist.add(Msg('assistant', 'Ошибка: $e'));
    }
    setState(() => busy = false);
    toBottom();
  }

  Future<void> pickModel() async {
    if (cur.key.isEmpty) {
      await settings();
      if (cur.key.isEmpty) return;
    }
    final m = await showModalBottomSheet<MInfo>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => ModelPicker(cur),
    );
    if (m != null) {
      setState(() {
        cur.model = m.id;
        cur.mods = m.mod;
      });
      final sp = await SharedPreferences.getInstance();
      sp.setString('m_${cur.id}', m.id);
      sp.setStringList('mm_${cur.id}', m.mod.toList());
    }
  }

  Future<void> settings() async {
    await Navigator.push(context, fade(const Settings()));
    setState(() {});
  }

  Widget header(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 4),
      child: Column(children: [
        Row(children: [
          PopupMenuButton<Prov>(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            onSelected: (p) async {
              setState(() => cur = p);
              (await SharedPreferences.getInstance()).setString('cur', p.id);
            },
            itemBuilder: (_) => provs
                .map((p) => PopupMenuItem(
                      value: p,
                      child: Row(children: [
                        CircleAvatar(radius: 6, backgroundColor: pc(p)),
                        const SizedBox(width: 10),
                        Text(p.name),
                        if (p.key.isNotEmpty) const Padding(padding: EdgeInsets.only(left: 8), child: Icon(Icons.vpn_key, size: 14)),
                      ]),
                    ))
                .toList(),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: pc(cur).withAlpha(35), borderRadius: BorderRadius.circular(22), border: Border.all(color: pc(cur).withAlpha(130))),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                CircleAvatar(radius: 6, backgroundColor: pc(cur)),
                const SizedBox(width: 8),
                Text(cur.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                const Icon(Icons.expand_more),
              ]),
            ),
          ),
          const Spacer(),
          ValueListenableBuilder<ThemeMode>(
            valueListenable: themeMode,
            builder: (_, m, __) => IconButton(
              icon: Icon(m == ThemeMode.system ? Icons.brightness_auto : m == ThemeMode.light ? Icons.light_mode : Icons.dark_mode),
              tooltip: 'Тема',
              onPressed: cycleTheme,
            ),
          ),
          IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Очистить', onPressed: () => setState(hist.clear)),
          IconButton(icon: const Icon(Icons.key_rounded), tooltip: 'Ключи', onPressed: settings),
        ]),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.of(c).size.width - 40),
            child: ActionChip(
              avatar: Icon(Icons.tune, size: 18, color: cs.primary),
              label: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: Text(cur.model, overflow: TextOverflow.ellipsis)),
                const SizedBox(width: 10),
                modIcons(c, cur.mods, size: 15),
              ]),
              onPressed: pickModel,
              shape: StadiumBorder(side: BorderSide(color: cs.outlineVariant)),
            ),
          ),
        ),
      ]),
    );
  }

  Widget empty(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    return Center(
      key: const ValueKey('e'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 800),
            curve: Curves.elasticOut,
            builder: (_, v, ch) => Transform.scale(scale: v, child: ch),
            child: Container(
              width: 88,
              height: 88,
              decoration: const BoxDecoration(gradient: brand, shape: BoxShape.circle, boxShadow: [BoxShadow(color: Color(0x667C5CFF), blurRadius: 32, spreadRadius: 2)]),
              child: const Icon(Icons.auto_awesome, color: Colors.white, size: 42),
            ),
          ),
          const SizedBox(height: 22),
          Text('Чем помочь?', style: Theme.of(c).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(cur.key.isEmpty ? 'Добавьте бесплатный ключ ${cur.name}, чтобы начать' : 'Напишите вопрос, прикрепите файл или выберите идею',
              textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 22),
          if (cur.key.isEmpty)
            FilledButton.icon(onPressed: settings, icon: const Icon(Icons.key_rounded), label: const Text('Добавить ключ'))
          else
            Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
              for (var i = 0; i < ideas.length; i++)
                pop(ActionChip(label: Text(ideas[i]), onPressed: () { ctl.text = ideas[i]; send(); }), ms: 400 + i * 130),
            ]),
        ]),
      ),
    );
  }

  Widget bubble(BuildContext c, bool u, Widget child, {String? copy}) {
    final cs = Theme.of(c).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5),
      constraints: BoxConstraints(maxWidth: MediaQuery.of(c).size.width * .84),
      child: Column(crossAxisAlignment: u ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            gradient: u ? brand : null,
            color: u ? null : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(20),
              topRight: const Radius.circular(20),
              bottomLeft: Radius.circular(u ? 20 : 4),
              bottomRight: Radius.circular(u ? 4 : 20),
            ),
            boxShadow: [BoxShadow(color: Colors.black.withAlpha(22), blurRadius: 8, offset: const Offset(0, 2))],
          ),
          child: child,
        ),
        if (copy != null)
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              Clipboard.setData(ClipboardData(text: copy));
              snack('Скопировано');
            },
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.copy_rounded, size: 14, color: cs.onSurfaceVariant),
                const SizedBox(width: 4),
                Text('Копировать', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget msgs(BuildContext c) => ListView.builder(
        key: const ValueKey('m'),
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        itemCount: hist.length + (busy ? 1 : 0),
        itemBuilder: (_, i) {
          if (i == hist.length) return Align(alignment: Alignment.centerLeft, child: bubble(c, false, const TypingDots()));
          final m = hist[i];
          final u = m.role == 'user';
          final content = u
              ? Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                  if (m.atts.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Wrap(spacing: 6, runSpacing: 6, children: m.atts.map((a) => thumb(a)).toList())),
                  md(m.text, Colors.white),
                ])
              : md(m.text, Theme.of(c).colorScheme.onSurface);
          return pop(Align(alignment: u ? Alignment.centerRight : Alignment.centerLeft, child: bubble(c, u, content, copy: u ? null : m.text)));
        },
      );

  Widget attStrip() => AnimatedSize(
        duration: const Duration(milliseconds: 250),
        child: atts.isEmpty
            ? const SizedBox(width: double.infinity)
            : SizedBox(
                height: 84,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  itemCount: atts.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => Stack(children: [
                    thumb(atts[i], size: 76),
                    Positioned(
                      right: 0,
                      top: 0,
                      child: GestureDetector(
                        onTap: () => setState(() => atts.removeAt(i)),
                        child: const CircleAvatar(radius: 10, backgroundColor: Colors.black54, child: Icon(Icons.close, size: 13, color: Colors.white)),
                      ),
                    ),
                  ]),
                ),
              ),
      );

  Widget input(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    final has = ctl.text.trim().isNotEmpty || atts.isNotEmpty;
    final on = has || busy;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      attStrip(),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(28),
            boxShadow: [BoxShadow(color: Colors.black.withAlpha(30), blurRadius: 16, offset: const Offset(0, 4))],
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Padding(padding: const EdgeInsets.only(bottom: 4), child: IconButton(icon: Icon(Icons.add_circle_outline_rounded, color: cs.primary), tooltip: 'Прикрепить', onPressed: attachSheet)),
            Expanded(
              child: TextField(
                controller: ctl,
                minLines: 1,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: 'Сообщение...', border: InputBorder.none),
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              margin: const EdgeInsets.all(4),
              width: 44,
              height: 44,
              decoration: BoxDecoration(gradient: on ? brand : null, color: on ? null : cs.surfaceContainerHighest, shape: BoxShape.circle),
              child: IconButton(
                onPressed: send,
                icon: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: busy
                      ? const SizedBox(key: ValueKey('b'), width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Icon(Icons.arrow_upward_rounded, key: const ValueKey('s'), color: has ? Colors.white : cs.onSurfaceVariant),
                ),
              ),
            ),
          ]),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext c) {
    final dark = Theme.of(c).brightness == Brightness.dark;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: dark ? const [Color(0xFF120F22), Color(0xFF1B1233)] : const [Color(0xFFF1ECFF), Color(0xFFFFFFFF)],
          ),
        ),
        child: SafeArea(
          child: Column(children: [
            header(c),
            Expanded(child: AnimatedSwitcher(duration: const Duration(milliseconds: 300), child: hist.isEmpty && !busy ? empty(c) : msgs(c))),
            input(c),
          ]),
        ),
      ),
    );
  }
}

class Settings extends StatelessWidget {
  const Settings({super.key});

  Widget card(BuildContext c, Prov p) => Card(
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 14),
        color: Theme.of(c).colorScheme.surfaceContainerHighest.withAlpha(110),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              CircleAvatar(radius: 8, backgroundColor: pc(p)),
              const SizedBox(width: 10),
              Text(p.name, style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 6),
            SelectableText('Бесплатный ключ: ${p.keyUrl}', style: Theme.of(c).textTheme.bodySmall),
            const SizedBox(height: 12),
            TextFormField(
              initialValue: p.key,
              obscureText: true,
              decoration: InputDecoration(
                labelText: 'API-ключ',
                prefixIcon: const Icon(Icons.key_rounded),
                filled: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
              onChanged: (v) async {
                p.key = v.trim();
                (await SharedPreferences.getInstance()).setString('k_${p.id}', p.key);
              },
            ),
            const SizedBox(height: 10),
            TextFormField(
              initialValue: p.model,
              decoration: InputDecoration(
                labelText: 'Модель',
                prefixIcon: const Icon(Icons.tune),
                filled: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
              onChanged: (v) async {
                p.model = v.trim();
                p.mods = guessMods(p, p.model);
                final sp = await SharedPreferences.getInstance();
                sp.setString('m_${p.id}', p.model);
                sp.setStringList('mm_${p.id}', p.mods.toList());
              },
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext c) => Scaffold(
        appBar: AppBar(title: const Text('Ключи и модели', style: TextStyle(fontWeight: FontWeight.w700))),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          for (var i = 0; i < provs.length; i++) pop(card(c, provs[i]), ms: 300 + i * 90),
        ]),
      );
}
