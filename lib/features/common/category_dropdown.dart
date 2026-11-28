import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/providers.dart';
import '../registry.dart';

/// Category picker for [table] (expenses or income) with "+ Add category" at
/// the bottom. Used by the add/edit forms, the Pay screen and the filters.
class CategoryDropdown extends ConsumerWidget {
  const CategoryDropdown({
    super.key,
    required this.table,
    required this.value,
    required this.onChanged,
    this.allowAll = false,
    this.dense = false,
  });

  final String table;

  /// Selected category; null means "All" when [allowAll] is set.
  final String? value;
  final ValueChanged<String?> onChanged;

  /// Filter mode: an "All" entry at the top (value null).
  final bool allowAll;
  final bool dense;

  static const _add = '\u0000add';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(categoriesProvider(table)).valueOrNull ??
        categoryDefaults[table] ??
        const <String>[];
    // A row's category that isn't in the list yet (still loading) stays shown.
    final names = [...list, if (value != null && !list.contains(value)) value!];
    return DropdownButtonFormField<String?>(
      // Keyed on the value so picking a newly added category redraws it.
      key: ValueKey(value),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: 'Category', isDense: dense),
      items: [
        if (allowAll) const DropdownMenuItem(value: null, child: Text('All')),
        for (final c in names) DropdownMenuItem(value: c, child: Text(c)),
        const DropdownMenuItem(
          value: _add,
          child: Row(children: [
            Icon(Icons.add, size: 18),
            SizedBox(width: 6),
            Text('Add category'),
          ]),
        ),
      ],
      onChanged: (v) async {
        if (v != _add) return onChanged(v);
        final name = await _ask(context, names);
        if (name == null) {
          onChanged(value); // put the dropdown back on what it showed
          return;
        }
        await ref.read(localStoreProvider).addCategory(table, name);
        ref.invalidate(categoriesProvider(table));
        onChanged(name);
      },
    );
  }

  /// Asks for a new category name; null when cancelled. Reuses an existing
  /// category typed in different case instead of adding a near-duplicate.
  static Future<String?> _ask(BuildContext context, List<String> existing) {
    final c = TextEditingController();
    String? error;
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) {
          void save() {
            final name = c.text.trim();
            if (name.isEmpty) {
              setSt(() => error = 'Enter a name');
              return;
            }
            final same = existing
                .where((e) => e.toLowerCase() == name.toLowerCase())
                .firstOrNull;
            Navigator.pop(ctx, same ?? name);
          }

          return AlertDialog(
            title: const Text('New category'),
            content: TextField(
              controller: c,
              autofocus: true,
              maxLength: 30,
              textCapitalization: TextCapitalization.words,
              decoration:
                  InputDecoration(labelText: 'Name', errorText: error),
              onSubmitted: (_) => save(),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              FilledButton(onPressed: save, child: const Text('Add')),
            ],
          );
        },
      ),
    );
  }
}
