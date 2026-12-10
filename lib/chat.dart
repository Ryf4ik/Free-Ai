part of 'main.dart';

class _ChatState extends State<Chat> {
  final hist = <Msg>[];
  final chats = <ChatRec>[];
  final sk = GlobalKey<ScaffoldState>();
  String chatId = DateTime.now().microsecondsSinceEpoch.toString();
  StreamSubscription<Chunk>? _sub;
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
  static const codeIdeaCards = <(IconData, String, String)>[
    (Icons.web_outlined, 'Веб-страница', 'Сделай одностраничный сайт-визитку на HTML и CSS'),
    (Icons.bug_report_outlined, 'Найти баг', 'Вот код, который не работает. Найди ошибку и объясни её [вставьте код]'),
    (Icons.auto_fix_high_outlined, 'Скрипт-автоматизация', 'Напиши скрипт на Python, который переименовывает файлы в папке по шаблону'),
    (Icons.rate_review_outlined, 'Проверить код', 'Проверь этот код и предложи, как его улучшить [вставьте код]'),
  ];

  @override
  void initState() {
    super.initState();
    ctl.addListener(() => setState(() {}));
    _voiceCh.setMethodCallHandler((call) async {
      if (call.method == 'ttsDone') {
        speaking.value = null;
        if (call.arguments is String && mounted) snack('${call.arguments}');
      }
      return null;
    });
    load();
  }

  void snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> setCodeMode(bool v) async {
    setState(() => codeMode = v);
    (await SharedPreferences.getInstance()).setBool('codeMode', v);
  }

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
    showThink = sp.getBool('think') ?? true;
    voiceMode = sp.getBool('voice') ?? false;
    codeMode = sp.getBool('codeMode') ?? false;
    ghToken = sp.getString('gh_token') ?? '';
    ghRepo = sp.getString('gh_repo') ?? '';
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

