import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../utils/storage.dart';
import 'schedule.dart';

class AssistantSettings extends StatefulWidget {
  const AssistantSettings({super.key});
  static const channel = MethodChannel('course_helper/assistant');
  static bool get enabled =>
      StorageManager.prefs.getBool('ds_enabled') ?? false;
  static bool get submit => StorageManager.prefs.getBool('ds_submit') ?? true;
  static Future<String> read() async =>
      await channel.invokeMethod<String>('read') ?? '';
  static List<LessonWindow>? _schedule;
  static List<LessonWindow> get schedule {
    final p = StorageManager.prefs;
    if (p.getBool('ds_enter') != true) return [];
    return _schedule ??= parseSchedule(
      p.getString('ds_csv') ?? '',
      p.getString('ds_term') ?? defaultTerm,
      p.getString('ds_alias') ?? defaultAliases,
    );
  }

  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push<void>(MaterialPageRoute(builder: (_) => const AssistantSettings()));
  @override
  State<AssistantSettings> createState() => _SettingsState();
}

class _SettingsState extends State<AssistantSettings> {
  final p = StorageManager.prefs;
  final token = TextEditingController();
  late final term = TextEditingController(
    text: p.getString('ds_term') ?? defaultTerm,
  );
  late final aliases = TextEditingController(
    text: p.getString('ds_alias') ?? defaultAliases,
  );
  late String csv = p.getString('ds_csv') ?? '';
  late bool enter = p.getBool('ds_enter') ?? false;
  bool enabled = AssistantSettings.enabled, submit = AssistantSettings.submit;
  bool busy = true;
  String info = '';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final value = await AssistantSettings.read();
      if (mounted) token.text = value;
    } catch (_) {
      info = '密钥无法读取，请重新输入并保存';
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  void dispose() {
    token.dispose();
    term.dispose();
    aliases.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    try {
      final data = await AssistantSettings.channel.invokeMethod<String>('pick');
      if (data == null || !mounted) return;
      final lessons = parseSchedule(data, term.text.trim(), aliases.text);
      if (lessons.isEmpty) throw const FormatException('没有可用课程');
      setState(() {
        csv = data;
        final n = lessons.length;
        info = '已匹配 $n 次课程，保存后生效';
      });
    } on FormatException catch (e) {
      if (mounted) setState(() => info = e.message);
    } catch (_) {
      if (mounted) setState(() => info = '无法读取，请选用 1 MB 以内的 UTF-8 CSV');
    }
  }

  Future<void> save() async {
    final value = token.text.trim();
    setState(() => busy = true);
    try {
      if (enabled && value.isEmpty) throw const FormatException('启用 AI 前请填写密钥');
      if (RegExp(r'\s').hasMatch(value)) {
        throw const FormatException('密钥中不能有空白字符');
      }
      if (enter && csv.isEmpty) throw const FormatException('请先选择 CSV 课表');
      final entries = parseSchedule(csv, term.text.trim(), aliases.text);
      await AssistantSettings.channel.invokeMethod<void>('write', value);
      await p.setBool('ds_enabled', enabled);
      await p.setBool('ds_submit', submit);
      await p.setBool('ds_enter', enter);
      await p.setString('ds_csv', csv);
      await p.setString('ds_term', term.text.trim());
      await p.setString('ds_alias', aliases.text);
      AssistantSettings._schedule = entries;
      if (mounted) Navigator.pop(context);
    } on FormatException catch (e) {
      info = e.message;
    } catch (_) {
      info = '保存失败，请检查本机存储';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('雨课堂 AI 助手')),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (info.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(info),
              ),
            FilledButton(
              onPressed: busy ? null : save,
              child: const Text('保存设置'),
            ),
          ],
        ),
      ),
    ),
    body: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Text('DeepSeek Flash', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('题图和题面直发 DeepSeek 官方接口，按你的账户计费。密钥仅在本机加密保存，清空后保存即可移除。'),
        const SizedBox(height: 18),
        TextField(
          controller: token,
          enabled: !busy,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'DeepSeek API Key',
            border: OutlineInputBorder(),
          ),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('自动解析并回填'),
          subtitle: const Text('新发单选、多选题，置信度至少 75% 才回填'),
          value: enabled,
          onChanged: (v) => setState(() => enabled = v),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('自动提交给全部已登录账号'),
          subtitle: const Text('仅限当堂新题，每题解析一次，所有雨课堂账号共用答案'),
          value: submit,
          onChanged: enabled ? (v) => setState(() => submit = v) : null,
        ),
        const Divider(),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('按课表自动进入课堂'),
          subtitle: const Text(
            '保持在雨课堂课程列表。开课 10 分钟后至下课前 10 分钟，唯一匹配时进入。进入会触发原有的多账号签到流程。',
          ),
          value: enter,
          onChanged: (v) => setState(() => enter = v),
        ),
        TextField(
          controller: term,
          decoration: const InputDecoration(labelText: '第一周周一（YYYY-MM-DD）'),
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('课表简称与课程名'),
          children: [
            TextField(
              controller: aliases,
              minLines: 4,
              maxLines: 12,
              decoration: const InputDecoration(hintText: '内科=内科学'),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: busy ? null : pick,
                icon: const Icon(Icons.file_open_outlined),
                label: Text(csv.isEmpty ? '导入 schedule.csv' : '更换已导入的课表'),
              ),
            ),
            if (csv.isNotEmpty)
              IconButton(
                tooltip: '移除课表',
                onPressed: () => setState(() {
                  csv = '';
                  enter = false;
                  info = '';
                }),
                icon: const Icon(Icons.delete_outline),
              ),
          ],
        ),
        const Text('沿用脚本的 52 列课表，每周一行。仅在手机本地匹配。'),
      ],
    ),
  );
}
