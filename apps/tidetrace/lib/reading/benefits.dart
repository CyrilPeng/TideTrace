import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/reader.dart';
import '../core/values.dart';
import '../design/design.dart';
import '../design/tide_art.dart';
import '../design/widgets.dart';
import 'catalog.dart';
import 'home.dart';
import 'tiles.dart';

class BenefitsScreen extends ConsumerStatefulWidget {
  const BenefitsScreen({super.key});

  @override
  ConsumerState<BenefitsScreen> createState() => _BenefitsScreenState();
}

class _BenefitsScreenState extends ConsumerState<BenefitsScreen> {
  RadarFilter _filter = const RadarFilter();
  late final TextEditingController _search;

  @override
  void initState() {
    super.initState();
    _search = TextEditingController();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(readerProvider);
    final results = _filter.apply(model);
    return Scaffold(
      appBar: AppBar(
        title: const Text('福利雷达'),
        actions: [
          IconButton(
            onPressed: () => context.push('/collections/following'),
            icon: const Icon(Icons.star_border),
            tooltip: '我的福利',
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
          children: [
            if (!context.design.minimal) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(context.design.radius),
                child: SizedBox(
                  height: 158,
                  child: Stack(
                    children: [
                      const Positioned.fill(child: TideArt(theme: 'deals')),
                      const Padding(
                        padding: EdgeInsets.all(22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Label(
                              '先核实，再领取',
                              foreground: Colors.white,
                              background: Color(0x30ffffff),
                              icon: Icons.verified_outlined,
                            ),
                            Spacer(),
                            Text(
                              '让免费资源真正可用',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 25,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            SizedBox(height: 6),
                            Text(
                              '额度、费用、期限和出处，一屏看清。',
                              style: TextStyle(color: Color(0xffe7fff8)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (model.demo)
              const HintBox(
                '以下均为虚构服务和示例权益。可体验筛选与关注，但不会访问领取链接。',
                icon: Icons.science_outlined,
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _search,
              onChanged: (value) =>
                  setState(() => _filter = _filter.copy(query: value)),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: '搜索额度、用途或服务商',
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _search.clear();
                          setState(() => _filter = _filter.copy(query: ''));
                        },
                        icon: const Icon(Icons.clear),
                      ),
              ),
            ),
            const SizedBox(height: 12),
            ChoiceBar(
              values: dealModes,
              selected: _filter.mode,
              select: (mode) =>
                  setState(() => _filter = _filter.copy(mode: mode)),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text('${results.length} 项资源', style: context.type.titleSmall),
                const Spacer(),
                TextButton.icon(
                  onPressed: _filters,
                  icon: Badge.count(
                    count: _filter.count,
                    isLabelVisible: _filter.count > 0,
                    child: const Icon(Icons.tune),
                  ),
                  label: const Text('筛选'),
                ),
                DropdownButton<String>(
                  value: _filter.sort,
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(value: 'change', child: Text('最近变化')),
                    DropdownMenuItem(value: 'verified', child: Text('最近核实')),
                    DropdownMenuItem(value: 'end', child: Text('临近截止')),
                  ],
                  onChanged: (value) =>
                      setState(() => _filter = _filter.copy(sort: value)),
                ),
              ],
            ),
            if (_filter.selected.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final rule in _filter.selected)
                      InputChip(
                        label: Text(dealCriteria[rule]!),
                        onDeleted: () => setState(
                          () => _filter = _filter.copy(
                            selected: {..._filter.selected}..remove(rule),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            if (results.isEmpty)
              Blank(
                '没有匹配的资源',
                '筛选只改变本机视图，不会把网页免费额度当作 API，也不会恢复已过期资源。',
                icon: Icons.radar,
                action: TextButton(
                  onPressed: () =>
                      setState(() => _filter = const RadarFilter()),
                  child: const Text('重置筛选'),
                ),
              )
            else
              StoryGroup(
                items: results,
                model: model,
                open: (story) => openStory(context, story),
                showArt: false,
              ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: () => context.push('/ai-settings'),
              icon: const Icon(Icons.api),
              label: const Text('已领取 API？前往个人 AI 接入'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _filters() async {
    final model = ref.read(readerProvider);
    final deals = model.visible.where((story) => story.isDeal).toList();
    final selected = {..._filter.selected};
    var region = _filter.region;
    var platform = _filter.platform;
    var cycle = _filter.cycle;
    final accepted =
        await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (context) => StatefulBuilder(
            builder: (context, setSheet) => SafeArea(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.fromLTRB(
                  20,
                  0,
                  20,
                  20 + MediaQuery.viewInsetsOf(context).bottom,
                ),
                children: [
                  Text('筛选实际条件', style: context.design.headline(23)),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final rule in dealCriteria.entries)
                        FilterChip(
                          label: Text(rule.value),
                          selected: selected.contains(rule.key),
                          onSelected: (value) => setSheet(
                            () => value
                                ? selected.add(rule.key)
                                : selected.remove(rule.key),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  _drop(
                    '地区',
                    region,
                    deals.map((story) => story.deal.data.str('region')).toSet(),
                    (value) => setSheet(() => region = value),
                  ),
                  _drop(
                    '平台',
                    platform,
                    deals
                        .map((story) => story.deal.data.str('platform'))
                        .toSet(),
                    (value) => setSheet(() => platform = value),
                  ),
                  _drop(
                    '刷新 / 领取周期',
                    cycle,
                    deals.map((story) => story.deal.cycle).toSet(),
                    (value) => setSheet(() => cycle = value),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () {
                          selected.clear();
                          setSheet(() {
                            region = '';
                            platform = '';
                            cycle = '';
                          });
                        },
                        child: const Text('清空'),
                      ),
                      const Spacer(),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('应用筛选'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ) ??
        false;
    if (accepted) {
      setState(
        () => _filter = _filter.copy(
          selected: selected,
          region: region,
          platform: platform,
          cycle: cycle,
        ),
      );
    }
  }

  Widget _drop(
    String label,
    String value,
    Set<String> options,
    ValueChanged<String> change,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: DropdownButtonFormField<String>(
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem(value: '', child: Text('不限')),
        for (final option in options.where((item) => item.isNotEmpty))
          DropdownMenuItem(value: option, child: Text(option)),
      ],
      onChanged: (next) => change(next ?? ''),
    ),
  );
}
