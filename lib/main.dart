import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  GestureBinding.instance.resamplingEnabled = true;
  runApp(const App());
}

class Prov {
  final String id, name, url, keyUrl;
  final bool gemini;
  String model, key = '';
  Set<String> mods = {'text'};
  bool custom = false;
  bool paid = false; // куплены токены / платный тариф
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
int typeSpeed = 1; // фиксированная небольшая скорость печати (1 медленно ... 4 мгновенно)
String sysPrompt = '';
bool webSearch = false;

class Att {
  final String name, mime, kind;
  final Uint8List bytes;
  Att(this.name, this.mime, this.kind, this.bytes);
}

class Msg {
  final String role;
  String text;
  bool live = false;
  String extra = '';
  String prov = '', model = '';
  int ts = 0;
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
  if (full && m.extra.isNotEmpty) b.write('\n\n${m.extra}');
  return b.toString();
}

Future<String> fetchPage(String u) async {
  final r = await http.get(Uri.parse(u), headers: {'User-Agent': 'Mozilla/5.0 (Android) FreeAI'}).timeout(const Duration(seconds: 15));
  if (r.statusCode != 200) throw 'HTTP ${r.statusCode}';
  var t = utf8.decode(r.bodyBytes, allowMalformed: true);
  t = t
      .replaceAll(RegExp(r'<(script|style|noscript|svg)[^>]*>.*?</\1>', dotAll: true, caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return t.length > 12000 ? t.substring(0, 12000) : t;
}

Future<String> wikiSearch(String q) async {
  final lang = RegExp(r'[а-яё]', caseSensitive: false).hasMatch(q) ? 'ru' : 'en';
  final qq = q.length > 100 ? q.substring(0, 100) : q;
  final head = {'User-Agent': 'FreeAI/1.0'};
  final r = await http
      .get(Uri.parse('https://$lang.wikipedia.org/w/api.php?action=query&list=search&srsearch=${Uri.encodeQueryComponent(qq)}&format=json&srlimit=2'), headers: head)
      .timeout(const Duration(seconds: 12));
  final j = jsonDecode(utf8.decode(r.bodyBytes));
  final b = StringBuffer();
  for (final it in (j['query']['search'] as List)) {
    final title = '${it['title']}';
    final sr = await http
        .get(Uri.parse('https://$lang.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent(title)}'), headers: head)
        .timeout(const Duration(seconds: 12));
    if (sr.statusCode == 200) {
      final sj = jsonDecode(utf8.decode(sr.bodyBytes));
      b.writeln('• $title: ${sj['extract']}');
    }
  }
  return b.toString();
}

http.Request _req(Prov p, List<Msg> h) {
  final head = {'Content-Type': 'application/json'};
  final last = h.length - 1;
  late Uri uri;
  late Map<String, dynamic> body;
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
    uri = Uri.parse('${p.url}/${p.model}:streamGenerateContent?alt=sse');
    body = {'contents': contents};
    body['systemInstruction'] = {'parts': [{'text': sysEff()}]};
    if (webSearch) body['tools'] = [{'google_search': {}}];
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
    msgs.insert(0, {'role': 'system', 'content': sysEff()});
    uri = Uri.parse(p.url);
    body = {'model': p.model, 'messages': msgs, 'stream': true};
  }
  return http.Request('POST', uri)
    ..headers.addAll(head)
    ..body = jsonEncode(body);
}

// Потоковый ответ: куски текста приходят по мере генерации.
Stream<String> askStream(Prov p, List<Msg> h) async* {
  final client = http.Client();
  try {
    final res = await client.send(_req(p, h));
    if (res.statusCode != 200) {
      final b = await res.stream.bytesToString();
      var m = b;
      try {
        final j = jsonDecode(b);
        final e = j is List ? j[0]['error'] : j['error'];
        if (e is Map) m = '${e['message']}';
      } catch (_) {}
      throw m;
    }
    final lines = res.stream.transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final d = line.substring(5).trim();
      if (d.isEmpty || d == '[DONE]') continue;
      try {
        final j = jsonDecode(d);
        String t = '';
        if (p.gemini) {
          final parts = j['candidates']?[0]?['content']?['parts'];
          if (parts is List) {
            for (final x in parts) {
              if (x['thought'] != true && x['text'] is String) t += x['text'];
            }
          }
        } else {
          final c = j['choices']?[0]?['delta']?['content'];
          if (c is String) t = c;
        }
        if (t.isNotEmpty) yield t;
      } catch (_) {}
    }
  } finally {
    client.close();
  }
}

class MInfo {
  final String id;
  final int? ctx;
  final Set<String> mod;
  final bool? free;
  MInfo(this.id, {this.ctx, this.mod = const {'text'}, this.free});
}

int? _n(dynamic v) => v is num ? v.toInt() : null;

// Модель бесплатная, если в названии есть «free» (например glm-5.3-flash:free).
bool? freeByName(String id) => RegExp(r'(^|[:/_.\-])free($|[:/_.\-])', caseSensitive: false).hasMatch(id) ? true : null;

// Если сервис сообщает цену (как OpenRouter), используем её.
bool? priceFree(dynamic m) {
  final pr = m is Map ? m['pricing'] : null;
  if (pr is Map) return '${pr['prompt']}' == '0' && '${pr['completion']}' == '0';
  return null;
}

Set<String>? modsOf(dynamic m) {
  final a = m is Map ? m['architecture'] : null;
  final im = a is Map ? a['input_modalities'] : null;
  if (im is List && im.isNotEmpty) return im.map((e) => e.toString()).toSet();
  return null;
}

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
          free: ('${pr['prompt']}' == '0' && '${pr['completion']}' == '0') || freeByName(m['id'].toString()) == true));
    }
  } else if (p.id == 'mistral') {
    for (final m in j['data']) {
      final v = m['capabilities']?['vision'] == true;
      out.add(MInfo(m['id'].toString(),
          ctx: _n(m['max_context_length']), mod: v ? {'text', 'image'} : {'text'}, free: freeByName(m['id'].toString())));
    }
  } else {
    for (final m in j['data']) {
      final id = m['id'].toString();
      if (id.contains('whisper') || id.contains('tts') || id.contains('playai')) continue;
      final v = id.contains('vision') || id.contains('llama-4');
      out.add(MInfo(id,
          ctx: _n(m['context_window'] ?? m['context_length']),
          mod: modsOf(m) ?? (v ? {'text', 'image'} : {'text'}),
          free: freeByName(id) ?? priceFree(m)));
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

LinearGradient brand = const LinearGradient(
    colors: [Color(0xFF7C5CFF), Color(0xFFFF6FB1)], begin: Alignment.topLeft, end: Alignment.bottomRight);
Color onBrand = Colors.white;

class PV {
  final Color bg, card, card2, fg, a, b;
  const PV(this.bg, this.card, this.card2, this.fg, this.a, this.b);
}

class Pal {
  final String id, name;
  final PV d, l;
  const Pal(this.id, this.name, this.d, this.l);
  PV v(bool dark) => dark ? d : l;
}

// У каждой темы две версии: тёмная и светлая (выбираются кнопками Авто / Светлая / Тёмная).
const pals = <Pal>[
  Pal('amoled', 'AMOLED',
      PV(Color(0xFF000000), Color(0xFF0E0E10), Color(0xFF1A1A1E), Color(0xFFEDEDED), Color(0xFF8B7CFF), Color(0xFFFF6FB1)),
      PV(Color(0xFFFFFFFF), Color(0xFFF4F4F6), Color(0xFFE9E9EE), Color(0xFF111111), Color(0xFF6C5CE7), Color(0xFFE8478F))),
  Pal('tokyo', 'Tokyo Night',
      PV(Color(0xFF1A1B26), Color(0xFF24283B), Color(0xFF2F334D), Color(0xFFC0CAF5), Color(0xFF7AA2F7), Color(0xFFBB9AF7)),
      PV(Color(0xFFE1E2E7), Color(0xFFD5D6DB), Color(0xFFC4C8DA), Color(0xFF343B58), Color(0xFF2E7DE9), Color(0xFF9854F1))),
  Pal('catppuccin', 'Catppuccin',
      PV(Color(0xFF1E1E2E), Color(0xFF313244), Color(0xFF45475A), Color(0xFFCDD6F4), Color(0xFFCBA6F7), Color(0xFFF38BA8)),
      PV(Color(0xFFEFF1F5), Color(0xFFE6E9EF), Color(0xFFDCE0E8), Color(0xFF4C4F69), Color(0xFF8839EF), Color(0xFFEA76CB))),
  Pal('gruvbox', 'Gruvbox',
      PV(Color(0xFF282828), Color(0xFF3C3836), Color(0xFF504945), Color(0xFFEBDBB2), Color(0xFFD65D0E), Color(0xFFD79921)),
      PV(Color(0xFFFBF1C7), Color(0xFFEBDBB2), Color(0xFFD5C4A1), Color(0xFF3C3836), Color(0xFFAF3A03), Color(0xFFB57614))),
  Pal('nord', 'Nord',
      PV(Color(0xFF2E3440), Color(0xFF3B4252), Color(0xFF434C5E), Color(0xFFECEFF4), Color(0xFF5E81AC), Color(0xFF88C0D0)),
      PV(Color(0xFFECEFF4), Color(0xFFE5E9F0), Color(0xFFD8DEE9), Color(0xFF2E3440), Color(0xFF5E81AC), Color(0xFF81A1C1))),
  Pal('dracula', 'Dracula',
      PV(Color(0xFF282A36), Color(0xFF343746), Color(0xFF44475A), Color(0xFFF8F8F2), Color(0xFF9D6FF0), Color(0xFFFF79C6)),
      PV(Color(0xFFFFFBEB), Color(0xFFF5EFD9), Color(0xFFECE6CF), Color(0xFF1F1F1F), Color(0xFF644AC9), Color(0xFFA3144D))),
  Pal('onedark', 'One Dark',
      PV(Color(0xFF282C34), Color(0xFF323842), Color(0xFF3E4451), Color(0xFFABB2BF), Color(0xFF4D8FD6), Color(0xFFC678DD)),
      PV(Color(0xFFFAFAFA), Color(0xFFF0F0F1), Color(0xFFE5E5E6), Color(0xFF383A42), Color(0xFF4078F2), Color(0xFFA626A4))),
  Pal('rosepine', 'Rosé Pine',
      PV(Color(0xFF191724), Color(0xFF1F1D2E), Color(0xFF26233A), Color(0xFFE0DEF4), Color(0xFF9F7BD6), Color(0xFFD7827E)),
      PV(Color(0xFFFAF4ED), Color(0xFFFFFAF3), Color(0xFFF2E9E1), Color(0xFF575279), Color(0xFF907AA9), Color(0xFFD7827E))),
  Pal('solar', 'Solarized',
      PV(Color(0xFF002B36), Color(0xFF073642), Color(0xFF0F4552), Color(0xFF93A1A1), Color(0xFF268BD2), Color(0xFF2AA198)),
      PV(Color(0xFFFDF6E3), Color(0xFFEEE8D5), Color(0xFFE4DDC8), Color(0xFF586E75), Color(0xFF268BD2), Color(0xFF2AA198))),
  Pal('matrix', 'Matrix',
      PV(Color(0xFF000000), Color(0xFF07110A), Color(0xFF0D1F12), Color(0xFFB7F7C6), Color(0xFF00A844), Color(0xFF00E676)),
      PV(Color(0xFFF1FFF4), Color(0xFFE1F7E7), Color(0xFFCFEFD8), Color(0xFF0B3D1E), Color(0xFF00873A), Color(0xFF00B35A))),
];

Pal? palOf(String id) {
  if (id == 'latte') id = 'catppuccin';
  for (final p in pals) {
    if (p.id == id) return p;
  }
  return null;
}

const _fileCh = MethodChannel('freeai/files');

const fileHint =
    'Если пользователь просит файл, скрипт или большой фрагмент кода, выдавай его отдельным блоком кода и после названия языка пиши имя файла, например ```python main.py. Приложение покажет под блоком кнопки «Копировать» и «Файл» (сохранение в Загрузки). Не пиши, что не умеешь отправлять файлы: просто оформи содержимое файла таким блоком.';

String sysEff() => sysPrompt.isEmpty ? fileHint : '$sysPrompt\n\n$fileHint';

String extForLang(String l) =>
    const {
      'python': 'py', 'py': 'py', 'dart': 'dart', 'javascript': 'js', 'js': 'js', 'typescript': 'ts', 'ts': 'ts',
      'html': 'html', 'css': 'css', 'json': 'json', 'kotlin': 'kt', 'kt': 'kt', 'java': 'java', 'c': 'c', 'cpp': 'cpp',
      'c++': 'cpp', 'csharp': 'cs', 'cs': 'cs', 'go': 'go', 'rust': 'rs', 'rs': 'rs', 'bash': 'sh', 'sh': 'sh',
      'shell': 'sh', 'zsh': 'sh', 'markdown': 'md', 'md': 'md', 'yaml': 'yml', 'yml': 'yml', 'xml': 'xml', 'sql': 'sql',
      'csv': 'csv', 'php': 'php', 'ruby': 'rb', 'swift': 'swift', 'lua': 'lua', 'toml': 'toml', 'ini': 'ini', 'tex': 'tex', 'latex': 'tex',
    }[l] ??
    'txt';

// Сохраняет файл в «Загрузки/FreeAI» (через родную часть приложения на Android 10+).
Future<void> saveAndTell(BuildContext ctx, String name, String text) async {
  final m = ScaffoldMessenger.of(ctx);
  try {
    final path = await _fileCh.invokeMethod<String>('save', {'name': name, 'data': Uint8List.fromList(utf8.encode(text))});
    m.showSnackBar(SnackBar(content: Text('Сохранено: ${path ?? name}')));
  } catch (e) {
    m.showSnackBar(SnackBar(content: Text('Не удалось сохранить файл: $e')));
  }
}

String normUrl(String u) {
  u = u.trim();
  if (!u.startsWith('http')) u = 'https://$u';
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  if (u.endsWith('/chat/completions')) return u;
  if (u.endsWith('/models')) u = u.substring(0, u.length - 7);
  return '$u/chat/completions';
}

// Название сервиса по адресу: без «api», без окончания «app», подчёркивания вместо пробелов.
String nameFromUrl(String u) {
  final host = (Uri.tryParse(u)?.host ?? u).toLowerCase();
  if (RegExp(r'^[\d.]+$').hasMatch(host) || host == 'localhost') return 'Локальный ИИ';
  final parts = host.split('.').where((x) => x.isNotEmpty).toList();
  if (parts.length > 1) parts.removeLast();
  if (parts.length > 1 && const {'co', 'com', 'org', 'net'}.contains(parts.last)) parts.removeLast();
  const pre = {'www', 'api', 'chat', 'llm', 'gateway', 'inference'};
  while (parts.length > 1 && pre.contains(parts.first)) {
    parts.removeAt(0);
  }
  var n = parts.isEmpty ? '' : parts.last;
  n = n.replaceAll('_', ' ').replaceAll('-', ' ').replaceFirst(RegExp(r'\s*app$'), '').trim();
  n = n.split(' ').where((w) => w.isNotEmpty).map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');
  return n.isEmpty ? 'Свой API' : n;
}

Future<void> saveCustom() async {
  final sp = await SharedPreferences.getInstance();
  sp.setString('custom', jsonEncode([for (final p in provs.where((x) => x.custom)) {'id': p.id, 'name': p.name, 'url': p.url}]));
}

final paletteId = ValueNotifier<String>('aurora');
final fontScale = ValueNotifier<double>(1.0);

bool effDark() =>
    themeMode.value == ThemeMode.dark ||
    (themeMode.value == ThemeMode.system && WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark);

void applyBrand(String id, [bool? dark]) {
  final v = palOf(id)?.v(dark ?? effDark());
  final a = v?.a ?? const Color(0xFF7C5CFF);
  final b = v?.b ?? const Color(0xFFFF6FB1);
  brand = LinearGradient(colors: [a, b], begin: Alignment.topLeft, end: Alignment.bottomRight);
  onBrand = Color.lerp(a, b, .5)!.computeLuminance() > .5 ? const Color(0xFF111111) : Colors.white;
}

Color pc(Prov p) => const {
      'gemini': Color(0xFF4285F4),
      'groq': Color(0xFFF55036),
      'mistral': Color(0xFFFA520F),
      'openrouter': Color(0xFF6467F2),
      'cerebras': Color(0xFF0E7C86),
    }[p.id] ??
    Colors.primaries[p.id.hashCode.abs() % Colors.primaries.length];

Widget pop(Widget child, {int ms = 280}) => TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: ms),
      curve: Curves.easeOutCubic,
      builder: (_, v, ch) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 24 * (1 - v)), child: ch)),
      child: child,
    );

