import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const App());

class Prov {
  final String id, name, url, keyUrl;
  final bool gemini;
  String model, key = '';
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

Future<String> ask(Prov p, List<Map<String, String>> h) async {
  final head = {'Content-Type': 'application/json'};
  http.Response r;
  if (p.gemini) {
    head['x-goog-api-key'] = p.key;
    r = await http.post(Uri.parse('${p.url}/${p.model}:generateContent'),
        headers: head,
        body: jsonEncode({
          'contents': h.map((m) => {
                'role': m['role'] == 'user' ? 'user' : 'model',
                'parts': [{'text': m['content']}]
              }).toList()
        }));
  } else {
    head['Authorization'] = 'Bearer ${p.key}';
    r = await http.post(Uri.parse(p.url),
        headers: head, body: jsonEncode({'model': p.model, 'messages': h}));
  }
  final j = jsonDecode(utf8.decode(r.bodyBytes));
  if (r.statusCode != 200) throw (j['error'] is Map ? j['error']['message'] : r.body);
  return p.gemini
      ? j['candidates'][0]['content']['parts'][0]['text']
      : j['choices'][0]['message']['content'];
}

Future<List<String>> listModels(Prov p) async {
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
  final out = <String>[];
  if (p.gemini) {
    for (final m in j['models']) {
      final ms = (m['supportedGenerationMethods'] ?? []) as List;
      if (ms.contains('generateContent')) out.add(m['name'].toString().replaceFirst('models/', ''));
    }
  } else {
    for (final m in j['data']) {
      out.add(m['id'].toString());
    }
  }
  out.sort();
  return out;
}

class ModelPicker extends StatefulWidget {
  final Prov p;
  const ModelPicker(this.p, {super.key});
  @override
  State<ModelPicker> createState() => _MPState();
}

class _MPState extends State<ModelPicker> {
  List<String> all = [];
  String q = '';
  bool loading = true;
  String? err;

  @override
  void initState() {
    super.initState();
    listModels(widget.p).then((v) {
      if (mounted) setState(() { all = v; loading = false; });
    }).catchError((e) {
      if (mounted) setState(() { err = '$e'; loading = false; });
    });
  }

  @override
  Widget build(BuildContext c) {
    final list = all.where((m) => m.toLowerCase().contains(q.toLowerCase())).toList();
    return SizedBox(
      height: MediaQuery.of(c).size.height * .8,
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 12, 12, MediaQuery.of(c).viewInsets.bottom),
        child: Column(children: [
          TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Поиск или своя модель', border: OutlineInputBorder()),
            onChanged: (v) => setState(() => q = v),
          ),
          if (loading) const Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()),
          if (err != null) Padding(padding: const EdgeInsets.all(8), child: Text('Не удалось загрузить список: $err')),
          if (q.trim().isNotEmpty)
            ListTile(leading: const Icon(Icons.edit), title: Text('Использовать: ${q.trim()}'), onTap: () => Navigator.pop(c, q.trim())),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) => ListTile(
                title: Text(list[i]),
                trailing: list[i] == widget.p.model ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(c, list[i]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext c) => MaterialApp(
        title: 'Free AI',
        theme: ThemeData(colorSchemeSeed: Colors.deepOrange, useMaterial3: true),
        darkTheme: ThemeData(colorSchemeSeed: Colors.deepOrange, brightness: Brightness.dark, useMaterial3: true),
        home: const Chat(),
      );
}

class Chat extends StatefulWidget {
  const Chat({super.key});
  @override
  State<Chat> createState() => _ChatState();
}

class _ChatState extends State<Chat> {
  final hist = <Map<String, String>>[];
  final ctl = TextEditingController();
  final scroll = ScrollController();
  Prov cur = provs.first;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    for (final p in provs) {
      p.key = sp.getString('k_${p.id}') ?? '';
      p.model = sp.getString('m_${p.id}') ?? p.model;
    }
    final last = sp.getString('cur');
    cur = provs.firstWhere((p) => p.id == last, orElse: () => provs.first);
    setState(() {});
  }

