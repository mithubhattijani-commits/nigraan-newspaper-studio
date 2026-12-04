import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/branding_settings.dart';
import '../models/project.dart';
import 'auto_fix_engine.dart';

/// Local, offline project storage: one JSON file per project under
/// `<app documents>/projects/<id>.json`. No account, no cloud, no keys.
class ProjectStorage {
  ProjectStorage._();
  static final ProjectStorage instance = ProjectStorage._();

  static const _brandingPrefix = 'branding_';
  Timer? _autosaveTimer;
  NewspaperProject? _pending;

  Future<Directory> _dir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/projects');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  String _safeId(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

  Future<File> _file(String id) async =>
      File('${(await _dir()).path}/${_safeId(id)}.json');

  Future<NewspaperProject> save(NewspaperProject project) async {
    // Background Auto Fix: small errors are corrected before every
    // save. News text is never deleted or rewritten.
    AutoFixEngine.run(project);
    project.touch();
    project.renumberPages();
    final file = await _file(project.id);
    // Write to temp then rename so a crash mid-write can't corrupt the file.
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(project.toJson()), flush: true);
    await tmp.rename(file.path);
    return project;
  }

  /// Debounced autosave (default 800 ms after the last call).
  void autosave(
    NewspaperProject project, {
    Duration delay = const Duration(milliseconds: 800),
  }) {
    _pending = project;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(delay, () {
      final p = _pending;
      _pending = null;
      if (p != null) unawaited(save(p).catchError((_) => p));
    });
  }

  Future<void> flushAutosave() async {
    _autosaveTimer?.cancel();
    final p = _pending;
    _pending = null;
    if (p != null) await save(p);
  }

  Future<NewspaperProject?> load(String id) async {
    final file = await _file(id);
    if (!await file.exists()) return null;
    try {
      final project = NewspaperProject.decode(await file.readAsString());
      // Background Auto Fix on open; persist only if something changed.
      if (AutoFixEngine.run(project).changed) {
        unawaited(save(project).catchError((_) => project));
      }
      return project;
    } catch (_) {
      return null; // corrupt file: report as missing, don't crash
    }
  }

  /// All saved projects, most recently updated first. Corrupt files skipped.
  Future<List<NewspaperProject>> listProjects() async {
    final out = <NewspaperProject>[];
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
            final project = NewspaperProject.decode(await e.readAsString());
            // Background Auto Fix on open; persist only if changed.
            if (AutoFixEngine.run(project).changed) {
              unawaited(save(project).catchError((_) => project));
            }
            out.add(project);
          } catch (_) {
            // skip corrupt file
          }
        }
      }
    } catch (_) {
      // Directory vanished/unreadable: return what we have.
    }
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  Future<List<NewspaperProject>> recentProjects({int limit = 5}) async =>
      (await listProjects()).take(limit).toList();

  /// Deletes ONLY the project with [id] (its `<id>.json` file); every other
  /// saved project is untouched. Returns false if no such project exists.
  /// A pending autosave for the same project is cancelled first so the
  /// deleted project cannot silently reappear a moment later.
  Future<bool> delete(String id) async {
    if (id.trim().isEmpty) return false;
    if (_pending?.id == id) {
      _autosaveTimer?.cancel();
      _autosaveTimer = null;
      _pending = null;
    }
    final file = await _file(id);
    final existed = await file.exists();
    if (existed) await file.delete();
    // Leftover temp file from an interrupted save of this same project.
    final tmp = File('${file.path}.tmp');
    if (await tmp.exists()) await tmp.delete();
    return existed;
  }

  Future<NewspaperProject> duplicate(NewspaperProject source) async {
    final j = source.toJson()
      ..['id'] = newId('proj')
      ..['title'] = '${source.title} (copy)';
    final copy = NewspaperProject.fromJson(j)..createdAt = DateTime.now();
    return save(copy);
  }

  // ---- Branding / settings (SharedPreferences) ----

  Future<BrandingSettings> loadBranding() async {
    final prefs = await SharedPreferences.getInstance();
    return BrandingSettings.fromMap({
      for (final k in BrandingSettings.defaults.toMap().keys)
        k: prefs.getString('$_brandingPrefix$k'),
    });
  }

  Future<void> saveBranding(BrandingSettings b) async {
    final prefs = await SharedPreferences.getInstance();
    for (final e in b.toMap().entries) {
      await prefs.setString('$_brandingPrefix${e.key}', e.value);
    }
  }
}
