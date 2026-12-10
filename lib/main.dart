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

part 'ui.dart';
part 'chat.dart';
part 'settings.dart';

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
  Prov('pollinations', 'Pollinations (+ картинки)', 'https://gen.pollinations.ai/v1/chat/completions', 'openai/gpt-5.4-nano', 'enter.pollinations.ai/keys'),
];

// Ключ Pollinations нужен для генерации картинок (бесплатный, ключ вида sk_...).
String polKey() => provs.firstWhere((p) => p.id == 'pollinations', orElse: () => provs.first).key;

bool isPolImg(String u) => u.contains('pollinations.ai/prompt/') || u.contains('gen.pollinations.ai/image/');

// ИИ пишет ссылку старого вида image.pollinations.ai/prompt/... — превращаем её в запрос к новому API с ключом.
// Ключ в текст чата не попадает: подставляется только при показе.
String fixImgUrl(String u) {
  final uri = Uri.tryParse(u);
  if (uri == null || !isPolImg(u)) return u;
  final seg = uri.pathSegments;
  final i = seg.indexOf(uri.host.startsWith('gen.') ? 'image' : 'prompt');
  if (i < 0 || i + 1 >= seg.length) return u;
  final prompt = seg.sublist(i + 1).join('/');
  final q = <String, String>{'model': 'zimage'};
  for (final k in ['width', 'height', 'seed']) {
    final v = int.tryParse(uri.queryParameters[k] ?? '');
    if (v != null) q[k] = '${k == 'seed' ? v : v.clamp(256, 1536)}';
  }
  final key = polKey();
  if (key.isNotEmpty) q['key'] = key;
  return Uri(scheme: 'https', host: 'gen.pollinations.ai', pathSegments: ['image', prompt], queryParameters: q).toString();
}

final themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);
int typeSpeed = 1; // фиксированная небольшая скорость печати (1 медленно ... 4 мгновенно)
String sysPrompt = '';
bool webSearch = false;
bool showThink = true; // показывать «размышления» моделей
bool voiceMode = false; // голосовой режим: сказанное сразу отправляется, ответ читается вслух
bool codeMode = false; // вкладка «Код»: ИИ отвечает как агент-программист (как Claude Code / Qwen Code)
String ghToken = ''; // GitHub Personal Access Token
String ghRepo = ''; // репозиторий по умолчанию, owner/repo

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
  String think = ''; // размышления модели (не отправляются обратно в ИИ)
  int thinkMs = 0;
  final List<Att> atts;
  Msg(this.role, this.text, [this.atts = const []]);
}

// Кусок потокового ответа: обычный текст или «размышления».
class Chunk {
  final String t;
  final bool think;
  const Chunk(this.t, {this.think = false});
}

// Вырезает <think>...</think> из потока (DeepSeek, Qwen и др.), даже если теги порезаны на части.
class ThinkParser {
  bool inThink = false;
  String buf = '';

  List<Chunk> feed(String s) {
    buf += s;
    final out = <Chunk>[];
    while (buf.isNotEmpty) {
      final tag = inThink ? '</think>' : '<think>';
      final i = buf.indexOf(tag);
      if (i >= 0) {
        if (i > 0) out.add(Chunk(buf.substring(0, i), think: inThink));
        buf = buf.substring(i + tag.length);
        inThink = !inThink;
        continue;
      }
      var keep = 0;
      for (var k = math.min(tag.length - 1, buf.length); k > 0; k--) {
        if (tag.startsWith(buf.substring(buf.length - k))) {
          keep = k;
          break;
        }
      }
      if (buf.length > keep) out.add(Chunk(buf.substring(0, buf.length - keep), think: inThink));
      buf = buf.substring(buf.length - keep);
      break;
    }
    return out;
  }

