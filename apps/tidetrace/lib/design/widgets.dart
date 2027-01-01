import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/values.dart';
import 'design.dart';

void flash(BuildContext context, String message, {SnackBarAction? action}) {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.hideCurrentSnackBar();
  messenger?.showSnackBar(SnackBar(content: Text(message), action: action));
}

Future<bool> perform(
  BuildContext context,
  Future<void> Function() action, {
  String? success,
}) async {
  try {
    await action();
    if (success != null && context.mounted) flash(context, success);
    return true;
  } catch (error) {
    if (context.mounted) flash(context, publicError(error));
    return false;
  }
}

Future<void> copyText(BuildContext context, String value) async {
  await perform(
    context,
    () => Clipboard.setData(ClipboardData(text: value)),
    success: '已复制',
  );
}

Future<Result?> openPage<Result>(BuildContext context, Widget page) =>
    Navigator.of(
      context,
    ).push<Result>(MaterialPageRoute(builder: (context) => page));

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String body,
  String accept = '确认',
  String cancel = '取消',
  bool destructive = false,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: SelectableText(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(cancel),
            ),
            FilledButton(
              style: destructive
                  ? FilledButton.styleFrom(
                      backgroundColor: context.colors.error,
                    )
                  : null,
              onPressed: () => Navigator.pop(context, true),
              child: Text(accept),
            ),
          ],
        ),
      ) ??
      false;
}

Future<void> openWebsite(
  BuildContext context,
  String url, {
  bool demo = false,
  bool inApp = false,
  String? explanation,
  bool ask = true,
  bool Function()? stillValid,
}) async {
  final uri = webUri(url, allowHttp: true);
  if (demo || uri?.host.endsWith('.example') == true) {
    flash(context, '这是样刊中的示例地址，不会访问外部网站');
    return;
  }
  if (uri == null) {
    flash(context, '无法打开该地址');
    return;
  }
  final description = [
    ?explanation,
    if (uri.scheme == 'http') '目标未使用加密连接，请勿输入个人信息。',
    '将访问 ${uri.origin}，请留意原站条款。',
  ].join('\n\n');
  if ((ask || uri.scheme != 'https') &&
      !await confirm(
        context,
        title: '打开外部网站？',
        body: description,
        accept: '继续访问',
      )) {
    return;
  }
  if (!context.mounted) return;
  await perform(context, () async {
    if (stillValid?.call() == false) throw const UserProblem('内容状态已改变，请重新核实');
    if (inApp && await supportsLaunchMode(LaunchMode.inAppBrowserView)) {
      if (await launchUrl(uri, mode: LaunchMode.inAppBrowserView)) return;
    }
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      throw const UserProblem('请安装或启用浏览器后重试');
    }
  });
}

class Screen extends StatelessWidget {
  const Screen({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
    this.width = 800,
    this.bottom,
  });
  final String title;
  final Widget child;
  final List<Widget> actions;
  final double width;
  final Widget? bottom;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: child,
        ),
      ),
    ),
    bottomNavigationBar: bottom,
  );
}

class Surface extends StatelessWidget {
  const Surface({
    super.key,
    required this.child,
    this.fill,
    this.padding = EdgeInsets.zero,
    this.onTap,
    this.border = false,
  });
  final Widget child;
  final Color? fill;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final bool border;
  @override
  Widget build(BuildContext context) {
    final design = context.design;
    final shape = RoundedRectangleBorder(
      side: border || design.data
          ? BorderSide(color: context.colors.outlineVariant)
          : BorderSide.none,
      borderRadius: BorderRadius.circular(design.radius),
    );
    final body = Padding(padding: padding, child: child);
    return Material(
      color:
          fill ??
          (design.minimal ? Colors.transparent : context.colors.surface),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? body
          : InkWell(onTap: onTap, customBorder: shape, child: body),
    );
  }
}

