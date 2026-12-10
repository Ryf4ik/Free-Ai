part of 'main.dart';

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
      var lang = '', fname = '', fpath = '';
      final nl = code.indexOf('\n');
      if (nl >= 0 && nl < 120) {
        final info = code.substring(0, nl).trim();
        code = code.substring(nl + 1);
        final toks = info.split(RegExp(r'[\s:=,]+')).map((x) => x.replaceAll('"', '').replaceAll("'", '')).where((x) => x.isNotEmpty).toList();
        if (toks.isNotEmpty && RegExp(r'^[A-Za-z0-9+#_\-]{1,15}$').hasMatch(toks.first)) lang = toks.first.toLowerCase();
        for (final t in toks) {
          if (RegExp(r'^[\w./\-]+\.[A-Za-z0-9]{1,6}$').hasMatch(t)) {
            fpath = t;
            fname = t.split('/').last;
          }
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
                if (!live) btn(Icons.account_tree_outlined, 'GitHub', () => pushToGithub(ctx, fpath.isNotEmpty ? fpath : fileName, shown)),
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
          kids.addAll(blocks(seg, st, live));
        }
      }
    }
  }
  return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: kids);
}

final _imgRe = RegExp(r'!\[([^\]\n]*)\]\(([^)\n]+)\)');

bool _isRow(String l) {
  final s = l.trim();
  return s.startsWith('|') && s.length > 1;
}

bool _isSep(String l) => RegExp(r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$').hasMatch(l);

List<String> _cells(String l) {
  var s = l.trim();
  if (s.startsWith('|')) s = s.substring(1);
  if (s.endsWith('|') && !s.endsWith(r'\|')) s = s.substring(0, s.length - 1);
  return s.split(RegExp(r'(?<!\\)\|')).map((c) => c.trim().replaceAll(r'\|', '|')).toList();
}

// Текст между блоками кода: таблицы, цитаты, картинки и обычные абзацы.
List<Widget> blocks(String seg, TextStyle st, bool live) {
  final out = <Widget>[];
  final lines = seg.split('\n');
  final buf = <String>[];
  void flushText() {
    final t = buf.join('\n');
    buf.clear();
    if (t.trim().isEmpty) return;
    var pos = 0;
    for (final m in _imgRe.allMatches(t)) {
      final before = t.substring(pos, m.start);
      if (before.trim().isNotEmpty) out.addAll(para(before, st, math: !live));
      out.add(NetImg(m[2]!.trim().replaceAll(' ', '%20'), m[1]!.trim()));
      pos = m.end;
    }
    final rest = t.substring(pos);
    if (rest.trim().isNotEmpty) out.addAll(para(rest, st, math: !live));
  }

  var i = 0;
  while (i < lines.length) {
    final l = lines[i];
    if (_isRow(l) && i + 1 < lines.length && _isSep(lines[i + 1])) {
      flushText();
      final rows = <String>[l];
      i += 2;
      while (i < lines.length && _isRow(lines[i])) {
        rows.add(lines[i]);
        i++;
      }
      out.add(MdTable(rows, st, live: live));
      continue;
    }
    if (l.trimLeft().startsWith('>')) {
      flushText();
      final q = <String>[];
      while (i < lines.length && lines[i].trimLeft().startsWith('>')) {
        q.add(lines[i].trimLeft().substring(1).replaceFirst(RegExp(r'^ '), ''));
        i++;
      }
      final col = st.color ?? Colors.grey;
      out.add(Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: col.withAlpha(120), width: 3))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: para(q.join('\n'), st.copyWith(color: col.withAlpha(210), fontStyle: FontStyle.italic), math: !live),
        ),
      ));
      continue;
    }
    buf.add(l);
    i++;
  }
  flushText();
  return out;
}

