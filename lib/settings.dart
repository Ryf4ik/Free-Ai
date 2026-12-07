part of 'main.dart';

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
                (await SharedPreferences.getInstance()).setString('k_${p.id}', p.key);
              },
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => pickModelFor(p),
              icon: const Icon(Icons.tune),
              label: Text(p.model.isEmpty ? 'Выбрать модель' : p.model, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Платный тариф'),
              subtitle: const Text('Токены куплены: платные модели будут отмечены как доступные', style: TextStyle(fontSize: 12)),
              value: p.paid,
              onChanged: (v) async {
                setState(() => p.paid = v);
                (await SharedPreferences.getInstance()).setBool('paid_${p.id}', v);
              },
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext c) => Scaffold(
        appBar: AppBar(
          title: const Text('Ключи API', style: TextStyle(fontWeight: FontWeight.w700)),
          bottom: adding ? const PreferredSize(preferredSize: Size.fromHeight(3), child: LinearProgressIndicator()) : null,
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          for (var i = 0; i < provs.length; i++) pop(card(c, provs[i]), ms: 300 + i * 90),
          FilledButton.tonalIcon(
            onPressed: adding ? null : addApi,
            icon: const Icon(Icons.add_link_rounded),
            label: const Text('Добавить свой API'),
          ),
          const SizedBox(height: 24),
        ]),
      );
}