Route<T> fade<T>(Widget w) => PageRouteBuilder<T>(
      pageBuilder: (_, __, ___) => w,
      transitionDuration: const Duration(milliseconds: 220),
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

List<InlineSpan> inl(String t, TextStyle s, {bool math = true}) {
  final out = <InlineSpan>[];
  final re = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`|\*([^*\s][^*]*?)\*|\$(?!\s)([^$\n]+?)(?<!\s)\$');
  var pos = 0;
  for (final m in re.allMatches(t)) {
    if (m.start > pos) out.add(TextSpan(text: t.substring(pos, m.start), style: s));
    if (m[1] != null) {
      out.add(TextSpan(text: m[1], style: s.copyWith(fontWeight: FontWeight.w800)));
    } else if (m[2] != null) {
      out.add(TextSpan(text: m[2], style: s.copyWith(fontFamily: 'monospace', backgroundColor: Colors.black.withAlpha(50))));
    } else if (m[3] != null) {
      out.add(TextSpan(text: m[3], style: s.copyWith(fontStyle: FontStyle.italic)));
    } else {
      final ex = m[4]!;
      out.add(!math ? TextSpan(text: m[0], style: s) : WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Math.tex(ex, textStyle: s, mathStyle: MathStyle.text, onErrorFallback: (e) => Text(ex, style: s)),
      ));
    }
    pos = m.end;
  }
  if (pos < t.length) out.add(TextSpan(text: t.substring(pos), style: s));
  return out;
}

List<Widget> para(String t, TextStyle st, {bool math = true}) {
  final out = <Widget>[];
  var spans = <InlineSpan>[];
  void flush() {
    if (spans.isEmpty) return;
    final hasW = spans.any((x) => x is WidgetSpan);
    final ts = TextSpan(children: spans, style: st);
    out.add(hasW ? Text.rich(ts) : SelectableText.rich(ts, scrollPhysics: const NeverScrollableScrollPhysics()));
    spans = <InlineSpan>[];
  }

  final lines = t.trim().split('\n');
  var prevBlank = false;
  for (var j = 0; j < lines.length; j++) {
    var l = lines[j];
    if (RegExp(r'^\s*([-*_])\1{2,}\s*$').hasMatch(l)) {
      flush();
      out.add(Divider(height: 18, color: (st.color ?? Colors.grey).withAlpha(60)));
      prevBlank = true;
      continue;
    }
    final blank = l.trim().isEmpty;
    if (blank && prevBlank) continue;
    prevBlank = blank;
    var s2 = st;
    final h = RegExp(r'^#{1,6}\s+').firstMatch(l);
    if (h != null) {
      l = l.substring(h.end);
      s2 = st.copyWith(fontWeight: FontWeight.w800, fontSize: 17);
    }
    l = l.replaceFirstMapped(RegExp(r'^(\s*)[-*]\s+'), (m) => '${m[1]}• ');
    spans.addAll(inl(l, s2, math: math));
    if (j < lines.length - 1) spans.add(TextSpan(text: '\n', style: s2));
  }
  flush();
  return out;
}

String _hi() {
  final h = DateTime.now().hour;
  return h < 5 ? 'Доброй ночи' : h < 12 ? 'Доброе утро' : h < 18 ? 'Добрый день' : 'Добрый вечер';
}

// Лёгкая подсветка кода: комментарии, строки, числа, ключевые слова.
List<InlineSpan> hl(String code, String lang, ColorScheme cs, Color base) {
  if (code.length > 20000) return [TextSpan(text: code)];
  const hashL = {'python', 'py', 'bash', 'sh', 'shell', 'zsh', 'yaml', 'yml', 'ruby', 'rb', 'toml', 'ini', 'r', 'conf', 'dockerfile', 'make'};
  final cm = hashL.contains(lang) ? r'#[^\n]*' : r'//[^\n]*|/\*[\s\S]*?\*/';
  final dq = r'"(?:\\.|[^"\\\n])*"';
  final sq = r"'(?:\\.|[^'\\\n])*'";
  const kws = 'abstract|and|as|async|await|break|case|catch|class|const|continue|def|default|del|do|elif|else|enum|except|export|extends|false|final|finally|fn|for|from|fun|func|function|if|implements|import|in|interface|is|lambda|let|match|new|none|not|null|of|or|override|package|pass|private|public|raise|return|static|struct|super|switch|then|this|throw|true|try|type|val|var|void|while|with|yield|None|True|False|self|fi|done|echo';
  final re = RegExp('($cm)|($dq|$sq)|(\\b\\d+(?:\\.\\d+)?\\b)|(\\b(?:$kws)\\b)');
  final out = <InlineSpan>[];
  var pos = 0;
  for (final m in re.allMatches(code)) {
    if (m.start > pos) out.add(TextSpan(text: code.substring(pos, m.start)));
    final t = m[0]!;
    TextStyle st;
    if (m[1] != null) {
      st = TextStyle(color: base.withAlpha(120), fontStyle: FontStyle.italic);
    } else if (m[2] != null) {
      st = TextStyle(color: cs.secondary);
    } else if (m[3] != null) {
      st = TextStyle(color: cs.tertiary);
    } else {
      st = TextStyle(color: cs.primary, fontWeight: FontWeight.w600);
    }
    out.add(TextSpan(text: t, style: st));
    pos = m.end;
  }
  if (pos < code.length) out.add(TextSpan(text: code.substring(pos)));
  return out;
}

Widget md(String t, Color col, {bool live = false}) {
  final st = TextStyle(color: col, height: 1.4, fontSize: 15.5);
  t = t
      .replaceAllMapped(RegExp(r'\\\[(.+?)\\\]', dotAll: true), (m) => '\$\$${m[1]}\$\$')
      .replaceAllMapped(RegExp(r'\\\((.+?)\\\)'), (m) => '\$${m[1]}\$');
  final parts = t.split('```');
  final kids = <Widget>[];
  for (var i = 0; i < parts.length; i++) {
    if (i.isOdd) {
      var code = parts[i];
      var lang = '', fname = '';
      final nl = code.indexOf('\n');
      if (nl >= 0 && nl < 120) {
        final info = code.substring(0, nl).trim();
        code = code.substring(nl + 1);
        final toks = info.split(RegExp(r'[\s:=,]+')).map((x) => x.replaceAll('"', '').replaceAll("'", '')).where((x) => x.isNotEmpty).toList();
        if (toks.isNotEmpty && RegExp(r'^[A-Za-z0-9+#_\-]{1,15}$').hasMatch(toks.first)) lang = toks.first.toLowerCase();
        for (final t in toks) {
          if (RegExp(r'^[\w./\-]+\.[A-Za-z0-9]{1,6}$').hasMatch(t)) fname = t.split('/').last;
        }
      }
      final shown = code.trimRight();
      final fileName = fname.isNotEmpty ? fname : 'code.${extForLang(lang)}';
      kids.add(Builder(builder: (ctx) {
        Widget btn(IconData ic, String t, VoidCallback f) => TextButton.icon(
              onPressed: f,
              icon: Icon(ic, size: 15),
              label: Text(t, style: const TextStyle(fontSize: 12)),
              style: TextButton.styleFrom(foregroundColor: col, visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
            );
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 6),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: Colors.black.withAlpha(60), borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              color: Colors.black.withAlpha(45),
              padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
              child: Row(children: [
                Expanded(child: Text(fname.isNotEmpty ? fname : (lang.isEmpty ? 'код' : lang), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: col.withAlpha(190)))),
                btn(Icons.copy_rounded, 'Копировать', () {
                  Clipboard.setData(ClipboardData(text: shown));
                  ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Код скопирован'), duration: Duration(seconds: 1)));
                }),
                if (!live) btn(Icons.download_rounded, 'Файл', () => saveAndTell(ctx, fileName, shown)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: SelectableText.rich(
                TextSpan(style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: col, height: 1.35), children: hl(shown, lang, Theme.of(ctx).colorScheme, col)),
                scrollPhysics: const NeverScrollableScrollPhysics(),
              ),
            ),
          ]),
        );
      }));
    } else {
      final segs = live ? [parts[i]] : parts[i].split(r'$$');
      for (var k = 0; k < segs.length; k++) {
        final seg = segs[k];
        if (k.isOdd) {
          kids.add(Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Math.tex(seg.trim(), textStyle: st.copyWith(fontSize: 18), mathStyle: MathStyle.display, onErrorFallback: (e) => Text(seg.trim(), style: st)),
            ),
          ));
        } else if (seg.trim().isNotEmpty) {
          kids.addAll(para(seg, st, math: !live));
        }
      }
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

  bool get hasFreeFlags => all.any((x) => x.free == true);

  List<MInfo> get vis => all.where((m) {
        if (!m.id.toLowerCase().contains(q.toLowerCase())) return false;
        if (onlyFree) {
          final s = chk[m.id];
          if (s == 'paid' || s == 'gone') return false;
          if (m.free != true && s != 'ok' && !widget.p.paid && (m.free == false || hasFreeFlags)) return false;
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
    if (widget.p.paid) return (Icons.check_circle_outline, Colors.green, 'доступна (платный тариф)');
    if (m.free == false || (m.free == null && hasFreeFlags)) return (Icons.paid_outlined, Colors.orange, 'платная');
    return (Icons.help_outline, Colors.grey, 'не проверена');
  }

  Future<void> check(String id) async {
    setState(() => chk[id] = '…');
    final r = await probe(widget.p, id);
    final sp = await SharedPreferences.getInstance();
    sp.setString('c_${widget.p.id}_$id', r);
    if (r == 'ok' && !widget.p.paid) {
      // Платная модель ответила: значит, токены есть. Включаем «платный тариф» сами.
      for (final x in all) {
        if (x.id == id && x.free == false) {
          widget.p.paid = true;
          sp.setBool('paid_${widget.p.id}', true);
        }
      }
    }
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
          Align(alignment: Alignment.centerLeft, child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            FilterChip(label: Text(widget.p.paid ? 'Только доступные' : 'Только бесплатные'), selected: onlyFree, onSelected: (v) => setState(() => onlyFree = v)),
            TextButton.icon(
              onPressed: checking ? null : checkAll,
              icon: const Icon(Icons.fact_check_outlined),
              label: Text(checking ? 'Проверяю...' : 'Проверить все (до 20)'),
            ),
          ])),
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

class _SmoothScroll extends MaterialScrollBehavior {
  const _SmoothScroll();
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
}

ThemeData _palTheme(Pal p, bool dark) {
  final v = p.v(dark);
  final cs = ColorScheme.fromSeed(seedColor: v.a, brightness: dark ? Brightness.dark : Brightness.light).copyWith(
    primary: v.a,
    onPrimary: Color.lerp(v.a, v.b, .5)!.computeLuminance() > .5 ? const Color(0xFF111111) : Colors.white,
    secondary: v.b,
    surface: v.bg,
    onSurface: v.fg,
    onSurfaceVariant: v.fg.withAlpha(170),
    surfaceContainerLowest: v.bg,
    surfaceContainerLow: v.card,
    surfaceContainer: v.card,
    surfaceContainerHigh: v.card2,
    surfaceContainerHighest: v.card2,
    primaryContainer: Color.lerp(v.card2, v.a, .35)!,
    onPrimaryContainer: v.fg,
    outline: v.fg.withAlpha(110),
    outlineVariant: v.fg.withAlpha(50),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: cs,
    scaffoldBackgroundColor: v.bg,
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

class App extends StatefulWidget {
  const App({super.key});
  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext c) => ListenableBuilder(
        listenable: Listenable.merge([themeMode, paletteId, fontScale]),
        builder: (_, __) {
          final p = palOf(paletteId.value);
          applyBrand(paletteId.value);
          return MaterialApp(
            title: 'Free AI',
            debugShowCheckedModeBanner: false,
            scrollBehavior: const _SmoothScroll(),
            theme: p != null ? _palTheme(p, false) : _theme(Brightness.light),
            darkTheme: p != null ? _palTheme(p, true) : _theme(Brightness.dark),
            themeMode: themeMode.value,
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(fontScale.value)),
              child: child!,
            ),
            home: const Chat(),
          );
        },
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

String _saved(Msg m) => m.atts.isEmpty ? m.text : '${m.text}\n${m.atts.map((a) => '📎 ${a.name}').join('  ')}';

class ChatRec {
  String id, title, prov, model;
  int ts;
  bool named, pinned;
  List<Msg> msgs;
  ChatRec(this.id, this.title, this.prov, this.model, this.ts, this.msgs, {this.named = false, this.pinned = false});
  Map<String, dynamic> toJson() => {
        'id': id, 't': title, 'p': prov, 'm': model, 'ts': ts, 'n': named, 'pin': pinned,
        'msgs': [for (final m in msgs) {'r': m.role, 'c': _saved(m), 'mo': m.model, 'pv': m.prov, 'tm': m.ts}],
      };
  static ChatRec fromJson(Map j) => ChatRec(j['id'], j['t'], j['p'], j['m'], j['ts'], [for (final m in j['msgs']) Msg(m['r'], m['c'])..model = '${m['mo'] ?? ''}'..prov = '${m['pv'] ?? ''}'..ts = (m['tm'] is int ? m['tm'] as int : 0)], named: j['n'] == true, pinned: j['pin'] == true);
}

class Chat extends StatefulWidget {
  const Chat({super.key});
  @override
  State<Chat> createState() => _ChatState();
}

class _ChatState extends State<Chat> {
  final hist = <Msg>[];
  final chats = <ChatRec>[];
  final sk = GlobalKey<ScaffoldState>();
  String chatId = DateTime.now().microsecondsSinceEpoch.toString();
  StreamSubscription<String>? _sub;
  Completer<void>? _fin;
  String _pending = '';
  bool _stopped = false;
  String chatQ = '';
  bool cWeb = false, cUrl = false, cWiki = false, cTime = false;
  final atts = <Att>[];
  final ctl = TextEditingController();
  final scroll = ScrollController();
  bool _follow = true; // автопрокрутка за печатью, пока вы сами не листаете
  final liveTick = ValueNotifier<int>(0);
  final showDown = ValueNotifier<bool>(false);

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    final gap = n.metrics.maxScrollExtent - n.metrics.pixels;
    if (n is ScrollStartNotification && n.dragDetails != null) _follow = false;
    if (n is UserScrollNotification && n.direction != ScrollDirection.idle) _follow = false;
    if (n is ScrollEndNotification) _follow = gap < 40;
    final far = gap > 220;
    if (showDown.value != far) showDown.value = far;
    return false;
  }
  Prov cur = provs.first;
  bool busy = false;
  static const ideaCards = <(IconData, String, String)>[
    (Icons.lightbulb_outline_rounded, 'Идея для проекта', 'Придумай идею для мини-проекта'),
    (Icons.code_rounded, 'Написать код', 'Напиши скрипт на Python, который переименовывает файлы в папке'),
    (Icons.school_outlined, 'Объяснить просто', 'Объясни простыми словами, как работает ИИ'),
    (Icons.edit_note_rounded, 'Стих или текст', 'Напиши короткий стих про осень'),
  ];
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
    try {
      final raw0 = sp.getString('custom');
      if (raw0 != null) {
        for (final j in jsonDecode(raw0)) {
          if (!provs.any((p) => p.id == j['id'])) {
            provs.add(Prov(j['id'], j['name'], j['url'], '', '${j['url']}'.replaceFirst('/chat/completions', ''))..custom = true);
          }
        }
      }
    } catch (_) {}
    for (final p in provs) {
      p.key = sp.getString('k_${p.id}') ?? '';
      p.model = sp.getString('m_${p.id}') ?? p.model;
      p.mods = (sp.getStringList('mm_${p.id}') ?? guessMods(p, p.model).toList()).toSet();
      p.paid = sp.getBool('paid_${p.id}') ?? false;
    }
    final last = sp.getString('cur');
    cur = provs.firstWhere((p) => p.id == last, orElse: () => provs.first);
    themeMode.value = ThemeMode.values.firstWhere((e) => e.name == sp.getString('theme'), orElse: () => ThemeMode.system);
    fontScale.value = 1.0;
    final pid = sp.getString('pal') ?? 'aurora';
    applyBrand(pid);
    paletteId.value = pid;
    sysPrompt = sp.getString('sys') ?? '';
    cWeb = sp.getBool('c_web') ?? false;
    cUrl = sp.getBool('c_url') ?? false;
    cWiki = sp.getBool('c_wiki') ?? false;
    cTime = sp.getBool('c_time') ?? false;
    try {
      final raw = sp.getString('chats');
      if (raw != null) chats.addAll([for (final j in jsonDecode(raw)) ChatRec.fromJson(j)]);
    } catch (_) {}
    setState(() {});
  }

  Future<void> setTheme(ThemeMode m) async {
    themeMode.value = m;
    (await SharedPreferences.getInstance()).setString('theme', m.name);
  }

  Future<void> persist() async {
    (await SharedPreferences.getInstance()).setString('chats', jsonEncode(chats.map((c) => c.toJson()).toList()));
  }

  void saveChat() {
    if (hist.isEmpty) return;
    final first = hist.firstWhere((m) => m.role == 'user', orElse: () => hist.first).text.replaceAll('\n', ' ');
    var title = first.length > 40 ? '${first.substring(0, 40)}…' : first;
    var named = false, pinned = false;
    for (final c in chats) {
      if (c.id == chatId) {
        pinned = c.pinned;
        if (c.named) {
          title = c.title;
          named = true;
        }
      }
    }
    chats.removeWhere((c) => c.id == chatId);
    chats.insert(0, ChatRec(chatId, title, cur.id, cur.model, DateTime.now().millisecondsSinceEpoch, List.of(hist), named: named, pinned: pinned));
    if (chats.length > 50) chats.removeLast();
    persist();
  }

  void newChat() => setState(() {
        hist.clear();
        atts.clear();
        chatId = DateTime.now().microsecondsSinceEpoch.toString();
      });

  void openChat(ChatRec r) => setState(() {
        hist
          ..clear()
          ..addAll(r.msgs);
        atts.clear();
        chatId = r.id;
        cur = provs.firstWhere((p) => p.id == r.prov, orElse: () => cur);
      });

  void deleteChat(ChatRec r) {
    setState(() {
      chats.removeWhere((c) => c.id == r.id);
      if (r.id == chatId) {
        hist.clear();
        chatId = DateTime.now().microsecondsSinceEpoch.toString();
      }
    });
    persist();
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
    final files = await openFiles();
    for (final f in files) {
      await addAtt(f.name, await f.readAsBytes(), mimeOf(f.name));
    }
  }

  Widget attachBtn(IconData i, String t, Future<void> Function() f) => InkResponse(
        onTap: () {
          Navigator.pop(context);
          f();
        },
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 58, height: 58, decoration: BoxDecoration(gradient: brand, shape: BoxShape.circle), child: Icon(i, color: onBrand)),
          const SizedBox(height: 6),
          Text(t),
        ]),
      );

  Future<void> saveConn() async {
    final sp = await SharedPreferences.getInstance();
    sp.setBool('c_web', cWeb);
    sp.setBool('c_url', cUrl);
    sp.setBool('c_wiki', cWiki);
    sp.setBool('c_time', cTime);
  }

  Future<String> gatherExtra(String t) async {
    final b = StringBuffer();
    if (cTime) b.writeln('Текущие дата и время пользователя: ${DateTime.now()}');
    if (cUrl) {
      final urls = RegExp(r'https?://[^\s)]+').allMatches(t).map((m) => m[0]!).take(3).toList();
      for (final u in urls) {
        try {
          b.writeln('Содержимое страницы $u:\n${await fetchPage(u)}\n');
        } catch (e) {
          b.writeln('Не удалось открыть $u ($e)');
        }
      }
    }
    if (cWiki) {
      try {
        final w = await wikiSearch(t);
        if (w.trim().isNotEmpty) b.writeln('Справки из Википедии:\n$w');
      } catch (_) {}
    }
    final r = b.toString().trim();
    return r.isEmpty ? '' : '[Дополнительный контекст от коннекторов, используй его, если он полезен]\n$r';
  }

  Widget connStrip() {
    final cs = Theme.of(context).colorScheme;
    Widget chip(IconData i, String t, VoidCallback off) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: InputChip(
            avatar: Icon(i, size: 16, color: cs.primary),
            label: Text(t, style: const TextStyle(fontSize: 12)),
            visualDensity: VisualDensity.compact,
            onDeleted: off,
          ),
        );
    final kids = <Widget>[
      if (cWeb && cur.gemini) chip(Icons.travel_explore, 'Поиск Google', () { setState(() => cWeb = false); saveConn(); }),
      if (cUrl) chip(Icons.link_rounded, 'Ссылки', () { setState(() => cUrl = false); saveConn(); }),
      if (cWiki) chip(Icons.menu_book_outlined, 'Википедия', () { setState(() => cWiki = false); saveConn(); }),
      if (cTime) chip(Icons.schedule_rounded, 'Время', () { setState(() => cTime = false); saveConn(); }),
    ];
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      child: kids.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 2),
              child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: kids)),
            ),
    );
  }

  // Кнопка «+»: вложения и коннекторы, как в приложении Claude.
  void attachSheet() => showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        builder: (_) => StatefulBuilder(builder: (ctx, set) {
          Widget sw(IconData ic, String t, String sub, bool v, ValueChanged<bool> f, {bool enabled = true}) => SwitchListTile(
                secondary: Icon(ic),
                title: Text(t),
                subtitle: Text(sub, style: const TextStyle(fontSize: 12)),
                value: v && enabled,
                onChanged: enabled
                    ? (x) {
                        f(x);
                        set(() {});
                        setState(() {});
                        saveConn();
                      }
                    : null,
              );
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 18, 8, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: Text('Прикрепить', style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 16),
                Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  attachBtn(Icons.photo_library_rounded, 'Фото', () => pickPhoto(ImageSource.gallery)),
                  attachBtn(Icons.photo_camera_rounded, 'Камера', () => pickPhoto(ImageSource.camera)),
                  attachBtn(Icons.videocam_rounded, 'Видео', pickVideo),
                  attachBtn(Icons.insert_drive_file_rounded, 'Файл', pickFiles),
                ]),
                const SizedBox(height: 12),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const Text('Эта модель принимает: ', style: TextStyle(fontSize: 12)),
                  modIcons(ctx, cur.mods, size: 17),
                ]),
                const Divider(height: 28),
                Padding(
                  padding: const EdgeInsets.only(left: 12, bottom: 4),
                  child: Text('Коннекторы', style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
                sw(Icons.travel_explore, 'Поиск Google', cur.gemini ? 'Gemini ищет свежие данные в интернете' : 'Работает только с Gemini', cWeb, (x) => cWeb = x, enabled: cur.gemini),
                sw(Icons.link_rounded, 'Чтение ссылок', 'Откроет ссылки из сообщения и добавит текст страницы', cUrl, (x) => cUrl = x),
                sw(Icons.menu_book_outlined, 'Википедия', 'Добавит краткие справки по теме вопроса', cWiki, (x) => cWiki = x),
                sw(Icons.schedule_rounded, 'Дата и время', 'ИИ будет знать, какое сейчас время', cTime, (x) => cTime = x),
              ]),
            ),
          );
        }),
      );

  Future<void> send() async {
    var t = ctl.text.trim();
    if ((t.isEmpty && atts.isEmpty) || busy) return;
    if (cur.key.isEmpty && !cur.custom) {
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
    final um = Msg('user', t, List.of(atts));
    setState(() {
      hist.add(um);
      atts.clear();
    });
    if (cUrl || cWiki || cTime) {
      setState(() => busy = true);
      um.extra = await gatherExtra(t);
    }
    await _run();
  }

  Future<void> regen() async {
    if (busy || hist.isEmpty) return;
    if (hist.last.role == 'assistant') setState(() => hist.removeLast());
    if (hist.isEmpty || hist.last.role != 'user') return;
    await _run();
  }

  void stopGen() {
    _stopped = true;
    _pending = '';
    _sub?.cancel();
    final f = _fin;
    if (f != null && !f.isCompleted) f.complete();
  }

  // Печать с ограничением скорости: и быстрые модели не вешают чат.
  Future<void> _run() async {
    final myId = chatId;
    webSearch = cWeb && cur.gemini;
    final reply = Msg('assistant', '')
      ..live = true
      ..model = cur.model
      ..prov = cur.id
      ..ts = DateTime.now().millisecondsSinceEpoch;
    setState(() {
      hist.add(reply);
      busy = true;
    });
    _follow = true;
    toBottom();
    final ctx = hist.sublist(0, hist.length - 1);
    _pending = '';
    _stopped = false;
    var streamDone = false;
    Object? error;
    final fin = Completer<void>();
    final drained = Completer<void>();
    _fin = fin;
    String take(String x, int n) {
      var e = math.min(n, x.length);
      if (e < x.length && e > 0 && x.codeUnitAt(e - 1) >= 0xD800 && x.codeUnitAt(e - 1) <= 0xDBFF) e++;
      return x.substring(0, e);
    }

    // Печать привязана к кадрам экрана и ко времени: плавно на любой частоте (60/90/120/144 Гц).
    var alive = true;
    var lastTs = Duration.zero;
    var acc = 0.0;
    void frame(Duration ts) {
      if (!alive) return;
      final dt = lastTs == Duration.zero ? 0.016 : math.min(0.1, (ts - lastTs).inMicroseconds / 1e6);
      lastTs = ts;
      if (_pending.isNotEmpty) {
        final cps = (typeSpeed >= 4 ? 2500.0 : const [0.0, 50.0, 125.0, 300.0][typeSpeed]) + _pending.length * 1.0;
        acc += dt * cps;
        final n = acc.floor();
        if (n > 0) {
          acc -= n;
          final chunk = take(_pending, math.min(n, typeSpeed >= 4 ? 400 : 90));
          _pending = _pending.substring(chunk.length);
          reply.text += chunk;
          liveTick.value++;
          if (_follow) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (_follow && scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
            });
          }
        }
      } else if (streamDone) {
        alive = false;
        drained.complete();
        return;
      }
      WidgetsBinding.instance.scheduleFrameCallback(frame);
    }

    WidgetsBinding.instance.scheduleFrameCallback(frame);
    _sub = askStream(cur, ctx).listen(
      (d) => _pending += d,
      onError: (e) {
        error = e;
        if (!fin.isCompleted) fin.complete();
      },
      onDone: () {
        if (!fin.isCompleted) fin.complete();
      },
      cancelOnError: true,
    );
    await fin.future;
    streamDone = true;
    await drained.future;
    alive = false;
    reply.live = false;
    if (error != null) reply.text += '${reply.text.isEmpty ? '' : '\n\n'}Ошибка: $error';
    if (reply.text.isEmpty) reply.text = _stopped ? '(остановлено)' : '(пустой ответ)';
    if (chatId == myId) saveChat();
    if (mounted) setState(() => busy = false);
    if (_follow) toBottom();
  }

  List<ChatRec> get shownChats {
    final f = chats.where((x) => x.title.toLowerCase().contains(chatQ)).toList();
    return [...f.where((x) => x.pinned), ...f.where((x) => !x.pinned)];
  }

  Future<void> setPalette(String id) async {
    applyBrand(id);
    paletteId.value = id;
    (await SharedPreferences.getInstance()).setString('pal', id);
  }

  Widget swatch(String id, String name, PV d, PV l) {
    final sel = paletteId.value == id;
    final cs = Theme.of(context).colorScheme;
    Widget half(PV v) => Container(
          height: 38,
          color: v.bg,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(children: [
            for (final k in [v.a, v.b, v.fg]) Container(width: 14, height: 14, margin: const EdgeInsets.only(right: 5), decoration: BoxDecoration(color: k, shape: BoxShape.circle)),
          ]),
        );
    return GestureDetector(
      onTap: () {
        Navigator.pop(context);
        setPalette(id);
      },
      child: Container(
        width: 104,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: sel ? cs.primary : cs.outlineVariant, width: sel ? 2.5 : 1),
        ),
        child: Column(children: [
          half(d),
          half(l),
          Container(
            width: double.infinity,
            color: cs.surfaceContainerHighest,
            padding: const EdgeInsets.all(8),
            child: Text(name, maxLines: 2, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ]),
      ),
    );
  }

  void pickPalette() => showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        builder: (_) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Тема оформления', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('У каждой темы две версии: тёмная и светлая. Переключаются кнопками «Авто / Светлая / Тёмная» в настройках.', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 14),
              Wrap(spacing: 10, runSpacing: 10, children: [
                swatch('aurora', 'Aurora', const PV(Color(0xFF120F22), Color(0xFF1B1233), Color(0xFF241A47), Color(0xFFEDEAFF), Color(0xFF7C5CFF), Color(0xFFFF6FB1)), const PV(Color(0xFFF1ECFF), Color(0xFFE8E0FF), Color(0xFFDDD2FF), Color(0xFF20143F), Color(0xFF7C5CFF), Color(0xFFFF6FB1))),
                for (final p in pals) swatch(p.id, p.name, p.d, p.l),
              ]),
            ]),
          ),
        ),
      );

  void chatMenu(ChatRec r) => showModalBottomSheet(
        context: context,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Переименовать'),
              onTap: () {
                Navigator.pop(ctx);
                renameChat(r);
              },
            ),
            ListTile(
              leading: Icon(r.pinned ? Icons.push_pin : Icons.push_pin_outlined),
              title: Text(r.pinned ? 'Открепить' : 'Закрепить вверху'),
              onTap: () {
                Navigator.pop(ctx);
                setState(() => r.pinned = !r.pinned);
                persist();
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Удалить'),
              onTap: () {
                Navigator.pop(ctx);
                deleteChat(r);
              },
            ),
            const SizedBox(height: 8),
          ]),
        ),
      );

  void copyChat() {
    final b = StringBuffer();
    for (final m in hist) {
      b.writeln(m.role == 'user' ? 'Вы:' : 'ИИ:');
      b.writeln(m.text);
      b.writeln();
    }
    Clipboard.setData(ClipboardData(text: b.toString().trim()));
    snack('Весь чат скопирован');
  }

  Future<void> renameChat(ChatRec r) async {
    final tc = TextEditingController(text: r.title);
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Название чата'),
        content: TextField(controller: tc, autofocus: true, decoration: const InputDecoration(border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Сохранить')),
        ],
      ),
    );
    if (ok == true && tc.text.trim().isNotEmpty) {
      setState(() {
        r.title = tc.text.trim();
        r.named = true;
      });
      persist();
    }
  }

  Future<void> editSys() async {
    final tc = TextEditingController(text: sysPrompt);
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Инструкция для ИИ'),
        content: TextField(
          controller: tc,
          minLines: 3,
          maxLines: 8,
          decoration: const InputDecoration(hintText: 'Например: отвечай кратко и по-русски', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Сохранить')),
        ],
      ),
    );
    if (ok == true) {
      setState(() => sysPrompt = tc.text.trim());
      (await SharedPreferences.getInstance()).setString('sys', sysPrompt);
    }
  }

  Future<void> pickModel() async {
    if (cur.key.isEmpty && !cur.custom) {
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

  Widget _sec(BuildContext c, String t, List<Widget> kids) {
    final cs = Theme.of(c).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
        child: Text(t.toUpperCase(), style: TextStyle(fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w700, color: cs.primary)),
      ),
      Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        color: cs.surfaceContainerHighest.withAlpha(110),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Column(children: kids),
      ),
    ]);
  }

  Future<void> clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Удалить все чаты?'),
        content: const Text('Это действие нельзя отменить.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Удалить')),
        ],
      ),
    );
    if (ok == true) {
      setState(() {
        chats.clear();
        hist.clear();
        chatId = DateTime.now().microsecondsSinceEpoch.toString();
      });
      persist();
      snack('Все чаты удалены');
    }
  }

  // Все настройки в одном месте (шестерёнка).
  Future<void> openSettings() async {
    await Navigator.push(
      context,
      fade(StatefulBuilder(builder: (ctx, set) {
        return Scaffold(
          appBar: AppBar(title: const Text('Настройки', style: TextStyle(fontWeight: FontWeight.w700))),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
            _sec(ctx, 'Оформление', [
              Padding(
                padding: const EdgeInsets.all(12),
                child: ValueListenableBuilder<ThemeMode>(
                  valueListenable: themeMode,
                  builder: (_, m, __) => SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ThemeMode>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: ThemeMode.system, label: Text('Авто')),
                        ButtonSegment(value: ThemeMode.light, label: Text('Светлая')),
                        ButtonSegment(value: ThemeMode.dark, label: Text('Тёмная')),
                      ],
                      selected: {m},
                      onSelectionChanged: (v) => setTheme(v.first),
                    ),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: const Text('Тема оформления'),
                subtitle: Text(palOf(paletteId.value)?.name ?? 'Aurora', style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right),
                onTap: pickPalette,
              ),
            ]),
            _sec(ctx, 'Искусственный интеллект', [
              ListTile(
                leading: const Icon(Icons.tune),
                title: const Text('Сервис и модель'),
                subtitle: Text('${cur.name} · ${cur.model}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await pickModel();
                  set(() {});
                },
              ),
              ListTile(
                leading: const Icon(Icons.key_rounded),
                title: const Text('Ключи API'),
                subtitle: Text('${provs.where((x) => x.key.isNotEmpty).length} из ${provs.length} добавлено', style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await settings();
                  set(() {});
                },
              ),
              ListTile(
                leading: const Icon(Icons.psychology_alt_outlined),
                title: const Text('Инструкция для ИИ'),
                subtitle: Text(sysPrompt.isEmpty ? 'не задана' : sysPrompt, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await editSys();
                  set(() {});
                },
              ),
            ]),
            _sec(ctx, 'Чаты', [
              ListTile(
                leading: const Icon(Icons.copy_all_rounded),
                title: const Text('Скопировать текущий чат'),
                enabled: hist.isNotEmpty,
                onTap: copyChat,
              ),
              ListTile(
                leading: Icon(Icons.delete_sweep_outlined, color: cs0(ctx).error),
                title: Text('Удалить все чаты', style: TextStyle(color: cs0(ctx).error)),
                subtitle: Text('Сохранено: ${chats.length}', style: const TextStyle(fontSize: 12)),
                onTap: () async {
                  await clearAll();
                  set(() {});
                },
              ),
            ]),
            _sec(ctx, 'О приложении', [
              const ListTile(
                leading: Icon(Icons.auto_awesome),
                title: Text('Free AI'),
                subtitle: Text('Бесплатные ИИ в одном приложении', style: TextStyle(fontSize: 12)),
              ),
            ]),
          ]),
        );
      })),
    );
    setState(() {});
  }

  ColorScheme cs0(BuildContext c) => Theme.of(c).colorScheme;

  Future<void> settings() async {
    await Navigator.push(context, fade(const Settings()));
    if (!provs.contains(cur)) cur = provs.first;
    setState(() {});
  }

  void titleMenu() => showModalBottomSheet(
        context: context,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(height: 10),
            for (final p in provs)
              ListTile(
                leading: CircleAvatar(radius: 7, backgroundColor: pc(p)),
                title: Text(p.name),
                subtitle: Text(p.model, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (p.id == cur.id) Icon(Icons.check, color: Theme.of(ctx).colorScheme.primary),
                  IconButton(
                    icon: const Icon(Icons.tune),
                    tooltip: 'Выбрать модель',
                    onPressed: () {
                      Navigator.pop(ctx);
                      setState(() => cur = p);
                      pickModel();
                    },
                  ),
                ]),
                onTap: () async {
                  Navigator.pop(ctx);
                  setState(() => cur = p);
                  (await SharedPreferences.getInstance()).setString('cur', p.id);
                },
              ),
            const Divider(height: 8),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Выбрать модель…'),
              subtitle: Text('${cur.name} · ${cur.model}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
              onTap: () {
                Navigator.pop(ctx);
                pickModel();
              },
            ),
            const SizedBox(height: 8),
          ]),
        ),
      );

  // Шапка как в приложении Claude: меню слева, название по центру, новый чат справа.
  Widget header(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 2),
      child: Row(children: [
        IconButton(icon: const Icon(Icons.menu_rounded), tooltip: 'Меню', onPressed: () => sk.currentState?.openDrawer()),
        Expanded(
          child: Center(
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: titleMenu,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: Text(cur.model, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                    const Icon(Icons.expand_more, size: 20),
                  ]),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    CircleAvatar(radius: 3.5, backgroundColor: pc(cur)),
                    const SizedBox(width: 5),
                    Text(cur.name, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                    const SizedBox(width: 8),
                    modIcons(c, cur.mods, size: 12),
                  ]),
                ]),
              ),
            ),
          ),
        ),
        IconButton(icon: const Icon(Icons.edit_square), tooltip: 'Новый чат', onPressed: newChat),
      ]),
    );
  }

  Widget drawer(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    return Drawer(
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(28))),
      child: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
            child: Row(children: [
              Container(width: 36, height: 36, decoration: BoxDecoration(gradient: brand, shape: BoxShape.circle), child: Icon(Icons.auto_awesome, color: onBrand, size: 20)),
              const SizedBox(width: 12),
              Text('Free AI', style: Theme.of(c).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.pop(c);
                  newChat();
                },
                icon: const Icon(Icons.add),
                label: const Text('Новый чат'),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
            child: Align(alignment: Alignment.centerLeft, child: Text('ЧАТЫ', style: TextStyle(fontSize: 12, letterSpacing: 1.2, color: cs.onSurfaceVariant))),
          ),
          if (chats.length > 4)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: TextField(
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, size: 20),
                  hintText: 'Поиск по чатам',
                  filled: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
                onChanged: (v) => setState(() => chatQ = v.toLowerCase()),
              ),
            ),
          Expanded(
            child: chats.isEmpty
                ? Center(child: Text('Пока пусто', style: TextStyle(color: cs.onSurfaceVariant)))
                : ListView.builder(
                    itemCount: shownChats.length,
                    itemBuilder: (_, i) {
                      final r = shownChats[i];
                      final p = provs.firstWhere((x) => x.id == r.prov, orElse: () => provs.first);
                      return ListTile(
                        selected: r.id == chatId,
                        selectedTileColor: cs.primaryContainer.withAlpha(120),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        contentPadding: const EdgeInsets.only(left: 14, right: 2),
                        leading: CircleAvatar(radius: 6, backgroundColor: pc(p)),
                        title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${r.pinned ? '📌 ' : ''}${r.model}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                        trailing: IconButton(icon: const Icon(Icons.delete_outline, size: 20), onPressed: () => deleteChat(r)),
                        onLongPress: () => chatMenu(r),
                        onTap: () {
                          Navigator.pop(c);
                          openChat(r);
                        },
                      );
                    },
                  ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: const Text('Настройки'),
            onTap: () {
              Navigator.pop(c);
              openSettings();
            },
          ),
          const SizedBox(height: 6),
        ]),
      ),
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
              decoration: BoxDecoration(gradient: brand, shape: BoxShape.circle, boxShadow: [BoxShadow(color: brand.colors.first.withAlpha(100), blurRadius: 32, spreadRadius: 2)]),
              child: Icon(Icons.auto_awesome, color: onBrand, size: 42),
            ),
          ),
          const SizedBox(height: 22),
          Text('${_hi()}!\nЧем помочь?', textAlign: TextAlign.center, style: Theme.of(c).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, height: 1.25)),
          const SizedBox(height: 8),
          Text(cur.key.isEmpty ? 'Добавьте бесплатный ключ ${cur.name}, чтобы начать' : 'Напишите вопрос, прикрепите файл или выберите идею',
              textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 22),
          if (cur.key.isEmpty)
            FilledButton.icon(onPressed: settings, icon: const Icon(Icons.key_rounded), label: const Text('Добавить ключ'))
          else
            Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
              for (var i = 0; i < ideaCards.length; i++)
                pop(
                  SizedBox(
                    width: (MediaQuery.of(c).size.width - 58) / 2,
                    child: Material(
                      color: cs.surfaceContainerHighest.withAlpha(110),
                      borderRadius: BorderRadius.circular(18),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () {
                          ctl.text = ideaCards[i].$3;
                          send();
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Icon(ideaCards[i].$1, color: cs.primary, size: 22),
                            const SizedBox(height: 10),
                            Text(ideaCards[i].$2, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                  ms: 350 + i * 110,
                ),
            ]),
        ]),
      ),
    );
  }

  String _hm(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  Widget aiHeader(BuildContext c, Msg? m) {
    final cs = Theme.of(c).colorScheme;
    final p = provs.firstWhere((x) => x.id == (m?.prov ?? ''), orElse: () => cur);
    final col = pc(p);
    final name = (m?.model ?? '').isNotEmpty ? m!.model : p.name;
    return Row(children: [
      Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [col, col.withAlpha(150)], begin: Alignment.topLeft, end: Alignment.bottomRight),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.auto_awesome, size: 14, color: Colors.white),
      ),
      const SizedBox(width: 8),
      Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
      if ((m?.ts ?? 0) > 0) Padding(padding: const EdgeInsets.only(left: 8), child: Text(_hm(m!.ts), style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant))),
    ]);
  }

  Widget bubble(BuildContext c, bool u, Widget child, {String? copy, VoidCallback? regen, Msg? msg}) {
    final cs = Theme.of(c).colorScheme;
    Widget iact(IconData i, String tip, VoidCallback f) => Tooltip(
          message: tip,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: f,
            child: Padding(padding: const EdgeInsets.all(8), child: Icon(i, size: 18, color: cs.onSurfaceVariant)),
          ),
        );
    if (!u) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        width: double.infinity,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          aiHeader(c, msg),
          const SizedBox(height: 8),
          child,
          if (copy != null)
            Row(children: [
              iact(Icons.copy_rounded, 'Копировать', () {
                Clipboard.setData(ClipboardData(text: copy));
                snack('Скопировано');
              }),
              iact(Icons.download_rounded, 'Сохранить как файл', () => saveAndTell(c, 'free_ai_${DateTime.now().millisecondsSinceEpoch ~/ 1000}.md', copy)),
              if (regen != null) iact(Icons.refresh_rounded, 'Повторить', regen),
            ]),
        ]),
      );
    }
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      constraints: BoxConstraints(maxWidth: MediaQuery.of(c).size.width * .84),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          gradient: brand,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(20),
            bottomRight: Radius.circular(5),
          ),
          boxShadow: [BoxShadow(color: brand.colors.first.withAlpha(60), blurRadius: 12, offset: const Offset(0, 4))],
        ),
        child: child,
      ),
    );
  }

  Widget msgs(BuildContext c) => NotificationListener<ScrollNotification>(
      key: const ValueKey('m'),
      onNotification: _onScroll,
      child: ListView.builder(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        itemCount: hist.length,
        itemBuilder: (_, i) {
          final m = hist[i];
          final u = m.role == 'user';
          final content = u
              ? Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                  if (m.atts.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Wrap(spacing: 6, runSpacing: 6, children: m.atts.map((a) => thumb(a)).toList())),
                  md(m.text, onBrand),
                ])
              : (m.live
                  ? ValueListenableBuilder<int>(
                      valueListenable: liveTick,
                      builder: (_, __, ___) => m.text.isEmpty ? const TypingDots() : md(m.text, Theme.of(c).colorScheme.onSurface, live: true),
                    )
                  : (m.text.isEmpty ? const TypingDots() : md(m.text, Theme.of(c).colorScheme.onSurface)));
          return pop(Align(alignment: u ? Alignment.centerRight : Alignment.centerLeft, child: bubble(c, u, content, copy: (u || m.live || m.text.isEmpty) ? null : m.text, regen: (!u && !busy && i == hist.length - 1) ? regen : null, msg: m)));
        },
      ));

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
      connStrip(),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: cs.outlineVariant),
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
                decoration: const InputDecoration(hintText: 'Спросите что угодно…', border: InputBorder.none),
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
                onPressed: busy ? stopGen : send,
                icon: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: busy
                      ? Icon(Icons.stop_rounded, key: ValueKey('b'), color: onBrand)
                      : Icon(Icons.arrow_upward_rounded, key: ValueKey('s'), color: has ? onBrand : cs.onSurfaceVariant),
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
      key: sk,
      drawer: drawer(c),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: palOf(paletteId.value) != null ? [palOf(paletteId.value)!.v(dark).bg, palOf(paletteId.value)!.v(dark).bg] : (dark ? const [Color(0xFF120F22), Color(0xFF1B1233)] : const [Color(0xFFF1ECFF), Color(0xFFFFFFFF)]),
          ),
        ),
        child: SafeArea(
          child: Column(children: [
            header(c),
            Divider(height: 1, thickness: .5, color: Theme.of(c).colorScheme.outlineVariant.withAlpha(120)),
            Expanded(
              child: Stack(children: [
                Positioned.fill(child: AnimatedSwitcher(duration: const Duration(milliseconds: 220), child: hist.isEmpty && !busy ? empty(c) : msgs(c))),
                Positioned(
                  right: 14,
                  bottom: 10,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: showDown,
                    builder: (_, v, __) => IgnorePointer(
                      ignoring: !v || hist.isEmpty,
                      child: AnimatedOpacity(
                        opacity: v && hist.isNotEmpty ? 1 : 0,
                        duration: const Duration(milliseconds: 150),
                        child: FloatingActionButton.small(
                          heroTag: null,
                          onPressed: () {
                            _follow = true;
                            toBottom();
                          },
                          child: const Icon(Icons.arrow_downward_rounded),
                        ),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
            input(c),
          ]),
        ),
      ),
    );
  }
}

class Settings extends StatefulWidget {
  const Settings({super.key});
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  bool adding = false;

  void snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> addApi() async {
    final uc = TextEditingController(), kc = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Свой API'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: uc,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'Ссылка на API', hintText: 'https://api.example.com/v1', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextField(controller: kc, obscureText: true, decoration: const InputDecoration(labelText: 'API-ключ', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            const Text('Название и список моделей подтянутся сами. Нужен формат OpenAI (как у большинства сервисов).', style: TextStyle(fontSize: 12)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Добавить')),
        ],
      ),
    );
    if (ok != true || uc.text.trim().isEmpty) return;
    setState(() => adding = true);
    final url = normUrl(uc.text);
    final p = Prov('x${DateTime.now().millisecondsSinceEpoch}', nameFromUrl(url), url, '', url.replaceFirst('/chat/completions', ''))
      ..custom = true
      ..key = kc.text.trim();
    String? err;
    try {
      final l = await listModels(p);
      if (l.isEmpty) {
        err = 'список моделей пуст';
      } else {
        p.model = l.first.id;
        p.mods = l.first.mod;
      }
    } catch (e) {
      err = '$e';
    }
    provs.add(p);
    final sp = await SharedPreferences.getInstance();
    sp.setString('k_${p.id}', p.key);
    sp.setString('m_${p.id}', p.model);
    sp.setStringList('mm_${p.id}', p.mods.toList());
    await saveCustom();
    if (!mounted) return;
    setState(() => adding = false);
    snack(err == null ? 'Добавлено: ${p.name}. Выберите модель.' : 'Добавлено, но модели не загрузились ($err). Введите название модели вручную.');
    pickModelFor(p);
  }

  Future<void> pickModelFor(Prov p) async {
    if (p.key.isEmpty && !p.custom) {
      snack('Сначала вставьте ключ');
      return;
    }
    final m = await showModalBottomSheet<MInfo>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => ModelPicker(p),
    );
    if (m != null) {
      setState(() {
        p.model = m.id;
        p.mods = m.mod;
      });
      final sp = await SharedPreferences.getInstance();
      sp.setString('m_${p.id}', m.id);
      sp.setStringList('mm_${p.id}', m.mod.toList());
    }
  }

  Future<void> removeApi(Prov p) async {
    provs.remove(p);
    final sp = await SharedPreferences.getInstance();
    sp.remove('k_${p.id}');
    sp.remove('m_${p.id}');
    sp.remove('mm_${p.id}');
    await saveCustom();
    if (mounted) setState(() {});
  }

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
              Expanded(child: Text(p.name, style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              if (p.custom) IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Удалить', onPressed: () => removeApi(p)),
            ]),
            const SizedBox(height: 6),
            SelectableText(p.custom ? 'Адрес: ${p.keyUrl}' : 'Бесплатный ключ: ${p.keyUrl}', scrollPhysics: const NeverScrollableScrollPhysics(), style: Theme.of(c).textTheme.bodySmall),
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
                (await SharedP