// Markdown-таблица: прокрутка вбок, шапка, кнопки «Копировать» и «CSV».
class MdTable extends StatelessWidget {
  final List<String> rows;
  final TextStyle st;
  final bool live;
  const MdTable(this.rows, this.st, {this.live = false, super.key});

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    final data = rows.map(_cells).toList();
    final n = data.map((r) => r.length).reduce(math.max);
    final fg = st.color ?? cs.onSurface;
    final line = fg.withAlpha(50);
    String plain(String x) => x.replaceAll('**', '').replaceAll('`', '');
    Widget cell(String t, bool head) => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text.rich(TextSpan(children: inl(t, head ? st.copyWith(fontWeight: FontWeight.w700, fontSize: 14.5) : st.copyWith(fontSize: 14.5), math: false))),
          ),
        );
    Widget btn(IconData ic, String t, VoidCallback f) => TextButton.icon(
          onPressed: f,
          icon: Icon(ic, size: 15),
          label: Text(t, style: const TextStyle(fontSize: 12)),
          style: TextButton.styleFrom(foregroundColor: fg, visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
        );
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(border: Border.all(color: line), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder(horizontalInside: BorderSide(color: line), verticalInside: BorderSide(color: line)),
            children: [
              for (var r = 0; r < data.length; r++)
                TableRow(
                  decoration: BoxDecoration(color: r == 0 ? cs.primary.withAlpha(45) : (r.isEven ? fg.withAlpha(10) : null)),
                  children: [for (var k = 0; k < n; k++) cell(k < data[r].length ? data[r][k] : '', r == 0)],
                ),
            ],
          ),
        ),
        if (!live)
          Container(
            color: Colors.black.withAlpha(30),
            padding: const EdgeInsets.only(left: 12),
            child: Row(children: [
              Icon(Icons.table_chart_outlined, size: 15, color: fg.withAlpha(170)),
              const SizedBox(width: 6),
              Expanded(child: Text('Таблица · ${data.length - 1} стр.', style: TextStyle(fontSize: 12, color: fg.withAlpha(190)))),
              btn(Icons.copy_rounded, 'Копировать', () {
                Clipboard.setData(ClipboardData(text: data.map((r) => r.map(plain).join('\t')).join('\n')));
                ScaffoldMessenger.of(c).showSnackBar(const SnackBar(content: Text('Таблица скопирована (вставляется в Excel/Таблицы)'), duration: Duration(seconds: 2)));
              }),
              btn(Icons.download_rounded, 'CSV', () {
                final csv = data.map((r) => r.map((x) => '"${plain(x).replaceAll('"', '""')}"').join(',')).join('\r\n');
                saveAndTell(c, 'table_${DateTime.now().millisecondsSinceEpoch ~/ 1000}.csv', '\uFEFF$csv');
              }),
            ]),
          ),
      ]),
    );
  }
}

// Картинка по ссылке (в том числе сгенерированная ИИ): загрузка, повтор, просмотр на весь экран.
class NetImg extends StatefulWidget {
  final String url, alt;
  const NetImg(this.url, this.alt, {super.key});
  @override
  State<NetImg> createState() => _NetImgState();
}

class _NetImgState extends State<NetImg> {
  int retry = 0;

  String get url {
    final u = fixImgUrl(widget.url);
    return retry == 0 ? u : '$u${u.contains('?') ? '&' : '?'}r=$retry';
  }

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    Widget box(Widget child) => Container(
          width: 300,
          height: 300,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: cs.surfaceContainerHighest.withAlpha(140), borderRadius: BorderRadius.circular(16)),
          child: Center(child: child),
        );
    if (!widget.url.startsWith('http')) return Text('[${widget.alt}]');
    if (isPolImg(widget.url) && polKey().isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: box(Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.key_rounded, size: 34, color: cs.primary),
          const SizedBox(height: 10),
          const Text('Для картинок нужен бесплатный ключ Pollinations', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text('Получите его на enter.pollinations.ai и вставьте в «Ключи API»', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          const SizedBox(height: 10),
          FilledButton.tonalIcon(
            onPressed: () async {
              await Navigator.push(c, fade(const Settings()));
              if (mounted) setState(() {});
            },
            icon: const Icon(Icons.add_link_rounded),
            label: const Text('Добавить ключ'),
          ),
        ])),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: GestureDetector(
        onTap: () => Navigator.push(c, fade(ImgView(url, widget.alt, link: widget.url))),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360, maxHeight: 480),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Image.network(
              url,
              key: ValueKey(url),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              loadingBuilder: (_, child, p) => p == null
                  ? child
                  : box(Column(mainAxisSize: MainAxisSize.min, children: [
                      SizedBox(
                        width: 34,
                        height: 34,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          value: p.expectedTotalBytes != null && p.expectedTotalBytes! > 0 ? p.cumulativeBytesLoaded / p.expectedTotalBytes! : null,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text('Рисую картинку…'),
                      if (widget.alt.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                          child: Text(widget.alt, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                        ),
                    ])),
              errorBuilder: (_, __, ___) => box(Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.broken_image_outlined, size: 34, color: cs.onSurfaceVariant),
                const SizedBox(height: 8),
                const Text('Не удалось загрузить картинку', textAlign: TextAlign.center),
                if (isPolImg(widget.url))
                  Text('Проверьте ключ Pollinations или его баланс', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                TextButton.icon(onPressed: () => setState(() => retry++), icon: const Icon(Icons.refresh), label: const Text('Повторить')),
              ])),
            ),
          ),
        ),
      ),
    );
  }
}