  // Добавляет в сообщение файл прямо из репозитория GitHub (как контекст для ИИ).
  Future<void> githubPull() async {
    if (ghToken.isEmpty) {
      snack('Сначала добавьте токен GitHub в Настройках → GitHub');
      return;
    }
    final repoC = TextEditingController(text: ghRepo);
    final pathC = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Файл из GitHub'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: repoC, decoration: const InputDecoration(labelText: 'owner/repo', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: pathC, autofocus: true, decoration: const InputDecoration(labelText: 'Путь к файлу', hintText: 'lib/main.dart', border: OutlineInputBorder())),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Добавить')),
        ],
      ),
    );
    if (ok != true) return;
    final repo = repoC.text.trim(), path = pathC.text.trim();
    if (repo.isEmpty || path.isEmpty) return;
    try {
      final text = await ghGetFile(repo, path);
      await addAtt(path.split('/').last, Uint8List.fromList(utf8.encode(text)), mimeOf(path));
      ghRepo = repo;
      (await SharedPreferences.getInstance()).setString('gh_repo', repo);
    } catch (e) {
      snack('Не удалось получить файл: $e');
    }
  }

  Future<void> editGithub() async {
    final tokenC = TextEditingController(text: ghToken);
    final repoC = TextEditingController(text: ghRepo);
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('GitHub'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Личный токен доступа (Personal Access Token) с правом Contents: Read and write к нужным репозиториям. Создать: github.com/settings/tokens', style: TextStyle(fontSize: 12)),
            const SizedBox(height: 10),
            TextField(controller: tokenC, obscureText: true, decoration: const InputDecoration(labelText: 'Токен', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: repoC, decoration: const InputDecoration(labelText: 'Репозиторий по умолчанию (owner/repo)', border: OutlineInputBorder())),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Сохранить')),
        ],
      ),
    );
    if (ok == true) {
      setState(() {
        ghToken = tokenC.text.trim();
        ghRepo = repoC.text.trim();
      });
      final sp = await SharedPreferences.getInstance();
      sp.setString('gh_token', ghToken);
      sp.setString('gh_repo', ghRepo);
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
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    const SizedBox(width: 8),
                    attachBtn(Icons.photo_library_rounded, 'Фото', () => pickPhoto(ImageSource.gallery)),
                    const SizedBox(width: 14),
                    attachBtn(Icons.photo_camera_rounded, 'Камера', () => pickPhoto(ImageSource.camera)),
                    const SizedBox(width: 14),
                    attachBtn(Icons.videocam_rounded, 'Видео', pickVideo),
                    const SizedBox(width: 14),
                    attachBtn(Icons.insert_drive_file_rounded, 'Файл', pickFiles),
                    const SizedBox(width: 14),
                    attachBtn(Icons.account_tree_outlined, 'GitHub', githubPull),
                    const SizedBox(width: 8),
                  ]),
                ),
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
    stopSpeak();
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

  Future<void> voiceInput() async {
    if (busy) return;
    stopSpeak();
    try {
      final r = await _voiceCh.invokeMethod<String>('listen');
      if (r == null || r.trim().isEmpty || !mounted) return;
      final old = ctl.text.trimRight();
      ctl.text = old.isEmpty ? r.trim() : '$old ${r.trim()}';
      ctl.selection = TextSelection.collapsed(offset: ctl.text.length);
      if (voiceMode) send();
    } on PlatformException catch (e) {
      snack(e.message ?? 'Голосовой ввод недоступен');
    } catch (_) {
      snack('Голосовой ввод недоступен на этом устройстве');
    }
  }

  void msgMenu(int i) {
    final m = hist[i];
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.copy_rounded),
            title: const Text('Копировать'),
            onTap: () {
              Navigator.pop(ctx);
              Clipboard.setData(ClipboardData(text: m.text));
              snack('Скопировано');
            },
          ),
          if (!busy)
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Изменить и отправить заново'),
              subtitle: const Text('Ответы после этого сообщения удалятся', style: TextStyle(fontSize: 12)),
              onTap: () {
                Navigator.pop(ctx);
                stopSpeak();
                setState(() {
                  ctl.text = m.text;
                  ctl.selection = TextSelection.collapsed(offset: ctl.text.length);
                  atts
                    ..clear()
                    ..addAll(m.atts);
                  hist.removeRange(i, hist.length);
                });
                saveChat();
              },
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  Future<void> regen() async {
    if (busy || hist.isEmpty) return;
    stopSpeak();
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
    final started = DateTime.now();
    var gotText = false;
    _sub = askStream(cur, ctx).listen(
      (d) {
        if (d.think) {
          if (gotText) return; // поздние «мысли» после ответа не показываем
          reply.think += d.t;
          liveTick.value++;
          if (_follow) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (_follow && scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
            });
          }
          return;
        }
        if (!gotText) {
          gotText = true;
          if (reply.think.isNotEmpty) reply.thinkMs = DateTime.now().difference(started).inMilliseconds;
          // Ответ начался: блок размышлений сворачивается.
          liveTick.value++;
        }
        _pending += d.t;
      },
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
    if (reply.think.isNotEmpty && reply.thinkMs == 0) reply.thinkMs = DateTime.now().difference(started).inMilliseconds;
    reply.text = reply.text.trimLeft();
    if (error != null) reply.text += '${reply.text.isEmpty ? '' : '\n\n'}Ошибка: $error';
    if (reply.text.isEmpty) reply.text = _stopped ? '(остановлено)' : '(пустой ответ)';
    if (chatId == myId) saveChat();
    if (mounted) setState(() => busy = false);
    if (_follow) toBottom();
    if (voiceMode && error == null && !_stopped && mounted) speak(reply);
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

  String chatMd() {
    final b = StringBuffer();
    final title = chats.firstWhere((c) => c.id == chatId, orElse: () => ChatRec('', 'Чат', '', '', 0, [])).title;
    b.writeln('# $title\n');
    for (final m in hist) {
      b.writeln(m.role == 'user' ? '### 🧑 Вы' : '### 🤖 ${m.model.isEmpty ? 'ИИ' : m.model}');
      b.writeln();
      b.writeln(m.text);
      b.writeln();
    }
    return b.toString().trim();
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
              SwitchListTile(
                secondary: const Icon(Icons.psychology_outlined),
                title: const Text('Показывать размышления'),
                subtitle: const Text('Ход мыслей у моделей, которые умеют думать (Gemini, DeepSeek, Qwen и др.)', style: TextStyle(fontSize: 12)),
                value: showThink,
                onChanged: (v) async {
                  set(() => showThink = v);
                  (await SharedPreferences.getInstance()).setBool('think', v);
                },
              ),
            ]),
            _sec(ctx, 'GitHub', [
              ListTile(
                leading: const Icon(Icons.account_tree_outlined),
                title: const Text('Токен и репозиторий'),
                subtitle: Text(ghToken.isEmpty ? 'не настроен' : (ghRepo.isEmpty ? 'токен добавлен, репозиторий не указан' : ghRepo), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await editGithub();
                  set(() {});
                },
              ),
            ]),
            _sec(ctx, 'Голос', [
              SwitchListTile(
                secondary: const Icon(Icons.record_voice_over_outlined),
                title: const Text('Голосовой режим'),
                subtitle: const Text('Сказанное в микрофон сразу отправляется, а ответ читается вслух', style: TextStyle(fontSize: 12)),
                value: voiceMode,
                onChanged: (v) async {
                  set(() => voiceMode = v);
                  if (!v) stopSpeak();
                  (await SharedPreferences.getInstance()).setBool('voice', v);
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
                leading: const Icon(Icons.save_alt_rounded),
                title: const Text('Сохранить чат в файл'),
                subtitle: const Text('Markdown (.md) в Загрузки/FreeAI', style: TextStyle(fontSize: 12)),
                enabled: hist.isNotEmpty,
                onTap: () => saveAndTell(ctx, 'chat_${DateTime.now().millisecondsSinceEpoch ~/ 1000}.md', chatMd()),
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
          child: ListView(shrinkWrap: true, children: [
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

  // Вкладки режима, как у Claude Code / Qwen Code: обычный чат или агент-программист.
  Widget modeTabs(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    Widget tab(bool active, IconData ic, String t, VoidCallback f) => Expanded(
          child: InkWell(
            onTap: f,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(
                color: active ? cs.primaryContainer.withAlpha(160) : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(ic, size: 16, color: active ? cs.primary : cs.onSurfaceVariant),
                const SizedBox(width: 6),
                Text(t, style: TextStyle(fontSize: 12.5, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: active ? cs.primary : cs.onSurfaceVariant)),
              ]),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: cs.surfaceContainerHighest.withAlpha(90), borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          tab(!codeMode, Icons.chat_bubble_outline_rounded, 'Чат', () => setCodeMode(false)),
          tab(codeMode, Icons.terminal_rounded, 'Код', () => setCodeMode(true)),
        ]),
      ),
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
              child: Icon(codeMode ? Icons.terminal_rounded : Icons.auto_awesome, color: onBrand, size: 42),
            ),
          ),
          const SizedBox(height: 22),
          Text(codeMode ? 'Режим «Код»\nЧто собираем?' : '${_hi()}!\nЧем помочь?',
              textAlign: TextAlign.center, style: Theme.of(c).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, height: 1.25)),
          const SizedBox(height: 8),
          Text(
              cur.key.isEmpty
                  ? 'Добавьте бесплатный ключ ${cur.name}, чтобы начать'
                  : (codeMode ? 'Опишите задачу — ИИ предложит план и напишет код' : 'Напишите вопрос, прикрепите файл или выберите идею'),
              textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 22),
          if (cur.key.isEmpty)
            FilledButton.icon(onPressed: settings, icon: const Icon(Icons.key_rounded), label: const Text('Добавить ключ'))
          else
            Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
              for (var i = 0; i < (codeMode ? codeIdeaCards.length : ideaCards.length); i++)
                pop(
                  SizedBox(
                    width: (MediaQuery.of(c).size.width - 58) / 2,
                    child: Material(
                      color: cs.surfaceContainerHighest.withAlpha(110),
                      borderRadius: BorderRadius.circular(18),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () {
                          ctl.text = codeMode ? codeIdeaCards[i].$3 : ideaCards[i].$3;
                          send();
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Icon(codeMode ? codeIdeaCards[i].$1 : ideaCards[i].$1, color: cs.primary, size: 22),
                            const SizedBox(height: 10),
                            Text(codeMode ? codeIdeaCards[i].$2 : ideaCards[i].$2, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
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
        child: Icon(codeMode ? Icons.terminal_rounded : Icons.auto_awesome, size: 14, color: Colors.white),
      ),
      const SizedBox(width: 8),
      Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
      if ((m?.ts ?? 0) > 0) Padding(padding: const EdgeInsets.only(left: 8), child: Text(_hm(m!.ts), style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant))),
    ]);
  }

  Widget bubble(BuildContext c, bool u, Widget child, {String? copy, VoidCallback? regen, Msg? msg, VoidCallback? more}) {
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
              iact(Icons.account_tree_outlined, 'Отправить в GitHub', () => pushToGithub(c, 'chat_${DateTime.now().millisecondsSinceEpoch ~/ 1000}.md', copy)),
              if (msg case final mm?)
                ValueListenableBuilder<Msg?>(
                  valueListenable: speaking,
                  builder: (_, s, __) => s == mm
                      ? iact(Icons.stop_circle_outlined, 'Остановить чтение', stopSpeak)
                      : iact(Icons.volume_up_outlined, 'Прочитать вслух', () => speak(mm)),
                ),
              if (regen != null) iact(Icons.refresh_rounded, 'Повторить', regen),
            ]),
        ]),
      );
    }
    final bub = Container(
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
    if (more == null) return bub;
    return Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
      bub,
      Transform.translate(offset: const Offset(0, -4), child: iact(Icons.more_horiz_rounded, 'Копировать / изменить', more)),
    ]);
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
          Widget ai() => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                if (showThink && m.think.isNotEmpty) ThinkBox(m, key: ObjectKey(m)),
                if (m.text.isNotEmpty)
                  md(m.text, Theme.of(c).colorScheme.onSurface, live: m.live)
                else if (!(showThink && m.think.isNotEmpty))
                  const TypingDots(),
              ]);
          final content = u
              ? Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                  if (m.atts.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Wrap(spacing: 6, runSpacing: 6, children: m.atts.map((a) => thumb(a)).toList())),
                  md(m.text, onBrand),
                ])
              : (m.live ? ValueListenableBuilder<int>(valueListenable: liveTick, builder: (_, __, ___) => ai()) : ai());
          final b = bubble(c, u, content,
              copy: (u || m.live || m.text.isEmpty) ? null : m.text, regen: (!u && !busy && i == hist.length - 1) ? regen : null, msg: m, more: u ? () => msgMenu(i) : null);
          return pop(Align(alignment: u ? Alignment.centerRight : Alignment.centerLeft, child: b));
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
                decoration: InputDecoration(hintText: codeMode ? 'Опишите задачу для кода…' : 'Спросите что угодно…', border: InputBorder.none),
              ),
            ),
            if (!busy)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: IconButton(icon: Icon(Icons.mic_none_rounded, color: cs.onSurfaceVariant), tooltip: 'Голосовой ввод', onPressed: voiceInput),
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
                      : Icon(Icons.arrow_upward_rounded, key: const ValueKey('s'), color: has ? onBrand : cs.onSurfaceVariant),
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
            modeTabs(c),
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
