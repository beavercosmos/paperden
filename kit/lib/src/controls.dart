import 'package:material_ui/material_ui.dart';

import 'look.dart';

/// The one action a screen is about.
class MainButton extends StatelessWidget {
  const MainButton(this.label, {required this.onPressed, this.icon, super.key});

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => icon == null
      ? FilledButton(onPressed: onPressed, child: Text(label, textAlign: TextAlign.center))
      : FilledButton.icon(onPressed: onPressed, icon: Icon(icon), label: Text(label, textAlign: TextAlign.center));
}

/// Any other action.
class SideButton extends StatelessWidget {
  const SideButton(this.label, {required this.onPressed, this.icon, super.key});

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => icon == null
      ? OutlinedButton(onPressed: onPressed, child: Text(label, textAlign: TextAlign.center))
      : OutlinedButton.icon(onPressed: onPressed, icon: Icon(icon), label: Text(label, textAlign: TextAlign.center));
}

/// An icon that everybody knows (back, close, search), with its name for the screen reader.
class IconAction extends StatelessWidget {
  const IconAction({required this.icon, required this.name, required this.onPressed, super.key});

  final IconData icon;
  final String name;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(icon: Icon(icon), tooltip: name, onPressed: onPressed);
}

/// A tool with its name written under the icon.
class Tool {
  const Tool(this.icon, this.name, this.onPressed, {this.on});

  final IconData icon;
  final String name;
  final VoidCallback? onPressed;

  /// Null for a plain action. True or false for something that stays switched.
  final bool? on;
}

/// A row of tools. It breaks into two rows when large text no longer fits in one.
class ToolRow extends StatelessWidget {
  const ToolRow(this.tools, {super.key});

  final List<Tool> tools;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium!;
    final scaler = MediaQuery.textScalerOf(context);
    var widest = 0.0;
    for (final tool in tools) {
      final painter = TextPainter(
        text: TextSpan(text: tool.name, style: style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
      )..layout();
      if (painter.width > widest) widest = painter.width;
      painter.dispose();
    }
    return LayoutBuilder(builder: (context, box) {
      final fits = (box.maxWidth / (widest + 12)).floor().clamp(1, tools.length);
      final perRow = fits >= tools.length ? tools.length : (tools.length / 2).ceil().clamp(1, fits);
      return Column(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < tools.length; i += perRow)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final tool in tools.skip(i).take(perRow)) Expanded(child: _ToolCell(tool, style)),
          ]),
      ]);
    });
  }
}

class _ToolCell extends StatelessWidget {
  const _ToolCell(this.tool, this.style);

  final Tool tool;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    final on = tool.on ?? false;
    final color = tool.onPressed == null ? c.edge : c.ink;
    return Semantics(
      button: true,
      toggled: tool.on,
      enabled: tool.onPressed != null,
      label: tool.name,
      onTap: tool.onPressed,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: tool.onPressed,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 58),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                decoration: on
                    ? BoxDecoration(color: c.ink, borderRadius: BorderRadius.circular(6))
                    : null,
                child: Icon(tool.icon, size: 25, color: on ? c.ground : color),
              ),
              const SizedBox(height: 3),
              Text(tool.name, style: style.copyWith(color: color), textAlign: TextAlign.center),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A value with a minus and a plus button. Works without any dragging.
class StepField extends StatelessWidget {
  const StepField({
    required this.label,
    required this.value,
    required this.onLess,
    required this.onMore,
    required this.lessName,
    required this.moreName,
    super.key,
  });

  final String label;
  final String value;
  final VoidCallback? onLess;
  final VoidCallback? onMore;
  final String lessName;
  final String moreName;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(children: [
      Expanded(
        child: Semantics(
          liveRegion: true,
          child: Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(label, style: text.titleMedium),
            Text(value, style: text.bodyMedium),
          ]),
        ),
      ),
      const SizedBox(width: 8),
      _Square(Icons.remove, lessName, onLess),
      const SizedBox(width: 8),
      _Square(Icons.add, moreName, onMore),
    ]);
  }
}

class _Square extends StatelessWidget {
  const _Square(this.icon, this.name, this.onPressed);

  final IconData icon;
  final String name;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    return IconButton(
      icon: Icon(icon),
      tooltip: name,
      onPressed: onPressed,
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(56, 48)),
        backgroundColor: WidgetStatePropertyAll(c.soft),
      ),
    );
  }
}

/// Pick one of a few. The picked one is filled and carries a tick, so colour is not the only sign.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({required this.options, required this.picked, required this.onPicked, this.label, super.key});

  final Map<T, String> options;
  final T picked;
  final ValueChanged<T> onPicked;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    final text = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (label != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(label!, style: text.titleMedium)),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final MapEntry(:key, :value) in options.entries)
          Semantics(
            button: true,
            inMutuallyExclusiveGroup: true,
            checked: key == picked,
            label: value,
            onTap: () => onPicked(key),
            child: ExcludeSemantics(
              child: Material(
                color: key == picked ? c.ink : c.soft,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onPicked(key),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (key == picked) ...[
                          Icon(Icons.check, size: 20, color: c.ground),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(value,
                              style: text.labelLarge!.copyWith(color: key == picked ? c.ground : c.ink)),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    ]);
  }
}

/// Something the person should know, said in place and read out by the screen reader.
class Notice extends StatelessWidget {
  const Notice(this.message, {this.isProblem = false, this.action, this.onAction, super.key});

  final String message;
  final bool isProblem;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    final text = Theme.of(context).textTheme;
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.sheet,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (isProblem) ...[
                Icon(Icons.error_outline, color: c.danger, size: 24, semanticLabel: 'Problem'),
                const SizedBox(width: 10),
              ],
              Expanded(child: Text(message, style: text.bodyLarge)),
            ]),
            if (action != null) ...[const SizedBox(height: 10), SideButton(action!, onPressed: onAction)],
          ]),
        ),
      ),
    );
  }
}

/// Says what was done and lets the person take it back. [above] keeps it clear of a bar at the bottom.
void showUndo(BuildContext context, String message, {VoidCallback? onUndo, double above = 0}) {
  final stays = MediaQuery.accessibleNavigationOf(context);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      dismissDirection: DismissDirection.horizontal,
      margin: EdgeInsets.fromLTRB(16, 0, 16, above + 12),
      duration: Duration(seconds: stays ? 60 : 8),
      persist: false,
      action: onUndo == null ? null : SnackBarAction(label: 'Undo', onPressed: onUndo),
      showCloseIcon: onUndo == null,
    ));
}

/// Asks before something that cannot be taken back. [action] names what will happen.
Future<bool> askFirst(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  String keep = 'Cancel',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(body)),
        actions: [
          SideButton(keep, onPressed: () => Navigator.pop(context, false)),
          MainButton(action, onPressed: () => Navigator.pop(context, true)),
        ],
        actionsOverflowButtonSpacing: 8,
      ),
    ) ??
    false;

/// A panel from below with a title, a close button and content that scrolls.
Future<T?> showPanel<T>(BuildContext context, {required String title, required WidgetBuilder builder}) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: AnimationStyle(duration: motion(context, 200), reverseDuration: motion(context, 150)),
      builder: (context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(20, 10, 8, 4),
            child: Row(children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(title, style: Theme.of(context).textTheme.titleLarge),
                ),
              ),
              IconAction(icon: Icons.close, name: 'Close', onPressed: () => Navigator.pop(context)),
            ]),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: builder(context),
            ),
          ),
        ]),
      ),
    );