class ImgView extends StatelessWidget {
  final String url, alt, link; // link — ссылка без ключа, её можно копировать
  const ImgView(this.url, this.alt, {this.link = '', super.key});

  @override
  Widget build(BuildContext c) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(alt, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
          actions: [
            IconButton(
              icon: const Icon(Icons.link_rounded),
              tooltip: 'Копировать ссылку',
              onPressed: () {
                Clipboard.setData(ClipboardData(text: link.isEmpty ? url : link));
                ScaffoldMessenger.of(c).showSnackBar(const SnackBar(content: Text('Ссылка скопирована')));
              },
            ),
            IconButton(icon: const Icon(Icons.download_rounded), tooltip: 'Сохранить', onPressed: () => saveImage(c, url)),
          ],
        ),
        body: Center(
          child: InteractiveViewer(
            maxScale: 6,
            child: Image.network(url, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48)),
          ),
        ),
      );
}

// Сворачиваемый блок «размышлений» модели.
class ThinkBox extends StatefulWidget {
  final Msg m;
  const ThinkBox(this.m, {super.key});
  @override
  State<ThinkBox> createState() => _ThinkBoxState();
}

class _ThinkBoxState extends State<ThinkBox> {
  bool open = false;

  @override
  Widget build(BuildContext c) {
    final m = widget.m;
    final cs = Theme.of(c).colorScheme;
    final thinking = m.live && m.text.isEmpty;
    final show = open || thinking;
    final secs = (m.thinkMs / 1000).round();
    final title = thinking ? 'Думает…' : (secs > 0 ? 'Размышлял $secs с' : 'Размышления');
    var body = m.think.trim();
    if (thinking && !open && body.length > 600) body = '…${body.substring(body.length - 600)}';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withAlpha(90),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => setState(() => open = !open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: Row(children: [
              Icon(Icons.psychology_outlined, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant))),
              if (thinking) SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)),
              Icon(show ? Icons.expand_less : Icons.expand_more, size: 20, color: cs.onSurfaceVariant),
            ]),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: show && body.isNotEmpty
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: SelectableText(body, style: TextStyle(fontSize: 13, height: 1.35, fontStyle: FontStyle.italic, color: cs.onSurfaceVariant)),
                )
              : const SizedBox(width: double.infinity),
        ),
      ]),
    );
  }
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
  ScrollPhysics getScrollPhysics(BuildContext context) => const ClampingScrollPhysics();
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
        'msgs': [
          for (final m in msgs) {'r': m.role, 'c': _saved(m), 'mo': m.model, 'pv': m.prov, 'tm': m.ts, if (m.think.isNotEmpty) 'th': m.think, if (m.thinkMs > 0) 'thm': m.thinkMs}
        ],
      };
  static ChatRec fromJson(Map j) => ChatRec(
      j['id'],
      j['t'],
      j['p'],
      j['m'],
      j['ts'],
      [
        for (final m in j['msgs'])
          Msg(m['r'], m['c'])
            ..model = '${m['mo'] ?? ''}'
            ..prov = '${m['pv'] ?? ''}'
            ..ts = (m['tm'] is int ? m['tm'] as int : 0)
            ..think = '${m['th'] ?? ''}'
            ..thinkMs = (m['thm'] is int ? m['thm'] as int : 0)
      ],
      named: j['n'] == true,
      pinned: j['pin'] == true);
}

class Chat extends StatefulWidget {
  const Chat({super.key});
  @override
  State<Chat> createState() => _ChatState();
}