  List<Chunk> flush() {
    final o = buf.isEmpty ? <Chunk>[] : [Chunk(buf, think: inThink)];
    buf = '';
    return o;
  }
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

http.Request _req(Prov p, List<Msg> h, {bool think = true, String? sys}) {
  final head = {'Content-Type': 'application/json'};
  final system = sys ?? sysEff();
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
    body['systemInstruction'] = {'parts': [{'text': system}]};
    if (webSearch && sys == null) body['tools'] = [{'google_search': {}}];
    if (think && showThink) {
      body['generationConfig'] = {
        'thinkingConfig': {'includeThoughts': true}
      };
    }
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
    msgs.insert(0, {'role': 'system', 'content': system});
    uri = Uri.parse(p.url);
    body = {'model': p.model, 'messages': msgs, 'stream': true};
  }
  return http.Request('POST', uri)
    ..headers.addAll(head)
    ..body = jsonEncode(body);
}

String _errMsg(String b) {
  try {
    final j = jsonDecode(b);
    final e = j is List ? j[0]['error'] : j['error'];
    if (e is Map) return '${e['message']}';
  } catch (_) {}
  return b;
}

// Потоковый ответ: куски текста и «размышлений» приходят по мере генерации.
Stream<Chunk> askStream(Prov p, List<Msg> h, {String? sys}) async* {
  final client = http.Client();
  try {
    var res = await client.send(_req(p, h, sys: sys));
    // Модели без режима размышлений ругаются на thinkingConfig: повторяем без него.
    if (res.statusCode == 400 && p.gemini) {
      final b = await res.stream.bytesToString();
      if (!b.toLowerCase().contains('think')) throw _errMsg(b);
      res = await client.send(_req(p, h, think: false, sys: sys));
    }
    if (res.statusCode != 200) throw _errMsg(await res.stream.bytesToString());
    final tp = ThinkParser();
    final lines = res.stream.transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final d = line.substring(5).trim();
      if (d.isEmpty || d == '[DONE]') continue;
      final out = <Chunk>[];
      try {
        final j = jsonDecode(d);
        if (p.gemini) {
          final parts = j['candidates']?[0]?['content']?['parts'];
          if (parts is List) {
            for (final x in parts) {
              if (x['text'] is String && (x['text'] as String).isNotEmpty) out.add(Chunk(x['text'], think: x['thought'] == true));
            }
          }
        } else {
          final delta = j['choices']?[0]?['delta'];
          if (delta is Map) {
            final r = delta['reasoning_content'] ?? delta['reasoning'];
            if (r is String && r.isNotEmpty) out.add(Chunk(r, think: true));
            final c = delta['content'];
            if (c is String && c.isNotEmpty) out.addAll(tp.feed(c));
          }
        }
      } catch (_) {}
      for (final c in out) {
        yield c;
      }
    }
    for (final c in tp.flush()) {
      yield c;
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

// ---- GitHub: чтение и запись файлов репозитория через обычный REST API, токеном пользователя ----
Map<String, String> _ghHeaders() => {
      'Authorization': 'Bearer $ghToken',
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
    };

String _ghErr(List<int> bytes) {
  try {
    final j = jsonDecode(utf8.decode(bytes));
    return '${j['message'] ?? 'ошибка GitHub'}';
  } catch (_) {
    return 'ошибка GitHub';
  }
}

Future<String> ghGetFile(String repo, String path, {String? branch}) async {
  final base = 'https://api.github.com/repos/$repo/contents/$path';
  final uri = Uri.parse(branch != null && branch.isNotEmpty ? '$base?ref=$branch' : base);
  final r = await http.get(uri, headers: _ghHeaders());
  if (r.statusCode != 200) throw _ghErr(r.bodyBytes);
  final j = jsonDecode(utf8.decode(r.bodyBytes));
  if (j is List) throw 'Это папка. Укажите путь к файлу внутри неё.';
  final raw = (j['content'] as String).replaceAll('\n', '');
  return j['encoding'] == 'base64' ? utf8.decode(base64Decode(raw), allowMalformed: true) : raw;
}

Future<void> ghPutFile(String repo, String path, String content, {String message = '', String? branch}) async {
  final base = 'https://api.github.com/repos/$repo/contents/$path';
  final getUri = Uri.parse(branch != null && branch.isNotEmpty ? '$base?ref=$branch' : base);
  final g = await http.get(getUri, headers: _ghHeaders());
  String? sha;
  if (g.statusCode == 200) {
    final j = jsonDecode(utf8.decode(g.bodyBytes));
    if (j is Map) sha = j['sha'] as String?;
  } else if (g.statusCode != 404) {
    throw _ghErr(g.bodyBytes);
  }
  final body = {
    'message': message.isEmpty ? 'Free AI: update $path' : message,
    'content': base64Encode(utf8.encode(content)),
    if (sha != null) 'sha': sha,
    if (branch != null && branch.isNotEmpty) 'branch': branch,
  };
  final r = await http.put(Uri.parse(base), headers: _ghHeaders(), body: jsonEncode(body));
  if (r.statusCode != 200 && r.statusCode != 201) throw _ghErr(r.bodyBytes);
}

// Диалог «Отправить в GitHub»: доступен и из кода ответа, и из самого сообщения.
Future<void> pushToGithub(BuildContext ctx, String suggestedPath, String content) async {
  if (ghToken.isEmpty) {
    ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Сначала добавьте токен GitHub в Настройках')));
    return;
  }
  final repoC = TextEditingController(text: ghRepo);
  final pathC = TextEditingController(text: suggestedPath);
  final msgC = TextEditingController(text: 'Free AI: обновление $suggestedPath');
  final ok = await showDialog<bool>(
    context: ctx,
    builder: (d) => AlertDialog(
      title: const Text('Отправить в GitHub'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: repoC, decoration: const InputDecoration(labelText: 'owner/repo', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          TextField(controller: pathC, decoration: const InputDecoration(labelText: 'Путь к файлу в репозитории', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          TextField(controller: msgC, decoration: const InputDecoration(labelText: 'Сообщение коммита', border: OutlineInputBorder())),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Отправить')),
      ],
    ),
  );
  if (ok != true) return;
  final repo = repoC.text.trim(), path = pathC.text.trim().replaceFirst(RegExp(r'^/'), '');
  if (repo.isEmpty || path.isEmpty) return;
  final m = ScaffoldMessenger.of(ctx);
  try {
    await ghPutFile(repo, path, content, message: msgC.text.trim());
    ghRepo = repo;
    (await SharedPreferences.getInstance()).setString('gh_repo', repo);
    m.showSnackBar(SnackBar(content: Text('Отправлено в $repo: $path')));
  } catch (e) {
    m.showSnackBar(SnackBar(content: Text('Не удалось отправить: $e')));
  }
}

const _fileCh = MethodChannel('freeai/files');

const fileHint =
    'Если пользователь просит файл, скрипт или большой фрагмент кода, выдавай его отдельным блоком кода и после названия языка пиши имя файла, например ```python main.py. Приложение покажет под блоком кнопки «Копировать» и «Файл» (сохранение в Загрузки). Не пиши, что не умеешь отправлять файлы: просто оформи содержимое файла таким блоком.';

const richHint =
    'Табличные данные (сравнения, расписания, списки с параметрами) оформляй markdown-таблицей: приложение покажет настоящую таблицу с кнопками «Копировать» и «CSV». '
    'Если пользователь просит нарисовать, сгенерировать или показать картинку, вставь её в ответ так: ![краткое описание](https://image.pollinations.ai/prompt/ПОДРОБНЫЙ%20ПРОМПТ%20НА%20АНГЛИЙСКОМ?width=1024&height=1024&seed=СЛУЧАЙНОЕ_ЧИСЛО) '
    '(пробелы в промпте заменяй на %20, seed — любое число до 9 цифр, для вертикальной картинки width=768&height=1344). Приложение само загрузит и покажет картинку. Не говори, что не умеешь рисовать.';

const codeHint =
    'Ты сейчас во вкладке «Код» — работаешь как агент-программист, в духе Claude Code или Qwen Code. '
    'Прежде чем писать код, кратко (1-3 пункта) опиши план: что сделаешь и из каких файлов будет состоять решение. '
    'Затем выдай готовый, рабочий код: каждый файл отдельным блоком кода с его именем сразу после языка '
    '(например ```python main.py), без лишних сокращений и заглушек вида "...остальной код такой же". '
    'После кода коротко, в одно-два предложения, скажи, что делать дальше (как запустить, что установить). '
    'Не задавай лишних уточняющих вопросов, если задачу можно выполнить и так — сделай разумные предположения сам и напиши о них одной строкой.';

String sysEff() {
  var s = sysPrompt.isEmpty ? '$fileHint\n\n$richHint' : '$sysPrompt\n\n$fileHint\n\n$richHint';
  if (codeMode) s = '$s\n\n$codeHint';
  return s;
}

Future<void> saveImage(BuildContext ctx, String url) async {
  final m = ScaffoldMessenger.of(ctx);
  m.showSnackBar(const SnackBar(content: Text('Сохраняю картинку…'), duration: Duration(seconds: 1)));
  try {
    final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 90));
    if (r.statusCode != 200) throw 'HTTP ${r.statusCode}';
    final ct = (r.headers['content-type'] ?? 'image/jpeg').split(';').first.trim();
    final ext = ct.contains('png') ? 'png' : ct.contains('webp') ? 'webp' : 'jpg';
    final name = 'free_ai_${DateTime.now().millisecondsSinceEpoch ~/ 1000}.$ext';
    final path = await _fileCh.invokeMethod<String>('save', {'name': name, 'data': r.bodyBytes, 'mime': ct});
    m.showSnackBar(SnackBar(content: Text('Сохранено: ${path ?? name}')));
  } catch (e) {
    m.showSnackBar(SnackBar(content: Text('Не удалось сохранить картинку: $e')));
  }
}

// Голос: озвучка и распознавание речи через встроенные средства Android.
const _voiceCh = MethodChannel('freeai/voice');
final speaking = ValueNotifier<Msg?>(null);

// Текст для чтения вслух: без кода, ссылок и markdown-значков.
String speakable(String t) {
  t = t.replaceAll(RegExp(r'```[\s\S]*?(```|$)'), '\nКод пропущен.\n');
  t = t.replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), ' ');
  t = t.replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!);
  t = t.replaceAll(RegExp(r'^\s*\|?[\s:|-]*-{3,}[\s:|-]*$', multiLine: true), '');
  t = t.replaceAll(RegExp(r'https?://\S+'), 'ссылка');
  t = t.replaceAll(RegExp(r'\s*\|\s*'), ', ');
  t = t.replaceAll(RegExp(r'[*_#`>$~]'), '');
  return t.replaceAll(RegExp(r'\n\s*\n+'), '\n').trim();
}

Future<void> speak(Msg m) async {
  if (speaking.value == m) return stopSpeak();
  final t = speakable(m.text);
  if (t.isEmpty) return;
  speaking.value = m;
  try {
    await _voiceCh.invokeMethod('speak', {'text': t});
  } catch (_) {
    speaking.value = null;
  }
}

Future<void> stopSpeak() async {
  speaking.value = null;
  try {
    await _voiceCh.invokeMethod('stop');
  } catch (_) {}
}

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
      'pollinations': Color(0xFF2EA043),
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
    l = l.replaceFirstMapped(RegExp(r'^(\s*)[-*]\s+\[([ xXхХ])\]\s+'), (m) => '${m[1]}${m[2] == ' ' ? '☐' : '☑'} ');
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