class Section extends StatelessWidget {
  const Section(
    this.title, {
    super.key,
    this.trailing,
    this.caption,
    this.inset = 0,
  });
  final String title;
  final Widget? trailing;
  final String? caption;
  final double inset;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(inset, 16, inset, 10),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: context.design.headline(context.design.apple ? 22 : 18),
              ),
              if (caption != null)
                Text(
                  caption!,
                  style: context.type.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

class Label extends StatelessWidget {
  const Label(
    this.title, {
    super.key,
    this.icon,
    this.foreground,
    this.background,
  });
  final String title;
  final IconData? icon;
  final Color? foreground;
  final Color? background;
  @override
  Widget build(BuildContext context) {
    final color = foreground ?? context.colors.onPrimaryContainer;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background ?? context.colors.primaryContainer,
        borderRadius: BorderRadius.circular(
          context.design.data || context.design.minimal ? 3 : 8,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text.rich(
          TextSpan(
            children: [
              if (icon != null)
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(icon, size: 15, color: color),
                  ),
                ),
              TextSpan(text: title),
            ],
          ),
          style: context.type.labelMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class HintBox extends StatelessWidget {
  const HintBox(
    this.text, {
    super.key,
    this.title,
    this.icon = Icons.info_outline_rounded,
    this.action,
    this.warning = false,
  });
  final String text;
  final String? title;
  final IconData icon;
  final Widget? action;
  final bool warning;
  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ink = warning ? colors.onErrorContainer : colors.onSecondaryContainer;
    return Surface(
      fill: warning
          ? colors.errorContainer
          : colors.secondaryContainer.withValues(alpha: .62),
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 19, color: ink),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null)
                  Text(
                    title!,
                    style: context.type.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: ink,
                    ),
                  ),
                Text(
                  text,
                  style: context.type.bodySmall?.copyWith(
                    color: ink,
                    height: 1.55,
                  ),
                ),
              ],
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

class Blank extends StatelessWidget {
  const Blank(
    this.title,
    this.explanation, {
    super.key,
    this.icon = Icons.inbox_outlined,
    this.action,
  });
  final String title;
  final String explanation;
  final IconData icon;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: context.colors.primary),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: context.design.headline(18),
            ),
            const SizedBox(height: 8),
            Text(
              explanation,
              textAlign: TextAlign.center,
              style: context.type.bodyMedium?.copyWith(
                color: context.colors.onSurfaceVariant,
                height: 1.65,
              ),
            ),
            if (action != null)
              Padding(padding: const EdgeInsets.only(top: 16), child: action!),
          ],
        ),
      ),
    ),
  );
}

class ChoiceBar extends StatelessWidget {
  const ChoiceBar({
    super.key,
    required this.values,
    required this.selected,
    required this.select,
    this.chips = false,
  });
  final Map<String, String> values;
  final String selected;
  final ValueChanged<String> select;
  final bool chips;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      spacing: chips ? 8 : 4,
      children: [
        for (final choice in values.entries)
          _choice(context, choice.key, choice.value),
      ],
    ),
  );
  Widget _choice(BuildContext context, String value, String label) {
    final active = selected == value;
    final style = context.design;
    final color = active
        ? context.colors.primary
        : context.colors.onSurfaceVariant;
    if (chips || style.apple || style.data) {
      return ChoiceChip(
        selected: active,
        showCheckmark: false,
        label: Text(label),
        onSelected: (_) => select(value),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(style.apple ? 12 : style.radius),
        ),
        side: active
            ? BorderSide.none
            : BorderSide(color: context.colors.outlineVariant),
      );
    }
    return Semantics(
      selected: active,
      button: true,
      child: InkWell(
        onTap: () => select(value),
        borderRadius: BorderRadius.circular(6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 9, 8, 7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: context.type.titleSmall?.copyWith(
                    color: color,
                    fontSize: active ? 16 : 15,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: style.magazine ? 34 : 18,
                  height: 3,
                  decoration: BoxDecoration(
                    color: active ? color : Colors.transparent,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ActionRow extends StatelessWidget {
  const ActionRow(
    this.icon,
    this.title,
    this.onTap, {
    super.key,
    this.subtitle,
    this.trailing,
    this.selected = false,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool selected;
  @override
  Widget build(BuildContext context) => ListTile(
    onTap: onTap,
    leading: Icon(icon),
    selected: selected,
    title: Text(
      title,
      style: context.type.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
    ),
    subtitle: subtitle == null ? null : Text(subtitle!),
    trailing:
        trailing ??
        (onTap == null
            ? null
            : const Icon(Icons.chevron_right_rounded, size: 20)),
  );
}
