import 'package:jaspr/client.dart';
import 'package:jaspr/dom.dart';
import 'package:sky_ui_shared/sky_ui_shared.dart';

import '../localization/strings.dart';
import 'primitives.dart';

List<Component> deferredRemovalOptions({
  required Iterable<String> nodes,
  required Map<String, String> names,
  required Set<String> selected,
  required void Function(String) toggle,
  required bool disabled,
}) {
  const t = AppStrings();
  final remote = nodes.toSet()..remove(Connection.localNode);
  if (remote.isEmpty) return const [];
  return [
    p([Component.text(t('removal.defer'))]),
    for (final id in remote)
      label([
        enabledCheckbox(
          selected.contains(id),
          names[id] ?? id,
          () => toggle(id),
          disabled: disabled,
        ),
        Component.text(names[id] ?? id),
      ], classes: 'removal-node'),
    if (selected.isNotEmpty)
      p([Component.text(t('removal.warning'))], classes: 'removal-warning'),
  ];
}