  void toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
      });

  Future<void> send() async {
    final t = ctl.text.trim();
    if (t.isEmpty || busy) return;
    if (cur.key.isEmpty) {
      await settings();
      if (cur.key.isEmpty) return;
    }
    ctl.clear();
    setState(() {
      hist.add({'role': 'user', 'content': t});
      busy = true;
    });
    toBottom();
    try {
      final a = await ask(cur, hist);
      hist.add({'role': 'assistant', 'content': a});
    } catch (e) {
      hist.add({'role': 'assistant', 'content': 'Ошибка: $e'});
    }
    setState(() => busy = false);
    toBottom();
  }

  Future<void> pickModel() async {
    if (cur.key.isEmpty) {
      await settings();
      if (cur.key.isEmpty) return;
    }
    final m = await showModalBottomSheet<String>(
        context: context, isScrollControlled: true, builder: (_) => ModelPicker(cur));
    if (m != null) {
      setState(() => cur.model = m);
      (await SharedPreferences.getInstance()).setString('m_${cur.id}', m);
    }
  }

  Future<void> settings() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const Settings()));
    setState(() {});
  }

  @override
  Widget build(BuildContext c) => Scaffold(
        appBar: AppBar(
          title: DropdownButton<Prov>(
            value: cur,
            underline: const SizedBox(),
            items: provs.map((p) => DropdownMenuItem(value: p, child: Text(p.name))).toList(),
            onChanged: (p) async {
              setState(() => cur = p!);
              (await SharedPreferences.getInstance()).setString('cur', p!.id);
            },
          ),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(40),
            child: TextButton.icon(
              onPressed: pickModel,
              icon: const Icon(Icons.tune, size: 18),
              label: Text('Модель: ${cur.model}', overflow: TextOverflow.ellipsis),
            ),
          ),
          actions: [
            IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(hist.clear)),
            IconButton(icon: const Icon(Icons.key), onPressed: settings),
          ],
        ),
        body: SafeArea(
          child: Column(children: [
            Expanded(
              child: hist.isEmpty
                  ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Выберите ИИ сверху, добавьте бесплатный ключ (значок ключа) и пишите.', textAlign: TextAlign.center)))
                  : ListView.builder(
                      controller: scroll,
                      padding: const EdgeInsets.all(12),
                      itemCount: hist.length,
                      itemBuilder: (_, i) {
                        final u = hist[i]['role'] == 'user';
                        return Align(
                          alignment: u ? Alignment.centerRight : Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            padding: const EdgeInsets.all(12),
                            constraints: BoxConstraints(maxWidth: MediaQuery.of(c).size.width * .85),
                            decoration: BoxDecoration(
                              color: u ? Theme.of(c).colorScheme.primaryContainer : Theme.of(c).colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: SelectableText(hist[i]['content']!),
                          ),
                        );
                      }),
            ),
            if (busy) const LinearProgressIndicator(),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: ctl,
                    minLines: 1,
                    maxLines: 5,
                    decoration: InputDecoration(hintText: 'Сообщение...', border: OutlineInputBorder(borderRadius: BorderRadius.circular(24))),
                  ),
                ),
                IconButton.filled(onPressed: send, icon: const Icon(Icons.send)),
              ]),
            ),
          ]),
        ),
      );
}

class Settings extends StatelessWidget {
  const Settings({super.key});
  @override
  Widget build(BuildContext c) => Scaffold(
        appBar: AppBar(title: const Text('Ключи и модели')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          for (final p in provs) ...[
            Text(p.name, style: Theme.of(c).textTheme.titleMedium),
            SelectableText('Бесплатный ключ: ${p.keyUrl}', style: Theme.of(c).textTheme.bodySmall),
            const SizedBox(height: 6),
            TextFormField(
              initialValue: p.key,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'API-ключ', border: OutlineInputBorder()),
              onChanged: (v) async {
                p.key = v.trim();
                (await SharedPreferences.getInstance()).setString('k_${p.id}', p.key);
              },
            ),
            const SizedBox(height: 8),
            TextFormField(
              initialValue: p.model,
              decoration: const InputDecoration(labelText: 'Модель', border: OutlineInputBorder()),
              onChanged: (v) async {
                p.model = v.trim();
                (await SharedPreferences.getInstance()).setString('m_${p.id}', p.model);
              },
            ),
            const Divider(height: 32),
          ]
        ]),
      );
}
