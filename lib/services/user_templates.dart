import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../models/project.dart';

/// A template saved by the user from their own page design.
///
/// The whole page (size, background, every element with its style) is kept
/// as a JSON snapshot so applying it later reproduces the design exactly.
/// Stored locally, one JSON file per template under
/// `<app documents>/user_templates/<id>.json` — offline, no account.
class UserTemplate {
  UserTemplate({
    required this.id,
    required this.name,
    required this.page,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  final String id;
  String name;
  final NewspaperPage page;
  DateTime createdAt;
  DateTime updatedAt;

  int get elementCount => page.elements.length;

  /// Legacy check kept for old callers: true for A3 and anything
  /// larger (broadsheet/tabloid/berliner included). Prefer
  /// [sizeLabel]/[sizePreset] for display.
  bool get isA3 => (page.width > page.height ? page.width : page.height) > 1200;
  bool get isLandscape => page.isLandscape;
  PageSizePreset get sizePreset => page.sizePreset;
  String get sizeLabel => page.sizeLabel;
  String get dimensionLabel => page.sizeDimensionLabel;
  String get orientationLabel => page.orientationLabel;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'page': page.toJson(),
  };

  factory UserTemplate.fromJson(Map<String, dynamic> json) => UserTemplate(
    id: '${json['id'] ?? newId('tpl')}',
    name: '${json['name'] ?? 'Mera Template'}',
    createdAt: DateTime.tryParse('${json['createdAt'] ?? ''}'),
    updatedAt: DateTime.tryParse('${json['updatedAt'] ?? ''}'),
    page: NewspaperPage.fromJson(
      Map<String, dynamic>.from(json['page'] as Map? ?? const {}),
    ),
  );

  /// Deep copy of the saved page with fresh element ids, ready to drop
  /// into a project page without id collisions.
  NewspaperPage freshPage() {
    final j = page.toJson();
    final copy = NewspaperPage.fromJson(j);
    copy.elements = copy.elements.map((e) => e.duplicate()).toList();
    return copy;
  }
}

class UserTemplateStorage {
  UserTemplateStorage._();
  static final UserTemplateStorage instance = UserTemplateStorage._();

  Future<Directory> _dir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/user_templates');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  String _safeId(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

  Future<File> _file(String id) async =>
      File('${(await _dir()).path}/${_safeId(id)}.json');

  Future<void> _write(UserTemplate t) async {
    final file = await _file(t.id);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(t.toJson()), flush: true);
    await tmp.rename(file.path);
  }

  /// Saves [page] as a new template called [name] (deep-copied snapshot).
  Future<UserTemplate> savePageAsTemplate(
    NewspaperPage page,
    String name,
  ) async {
    final snapshot = NewspaperPage.fromJson(page.toJson());
    final t = UserTemplate(
      id: newId('tpl'),
      name: name.trim().isEmpty ? 'Mera Template' : name.trim(),
      page: snapshot,
    );
    await _write(t);
    return t;
  }

  /// All saved templates, most recently updated first. Corrupt skipped.
  Future<List<UserTemplate>> listTemplates() async {
    final out = <UserTemplate>[];
    Directory dir;
    try {
      dir = await _dir();
    } catch (_) {
      return out;
    }
    try {
      await for (final e in dir.list()) {
        if (e is File && e.path.endsWith('.json')) {
          try {
            out.add(
              UserTemplate.fromJson(
                jsonDecode(await e.readAsString()) as Map<String, dynamic>,
              ),
            );
          } catch (_) {
            // skip corrupt file
          }
        }
      }
    } catch (_) {}
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  Future<UserTemplate?> rename(UserTemplate t, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return null;
    t
      ..name = clean
      ..updatedAt = DateTime.now();
    await _write(t);
    return t;
  }

  Future<bool> delete(String id) async {
    final file = await _file(id);
    if (!await file.exists()) return false;
    await file.delete();
    return true;
  }
}

/// Name dialog + save. Returns the saved template, or null if cancelled.
/// Used by both the Templates screen and the Page Designer so the current
/// design can be saved as a template from either place.
Future<UserTemplate?> showSaveTemplateDialog(
  BuildContext context,
  NewspaperPage page,
) async {
  final controller = TextEditingController(
    text: 'Mera Template ${DateTime.now().day}/${DateTime.now().month}',
  );
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Template save karein'),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Template ka naam',
          hintText: 'Masalan: Front Page Mera Design',
        ),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, controller.text),
          icon: const Icon(Icons.bookmark_add_outlined),
          label: const Text('Save template'),
        ),
      ],
    ),
  );
  if (name == null || !context.mounted) return null;
  try {
    final saved = await UserTemplateStorage.instance.savePageAsTemplate(
      page,
      name,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('"${saved.name}" template save ho gaya')),
      );
    }
    return saved;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Template save nahi ho saka')),
      );
    }
    return null;
  }
}
